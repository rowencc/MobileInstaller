import SwiftUI

/// 已载入安装包的信息与校验结果。
struct PackageSummaryView: View {
    @EnvironmentObject private var app: AppState
    var packageInfo: PackageInfo

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            headerRow
            metadata
            Divider()
            checkList
            if !packageInfo.notes.isEmpty {
                notesList
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var headerRow: some View {
        HStack(spacing: 8) {
            Image(systemName: iconName)
                .font(.system(size: 18))
                .foregroundStyle(Theme.color(for: packageInfo.kind.deviceKind))
            VStack(alignment: .leading, spacing: 2) {
                Text(packageInfo.fileName)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.primaryText)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text("\(packageInfo.kind.displayName) · \(packageInfo.sizeDescription)")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.secondaryText)
            }
            Spacer(minLength: 8)
            StatusPill(text: packageInfo.overallStatus.label,
                       color: Theme.color(for: packageInfo.overallStatus))
            Button {
                app.clearPackage()
            } label: {
                Image(systemName: "xmark.circle")
                    .font(.system(size: 12))
            }
            .buttonStyle(.borderless)
            .help("移除当前安装包")
        }
    }

    private var iconName: String {
        switch packageInfo.kind {
        case .hap: return "shippingbox"
        case .apk: return "shippingbox"
        case .ipa: return "shippingbox"
        }
    }

    private var metadata: some View {
        VStack(alignment: .leading, spacing: 3) {
            KeyValueRow(key: "包名", value: packageInfo.bundleIdentifier ?? "未解析到", monospaced: true)
            KeyValueRow(key: "版本",
                        value: versionText)
            KeyValueRow(key: "构建类型", value: packageInfo.signatureDescription)
            if let minAPI = packageInfo.minAPIVersion {
                KeyValueRow(key: "最低 API", value: minAPIDescription(minAPI))
            }
            KeyValueRow(key: "完整路径", value: packageInfo.url.path)
        }
    }

    /// 包里声明的是 HarmonyOS 编码值（如 50004016），展示为真实 API 级别并保留声明值。
    private func minAPIDescription(_ declared: Int) -> String {
        let level = PackageInspector.normalizedHAPAPILevel(declared)
        return level == declared ? String(declared) : "\(level)（声明值 \(declared)）"
    }

    private var versionText: String {
        var parts: [String] = []
        if let name = packageInfo.versionName, !name.isEmpty { parts.append(name) }
        if let code = packageInfo.versionCode, !code.isEmpty { parts.append("(\(code))") }
        return parts.isEmpty ? "未解析到" : parts.joined(separator: " ")
    }

    private var checkList: some View {
        VStack(alignment: .leading, spacing: 4) {
            SectionLabel(text: "校验项", trailing: "\(packageInfo.checks.filter { $0.status == .passed }.count)/\(packageInfo.checks.count) 通过")
            ForEach(packageInfo.checks) { check in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: check.status.symbolName)
                        .font(.system(size: 10))
                        .foregroundStyle(Theme.color(for: check.status))
                    Text(check.title)
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.primaryText)
                    Text(check.detail)
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.secondaryText)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
            }
        }
    }

    private var notesList: some View {
        VStack(alignment: .leading, spacing: 3) {
            SectionLabel(text: "说明")
            ForEach(Array(packageInfo.notes.enumerated()), id: \.offset) { item in
                Text("· \(item.element)")
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.tertiaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
