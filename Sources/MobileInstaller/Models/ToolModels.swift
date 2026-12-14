import Foundation

/// 安装链路所需的工具类别。
///
/// - hdc / adb：随应用内置的独立可执行文件，全新 macOS 环境无需安装任何 SDK。
/// - iosBridge：iOS 安装不依赖任何外部可执行文件，直接桥接系统自带
///   `/System/Library/PrivateFrameworks/MobileDevice.framework`（dlopen），
///   因此不再需要 devicectl 与 Xcode。
enum ToolKind: String, CaseIterable, Codable, Sendable, Identifiable {
    case hdc
    case adb
    case iosBridge

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .hdc: return "hdc"
        case .adb: return "adb"
        case .iosBridge: return "iOS"
        }
    }

    var friendlyName: String {
        switch self {
        case .hdc: return "鸿蒙工具链"
        case .adb: return "安卓工具链"
        case .iosBridge: return "iOS 安装桥接"
        }
    }

    /// 是否是从应用包内 `Contents/Resources/bin/` 取用的内置二进制。
    var isEmbeddedBinary: Bool {
        switch self {
        case .hdc, .adb: return true
        case .iosBridge: return false
        }
    }

    /// 该工具是否允许用户手动指定外部可执行文件（作为兜底）。
    var supportsManualOverride: Bool { isEmbeddedBinary }

    /// 内置二进制在 `Contents/Resources/bin/` 下的文件名。
    var embeddedFileName: String? {
        switch self {
        case .hdc: return "hdc"
        case .adb: return "adb"
        case .iosBridge: return nil
        }
    }

    /// 版本探测参数；iOS 桥接不是可执行文件，无需参数。
    var versionArguments: [String] {
        switch self {
        case .hdc: return ["-v"]
        case .adb: return ["version"]
        case .iosBridge: return []
        }
    }

    /// 运行子进程时附加的环境变量（内置工具不再依赖 Xcode / SDK 环境）。
    var searchEnvironment: [String: String] { [:] }

    /// UserDefaults 中保存手动路径的键。
    var overrideDefaultsKey: String {
        switch self {
        case .hdc: return "toolOverride.hdc"
        case .adb: return "toolOverride.adb"
        case .iosBridge: return "toolOverride.iosBridge"
        }
    }
}

/// 工具来源：决定界面徽标与提示文案。
enum ToolSource: String, Codable, Sendable {
    /// 应用包内置（Contents/Resources/bin）。
    case bundled
    /// 设置中手动指定。
    case manual
    /// 系统中安装的外部工具（DevEco / Homebrew / Android SDK 等兜底）。
    case external
    /// 系统自带框架（iOS MobileDevice 桥接）。
    case system
    /// 未找到。
    case missing

    var label: String {
        switch self {
        case .bundled: return "内置"
        case .manual: return "手动"
        case .external: return "外部"
        case .system: return "系统内置"
        case .missing: return "缺失"
        }
    }

    var badgeSymbol: String {
        switch self {
        case .bundled: return "shippingbox.fill"
        case .manual: return "hand.point.up.left.fill"
        case .external: return "arrow.down.circle"
        case .system: return "lock.shield.fill"
        case .missing: return "exclamationmark.triangle.fill"
        }
    }
}

/// 工具探测状态。
struct ToolInfo: Sendable, Equatable {
    var kind: ToolKind
    /// 最终采用的路径；nil 表示缺失。iOS 桥接为系统框架所在路径。
    var path: String?
    /// 版本字符串（尽力获取，可能为空）。
    var version: String
    /// 工具来源。
    var source: ToolSource
    /// 探测过程中检查过的候选路径。
    var searchedPaths: [String]
    /// 补充说明（缺失原因、内置说明等）。
    var note: String

    var isReady: Bool {
        guard source != .missing, let path else { return false }
        return !path.isEmpty
    }

    var isManual: Bool { source == .manual }

    var statusText: String {
        guard let path, isReady else { return "缺失" }
        switch source {
        case .bundled: return "内置 · \(version.isEmpty ? "就绪" : version)"
        case .manual: return "手动指定 · \(path)"
        case .external: return "外部 · \(path)"
        case .system: return "系统内置 · \(version.isEmpty ? "就绪" : version)"
        case .missing: return "缺失"
        }
    }

    static func missing(_ kind: ToolKind, searched: [String], note: String? = nil) -> ToolInfo {
        ToolInfo(kind: kind,
                 path: nil,
                 version: "",
                 source: .missing,
                 searchedPaths: searched,
                 note: note ?? "未找到可执行文件；应用内置副本缺失，请重新安装完整版应用，或在设置中手动指定路径")
    }
}
