import SwiftUI
import UniformTypeIdentifiers
import AppKit

/// 主操作区的拖拽 / 选择安装包区域。
struct DropZoneView: View {
    @EnvironmentObject private var app: AppState
    @State private var isTargeted = false
    @State private var isHovering = false

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous)
                .fill(fillColor)
            RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous)
                .strokeBorder(borderColor,
                              style: StrokeStyle(lineWidth: isTargeted ? 1.5 : 1,
                                                 dash: showsPlaceholder ? [5, 4] : []))
            content
                .padding(16)
        }
        .frame(minHeight: Theme.dropZoneMinHeight, maxHeight: .infinity)
        .contentShape(Rectangle())
        .onTapGesture { browseForPackage() }
        .onHover { hovering in isHovering = hovering }
        .onDrop(of: [UTType.fileURL], isTargeted: $isTargeted) { providers in
            handleDrop(providers)
        }
    }

    private var showsPlaceholder: Bool {
        app.package == nil
    }

    private var fillColor: Color {
        if isTargeted { return Color.accentColor.opacity(0.10) }
        if isHovering { return Color(nsColor: .textBackgroundColor).opacity(0.55) }
        return Color(nsColor: .textBackgroundColor).opacity(0.35)
    }

    private var borderColor: Color {
        if isTargeted { return Color.accentColor }
        return Theme.border
    }

    // MARK: - 内容

    @ViewBuilder
    private var content: some View {
        if let message = app.packageRejectedMessage {
            rejectedContent(message)
        } else if let package = app.package {
            PackageSummaryView(packageInfo: package)
        } else if app.phase == .validating {
            validatingContent
        } else {
            placeholderContent
        }
    }

    private var placeholderContent: some View {
        VStack(spacing: 8) {
            Image(systemName: "arrow.down.doc")
                .font(.system(size: 26, weight: .light))
                .foregroundStyle(isTargeted ? Color.accentColor : Theme.tertiaryText)
            Text(isTargeted ? "松开以载入安装包" : "拖入安装包到此区域")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Theme.primaryText)
            Text("支持 .hap（鸿蒙）/ .apk（安卓）/ .ipa（iOS），也可点击此处选择文件")
                .font(.system(size: 11))
                .foregroundStyle(Theme.secondaryText)
                .multilineTextAlignment(.center)
            if let device = app.selectedDevice {
                Text("当前目标：\(device.kind.displayName) · \(device.displayModel)，需要 .\(device.kind.packageExtension) 包")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.tertiaryText)
                    .multilineTextAlignment(.center)
            } else {
                Text("当前未选择设备，载入后仍会做结构校验")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.tertiaryText)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var validatingContent: some View {
        VStack(spacing: 10) {
            ProgressView()
                .controlSize(.small)
            Text("正在校验安装包…")
                .font(.system(size: 12))
                .foregroundStyle(Theme.secondaryText)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func rejectedContent(_ message: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: CheckStatus.failed.symbolName)
                .font(.system(size: 24))
                .foregroundStyle(Theme.color(for: CheckStatus.failed))
            Text("安装包不可用")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.primaryText)
            Text(message)
                .font(.system(size: 11))
                .foregroundStyle(Theme.secondaryText)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button("重新选择") { browseForPackage() }
                .controlSize(.small)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - 交互

    private func browseForPackage() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.title = "选择安装包"
        panel.prompt = "载入"
        panel.message = "请选择 .hap / .apk / .ipa 安装包"
        let types = ["hap", "apk", "ipa"].compactMap { UTType(filenameExtension: $0) }
        if !types.isEmpty { panel.allowedContentTypes = types }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task { await app.loadPackage(url: url) }
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        let limited = providers.prefix(10)
        guard !limited.isEmpty else { return false }
        for provider in limited {
            guard provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) else { continue }
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                var resolved: URL?
                if let data = item as? Data {
                    resolved = URL(dataRepresentation: data, relativeTo: nil)
                } else if let url = item as? URL {
                    resolved = url
                }
                guard let url = resolved else { return }
                Task { @MainActor in
                    await app.handleDroppedURLs([url])
                }
            }
            return true
        }
        return false
    }
}
