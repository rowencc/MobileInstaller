import SwiftUI

/// 顶部工具链状态条。
struct ToolchainStatusBar: View {
    @EnvironmentObject private var app: AppState

    var body: some View {
        HStack(spacing: 12) {
            Text("手机包安装器")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.primaryText)

            Divider().frame(height: 14)

            ForEach(ToolKind.allCases) { kind in
                ToolChip(info: app.toolInfos[kind])
            }

            Spacer(minLength: 8)

            if app.isScanningTools {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("探测工具链…")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.secondaryText)
                }
            }

            if let date = app.lastScanDate {
                Text("上次扫描 \(timeText(date))")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.tertiaryText)
            }

            Button {
                Task {
                    await app.refreshTools()
                    await app.refreshDevices(detailed: true)
                }
            } label: {
                Label("刷新", systemImage: "arrow.clockwise")
                    .font(.system(size: 11))
            }
            .buttonStyle(.borderless)
            .help("重新探测工具链并刷新设备列表")
            .disabled(app.isScanningTools || app.isScanningDevices)

            Button {
                app.openSettingsWindow()
            } label: {
                Label("设置", systemImage: "gearshape")
                    .font(.system(size: 11))
            }
            .buttonStyle(.borderless)
            .help("指定工具路径、覆盖安装与超时设置")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Theme.panelBackground)
        .overlay(alignment: .bottom) {
            Rectangle().fill(Theme.border).frame(height: 1)
        }
    }

    private func timeText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter.string(from: date)
    }
}

/// 单个工具状态芯片。
private struct ToolChip: View {
    var info: ToolInfo?

    private var isReady: Bool { info?.isReady ?? false }

    private var versionText: String {
        guard let info, info.isReady else { return info?.note ?? "未探测" }
        let source = info.source.label
        if info.version.isEmpty { return source }
        return "\(source) · \(info.version)"
    }

    var body: some View {
        HStack(spacing: 6) {
            StatusDot(color: isReady ? Theme.color(for: CheckStatus.passed) : Color(nsColor: .systemRed))
            Text(info?.kind.displayName ?? "—")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Theme.primaryText)
            Text(versionText)
                .font(.system(size: 11))
                .foregroundStyle(Theme.secondaryText)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Color(nsColor: .textBackgroundColor).opacity(0.6),
                    in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .stroke(Theme.border, lineWidth: 1)
        }
        .help(tooltip)
    }

    private var tooltip: String {
        guard let info else { return "尚未探测" }
        if let path = info.path {
            return "\(info.kind.displayName)：\(path)\n\(info.note)"
        }
        return "\(info.kind.displayName) 缺失\n已检查：\n" + info.searchedPaths.prefix(6).joined(separator: "\n")
    }
}
