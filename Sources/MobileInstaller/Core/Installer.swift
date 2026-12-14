import Foundation

/// 一次安装请求。
struct InstallRequest: Sendable {
    var device: DeviceInfo
    var package: PackageInfo
    /// 工具可执行文件绝对路径；iOS 走系统框架桥接，此字段可为空。
    var toolPath: String
    /// 是否覆盖安装（-r）。
    var overwrite: Bool
    /// 超时秒数。
    var timeout: TimeInterval
    /// 额外环境变量（内置工具无需任何 SDK 环境）。
    var extraEnvironment: [String: String]
}

/// 安装执行器：鸿蒙 / 安卓走内置 hdc、adb 子进程，iOS 走系统 MobileDevice 框架桥接。
enum Installer {

    /// 组装命令行参数（iOS 不使用子进程，返回空数组）。
    static func arguments(for request: InstallRequest) -> [String] {
        let path = request.package.url.path
        switch request.package.kind {
        case .hap:
            var args = ["-t", request.device.targetIdentifier, "install"]
            if request.overwrite { args.append("-r") }
            args.append(path)
            return args
        case .apk:
            var args = ["-s", request.device.targetIdentifier, "install"]
            if request.overwrite { args.append("-r") }
            args.append(path)
            return args
        case .ipa:
            return []
        }
    }

    /// 可读的执行描述（用于日志）。
    static func commandDescription(for request: InstallRequest) -> String {
        if request.package.kind == .ipa {
            return "MobileDevice.framework AMDeviceInstallApplication(device: \(request.device.targetIdentifier)) \(request.package.url.lastPathComponent)"
        }
        let tool = URL(fileURLWithPath: request.toolPath).lastPathComponent
        let args = arguments(for: request).map { argument -> String in
            argument.contains(" ") ? "\"\(argument)\"" : argument
        }
        return ([tool] + args).joined(separator: " ")
    }

    /// 判断子进程输出是否代表成功（仅 hap / apk 使用）。
    static func isSuccess(kind: PackageKind, result: CommandResult) -> Bool {
        if result.launchFailed || result.timedOut { return false }
        switch kind {
        case .ipa:
            return result.exitCode == 0
        case .hap, .apk:
            let lowered = result.combinedOutput.lowercased()
            if lowered.contains("fail") || lowered.contains("error") { return false }
            return lowered.contains("success") && result.exitCode == 0
        }
    }

    /// 执行安装。
    /// - Parameter onLine: 逐行输出回调（时间戳由调用方补齐）。
    static func install(request: InstallRequest,
                        onLine: @escaping @Sendable (String) -> Void) async -> InstallResult {
        if request.package.kind == .ipa {
            return await installIOS(request: request, onLine: onLine)
        }
        return await installWithTool(request: request, onLine: onLine)
    }

    // MARK: - hdc / adb

    private static func installWithTool(request: InstallRequest,
                                        onLine: @escaping @Sendable (String) -> Void) async -> InstallResult {
        let started = Date()
        let result = await ProcessRunner.run(executable: request.toolPath,
                                             arguments: arguments(for: request),
                                             timeout: request.timeout,
                                             extraEnvironment: request.extraEnvironment,
                                             lineHandler: onLine)
        let duration = Date().timeIntervalSince(started)
        let success = isSuccess(kind: request.package.kind, result: result)
        let output = result.combinedOutput

        let summary: String
        var detail: String
        if success {
            summary = "安装成功，耗时 \(String(format: "%.1f", duration)) 秒"
            detail = "命令：\(commandDescription(for: request))\n\n\(output.isEmpty ? "（设备未输出更多信息）" : output)"
        } else {
            let explanation = ErrorCodeMapper.failureSummary(output: output,
                                                             exitCode: result.exitCode,
                                                             timedOut: result.timedOut)
            summary = explanation.fullText
            detail = """
            命令：\(commandDescription(for: request))
            退出码：\(result.exitCode)
            超时：\(result.timedOut ? "是" : "否")
            命中错误特征：\(explanation.matchedKeyword)

            完整输出：
            \(output.isEmpty ? "（无输出）" : output)
            """
        }

        return InstallResult(success: success,
                             summary: summary,
                             detail: detail,
                             duration: duration,
                             bundleIdentifier: request.package.bundleIdentifier,
                             deviceDescription: "\(request.device.kind.displayName) · \(request.device.displayModel) · \(request.device.serial)",
                             packageName: request.package.fileName)
    }

    // MARK: - iOS

    /// iOS 安装：解包 IPA 后调用系统 MobileDevice.framework 的 AMDeviceInstallApplication。
    private static func installIOS(request: InstallRequest,
                                   onLine: @escaping @Sendable (String) -> Void) async -> InstallResult {
        let started = Date()
        let bridge = IOSDeviceBridge.shared

        guard bridge.isAvailable else {
            return makeFailure(request: request,
                               started: started,
                               summary: bridge.loadError ?? "iOS 安装桥不可用",
                               detail: "系统私有框架 MobileDevice.framework 加载失败，无法安装 ipa。请确认系统完整（该框架随 macOS 提供，不需要安装 Xcode）。",
                               exitCode: -1,
                               timedOut: false,
                               output: "")
        }

        let fileManager = FileManager.default
        let workDirectory = fileManager.temporaryDirectory
            .appendingPathComponent("MobileInstaller-ipa-\(UUID().uuidString)", isDirectory: true)

        onLine("解包 IPA：\(request.package.url.lastPathComponent)")
        do {
            try fileManager.createDirectory(at: workDirectory, withIntermediateDirectories: true)
        } catch {
            return makeFailure(request: request,
                               started: started,
                               summary: "无法创建临时目录：\(error.localizedDescription)",
                               detail: workDirectory.path,
                               exitCode: -1,
                               timedOut: false,
                               output: "")
        }
        defer { try? fileManager.removeItem(at: workDirectory) }

        let unzip = await ProcessRunner.run(executable: "/usr/bin/ditto",
                                            arguments: ["-x", "-k", request.package.url.path, workDirectory.path],
                                            timeout: max(60, request.timeout),
                                            extraEnvironment: [:],
                                            lineHandler: onLine)
        if unzip.launchFailed || unzip.exitCode != 0 {
            return makeFailure(request: request,
                               started: started,
                               summary: "IPA 解包失败，请确认文件完整",
                               detail: unzip.combinedOutput.isEmpty ? "ditto 无输出" : unzip.combinedOutput,
                               exitCode: unzip.exitCode,
                               timedOut: unzip.timedOut,
                               output: unzip.combinedOutput)
        }

        guard let appBundle = findAppBundle(in: workDirectory) else {
            return makeFailure(request: request,
                               started: started,
                               summary: "IPA 内未找到 .app 应用包",
                               detail: "已解包到 \(workDirectory.path)，但未发现 Payload/*.app",
                               exitCode: -1,
                               timedOut: false,
                               output: unzip.combinedOutput)
        }
        onLine("已解包应用：\(appBundle.lastPathComponent)")

        let udid = request.device.targetIdentifier
        let outcome = await withCheckedContinuation { (continuation: CheckedContinuation<IOSBridgeInstallOutcome, Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                let result = bridge.install(udid: udid,
                                            appBundlePath: appBundle.path,
                                            onLine: onLine)
                continuation.resume(returning: result)
            }
        }

        let duration = Date().timeIntervalSince(started)
        if outcome.success {
            return InstallResult(success: true,
                                 summary: "安装成功，耗时 \(String(format: "%.1f", duration)) 秒",
                                 detail: "方式：MobileDevice.framework（无需 Xcode）\n应用包：\(appBundle.lastPathComponent)\n\n\(outcome.output.isEmpty ? "（设备未输出更多信息）" : outcome.output)",
                                 duration: duration,
                                 bundleIdentifier: request.package.bundleIdentifier,
                                 deviceDescription: "\(request.device.kind.displayName) · \(request.device.displayModel) · \(request.device.serial)",
                                 packageName: request.package.fileName)
        }

        let explanation = ErrorCodeMapper.explain(output: outcome.output)
        let summary = explanation?.fullText ?? outcome.summary
        return InstallResult(success: false,
                             summary: summary,
                             detail: """
                             方式：MobileDevice.framework（无需 Xcode）
                             应用包：\(appBundle.lastPathComponent)
                             返回码：\(outcome.exitCode)
                             \(outcome.summary)

                             完整输出：
                             \(outcome.output.isEmpty ? "（无输出）" : outcome.output)
                             """,
                             duration: duration,
                             bundleIdentifier: request.package.bundleIdentifier,
                             deviceDescription: "\(request.device.kind.displayName) · \(request.device.displayModel) · \(request.device.serial)",
                             packageName: request.package.fileName)
    }

    /// 在解包目录中查找 `.app`（优先 Payload）。
    private static func findAppBundle(in root: URL) -> URL? {
        let payload = root.appendingPathComponent("Payload", isDirectory: true)
        for directory in [payload, root] {
            guard let contents = try? FileManager.default.contentsOfDirectory(at: directory,
                                                                             includingPropertiesForKeys: nil,
                                                                             options: [.skipsHiddenFiles]) else { continue }
            if let app = contents.first(where: { $0.pathExtension == "app" }) {
                return app
            }
        }
        if let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) {
            for case let url as URL in enumerator where url.pathExtension == "app" {
                return url
            }
        }
        return nil
    }

    private static func makeFailure(request: InstallRequest,
                                    started: Date,
                                    summary: String,
                                    detail: String,
                                    exitCode: Int32,
                                    timedOut: Bool,
                                    output: String) -> InstallResult {
        InstallResult(success: false,
                      summary: summary,
                      detail: """
                      \(detail)
                      返回码：\(exitCode)
                      超时：\(timedOut ? "是" : "否")
                      """,
                      duration: Date().timeIntervalSince(started),
                      bundleIdentifier: request.package.bundleIdentifier,
                      deviceDescription: "\(request.device.kind.displayName) · \(request.device.displayModel) · \(request.device.serial)",
                      packageName: request.package.fileName)
    }
}
