import Foundation

/// 错误码 / 关键输出映射后的中文解释。
struct InstallErrorExplanation: Sendable {
    var matchedKeyword: String
    var summary: String
    var suggestion: String

    var fullText: String {
        "\(summary)。\(suggestion)"
    }
}

/// 把安装输出映射为中文错误解释。
enum ErrorCodeMapper {

    private struct Rule {
        var keywords: [String]
        var summary: String
        var suggestion: String
    }

    private static let rules: [Rule] = [
        // 鸿蒙（hdc / bm）常见错误码
        Rule(keywords: ["9568289", "9568322", "signature verification failed", "failed to verify signature", "verify signature failed"],
             summary: "签名校验失败，设备不信任该包的签名证书",
             suggestion: "请改用调试证书重新签名，或通过 AppGallery / TestFlight 等官方渠道分发安装"),
        Rule(keywords: ["install_failed_no_certificates", "install_parse_failed_no_certificates", "no certificates"],
             summary: "安装包没有有效签名证书",
             suggestion: "请为安装包补充签名后重试（Android 需 v2 及以上签名，鸿蒙需 profile 与证书匹配）"),
        Rule(keywords: ["9568258", "install_failed_insufficient_storage", "no space left", "insufficient storage", "not enough space"],
             summary: "设备存储空间不足",
             suggestion: "请清理设备空间后重试"),
        Rule(keywords: ["9568393", "device offline", "device not found", "no devices", "not found", "[empty]", "connect failed"],
             summary: "设备掉线，未找到目标设备",
             suggestion: "请重新插拔数据线，确认设备已解锁并处于已连接状态后重试"),
        // 授权与拦截
        Rule(keywords: ["device unauthorized", "unauthorized", "user rejected permissions", "user refused", "rejected by user", "install_failed_aborted"],
             summary: "手机端安全管控拦截了本次安装",
             suggestion: "请在手机弹窗中点击允许/继续；企业管控设备需要在「设置-安全-更多安全设置」中关闭安装校验"),
        Rule(keywords: ["install_failed_blocked", "blocked by play protect", "harmful app"],
             summary: "安装被系统安全策略拦截",
             suggestion: "请在设备「设置-安全」中允许来自该来源的安装，或在开发者选项中关闭安装校验后重试"),
        Rule(keywords: ["install_failed_user_restricted", "user restricted"],
             summary: "设备开启了「仅允许通过 USB 安装」以外的限制",
             suggestion: "请在开发者选项中打开「USB 安装」与「允许通过 USB 调试安装应用」后重试"),
        // 版本与签名冲突
        Rule(keywords: ["install_failed_version_downgrade", "version downgrade", "downgrade"],
             summary: "版本降级被拒绝",
             suggestion: "设备上已安装更高版本，请先卸载旧版本后重新安装"),
        Rule(keywords: ["install_failed_update_incompatible", "signatures do not match", "update incompatible"],
             summary: "签名与设备上已安装的同名应用不一致",
             suggestion: "请先卸载设备上已存在的同名应用（会清除其数据），再重新安装"),
        Rule(keywords: ["install_failed_already_exists", "already exists"],
             summary: "设备上已存在同名应用且未允许覆盖",
             suggestion: "请在设置中开启「覆盖安装」，或先手动卸载旧版本"),
        // 系统版本
        Rule(keywords: ["install_failed_older_sdk", "requires a newer version", "minapiversion", "incompatible with the current os"],
             summary: "设备系统版本低于应用要求的最低版本",
             suggestion: "请升级设备系统，或改用兼容当前系统版本的安装包"),
        Rule(keywords: ["install_failed_newer_sdk", "only supports"],
             summary: "安装包要求的最低系统版本高于当前设备",
             suggestion: "请升级设备系统后重试"),
        // 包体解析
        Rule(keywords: ["install_parse_failed", "install_failed_invalid_apk", "parse error", "failed to parse", "invalid file", "bad package"],
             summary: "安装包解析失败，包体可能损坏",
             suggestion: "请重新获取完整的安装包后重试"),
        Rule(keywords: ["install_failed_invalid_uri", "install_failed_internal_error"],
             summary: "系统内部错误导致安装中断",
             suggestion: "请重启设备后重试，必要时改用命令行手动安装以查看详细原因"),
        // iOS（MobileDevice 私有 API）
        Rule(keywords: ["tunnel is not available", "tunnelstate", "could not connect to the device", "unable to connect"],
             summary: "与 iOS 设备的调试隧道不可用",
             suggestion: "请解锁设备并保持亮屏，重新插拔数据线，确认「信任此电脑」后重试"),
        Rule(keywords: ["not paired", "pairing", "device is locked", "unlock"],
             summary: "iOS 设备未配对或处于锁定状态",
             suggestion: "请在设备上点击「信任」并解锁屏幕后重试"),
        Rule(keywords: ["applicationverificationfailed", "application verification failed", "0xe8008015", "0xe8008001", "not have a valid signature", "provisioning"],
             summary: "iOS 应用签名或描述文件校验失败",
             suggestion: "请使用包含当前设备 UDID 的开发者描述文件重新签名后安装"),
        Rule(keywords: ["insufficient permissions", "operation not permitted", "permission denied", "eacces"],
             summary: "当前进程没有执行该操作的权限",
             suggestion: "请确认工具路径具有执行权限，并在系统设置中允许本应用访问对应设备"),
        Rule(keywords: ["killed", "timeout", "timed out"],
             summary: "安装超时，进程已被终止",
             suggestion: "请检查数据线连接稳定性，或调大设置中的安装超时时间后重试")
    ]

    /// 根据输出匹配错误解释；无法匹配时返回 nil。
    static func explain(output: String) -> InstallErrorExplanation? {
        let lowered = output.lowercased()
        for rule in rules {
            for keyword in rule.keywords where lowered.contains(keyword.lowercased()) {
                return InstallErrorExplanation(matchedKeyword: keyword,
                                               summary: rule.summary,
                                               suggestion: rule.suggestion)
            }
        }
        return nil
    }

    /// 生成失败摘要（匹配不到时取输出末行作为兜底）。
    static func failureSummary(output: String, exitCode: Int32, timedOut: Bool) -> InstallErrorExplanation {
        if let explanation = explain(output: output) {
            return explanation
        }
        if timedOut {
            return InstallErrorExplanation(matchedKeyword: "timeout",
                                           summary: "安装超时，进程已被终止",
                                           suggestion: "请检查设备连接后重试，或在设置中调大安装超时时间")
        }
        let lastLine = output
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .last { !$0.isEmpty } ?? "无输出"
        return InstallErrorExplanation(matchedKeyword: "unknown",
                                       summary: "安装失败（退出码 \(exitCode)）：\(lastLine)",
                                       suggestion: "请展开完整日志查看详细原因")
    }
}
