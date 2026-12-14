import Foundation

/// 安装包校验结果。
enum PackageInspectionResult: Sendable {
    case inspected(PackageInfo)
    case rejected(message: String)
}

/// 安装包校验：类型判定、结构校验、元信息解析、与设备匹配性校验。
enum PackageInspector {

    /// 主入口。
    /// - Parameters:
    ///   - url: 用户拖入或选择得到的安装包文件。
    ///   - device: 当前选中的设备（可为 nil）。
    static func inspect(url: URL, device: DeviceInfo?) async -> PackageInspectionResult {
        let ext = url.pathExtension.lowercased()
        guard let kind = PackageKind.from(extension: ext) else {
            return .rejected(message: "不支持的文件类型 .\(ext.isEmpty ? "未知" : ext)，仅支持 .hap / .apk / .ipa")
        }

        var checks: [CheckItem] = []
        var notes: [String] = []

        // 1. 文件可读、大小 > 0
        let fileSize = fileSizeAt(url)
        let readable = FileManager.default.isReadableFile(atPath: url.path)
        if readable && fileSize > 0 {
            checks.append(CheckItem(title: "文件可读且大小正常",
                                    status: .passed,
                                    detail: ByteCountFormatter.string(fromByteCount: fileSize, countStyle: .file)))
        } else {
            checks.append(CheckItem(title: "文件可读且大小正常",
                                    status: .failed,
                                    detail: readable ? "文件大小为 0 字节" : "文件不可读或已被移除"))
        }

        // 2. zip 结构与关键文件
        let entries = await zipEntries(at: url)
        var structureOK = false
        var keyEntry: String?
        var structureDetail = "无法读取压缩包结构（可能不是有效的 zip 容器）"

        if entries.isEmpty {
            checks.append(CheckItem(title: "包体结构完整", status: .failed, detail: structureDetail))
        } else {
            switch kind {
            case .hap:
                keyEntry = entries.first { $0 == "module.json" || $0.hasSuffix("/module.json") || $0 == "pack.info" }
                structureOK = keyEntry != nil
                structureDetail = structureOK ? "包含 \(keyEntry ?? "module.json")" : "缺少 module.json / pack.info，不是有效 HAP 包"
            case .apk:
                keyEntry = entries.first { $0 == "AndroidManifest.xml" || $0.hasSuffix("/AndroidManifest.xml") }
                structureOK = keyEntry != nil
                structureDetail = structureOK ? "包含 AndroidManifest.xml" : "缺少 AndroidManifest.xml，不是有效 APK 包"
            case .ipa:
                keyEntry = entries.first { entry in
                    let parts = entry.components(separatedBy: "/")
                    return parts.count >= 3 && parts[0] == "Payload" && entry.hasSuffix("/Info.plist")
                        && !entry.contains(".app/Frameworks/") && !entry.contains(".app/PlugIns/")
                }
                structureOK = keyEntry != nil
                structureDetail = structureOK ? "包含 \(keyEntry ?? "Payload/*.app/Info.plist")" : "缺少 Payload/*.app/Info.plist，不是有效 IPA 包"
            }
            checks.append(CheckItem(title: "包体结构完整",
                                    status: structureOK ? .passed : .failed,
                                    detail: structureDetail))
        }

        // 3. 解析元信息
        var bundleIdentifier: String?
        var versionName: String?
        var versionCode: String?
        var minAPIVersion: Int?
        var isDebug: Bool?

        switch kind {
        case .hap:
            if let entry = keyEntry, entry.hasSuffix("module.json"),
               let json = await extractJSON(archive: url, entry: entry) {
                let app = json["app"] as? [String: Any] ?? [:]
                let module = json["module"] as? [String: Any] ?? [:]
                bundleIdentifier = (app["bundleName"] as? String) ?? (module["name"] as? String)
                versionName = stringValue(app["versionName"]) ?? stringValue(module["versionName"])
                versionCode = stringValue(app["versionCode"]) ?? stringValue(module["versionCode"])
                minAPIVersion = intValue(app["minAPIVersion"]) ?? intValue(app["minAPIversion"])
                isDebug = boolValue(app["debug"])
                if bundleIdentifier == nil {
                    notes.append("未能从 module.json 解析到包名")
                }
            } else if keyEntry == "pack.info" {
                notes.append("该 HAP 仅包含 pack.info，版本信息无法解析，仅校验结构")
            }
        case .apk:
            if let aapt = await findAAPT() {
                notes.append("已使用 \(URL(fileURLWithPath: aapt).lastPathComponent) 解析 APK 清单")
                let output = await ProcessRunner.run(executable: aapt,
                                                     arguments: ["dump", "badging", url.path],
                                                     timeout: 20)
                if output.exitCode == 0 {
                    let parsed = parseBadging(output.standardOutput)
                    bundleIdentifier = parsed.package
                    versionName = parsed.versionName
                    versionCode = parsed.versionCode
                } else {
                    notes.append("aapt 解析失败，结构有效但不显示版本信息")
                }
            } else {
                notes.append("未检测到 aapt/aapt2，结构有效，版本信息需 aapt")
            }
        case .ipa:
            if let entry = keyEntry,
               let plist = await extractPlistJSON(archive: url, entry: entry) {
                bundleIdentifier = plist["CFBundleIdentifier"] as? String
                versionName = plist["CFBundleShortVersionString"] as? String
                versionCode = stringValue(plist["CFBundleVersion"])
            } else {
                notes.append("未能解析 IPA 的 Info.plist")
            }
        }

        // 4. 包类型与设备匹配
        if let device {
            if device.kind == kind.deviceKind {
                checks.append(CheckItem(title: "包类型与设备匹配",
                                        status: .passed,
                                        detail: "\(kind.displayName) 可安装到 \(device.kind.displayName) 设备"))
            } else {
                checks.append(CheckItem(title: "包类型与设备匹配",
                                        status: .failed,
                                        detail: "当前设备为 \(device.kind.displayName)，需要 .\(device.kind.packageExtension) 包，该文件为 .\(kind.rawValue)"))
            }
        } else {
            checks.append(CheckItem(title: "包类型与设备匹配",
                                    status: .skipped,
                                    detail: "尚未选择设备，请先在左侧选择一台已连接的设备"))
        }

        // 5. HAP 最低 API 版本校验
        if kind == .hap, let minAPI = minAPIVersion {
            let requiredAPI = normalizedHAPAPILevel(minAPI)
            if let device, let apiText = device.apiVersion, let deviceAPI = normalizedDeviceAPILevel(apiText) {
                if requiredAPI <= deviceAPI {
                    checks.append(CheckItem(title: "最低 API 版本要求",
                                            status: .passed,
                                            detail: "包要求 API ≥ \(requiredAPI)，设备 API \(deviceAPI)"))
                } else {
                    checks.append(CheckItem(title: "最低 API 版本要求",
                                            status: .failed,
                                            detail: "包要求 API ≥ \(requiredAPI)，设备仅 \(deviceAPI)"))
                }
            } else {
                checks.append(CheckItem(title: "最低 API 版本要求",
                                        status: .warning,
                                        detail: "包要求 API ≥ \(requiredAPI)，设备 API 版本未知，未校验"))
            }
        } else if kind == .hap && minAPIVersion == nil {
            checks.append(CheckItem(title: "最低 API 版本要求",
                                    status: .warning,
                                    detail: "包内未声明 minAPIVersion，未校验"))
        }

        let info = PackageInfo(url: url,
                               kind: kind,
                               bundleIdentifier: bundleIdentifier,
                               versionName: versionName,
                               versionCode: versionCode,
                               minAPIVersion: minAPIVersion,
                               isDebugBuild: isDebug,
                               fileSize: fileSize,
                               checks: checks,
                               notes: notes)
        return .inspected(info)
    }

    // MARK: - API 版本归一化

    /// HarmonyOS 包内 minAPIVersion 是编码值（如 50004016 表示 5.0.4 / API 16），
    /// 而设备 `const.ohos.apiversion` 返回纯 API 级别（如 26），两者不能直接比较。
    /// 规则：≥ 1000 视为编码值，取末三位为 API 级别；否则视为 API 级别本身。
    static func normalizedHAPAPILevel(_ value: Int) -> Int {
        guard value > 0 else { return 0 }
        return value >= 1000 ? value % 1000 : value
    }

    /// 设备侧 API 版本字符串归一化，兼容 "26"、"5.0.0.12"、"API 12" 等形式。
    static func normalizedDeviceAPILevel(_ raw: String) -> Int? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let plain = Int(trimmed) {
            guard plain > 0 else { return nil }
            return plain >= 1000 ? plain % 1000 : plain
        }
        let numbers = trimmed.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
        guard let last = numbers.last, last > 0 else { return nil }
        return last >= 1000 ? last % 1000 : last
    }

    // MARK: - 文件系统

    private static func fileSizeAt(_ url: URL) -> Int64 {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey])
        return Int64(values?.fileSize ?? 0)
    }

    private static func makeTempDirectory() -> URL {
        let url = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("MobileInstaller-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    // MARK: - zip 操作

    /// 列出压缩包内条目（优先 zipinfo -1）。
    static func zipEntries(at url: URL) async -> [String] {
        let tools = ["/usr/bin/zipinfo", "/usr/bin/unzip"]
        for tool in tools where FileManager.default.isExecutableFile(atPath: tool) {
            let arguments = tool.hasSuffix("zipinfo") ? ["-1", url.path] : ["-Z1", url.path]
            let result = await ProcessRunner.run(executable: tool, arguments: arguments, timeout: 25)
            guard !result.timedOut, !result.launchFailed, result.exitCode == 0 else { continue }
            let entries = result.standardOutput
                .components(separatedBy: "\n")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            if !entries.isEmpty { return entries }
        }
        return []
    }

    /// 解压单个条目到临时目录，返回文件 URL。
    private static func extract(archive: URL, entry: String) async -> URL? {
        let directory = makeTempDirectory()
        let result = await ProcessRunner.run(executable: "/usr/bin/unzip",
                                             arguments: ["-o", "-qq", archive.path, entry, "-d", directory.path],
                                             timeout: 25)
        guard !result.timedOut, result.exitCode == 0 else { return nil }
        let extracted = directory.appendingPathComponent(entry)
        return FileManager.default.fileExists(atPath: extracted.path) ? extracted : nil
    }

    private static func extractJSON(archive: URL, entry: String) async -> [String: Any]? {
        guard let file = await extract(archive: archive, entry: entry),
              let data = try? Data(contentsOf: file) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    /// 解压 Info.plist（可能是二进制 plist）并转成 JSON 字典。
    private static func extractPlistJSON(archive: URL, entry: String) async -> [String: Any]? {
        guard let file = await extract(archive: archive, entry: entry) else { return nil }
        let result = await ProcessRunner.run(executable: "/usr/bin/plutil",
                                             arguments: ["-convert", "json", "-o", "-", file.path],
                                             timeout: 20)
        guard result.exitCode == 0,
              let data = result.standardOutput.data(using: .utf8),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return nil
        }
        return json
    }

    // MARK: - aapt 探测

    /// 查找 aapt / aapt2（可选增强解析，缺失不阻塞安装）。
    static func findAAPT() async -> String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let buildToolsRoot = "\(home)/Library/Android/sdk/build-tools"
        var candidates: [String] = []
        if let versions = try? FileManager.default.contentsOfDirectory(atPath: buildToolsRoot) {
            for version in versions.sorted(by: >) {
                for name in ["aapt2", "aapt"] {
                    candidates.append("\(buildToolsRoot)/\(version)/\(name)")
                }
            }
        }
        candidates.append(contentsOf: [
            "/opt/homebrew/bin/aapt2",
            "/opt/homebrew/bin/aapt",
            "/usr/local/bin/aapt2",
            "/usr/local/bin/aapt"
        ])
        for candidate in candidates where FileManager.default.isExecutableFile(atPath: candidate) {
            return candidate
        }
        for name in ["aapt2", "aapt"] {
            if let found = await ProcessRunner.which(name) { return found }
        }
        return nil
    }

    // MARK: - aapt badging 解析

    private static func parseBadging(_ output: String) -> (package: String?, versionName: String?, versionCode: String?) {
        var packageName: String?
        var versionName: String?
        var versionCode: String?
        for line in output.components(separatedBy: "\n") where line.hasPrefix("package:") {
            let body = String(line.dropFirst("package:".count))
            for token in body.components(separatedBy: "' ") {
                let cleaned = token.replacingOccurrences(of: "'", with: "").trimmingCharacters(in: .whitespaces)
                if cleaned.hasPrefix("name=") {
                    packageName = String(cleaned.dropFirst("name=".count))
                } else if cleaned.hasPrefix("versionCode=") {
                    versionCode = String(cleaned.dropFirst("versionCode=".count))
                } else if cleaned.hasPrefix("versionName=") {
                    versionName = String(cleaned.dropFirst("versionName=".count))
                }
            }
            break
        }
        return (packageName, versionName, versionCode)
    }

    // MARK: - 类型转换

    private static func stringValue(_ raw: Any?) -> String? {
        switch raw {
        case let value as String: return value
        case let value as Int: return String(value)
        case let value as Double: return String(Int(value))
        case let value as NSNumber: return value.stringValue
        default: return nil
        }
    }

    private static func intValue(_ raw: Any?) -> Int? {
        switch raw {
        case let value as Int: return value
        case let value as Double: return Int(value)
        case let value as String: return Int(value)
        case let value as NSNumber: return value.intValue
        default: return nil
        }
    }

    private static func boolValue(_ raw: Any?) -> Bool? {
        switch raw {
        case let value as Bool: return value
        case let value as String: return value.lowercased() == "true"
        case let value as NSNumber: return value.boolValue
        default: return nil
        }
    }
}
