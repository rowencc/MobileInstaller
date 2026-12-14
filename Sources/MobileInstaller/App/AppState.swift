import Foundation
import Combine
import AppKit

/// 应用全局状态。
@MainActor
final class AppState: ObservableObject {

    @Published private(set) var toolInfos: [ToolKind: ToolInfo] = [:]
    @Published private(set) var devices: [DeviceInfo] = []
    @Published private(set) var usbHints: [USBHint] = []
    @Published private(set) var scanMessages: [String] = []
    @Published var selectedDeviceID: String?
    @Published private(set) var package: PackageInfo?
    @Published private(set) var packageRejectedMessage: String?
    @Published private(set) var phase: InstallPhase = .idle
    @Published private(set) var isScanningTools = false
    @Published private(set) var isScanningDevices = false
    @Published private(set) var lastInstallResult: InstallResult?
    @Published var isResultPresented = false
    @Published private(set) var lastScanDate: Date?

    let settings: AppSettings
    let log: LogStore

    private var pollTask: Task<Void, Never>?
    private var isBootstrapped = false
    /// 已写入日志的轮询提示，避免每 5 秒重复刷同一条。
    private var loggedScanMessages: Set<String> = []

    init(settings: AppSettings = AppSettings(), log: LogStore = LogStore()) {
        self.settings = settings
        self.log = log
        log.limit = settings.logLimit
    }

    // MARK: - 计算属性

    var toolSet: ToolSet { ToolSet(tools: toolInfos) }

    var selectedDevice: DeviceInfo? {
        guard let selectedDeviceID else { return nil }
        return devices.first { $0.id == selectedDeviceID }
    }

    var onlineDevices: [DeviceInfo] { devices.filter { $0.state == .online } }

    var canInstall: Bool {
        guard phase != .installing, phase != .validating else { return false }
        guard let device = selectedDevice, device.state == .online else { return false }
        guard let package else { return false }
        guard package.kind.deviceKind == device.kind else { return false }
        guard package.isInstallable else { return false }
        guard toolSet.isReady(device.kind.toolKind) else { return false }
        return true
    }

    /// 安装按钮禁用原因（用于 tooltip）。
    var installDisabledReason: String? {
        if canInstall { return nil }
        if phase == .installing { return "正在安装，请稍候" }
        if phase == .validating { return "正在校验安装包，请稍候" }
        guard let device = selectedDevice else {
            return devices.isEmpty ? "未检测到设备，请连接手机后刷新" : "请先在左侧选择目标设备"
        }
        if device.state != .online {
            return device.warning ?? "设备当前不可用，请先恢复连接"
        }
        guard let package else { return "请拖入或选择安装包" }
        if package.kind.deviceKind != device.kind {
            return "包类型不匹配：当前设备需要 .\(device.kind.packageExtension) 包"
        }
        if !package.isInstallable {
            return package.failureSummary.isEmpty ? "安装包校验未通过" : package.failureSummary
        }
        if !toolSet.isReady(device.kind.toolKind) {
            if device.kind.toolKind == .iosBridge {
                return "iOS 安装桥不可用：系统 MobileDevice.framework 加载失败"
            }
            return "\(device.kind.toolKind.displayName) 工具缺失（应用内置二进制不可用），请在设置中手动指定路径"
        }
        return "当前不可安装"
    }

    /// 无设备时的空状态说明。
    var emptyDeviceExplanation: String {
        if devices.isEmpty {
            if let hint = usbHints.first {
                return hint.note
            }
            let missing = ToolKind.allCases.filter { !toolSet.isReady($0) }
            if !missing.isEmpty {
                let names = missing.map { $0.displayName }.joined(separator: "、")
                return "未检测到设备。工具链缺失：\(names)，请在设置中指定路径后重试。"
            }
            return "未检测到在线设备。请用数据线连接手机，并在手机上开启 USB 调试 / 信任此电脑。"
        }
        return "请先在左侧选择目标设备。"
    }

    // MARK: - 启动

    func bootstrap() async {
        guard !isBootstrapped else { return }
        isBootstrapped = true
        log.append("应用启动，开始探测工具链", level: .info)
        await refreshTools()
        await refreshDevices(detailed: true)
        startPolling()
    }

    // MARK: - 工具链

    func refreshTools() async {
        guard !isScanningTools else { return }
        isScanningTools = true
        defer { isScanningTools = false }
        var results: [ToolKind: ToolInfo] = [:]
        for kind in ToolKind.allCases {
            let info = await ToolLocator.detect(kind: kind, override: settings.overridePath(for: kind))
            results[kind] = info
            if let path = info.path {
                log.append("\(kind.displayName) 就绪：\(path)", level: .success)
            } else {
                log.append("\(kind.displayName) 缺失：\(info.note)", level: .warning)
            }
        }
        toolInfos = results
    }

    // MARK: - 设备

    func refreshDevices(detailed: Bool = true) async {
        guard !isScanningDevices else { return }
        isScanningDevices = true
        defer { isScanningDevices = false }

        let outcome = await DeviceScanner.scan(toolSet: toolSet, detailed: detailed)
        var merged = outcome.devices

        if !detailed {
            // 轻量轮询不覆盖已有的详细属性。
            merged = merged.map { fresh in
                guard let old = devices.first(where: { $0.id == fresh.id }) else { return fresh }
                var updated = fresh
                if updated.model == "鸿蒙设备" || updated.model == "安卓设备" || updated.model.isEmpty {
                    updated.model = old.model
                }
                if updated.systemVersion == "—" { updated.systemVersion = old.systemVersion }
                if updated.apiVersion == nil { updated.apiVersion = old.apiVersion }
                return updated
            }
        }

        // 双保险：即使扫描层漏出，也确保列表里只存在本次真实在线的设备。
        devices = merged.filter { $0.state.isUsable }
        usbHints = outcome.usbHints
        scanMessages = outcome.messages
        lastScanDate = Date()

        for message in outcome.messages where !loggedScanMessages.contains(message) {
            loggedScanMessages.insert(message)
            log.append(message, level: .warning)
        }
        if outcome.messages.isEmpty {
            loggedScanMessages.removeAll()
        }

        // 维持选中项的有效性
        if let selectedDeviceID, !devices.contains(where: { $0.id == selectedDeviceID }) {
            self.selectedDeviceID = nil
            log.append("选中的设备已断开", level: .warning)
        }
        if selectedDeviceID == nil, let first = devices.first(where: { $0.state == .online }) ?? devices.first {
            selectedDeviceID = first.id
            log.append("自动选中设备：\(first.displayModel)（\(first.serial)）", level: .info)
        }

        if detailed {
            log.append("设备扫描完成：在线 \(devices.count) 台", level: .info)
        }

        // 设备变化后，包的匹配性可能失效，重新校验。
        if let package, detailed {
            await revalidate(packageURL: package.url)
        }
    }

    func selectDevice(_ device: DeviceInfo) {
        guard device.id != selectedDeviceID else { return }
        selectedDeviceID = device.id
        log.append("切换目标设备：\(device.displayModel)（\(device.serial)）", level: .info)
        Task { await refreshDevices(detailed: true) }
        if let package {
            Task { await revalidate(packageURL: package.url) }
        }
    }

    private func startPolling() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                guard let self else { return }
                if self.pausedPolling { continue }
                await self.refreshDevices(detailed: false)
            }
        }
    }

    private var pausedPolling: Bool {
        phase == .installing || phase == .validating
    }

    // MARK: - 安装包

    func loadPackage(url: URL) async {
        log.append("开始校验安装包：\(url.lastPathComponent)", level: .info)
        phase = .validating
        packageRejectedMessage = nil

        let result = await PackageInspector.inspect(url: url, device: selectedDevice)
        switch result {
        case .rejected(let message):
            package = nil
            packageRejectedMessage = message
            log.append(message, level: .error)
        case .inspected(let info):
            package = info
            if let bundle = info.bundleIdentifier {
                log.append("校验完成：\(info.fileName) · \(bundle) · \(info.overallStatus.label)", level: info.isInstallable ? .success : .error)
            } else {
                log.append("校验完成：\(info.fileName) · \(info.overallStatus.label)", level: info.isInstallable ? .success : .error)
            }
            for check in info.checks where check.status != .passed {
                log.append("校验项[\(check.status.label)] \(check.title)：\(check.detail)",
                           level: check.status == .failed ? .error : .warning)
            }
            for note in info.notes {
                log.append(note, level: .info)
            }
        }
        phase = .idle
    }

    private func revalidate(packageURL: URL) async {
        let result = await PackageInspector.inspect(url: packageURL, device: selectedDevice)
        if case .inspected(let info) = result {
            package = info
        }
    }

    func clearPackage() {
        package = nil
        packageRejectedMessage = nil
        log.append("已移除当前安装包", level: .info)
    }

    /// 处理多文件拖入：只取首个并提示。
    func handleDroppedURLs(_ urls: [URL]) async {
        guard let first = urls.first else { return }
        if urls.count > 1 {
            log.append("检测到 \(urls.count) 个文件，仅使用第一个：\(first.lastPathComponent)", level: .warning)
        }
        await loadPackage(url: first)
    }

    // MARK: - 安装

    func startInstall() async {
        guard canInstall, let device = selectedDevice, let package else {
            log.append(installDisabledReason ?? "当前状态不可安装", level: .warning)
            return
        }
        let toolKind = device.kind.toolKind
        guard toolSet.isReady(toolKind) else {
            log.append("工具不可用：\(toolKind.displayName)", level: .error)
            return
        }
        let toolPath = toolSet.path(toolKind) ?? ""

        phase = .validating
        await revalidate(packageURL: package.url)
        let refreshedPackage = self.package
        guard let refreshed = refreshedPackage, refreshed.isInstallable else {
            phase = .failed
            log.append("安装前复检未通过，已中止安装", level: .error)
            let explanation = ErrorCodeMapper.explain(output: refreshedPackage?.failureSummary ?? "")?.fullText
                ?? (refreshedPackage?.failureSummary ?? "安装包校验未通过")
            lastInstallResult = InstallResult(success: false,
                                              summary: explanation,
                                              detail: refreshedPackage?.failureSummary ?? "",
                                              duration: 0,
                                              bundleIdentifier: refreshedPackage?.bundleIdentifier,
                                              deviceDescription: "\(device.kind.displayName) · \(device.displayModel) · \(device.serial)",
                                              packageName: refreshedPackage?.fileName ?? "—")
            isResultPresented = true
            return
        }

        phase = .installing
        let request = InstallRequest(device: device,
                                     package: refreshed,
                                     toolPath: toolPath,
                                     overwrite: settings.allowOverwrite,
                                     timeout: max(30, settings.installTimeout),
                                     extraEnvironment: device.kind.toolKind.searchEnvironment)
        log.append("开始安装：\(Installer.commandDescription(for: request))", level: .command)

        let result = await Installer.install(request: request) { [weak self] line in
            let text = line
            Task { @MainActor in
                self?.log.append(text, level: .output)
            }
        }

        phase = result.success ? .success : .failed
        lastInstallResult = result
        isResultPresented = true
        log.append(result.success ? "安装成功：\(result.packageName)" : "安装失败：\(result.summary)",
                   level: result.success ? .success : .error)
    }

    // MARK: - 其它

    func appendLog(_ text: String, level: LogLevel = .info) {
        log.append(text, level: level)
    }

    func clearLog() {
        log.clear()
    }

    func openSettingsWindow() {
        NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
    }

    func resetPhase() {
        if phase == .success || phase == .failed { phase = .idle }
    }
}
