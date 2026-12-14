import Foundation

/// 工具链定位：优先使用应用包内置二进制，其次外部已安装 SDK，最后 PATH 查找与手动指定。
///
/// 设计目标：全新 macOS 环境仅安装本应用即可完成鸿蒙 / 安卓 / iOS 的全部安装功能，
/// 不再依赖 DevEco-Studio、Android SDK、Xcode 或 devicectl。
enum ToolLocator {

    /// 应用包内 `Contents/Resources/bin` 目录。
    static var bundledBinDirectory: String? {
        var candidates: [String] = []
        if let resources = Bundle.main.resourceURL {
            candidates.append(resources.appendingPathComponent("bin", isDirectory: true).path)
        }
        // .app/Contents/MacOS/<exe> -> .app/Contents/Resources/bin
        let executableDirectory = (Bundle.main.executableURL
            ?? URL(fileURLWithPath: CommandLine.arguments.first ?? ""))
            .deletingLastPathComponent()
        candidates.append(executableDirectory.appendingPathComponent("bin", isDirectory: true).path)
        candidates.append(executableDirectory
            .deletingLastPathComponent()
            .appendingPathComponent("Resources/bin", isDirectory: true).path)

        let fileManager = FileManager.default
        for path in candidates {
            var isDirectory: ObjCBool = false
            if fileManager.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue {
                return path
            }
        }
        return candidates.first
    }

    /// 内置二进制路径（存在且可执行时返回）。
    static func bundledPath(for kind: ToolKind) -> String? {
        guard let name = kind.embeddedFileName, let directory = bundledBinDirectory else { return nil }
        let path = directory + "/" + name
        return FileManager.default.isExecutableFile(atPath: path) ? path : nil
    }

    /// 当前宿主是否为 Apple 芯片。
    static var isAppleSilicon: Bool {
        var info = utsname()
        uname(&info)
        return withUnsafeBytes(of: info.machine) { raw -> Bool in
            guard let base = raw.bindMemory(to: CChar.self).baseAddress else { return false }
            return String(cString: base).hasPrefix("arm64")
        }
    }

    /// 检查二进制架构是否与本机匹配；不匹配时返回可读原因，匹配（或无法判定）时返回 nil。
    static func architectureProblem(path: String) -> String? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return "文件不可读取" }
        defer { try? handle.close() }
        guard let head = try? handle.read(upToCount: 4096), head.count >= 8 else {
            return "文件头不可识别（不是有效的 Mach-O 可执行文件）"
        }
        let bytes = [UInt8](head)

        func le32(_ offset: Int) -> UInt32 {
            UInt32(bytes[offset])
                | (UInt32(bytes[offset + 1]) << 8)
                | (UInt32(bytes[offset + 2]) << 16)
                | (UInt32(bytes[offset + 3]) << 24)
        }
        func be32(_ offset: Int) -> UInt32 {
            (UInt32(bytes[offset]) << 24)
                | (UInt32(bytes[offset + 1]) << 16)
                | (UInt32(bytes[offset + 2]) << 8)
                | UInt32(bytes[offset + 3])
        }

        var cpuTypes: [UInt32] = []
        if bytes[0] == 0xCF, bytes[1] == 0xFA, bytes[2] == 0xED, bytes[3] == 0xFE {
            // 64 位小端 Mach-O
            cpuTypes = [le32(4)]
        } else if bytes[0] == 0xCE, bytes[1] == 0xFA, bytes[2] == 0xED, bytes[3] == 0xFE {
            // 32 位小端 Mach-O
            cpuTypes = [le32(4)]
        } else if bytes[0] == 0xCA, bytes[1] == 0xFE, bytes[2] == 0xBA, bytes[3] == 0xBE {
            // Universal（fat）二进制
            let count = Int(be32(4))
            let is64Fat = bytes[7] == 0xBF
            let stride = is64Fat ? 32 : 20
            var offset = 8
            for _ in 0 ..< min(count, 8) {
                guard offset + 4 <= bytes.count else { break }
                cpuTypes.append(be32(offset))
                offset += stride
            }
        } else {
            return "不是标准的 Mach-O 可执行文件（可能已损坏或被截断）"
        }

        let hasArm = cpuTypes.contains(0x0100_000C) || cpuTypes.contains(0x0000_000C)
        let hasIntel = cpuTypes.contains(0x0100_0007) || cpuTypes.contains(0x0000_0007)

        if isAppleSilicon && !hasArm {
            return "该二进制仅提供 Intel（x86_64）版本，当前 Apple 芯片无法运行"
        }
        if !isAppleSilicon && !hasIntel {
            return "该二进制仅提供 Apple 芯片（arm64）版本，当前 Intel 机器无法运行"
        }
        return nil
    }

    /// 外部候选路径（内置二进制缺失或不可用时的兜底）。
    static func candidates(for kind: ToolKind) -> [String] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        switch kind {
        case .hdc:
            var list: [String] = [
                "/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains/hdc"
            ]
            list.append(contentsOf: globHdc(beneath: "\(home)/Library/Huawei/Sdk"))
            list.append(contentsOf: globHdc(beneath: "\(home)/Library/Huawei/SdkManage"))
            list.append("\(home)/Library/OpenHarmony/Sdk/toolchains/hdc")
            return list
        case .adb:
            return [
                "\(home)/Library/Android/sdk/platform-tools/adb",
                "/opt/homebrew/bin/adb",
                "/usr/local/bin/adb",
                "/opt/homebrew/share/android-commandlinetools/platform-tools/adb"
            ]
        case .iosBridge:
            return [IOSDeviceBridge.frameworkPath]
        }
    }

    /// 在华为 SDK 目录下递归查找 toolchains/hdc。
    private static func globHdc(beneath root: String) -> [String] {
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: root, isDirectory: &isDirectory), isDirectory.boolValue else { return [] }
        guard let enumerator = fm.enumerator(atPath: root) else { return [] }
        var found: [String] = []
        for case let relative as String in enumerator {
            guard relative.hasSuffix("/toolchains/hdc") || relative == "toolchains/hdc" else { continue }
            let full = root + "/" + relative
            if fm.isExecutableFile(atPath: full) { found.append(full) }
            if found.count >= 5 { break }
        }
        return found
    }

    /// 探测指定工具。
    /// 优先级：手动指定 → 应用内置 → 系统框架（iOS）→ 外部安装 → PATH。
    /// - Parameters:
    ///   - kind: 工具类别。
    ///   - override: 用户手动指定的路径（可为空）。
    static func detect(kind: ToolKind, override: String = "") async -> ToolInfo {
        var searched: [String] = []
        let manual = override.trimmingCharacters(in: .whitespacesAndNewlines)

        if kind.supportsManualOverride, !manual.isEmpty {
            let expanded = (manual as NSString).expandingTildeInPath
            searched.append(expanded)
            if FileManager.default.isExecutableFile(atPath: expanded) {
                if let problem = architectureProblem(path: expanded) {
                    return ToolInfo(kind: kind,
                                    path: nil,
                                    version: "",
                                    source: .missing,
                                    searchedPaths: searched,
                                    note: "手动指定的 \(kind.displayName) 无法运行：\(problem)")
                }
                return await makeInfo(kind: kind, path: expanded, source: .manual, searched: searched, note: "使用设置中手动指定的路径")
            }
            return ToolInfo(kind: kind,
                            path: nil,
                            version: "",
                            source: .missing,
                            searchedPaths: searched,
                            note: "手动指定的路径不可执行：\(manual)")
        }

        if kind == .iosBridge {
            searched.append(IOSDeviceBridge.frameworkPath)
            let bridge = IOSDeviceBridge.shared
            if bridge.isAvailable {
                return ToolInfo(kind: .iosBridge,
                                path: IOSDeviceBridge.frameworkPath,
                                version: "MobileDevice",
                                source: .system,
                                searchedPaths: searched,
                                note: "使用系统自带 MobileDevice.framework 安装 IPA，无需 Xcode")
            }
            return ToolInfo.missing(.iosBridge,
                                    searched: searched,
                                    note: bridge.loadError ?? "系统 MobileDevice.framework 不可用")
        }

        // 1. 应用内置（安装即用的默认来源）
        var bundledIssue: String?
        if let bundled = bundledPath(for: kind) {
            searched.append(bundled)
            if let problem = architectureProblem(path: bundled) {
                bundledIssue = "内置 \(kind.displayName) 架构不匹配：\(problem)"
            } else {
                let info = await makeInfo(kind: kind,
                                          path: bundled,
                                          source: .bundled,
                                          searched: searched,
                                          note: "应用内置工具，安装后即可使用，无需额外安装 SDK")
                if info.isReady { return info }
                bundledIssue = info.note
            }
        } else {
            bundledIssue = "应用包内未找到内置 \(kind.displayName)"
        }

        // 2. 外部已安装的工具链（兜底）
        let fallbackSuffix = bundledIssue.map { "；\($0)" } ?? ""
        for candidate in candidates(for: kind) {
            searched.append(candidate)
            guard FileManager.default.isExecutableFile(atPath: candidate) else { continue }
            if architectureProblem(path: candidate) != nil { continue }
            return await makeInfo(kind: kind,
                                  path: candidate,
                                  source: .external,
                                  searched: searched,
                                  note: "使用系统中已安装的 \(kind.displayName)（外部兜底）" + fallbackSuffix)
        }

        // 3. PATH
        let binaryName = kind.displayName
        searched.append("PATH 中的 \(binaryName)")
        if let found = findInPath(binaryName), architectureProblem(path: found) == nil {
            return await makeInfo(kind: kind,
                                  path: found,
                                  source: .external,
                                  searched: searched,
                                  note: "通过 PATH 查找到 \(kind.displayName)（外部兜底）" + fallbackSuffix)
        }

        return ToolInfo.missing(kind,
                                searched: searched,
                                note: bundledIssue ?? "未找到可用的 \(kind.displayName)，请在设置中手动指定路径")
    }

    /// 在 PATH 中查找可执行文件。
    private static func findInPath(_ name: String) -> String? {
        let paths = ProcessInfo.processInfo.environment["PATH"] ?? "/usr/local/bin:/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        for directory in paths.split(separator: ":") {
            let candidate = String(directory) + "/" + name
            if FileManager.default.isExecutableFile(atPath: candidate) {
                return candidate
            }
        }
        return nil
    }

    /// 把工具版本输出压缩成一行紧凑文本（adb 输出为多行）。
    private static func condensedVersion(kind: ToolKind, output: String) -> String {
        let lines = output.components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard let first = lines.first else { return "" }
        switch kind {
        case .adb:
            // "Android Debug Bridge version 1.0.41" + "Version 37.0.1-15733141"
            if let line = lines.first(where: { $0.hasPrefix("Version ") }) {
                let number = line.replacingOccurrences(of: "Version ", with: "")
                    .split(separator: "-").first.map(String.init) ?? line
                return "adb \(number)"
            }
            return first.replacingOccurrences(of: "Android Debug Bridge version ", with: "adb ")
        case .hdc:
            return first
        case .iosBridge:
            return "MobileDevice 就绪"
        }
    }

    private static func makeInfo(kind: ToolKind,
                                 path: String,
                                 source: ToolSource,
                                 searched: [String],
                                 note: String) async -> ToolInfo {
        let result = await ProcessRunner.run(executable: path,
                                             arguments: kind.versionArguments,
                                             timeout: 10,
                                             extraEnvironment: kind.searchEnvironment)
        let text = result.trimmedCombined
        var version = condensedVersion(kind: kind, output: text)
        if version.isEmpty {
            version = result.launchFailed ? "" : "版本未知"
        }
        let firstLine = text
            .split(whereSeparator: { $0 == "\n" || $0 == "\r" })
            .first
            .map(String.init) ?? ""
        let dependencyMissing = text.contains("Library not loaded")
            || text.contains("image not found")
            || text.contains("dyld")

        if dependencyMissing {
            let extra = kind == .hdc ? "（内置 libusb_shared.dylib 未随应用一起安装）" : ""
            return ToolInfo(kind: kind,
                            path: nil,
                            version: "",
                            source: .missing,
                            searchedPaths: searched,
                            note: "\(kind.displayName) 缺少依赖库\(extra)：\(firstLine.isEmpty ? "动态库加载失败" : firstLine)")
        }
        if result.launchFailed {
            return ToolInfo(kind: kind,
                            path: nil,
                            version: "",
                            source: .missing,
                            searchedPaths: searched,
                            note: "\(kind.displayName) 无法执行：\(firstLine.isEmpty ? "进程启动失败" : firstLine)")
        }
        return ToolInfo(kind: kind,
                        path: path,
                        version: version.isEmpty ? "版本未知" : version,
                        source: source,
                        searchedPaths: searched,
                        note: note)
    }
}
