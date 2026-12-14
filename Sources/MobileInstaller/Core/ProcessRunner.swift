import Foundation

/// 命令执行结果。
struct CommandResult: Sendable {
    var executable: String
    var arguments: [String]
    var exitCode: Int32
    var standardOutput: String
    var standardError: String
    var timedOut: Bool
    var launchFailed: Bool
    var launchErrorMessage: String?

    var combinedOutput: String {
        var parts: [String] = []
        if !standardOutput.isEmpty { parts.append(standardOutput) }
        if !standardError.isEmpty { parts.append(standardError) }
        return parts.joined(separator: "\n")
    }

    var trimmedOutput: String {
        standardOutput.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var trimmedCombined: String {
        combinedOutput.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var isSuccess: Bool {
        !launchFailed && !timedOut && exitCode == 0
    }

    static func failure(executable: String, arguments: [String], message: String) -> CommandResult {
        CommandResult(executable: executable,
                      arguments: arguments,
                      exitCode: -1,
                      standardOutput: "",
                      standardError: message,
                      timedOut: false,
                      launchFailed: true,
                      launchErrorMessage: message)
    }
}

/// 线程安全的输出累加器：按行回调，同时保留完整内容。
final class LineAccumulator: @unchecked Sendable {
    private let lock = NSLock()
    private var stdout = ""
    private var stderr = ""
    private var stdoutTail = ""
    private var stderrTail = ""
    private let handler: (@Sendable (String) -> Void)?

    init(handler: (@Sendable (String) -> Void)?) {
        self.handler = handler
    }

    func append(_ data: Data, isStdout: Bool) {
        guard !data.isEmpty else { return }
        let text = String(decoding: data, as: UTF8.self)
        lock.lock()
        var emitted: [String] = []
        if isStdout {
            stdout += text
            let parts = (stdoutTail + text).split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            stdoutTail = parts.last ?? ""
            emitted = Array(parts.dropLast())
        } else {
            stderr += text
            let parts = (stderrTail + text).split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            stderrTail = parts.last ?? ""
            emitted = Array(parts.dropLast())
        }
        let callback = handler
        lock.unlock()

        guard let callback else { return }
        for raw in emitted {
            let line = raw.replacingOccurrences(of: "\r", with: "").trimmingCharacters(in: .whitespaces)
            if !line.isEmpty { callback(line) }
        }
    }

    /// 进程结束后冲刷残余行。
    func flush() {
        lock.lock()
        var emitted: [String] = []
        for tail in [stdoutTail, stderrTail] where !tail.isEmpty {
            let line = tail.replacingOccurrences(of: "\r", with: "").trimmingCharacters(in: .whitespaces)
            if !line.isEmpty { emitted.append(line) }
        }
        stdoutTail = ""
        stderrTail = ""
        let callback = handler
        lock.unlock()
        guard let callback else { return }
        for line in emitted { callback(line) }
    }

    func snapshot() -> (stdout: String, stderr: String) {
        lock.lock()
        defer { lock.unlock() }
        var out = stdout
        var err = stderr
        if !stdoutTail.isEmpty { out += stdoutTail }
        if !stderrTail.isEmpty { err += stderrTail }
        return (out, err)
    }
}

/// 进程句柄包装，便于在并发上下文中安全传递。
private final class ProcessBox: @unchecked Sendable {
    let process = Process()
}

/// 统一命令执行封装：Process + Pipe 异步读取 stdout/stderr，支持超时。
enum ProcessRunner {

    /// 默认补充的 PATH，保证 GUI 进程也能找到 homebrew / 常用目录下的工具。
    static let augmentedPath: String = {
        let base = ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        var items = base.split(separator: ":").map(String.init)
        let extra = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"]
        for path in extra where !items.contains(path) { items.append(path) }
        return items.joined(separator: ":")
    }()

    static func environmentWithPath(_ additions: [String: String] = [:]) -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = augmentedPath
        env["LANG"] = env["LANG"] ?? "zh_CN.UTF-8"
        for (key, value) in additions { env[key] = value }
        return env
    }

    /// 执行命令。
    /// - Parameters:
    ///   - executable: 可执行文件绝对路径。
    ///   - arguments: 参数列表。
    ///   - timeout: 超时秒数（默认 15s）。
    ///   - extraEnvironment: 追加的环境变量（PATH 会被自动补全）。
    ///   - lineHandler: 逐行输出回调（在后台线程调用，UI 更新需切回主线程）。
    static func run(executable: String,
                    arguments: [String],
                    timeout: TimeInterval = 15,
                    extraEnvironment: [String: String] = [:],
                    lineHandler: (@Sendable (String) -> Void)? = nil) async -> CommandResult {

        guard FileManager.default.isExecutableFile(atPath: executable) else {
            return .failure(executable: executable,
                            arguments: arguments,
                            message: "可执行文件不存在或不可执行：\(executable)")
        }

        let box = ProcessBox()
        let process = box.process
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.environment = environmentWithPath(extraEnvironment)
        process.standardInput = FileHandle.nullDevice

        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe

        let accumulator = LineAccumulator(handler: lineHandler)
        outPipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
            } else {
                accumulator.append(data, isStdout: true)
            }
        }
        errPipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
            } else {
                accumulator.append(data, isStdout: false)
            }
        }

        do {
            try process.run()
        } catch {
            outPipe.fileHandleForReading.readabilityHandler = nil
            errPipe.fileHandleForReading.readabilityHandler = nil
            return .failure(executable: executable,
                            arguments: arguments,
                            message: "启动失败：\(error.localizedDescription)")
        }

        let started = Date()
        var timedOut = false
        while process.isRunning {
            try? await Task.sleep(nanoseconds: 25_000_000)
            if Date().timeIntervalSince(started) > timeout {
                timedOut = true
                process.terminate()
                try? await Task.sleep(nanoseconds: 400_000_000)
                if process.isRunning {
                    kill(process.processIdentifier, SIGKILL)
                }
                break
            }
        }

        // 等待管道读空。
        try? await Task.sleep(nanoseconds: 80_000_000)
        outPipe.fileHandleForReading.readabilityHandler = nil
        errPipe.fileHandleForReading.readabilityHandler = nil
        let outRemainder = outPipe.fileHandleForReading.readDataToEndOfFile()
        let errRemainder = errPipe.fileHandleForReading.readDataToEndOfFile()
        if !outRemainder.isEmpty { accumulator.append(outRemainder, isStdout: true) }
        if !errRemainder.isEmpty { accumulator.append(errRemainder, isStdout: false) }
        accumulator.flush()

        let snapshot = accumulator.snapshot()
        return CommandResult(executable: executable,
                             arguments: arguments,
                             exitCode: process.terminationStatus,
                             standardOutput: snapshot.stdout,
                             standardError: snapshot.stderr,
                             timedOut: timedOut,
                             launchFailed: false,
                             launchErrorMessage: nil)
    }

    /// 通过 /usr/bin/which 定位命令。
    static func which(_ name: String) async -> String? {
        let result = await run(executable: "/usr/bin/which", arguments: [name], timeout: 5)
        let path = result.trimmedOutput
        guard !path.isEmpty, path.hasPrefix("/"), FileManager.default.isExecutableFile(atPath: path) else {
            return nil
        }
        return path
    }
}
