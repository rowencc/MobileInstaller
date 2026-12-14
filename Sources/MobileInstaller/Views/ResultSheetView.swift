import SwiftUI
import AppKit

/// 安装结果弹窗。
struct ResultSheetView: View {
    @Environment(\.dismiss) private var dismiss
    var result: InstallResult?

    @State private var showDetail = false

    private var isSuccess: Bool { result?.success ?? false }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            headerRow
            summaryBlock
            detailBlock
            footerRow
        }
        .padding(20)
        .frame(minWidth: 520, idealWidth: 620, maxWidth: 760)
    }

    private var headerRow: some View {
        HStack(spacing: 10) {
            Image(systemName: isSuccess ? CheckStatus.passed.symbolName : CheckStatus.failed.symbolName)
                .font(.system(size: 24))
                .foregroundStyle(Theme.color(for: isSuccess ? .passed : .failed))
            VStack(alignment: .leading, spacing: 2) {
                Text(isSuccess ? "安装成功" : "安装失败")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.primaryText)
                Text("\(result?.packageName ?? "—") → \(result?.deviceDescription ?? "—")")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 0)
        }
    }

    private var summaryBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(result?.summary ?? "无结果信息")
                .font(.system(size: 12))
                .foregroundStyle(Theme.primaryText)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 12) {
                Label(String(format: "耗时 %.1f 秒", result?.duration ?? 0), systemImage: "clock")
                if let bundle = result?.bundleIdentifier, !bundle.isEmpty {
                    Label(bundle, systemImage: "shippingbox")
                }
            }
            .font(.system(size: 11))
            .foregroundStyle(Theme.secondaryText)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color(nsColor: .textBackgroundColor).opacity(0.4),
                    in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .stroke(Theme.border, lineWidth: 1)
        }
    }

    private var detailBlock: some View {
        DisclosureGroup(isExpanded: $showDetail) {
            ScrollView {
                Text(result?.detail ?? "")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Theme.secondaryText)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minHeight: 120, idealHeight: 220)
            .padding(8)
            .background(Color(nsColor: .textBackgroundColor).opacity(0.5),
                        in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        } label: {
            Text("完整日志 / 命令输出")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.primaryText)
        }
    }

    private var footerRow: some View {
        HStack(spacing: 10) {
            if !isSuccess {
                Button("复制详情") {
                    let pasteboard = NSPasteboard.general
                    pasteboard.clearContents()
                    pasteboard.setString(result?.detail ?? "", forType: .string)
                }
                .controlSize(.regular)
            }
            Spacer(minLength: 0)
            Button("完成") { dismiss() }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .controlSize(.regular)
        }
    }
}
