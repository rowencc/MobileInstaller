import Foundation
import Combine

/// 用户偏好设置，全部持久化到 UserDefaults。
@MainActor
final class AppSettings: ObservableObject {

    private enum Keys {
        static let hdc = ToolKind.hdc.overrideDefaultsKey
        static let adb = ToolKind.adb.overrideDefaultsKey
        static let overwrite = "install.allowOverwrite"
        static let timeout = "install.timeoutSeconds"
        static let logLimit = "log.maxLines"
    }

    private let defaults = UserDefaults.standard

    @Published var hdcPathOverride: String {
        didSet { defaults.set(hdcPathOverride, forKey: Keys.hdc) }
    }
    @Published var adbPathOverride: String {
        didSet { defaults.set(adbPathOverride, forKey: Keys.adb) }
    }
    @Published var allowOverwrite: Bool {
        didSet { defaults.set(allowOverwrite, forKey: Keys.overwrite) }
    }
    @Published var installTimeout: Double {
        didSet { defaults.set(installTimeout, forKey: Keys.timeout) }
    }
    @Published var logLimit: Int {
        didSet { defaults.set(logLimit, forKey: Keys.logLimit) }
    }

    init() {
        defaults.register(defaults: [
            Keys.overwrite: true,
            Keys.timeout: 180.0,
            Keys.logLimit: 2000
        ])
        hdcPathOverride = defaults.string(forKey: Keys.hdc) ?? ""
        adbPathOverride = defaults.string(forKey: Keys.adb) ?? ""
        allowOverwrite = defaults.bool(forKey: Keys.overwrite)
        installTimeout = max(30, defaults.double(forKey: Keys.timeout))
        let limit = defaults.integer(forKey: Keys.logLimit)
        logLimit = max(200, limit)
    }

    func overridePath(for kind: ToolKind) -> String {
        switch kind {
        case .hdc: return hdcPathOverride
        case .adb: return adbPathOverride
        case .iosBridge: return ""
        }
    }

    func setOverridePath(_ value: String, for kind: ToolKind) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        switch kind {
        case .hdc: hdcPathOverride = trimmed
        case .adb: adbPathOverride = trimmed
        case .iosBridge: break
        }
    }
}
