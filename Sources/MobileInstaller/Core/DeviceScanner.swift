import Foundation

/// 当前可用工具集合。
struct ToolSet: Sendable {
    var tools: [ToolKind: ToolInfo]

    func path(_ kind: ToolKind) -> String? {
        tools[kind]?.path
    }

    func info(_ kind: ToolKind) -> ToolInfo? {
        tools[kind]
    }

    var readyCount: Int { tools.values.filter { $0.isReady }.count }

    /// 指定工具是否就绪（内置二进制或系统框架可用）。
    func isReady(_ kind: ToolKind) -> Bool { tools[kind]?.isReady ?? false }

    static let empty = ToolSet(tools: [:])
}

/// 一次扫描的产出。
struct ScanOutcome: Sendable {
    var devices: [DeviceInfo]
    var usbHints: [USBHint]
    var messages: [String]

    static let empty = ScanOutcome(devices: [], usbHints: [], messages: [])
}

/// 设备扫描：鸿蒙 hdc / 安卓 adb（均为应用内置）+ iOS（系统 MobileDevice 框架），配合 ioreg USB 兜底。
enum DeviceScanner {

    /// 扫描全部设备。
    /// - Parameters:
    ///   - toolSet: 已探测的工具集合。
    ///   - detailed: 是否查询型号、系统版本等详细属性（轮询时传 false）。
    static func scan(toolSet: ToolSet, detailed: Bool) async -> ScanOutcome {
        var devices: [DeviceInfo] = []
        var messages: [String] = []

        let harmony = await scanHarmony(toolSet: toolSet, detailed: detailed)
        devices.append(contentsOf: harmony.devices)
        messages.append(contentsOf: harmony.messages)

        let android = await scanAndroid(toolSet: toolSet, detailed: detailed)
        devices.append(contentsOf: android.devices)
        messages.append(contentsOf: android.messages)

        let iosDevices = await scanIOS(toolSet: toolSet)
        devices.append(contentsOf: iosDevices.devices)
        messages.append(contentsOf: iosDevices.messages)

        // 只保留本次扫描中真实在线、可直接安装的设备。
        // 离线 / 未授权 / 上一次连接记录等历史或预留条目一律不进入设备列表。
        let installable = devices.filter { $0.state.isUsable }
        let dropped = devices.count - installable.count
        if dropped > 0 {
            messages.append("已忽略 \(dropped) 条未在线设备记录（离线 / 未授权 / 历史连接）")
        }

        let hints = await usbHints()
        return ScanOutcome(devices: installable, usbHints: hints, messages: messages)
    }

    // MARK: - 鸿蒙

    private static func scanHarmony(toolSet: ToolSet, detailed: Bool) async -> (devices: [DeviceInfo], messages: [String]) {
        var messages: [String] = []
        guard let hdc = toolSet.path(.hdc) else { return ([], messages) }
        let result = await ProcessRunner.run(executable: hdc, arguments: ["list targets"], timeout: 12)
        guard !result.timedOut, !result.launchFailed else {
            messages.append("hdc 执行失败：\(result.launchErrorMessage ?? result.trimmedCombined)")
            return ([], messages)
        }

        let serials = result.combinedOutput
            .split(whereSeparator: { $0 == "\n" || $0 == "\r" })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.contains("[Empty]") && !$0.lowercased().contains("error") }
            // hdc 可能残留离线/未授权的 target，这类条目不是本次在线设备，必须排除。
            .filter {
                let lowered = $0.lowercased()
                return !lowered.contains("offline") && !lowered.contains("unauthorized") && !lowered.contains("unknown")
            }
            .map { $0.replacingOccurrences(of: "\t", with: " ") }

        var devices: [DeviceInfo] = []
        for serial in serials {
            var device = DeviceInfo(id: "harmony-\(serial)",
                                    serial: serial,
                                    kind: .harmony,
                                    model: "鸿蒙设备",
                                    systemVersion: "—",
                                    apiVersion: nil,
                                    state: .online,
                                    warning: nil)
            if detailed {
                device.model = await harmonyParam(hdc: hdc, serial: serial, key: "const.product.model") ?? "鸿蒙设备"
                device.systemVersion = await harmonyParam(hdc: hdc, serial: serial, key: "const.product.software.version") ?? "—"
                device.apiVersion = await harmonyParam(hdc: hdc, serial: serial, key: "const.ohos.apiversion")
            }
            devices.append(device)
        }
        return (devices, messages)
    }

    private static func harmonyParam(hdc: String, serial: String, key: String) async -> String? {
        let result = await ProcessRunner.run(executable: hdc,
                                             arguments: ["-t", serial, "shell", "param", "get", key],
                                             timeout: 10)
        let value = result.trimmedOutput
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty }
        guard let value, !value.contains("[Empty]"), !value.lowercased().contains("error"),
              !value.lowercased().contains("fail") else { return nil }
        return value
    }

    // MARK: - 安卓

    private static func scanAndroid(toolSet: ToolSet, detailed: Bool) async -> (devices: [DeviceInfo], messages: [String]) {
        var messages: [String] = []
        guard let adb = toolSet.path(.adb) else { return ([], messages) }
        let result = await ProcessRunner.run(executable: adb, arguments: ["devices", "-l"], timeout: 12)
        guard !result.timedOut, !result.launchFailed, result.exitCode == 0 else {
            messages.append("adb 执行失败：\(result.launchErrorMessage ?? result.trimmedCombined)")
            return ([], messages)
        }

        var devices: [DeviceInfo] = []
        var skipped: [String] = []
        for rawLine in result.standardOutput.components(separatedBy: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty,
                  !line.hasPrefix("List of devices"),
                  !line.hasPrefix("*") else { continue }
            let fields = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            guard fields.count >= 2 else { continue }
            let serial = fields[0]
            let stateToken = fields[1]

            // 仅 adb 状态为 device 的设备才是本次在线、可安装的；offline / unauthorized 等一律不展示。
            guard stateToken == "device" else {
                skipped.append(stateToken == "unauthorized" ? "\(serial) 未授权 USB 调试" : "\(serial) 状态 \(stateToken)")
                continue
            }

            var model = ""
            for field in fields {
                if field.hasPrefix("model:") {
                    model = String(field.dropFirst("model:".count)).replacingOccurrences(of: "_", with: " ")
                }
            }

            var device = DeviceInfo(id: "android-\(serial)",
                                    serial: serial,
                                    kind: .android,
                                    model: model.isEmpty ? "安卓设备" : model,
                                    systemVersion: "—",
                                    apiVersion: nil,
                                    state: .online,
                                    warning: nil)

            if detailed {
                if let value = await androidProp(adb: adb, serial: serial, key: "ro.product.model") {
                    device.model = value
                }
                if let value = await androidProp(adb: adb, serial: serial, key: "ro.build.version.release") {
                    device.systemVersion = "Android \(value)"
                }
                if let sdk = await androidProp(adb: adb, serial: serial, key: "ro.build.version.sdk") {
                    device.apiVersion = sdk
                }
            }
            devices.append(device)
        }
        if !skipped.isEmpty {
            messages.append("adb 中有 \(skipped.count) 台设备未就绪，未列入列表：\(skipped.joined(separator: "；"))")
        }
        return (devices, messages)
    }

    private static func androidProp(adb: String, serial: String, key: String) async -> String? {
        let result = await ProcessRunner.run(executable: adb,
                                             arguments: ["-s", serial, "shell", "getprop", key],
                                             timeout: 10)
        let value = result.trimmedOutput
        guard !value.isEmpty, !value.lowercased().contains("error") else { return nil }
        return value
    }

    // MARK: - iOS

    /// iOS 扫描：直接桥接系统自带 MobileDevice.framework，不依赖 Xcode 与外部命令行工具。
    private static func scanIOS(toolSet: ToolSet) async -> (devices: [DeviceInfo], messages: [String]) {
        var messages: [String] = []
        let bridge = IOSDeviceBridge.shared

        guard bridge.isAvailable else {
            messages.append(bridge.loadError ?? "iOS 桥接不可用：系统 MobileDevice.framework 加载失败")
            messages.append(contentsOf: await iosUSBUnpairedNotes())
            return ([], messages)
        }

        var devices: [DeviceInfo] = []
        var skipped: [String] = []

        for item in bridge.snapshot() {
            guard item.isPaired else {
                skipped.append("\(item.displayName)（未配对/未信任）")
                continue
            }
            devices.append(DeviceInfo(id: item.udid,
                                      serial: item.udid,
                                      kind: .ios,
                                      model: item.modelName,
                                      systemVersion: item.systemVersion,
                                      apiVersion: item.buildVersion.isEmpty ? nil : item.buildVersion,
                                      state: .online,
                                      warning: nil))
        }

        if !skipped.isEmpty {
            messages.append("有 \(skipped.count) 台 iOS 设备未配对或未信任，未列入列表：\(skipped.joined(separator: "；"))。请解锁手机并在弹窗中点击「信任此电脑」。")
        }
        if devices.isEmpty {
            messages.append(contentsOf: await iosUSBUnpairedNotes())
        }
        return (devices, messages)
    }

    /// USB 层检测到 Apple 移动设备但系统桥接未识别时，只生成排查提示，不生成设备条目。
    private static func iosUSBUnpairedNotes() async -> [String] {
        let profile = await ProcessRunner.run(executable: "/usr/sbin/system_profiler",
                                              arguments: ["SPUSBDataType"],
                                              timeout: 15)
        guard profile.exitCode == 0 else { return [] }
        var notes: [String] = []
        var currentProduct: String?
        for line in profile.standardOutput.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasSuffix(":") && (trimmed.contains("iPhone") || trimmed.contains("iPad")) {
                currentProduct = trimmed.replacingOccurrences(of: ":", with: "")
                continue
            }
            if let product = currentProduct, trimmed.contains("Serial Number:") {
                notes.append("\(product) 已通过 USB 连接，但系统尚未识别为可安装设备：请解锁手机并在弹窗中点击「信任此电脑」，并确认已在设置中开启开发者模式。")
                currentProduct = nil
            }
        }
        return notes
    }

    // MARK: - USB 兜底

    /// 读取 ioreg，匹配华为 0x12D1 与 Apple 0x05AC。
    static func usbHints() async -> [USBHint] {
        let result = await ProcessRunner.run(executable: "/usr/sbin/ioreg",
                                             arguments: ["-p", "IOUSB", "-l", "-w", "0"],
                                             timeout: 15)
        guard result.exitCode == 0 else { return [] }

        var hints: [USBHint] = []
        var vendorID: Int?
        var productName = ""
        var vendorName = ""

        func flush() {
            defer {
                productName = ""
                vendorName = ""
            }
            guard let vendorID else { return }
            switch vendorID {
            case 4817:
                let label = productName.isEmpty ? "华为 / 荣耀设备" : productName
                hints.append(USBHint(id: "usb-\(vendorID)-\(label)",
                                     vendorName: vendorName.isEmpty ? "Huawei" : vendorName,
                                     productName: label,
                                     vendorHex: "0x12D1",
                                     note: "USB 层已检测到华为设备，但 hdc 未识别。请在手机上开启「USB 调试」并在弹窗中允许调试。"))
            case 1452:
                guard productName.contains("iPhone") || productName.contains("iPad") else { return }
                hints.append(USBHint(id: "usb-\(vendorID)-\(productName)",
                                     vendorName: vendorName.isEmpty ? "Apple" : vendorName,
                                     productName: productName,
                                     vendorHex: "0x05AC",
                                     note: "USB 层已检测到 Apple 移动设备，但系统尚未识别为可安装设备。请在手机上「信任此电脑」并确认已启用开发者模式。"))
            default:
                return
            }
        }

        for line in result.standardOutput.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.contains("\"idVendor\"") {
                flush()
                if let equalIndex = trimmed.firstIndex(of: "=") {
                    let valueText = trimmed[trimmed.index(after: equalIndex)...]
                        .trimmingCharacters(in: .whitespaces)
                    vendorID = Int(valueText)
                }
            } else if trimmed.contains("\"USB Product Name\"") {
                productName = extractQuotedValue(trimmed)
            } else if trimmed.contains("\"USB Vendor Name\"") {
                vendorName = extractQuotedValue(trimmed)
            }
        }
        flush()

        var unique: [String: USBHint] = [:]
        for hint in hints { unique[hint.id] = hint }
        return Array(unique.values)
    }

    private static func extractQuotedValue(_ line: String) -> String {
        guard let equalIndex = line.firstIndex(of: "=") else { return "" }
        var value = line[line.index(after: equalIndex)...].trimmingCharacters(in: .whitespaces)
        if value.hasPrefix("\"") { value.removeFirst() }
        if value.hasSuffix("\"") { value.removeLast() }
        return value
    }
}
