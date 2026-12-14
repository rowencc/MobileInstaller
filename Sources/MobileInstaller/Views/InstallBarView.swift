import SwiftUI

/// 底部安装栏。
struct InstallBarView: View {
    @EnvironmentObject private var app: AppState

    var body: some View {
        HStack(spacing: 12) {
            statusSummary
            Spacer(minLength: 12)
            installButton
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Theme.panelBackground)
        .overlay(alignment: .top) {
            Rectangle().fill(Theme.border).frame(height: 1)
        }
    }

    private var statusSummary: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                StatusDot(color: Theme.color(for: app.phase))
                Text("状态：\(app.phase.label)")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.primaryText)
                if app.settings.allowOverwrite && app.canInstall {
                    StatusPill(text: "覆盖安装", color: Color(nsColor: .systemBlue))
                }
            }
            Text(detailText)
                .font(.system(size: 11))
                .foregroundStyle(Theme.secondaryText)
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }

    private var detailText: String {
        let deviceText: String
        if let device = app.selectedDevice {
            deviceText = "\(device.kind.displayName) · \(device.displayModel) · \(device.state.label)"
        } else {
            deviceText = "未选择设备"
        }
        let packageText = app.package.map { "\($0.fileName)（\($0.kind.displayName)）" } ?? "未载入安装包"
        return "目标：\(deviceText)　|　安装包：\(packageText)"
    }

    private var installButton: some View {
        Button {
            Task { await app.startInstall() }
        } label: {
            HStack(spacing: 6) {
                if app.phase == .installing || app.phase == .validating {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "arrow.down.circle")
                        .font(.system(size: 12))
                }
                Text(app.phase == .installing ? "安装中…" : "安装")
                    .font(.system(size: 13, weight: .semibold))
            }
            .frame(minWidth: 96)
            .padding(.vertical, 3)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .disabled(!app.canInstall)
        .help(app.installDisabledReason ?? "开始安装到当前设备")
        .keyboardShortcut(.return, modifiers: [.command])
    }
}
