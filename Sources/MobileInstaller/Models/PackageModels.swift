import Foundation

/// 安装包类型。
enum PackageKind: String, CaseIterable, Sendable {
    case hap
    case apk
    case ipa

    var displayName: String {
        switch self {
        case .hap: return "鸿蒙 HAP"
        case .apk: return "安卓 APK"
        case .ipa: return "iOS IPA"
        }
    }

    var deviceKind: DeviceKind {
        switch self {
        case .hap: return .harmony
        case .apk: return .android
        case .ipa: return .ios
        }
    }

    static func from(extension ext: String) -> PackageKind? {
        switch ext.lowercased() {
        case "hap": return .hap
        case "apk": return .apk
        case "ipa": return .ipa
        default: return nil
        }
    }
}

/// 单条校验结果级别。
enum CheckStatus: String, Sendable {
    case passed
    case warning
    case failed
    case skipped

    var label: String {
        switch self {
        case .passed: return "通过"
        case .warning: return "警告"
        case .failed: return "失败"
        case .skipped: return "跳过"
        }
    }

    var symbolName: String {
        switch self {
        case .passed: return "checkmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .failed: return "xmark.octagon.fill"
        case .skipped: return "minus.circle"
        }
    }
}

/// 一条校验项。
struct CheckItem: Identifiable, Hashable, Sendable {
    let id = UUID()
    var title: String
    var status: CheckStatus
    var detail: String
}

/// 安装包解析与校验结果。
struct PackageInfo: Identifiable, Hashable, Sendable {
    let id = UUID()
    var url: URL
    var kind: PackageKind
    /// 包体中声明归属的包名（HAP bundleName / APK package / IPA bundle id）。
    var bundleIdentifier: String?
    var versionName: String?
    var versionCode: String?
    var minAPIVersion: Int?
    var isDebugBuild: Bool?
    var fileSize: Int64
    var checks: [CheckItem]
    /// 额外解析说明（如“版本信息需 aapt”）。
    var notes: [String]

    var fileName: String { url.lastPathComponent }

    var overallStatus: CheckStatus {
        if checks.contains(where: { $0.status == .failed }) { return .failed }
        if checks.contains(where: { $0.status == .warning }) { return .warning }
        return .passed
    }

    var isInstallable: Bool { overallStatus != .failed }

    var signatureDescription: String {
        guard let isDebugBuild else { return "未知" }
        return isDebugBuild ? "debug" : "release"
    }

    var sizeDescription: String {
        ByteCountFormatter.string(fromByteCount: fileSize, countStyle: .file)
    }

    var failureSummary: String {
        let failures = checks.filter { $0.status == .failed }
        guard !failures.isEmpty else { return "" }
        return failures.map { "\($0.title)：\($0.detail)" }.joined(separator: "；")
    }
}

/// 安装状态机阶段。
enum InstallPhase: String, Sendable {
    case idle
    case validating
    case installing
    case success
    case failed

    var label: String {
        switch self {
        case .idle: return "待命"
        case .validating: return "校验中"
        case .installing: return "安装中"
        case .success: return "安装成功"
        case .failed: return "安装失败"
        }
    }
}

/// 安装结果。
struct InstallResult: Sendable {
    var success: Bool
    var summary: String
    var detail: String
    var duration: TimeInterval
    var bundleIdentifier: String?
    var deviceDescription: String
    var packageName: String
}
