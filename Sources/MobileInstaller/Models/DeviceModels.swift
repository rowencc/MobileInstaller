import Foundation

/// 手机设备类型。
enum DeviceKind: String, CaseIterable, Codable, Sendable {
    case harmony
    case android
    case ios

    var displayName: String {
        switch self {
        case .harmony: return "鸿蒙"
        case .android: return "安卓"
        case .ios: return "iOS"
        }
    }

    var shortName: String {
        switch self {
        case .harmony: return "HarmonyOS"
        case .android: return "Android"
        case .ios: return "iOS"
        }
    }

    var symbolName: String {
        switch self {
        case .harmony: return "iphone.gen3"
        case .android: return "candybarphone"
        case .ios: return "apple.logo"
        }
    }

    /// 该类型设备对应的安装包扩展名。
    var packageExtension: String {
        switch self {
        case .harmony: return "hap"
        case .android: return "apk"
        case .ios: return "ipa"
        }
    }

    var toolKind: ToolKind {
        switch self {
        case .harmony: return .hdc
        case .android: return .adb
        case .ios: return .iosBridge
        }
    }
}

/// 设备连接状态。
enum DeviceConnectionState: String, Sendable {
    case online
    case unauthorized
    case offline

    var label: String {
        switch self {
        case .online: return "已连接"
        case .unauthorized: return "未授权"
        case .offline: return "离线"
        }
    }

    var isUsable: Bool { self == .online }
}

/// 一台被识别到的设备。
struct DeviceInfo: Identifiable, Hashable, Sendable {
    /// 唯一标识（序列号 / UDID）。
    let id: String
    var serial: String
    var kind: DeviceKind
    var model: String
    var systemVersion: String
    var apiVersion: String?
    var state: DeviceConnectionState
    var warning: String?

    var targetIdentifier: String { serial }

    var displayModel: String {
        model.isEmpty ? "未知型号" : model
    }

    var statusSummary: String {
        switch state {
        case .online: return "\(kind.displayName) · \(displayModel)"
        case .unauthorized: return warning ?? "请在手机上允许 USB 调试"
        case .offline: return warning ?? "设备已离线，请重新连接"
        }
    }
}

/// USB 层探测结果（用于“系统已连接但工具未识别”的提示）。
struct USBHint: Identifiable, Hashable, Sendable {
    let id: String
    var vendorName: String
    var productName: String
    var vendorHex: String
    var note: String
}
