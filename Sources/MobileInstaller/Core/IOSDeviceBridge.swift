import Foundation
import CoreFoundation
import Darwin

/// 一台经系统 MobileDevice 框架识别到的 iOS 设备。
struct IOSDeviceSnapshot: Sendable {
    var udid: String
    var displayName: String
    var modelName: String
    var systemVersion: String
    var buildVersion: String
    var isPaired: Bool
}

/// 一次 iOS 安装的结果。
struct IOSBridgeInstallOutcome: Sendable {
    var success: Bool
    var exitCode: Int32
    var summary: String
    var output: String
}

/// iOS 安装桥：dlopen 系统自带 `/System/Library/PrivateFrameworks/MobileDevice.framework`，
/// 用 C 函数指针调用其私有 API（AMDCreateDeviceList / AMDeviceInstallApplication 等）。
///
/// 该框架是 macOS 系统组件，任何一台 Mac 都存在，因此不需要 Xcode、不需要 devicectl，
/// 也不需要在应用包内附带任何 iOS 相关二进制。
final class IOSDeviceBridge: @unchecked Sendable {

    static let frameworkPath = "/System/Library/PrivateFrameworks/MobileDevice.framework/Versions/A/MobileDevice"

    static let shared = IOSDeviceBridge()

    private typealias CreateDeviceListFn = @convention(c) () -> CFArray?
    private typealias CopyValueFn = @convention(c) (UnsafeMutableRawPointer?, CFString?, CFString?) -> CFTypeRef?
    private typealias DeviceOpFn = @convention(c) (UnsafeMutableRawPointer?) -> Int32
    private typealias InstallFn = @convention(c) (UnsafeMutableRawPointer?,
                                                 CFString?,
                                                 CFDictionary?,
                                                 (@convention(c) (CFDictionary?, UnsafeMutableRawPointer?) -> Void)?,
                                                 UnsafeMutableRawPointer?) -> Int32

    private var handle: UnsafeMutableRawPointer?
    private var createDeviceList: CreateDeviceListFn?
    private var copyValue: CopyValueFn?
    private var connectDevice: DeviceOpFn?
    private var disconnectDevice: DeviceOpFn?
    private var isPairedDevice: DeviceOpFn?
    private var validatePairingDevice: DeviceOpFn?
    private var startSessionDevice: DeviceOpFn?
    private var stopSessionDevice: DeviceOpFn?
    private var installApplication: InstallFn?

    private(set) var isAvailable = false
    private(set) var loadError: String?

    private init() {
        load()
    }

    private func load() {
        guard let library = dlopen(Self.frameworkPath, RTLD_NOW) else {
            let reason = dlerror().map { String(cString: $0) } ?? "未知原因"
            loadError = "无法加载系统框架 MobileDevice.framework：\(reason)"
            return
        }
        handle = library

        func symbol<T>(_ name: String, as type: T.Type) -> T? {
            guard let pointer = dlsym(library, name) else { return nil }
            return unsafeBitCast(pointer, to: T.self)
        }

        createDeviceList = symbol("AMDCreateDeviceList", as: CreateDeviceListFn.self)
        copyValue = symbol("AMDeviceCopyValue", as: CopyValueFn.self)
        connectDevice = symbol("AMDeviceConnect", as: DeviceOpFn.self)
        disconnectDevice = symbol("AMDeviceDisconnect", as: DeviceOpFn.self)
        isPairedDevice = symbol("AMDeviceIsPaired", as: DeviceOpFn.self)
        validatePairingDevice = symbol("AMDeviceValidatePairing", as: DeviceOpFn.self)
        startSessionDevice = symbol("AMDeviceStartSession", as: DeviceOpFn.self)
        stopSessionDevice = symbol("AMDeviceStopSession", as: DeviceOpFn.self)
        installApplication = symbol("AMDeviceInstallApplication", as: InstallFn.self)

        var missing: [String] = []
        if createDeviceList == nil { missing.append("AMDCreateDeviceList") }
        if copyValue == nil { missing.append("AMDeviceCopyValue") }
        if connectDevice == nil { missing.append("AMDeviceConnect") }
        if isPairedDevice == nil { missing.append("AMDeviceIsPaired") }
        if installApplication == nil { missing.append("AMDeviceInstallApplication") }

        if missing.isEmpty {
            isAvailable = true
            loadError = nil
        } else {
            isAvailable = false
            loadError = "MobileDevice.framework 缺少必要符号：\(missing.joined(separator: "、"))"
        }
    }

    // MARK: - 设备枚举

    /// 枚举当前通过 USB / 网络可见的 iOS 设备。
    func snapshot() -> [IOSDeviceSnapshot] {
        guard isAvailable, let create = createDeviceList else { return [] }
        guard let list = create() else { return [] }
        let count = CFArrayGetCount(list)
        guard count > 0 else { return [] }

        var result: [IOSDeviceSnapshot] = []
        for index in 0 ..< count {
            guard let raw = CFArrayGetValueAtIndex(list, index) else { continue }
            let device = UnsafeMutableRawPointer(mutating: raw)
            if let item = describe(device: device, keepConnected: false) {
                result.append(item)
            }
        }
        return result
    }

    /// 读取单台设备信息；`keepConnected` 为 true 时不主动断开（供安装流程复用）。
    private func describe(device: UnsafeMutableRawPointer, keepConnected: Bool) -> IOSDeviceSnapshot? {
        var connected = false
        if let connectDevice {
            connected = connectDevice(device) == 0
        }
        var sessionStarted = false
        defer {
            if sessionStarted { _ = stopSessionDevice?(device) }
            if connected && !keepConnected { _ = disconnectDevice?(device) }
        }

        let paired = (isPairedDevice?(device) ?? 0) != 0
        if paired, let validate = validatePairingDevice, validate(device) == 0 {
            sessionStarted = (startSessionDevice?(device) ?? -1) == 0
        }

        let udid = value(device: device, key: "UniqueDeviceID")
        guard let udid, !udid.isEmpty else { return nil }

        let name = value(device: device, key: "DeviceName") ?? ""
        let model = value(device: device, key: "ProductType") ?? ""
        let version = value(device: device, key: "ProductVersion") ?? ""
        let build = value(device: device, key: "BuildVersion") ?? ""

        return IOSDeviceSnapshot(udid: udid,
                                 displayName: name.isEmpty ? (model.isEmpty ? "iOS 设备" : model) : name,
                                 modelName: model.isEmpty ? (name.isEmpty ? "iOS 设备" : name) : model,
                                 systemVersion: version,
                                 buildVersion: build,
                                 isPaired: paired)
    }

    private func value(device: UnsafeMutableRawPointer, key: String) -> String? {
        guard let copyValue else { return nil }
        guard let raw = copyValue(device, nil, key as CFString) else { return nil }
        if let text = raw as? String {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        if let number = raw as? NSNumber {
            return number.stringValue
        }
        return nil
    }

    // MARK: - 安装

    /// 安装一个已解包的 `.app`（IPA 内的 Payload 产物）。
    /// - Parameters:
    ///   - udid: 目标设备。
    ///   - appBundlePath: 本地 `.app` 目录绝对路径。
    ///   - onLine: 进度行回调。
    func install(udid: String,
                 appBundlePath: String,
                 onLine: @escaping @Sendable (String) -> Void) -> IOSBridgeInstallOutcome {
        guard isAvailable, let create = createDeviceList, let install = installApplication else {
            return IOSBridgeInstallOutcome(success: false,
                                           exitCode: -1,
                                           summary: loadError ?? "iOS 安装桥不可用",
                                           output: loadError ?? "")
        }
        guard let list = create() else {
            return IOSBridgeInstallOutcome(success: false,
                                           exitCode: -1,
                                           summary: "无法获取 iOS 设备列表",
                                           output: "")
        }

        let count = CFArrayGetCount(list)
        var target: UnsafeMutableRawPointer?
        for index in 0 ..< count {
            guard let raw = CFArrayGetValueAtIndex(list, index) else { continue }
            let device = UnsafeMutableRawPointer(mutating: raw)
            if let connect = connectDevice, connect(device) != 0 { continue }
            let currentUDID = value(device: device, key: "UniqueDeviceID")
            if currentUDID == udid {
                target = device
                break
            }
            _ = disconnectDevice?(device)
        }

        guard let device = target else {
            return IOSBridgeInstallOutcome(success: false,
                                           exitCode: -1,
                                           summary: "设备 \(udid) 已断开连接，请重新连接后重试",
                                           output: "")
        }

        var connectedHere = true
        var sessionStarted = false
        defer {
            if sessionStarted { _ = stopSessionDevice?(device) }
            if connectedHere { _ = disconnectDevice?(device) }
        }

        guard (isPairedDevice?(device) ?? 0) != 0 else {
            return IOSBridgeInstallOutcome(success: false,
                                           exitCode: -1,
                                           summary: "设备未与此电脑配对：请解锁手机，在弹窗中点击「信任」后重试",
                                           output: "")
        }
        if let validate = validatePairingDevice, validate(device) != 0 {
            return IOSBridgeInstallOutcome(success: false,
                                           exitCode: -1,
                                           summary: "配对校验失败：请在手机上删除对本电脑的信任记录后重新连接并信任",
                                           output: "")
        }
        guard (startSessionDevice?(device) ?? -1) == 0 else {
            return IOSBridgeInstallOutcome(success: false,
                                           exitCode: -1,
                                           summary: "无法与设备建立会话：请解锁手机屏幕后重试",
                                           output: "")
        }
        sessionStarted = true

        let box = InstallProgressBox(emit: onLine)
        let userdata = Unmanaged.passRetained(box).toOpaque()
        let options = NSDictionary(dictionary: ["PackageType": "Developer"])

        let code = install(device,
                           appBundlePath as CFString,
                           options as CFDictionary,
                           bridgeInstallCallback,
                           userdata)

        Unmanaged<InstallProgressBox>.fromOpaque(userdata).release()
        connectedHere = false

        let output = box.lines.joined(separator: "\n")
        let success = code == 0
        let summary: String
        if success {
            summary = "ipa 安装成功"
        } else if let last = box.lines.last, !last.isEmpty {
            summary = "ipa 安装失败（错误码 \(code)）：\(last)"
        } else {
            summary = "ipa 安装失败（错误码 \(code)）：\(Self.explain(code: code))"
        }
        return IOSBridgeInstallOutcome(success: success, exitCode: code, summary: summary, output: output)
    }

    /// MobileDevice 常见返回码的中文解释。
    static func explain(code: Int32) -> String {
        switch code {
        case 0: return "成功"
        case 2: return "参数错误或设备未连接"
        case 3: return "未知错误"
        case 5: return "设备已锁定：请解锁手机后重试"
        case 9: return "设备未配对：请在手机上点击「信任此电脑」"
        case 11: return "签名校验失败：请确认 IPA 已正确签名且设备已信任"
        case -402620403: return "应用包无效或签名不被信任（请使用已签名的 IPA）"
        case -402620395: return "设备空间不足"
        default: return "设备返回错误码 \(code)，请查看完整输出"
        }
    }
}

/// 安装进度回调的载体（C 回调无法捕获上下文，用堆对象传递）。
final class InstallProgressBox: @unchecked Sendable {
    private let emit: @Sendable (String) -> Void
    private(set) var lines: [String] = []

    init(emit: @escaping @Sendable (String) -> Void) {
        self.emit = emit
    }

    func handle(_ info: CFDictionary?) {
        guard let info else { return }
        let dictionary = info as NSDictionary
        var parts: [String] = []
        if let status = dictionary["Status"] as? String, !status.isEmpty {
            parts.append(status)
        }
        if let percent = dictionary["PercentComplete"] as? NSNumber {
            parts.append("\(percent.intValue)%")
        }
        if let error = dictionary["Error"] as? String {
            parts.append("错误：\(error)")
        } else if let error = dictionary["ErrorDescription"] as? String {
            parts.append("错误：\(error)")
        }
        guard !parts.isEmpty else { return }
        let text = parts.joined(separator: " ")
        lines.append(text)
        emit(text)
    }
}

/// C 函数指针：MobileDevice 的安装进度回调。
private func bridgeInstallCallback(_ info: CFDictionary?, _ userdata: UnsafeMutableRawPointer?) {
    guard let userdata else { return }
    let box = Unmanaged<InstallProgressBox>.fromOpaque(userdata).takeUnretainedValue()
    box.handle(info)
}
