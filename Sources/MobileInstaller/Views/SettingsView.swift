import SwiftUI
import AppKit

/// 设置窗口。
struct SettingsView: View {
    @EnvironmentObject private var app: AppState

    var body: some View {
        TabView {
            ToolchainSettingsTab(app: app, settings: app.settings)
                .tabItem { Label("工具链", systemImage: "wrench.and.screwdriver") }
            InstallSettingsTab(app: app, settings: app.settings)
                .tabItem { Label("安装", systemImage: "arrow.down.circle") }
            LogSettingsTab(app: app, settings: app.settings)
                .tabItem { Label("日志", systemImage: "text.alignleft") }
        }
        .frame(width: 560, height: 420)
    }
}

// MARK: - 工具链

private struct ToolchainSettingsTab: View {
    var app: AppState
    @ObservedObject var settings: AppSettings
    @State private var pendingPaths: [ToolKind: String] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("hdc 与 adb 已内置在应用包内（Contents/Resources/bin），新 Mac 无需安装任何开发工具即可直接使用；如需改用其他版本，可在下方填写绝对路径覆盖。iOS 安装走 macOS 自带的 MobileDevice 框架，无需 Xcode。")
                .font(.system(size: 11))
                .foregroundStyle(Theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)

            ForEach(ToolKind.allCases) { kind in
                if kind.isEmbeddedBinary {
                    toolRow(kind)
                } else {
                    bridgeRow(kind)
                }
            }

            Divider()

            HStack(spacing: 8) {
                Button("重新探测") {
                    Task { await app.refreshTools() }
                }
                .disabled(app.isScanningTools)
                Spacer(minLength: 0)
                if app.isScanningTools {
                    ProgressView().controlSize(.small)
                }
            }

            Spacer(minLength: 0)
        }
        .padding(16)
    }

    private func statusColor(_ info: ToolInfo?) -> Color {
        (info?.isReady ?? false) ? Color(nsColor: .systemGreen) : Color(nsColor: .systemRed)
    }

    private func toolRow(_ kind: ToolKind) -> some View {
        let info = app.toolInfos[kind]
        let text = Binding<String>(
            get: { pendingPaths[kind] ?? settings.overridePath(for: kind) },
            set: { newValue in
                pendingPaths[kind] = newValue
            }
        )
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                StatusDot(color: statusColor(info))
                Text(kind.displayName)
                    .font(.system(size: 12, weight: .medium))
                Text(info?.source.label ?? "未探测")
                    .font(.system(size: 10, weight: .medium))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(Color(nsColor: .textBackgroundColor).opacity(0.8),
                                in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                Spacer(minLength: 0)
                Text(info?.isReady == true ? (info?.version.isEmpty == false ? (info?.version ?? "就绪") : "就绪") : "缺失")
                    .font(.system(size: 11))
                    .foregroundStyle(statusColor(info))
            }
            HStack(spacing: 6) {
                TextField("留空使用内置版本，或填写绝对路径覆盖", text: text)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11, design: .monospaced))
                Button("浏览…") {
                    if let url = chooseExecutable() {
                        pendingPaths[kind] = url.path
                    }
                }
                .controlSize(.small)
                Button("应用") {
                    settings.setOverridePath(text.wrappedValue, for: kind)
                    app.appendLog("已设置 \(kind.displayName) 路径：\(text.wrappedValue.isEmpty ? "使用内置版本" : text.wrappedValue)", level: .info)
                    Task { await app.refreshTools() }
                }
                .controlSize(.small)
            }
            Text(info?.isReady == true ? (info?.path ?? "") : (info?.note ?? "尚未探测"))
                .font(.system(size: 10))
                .foregroundStyle(Theme.tertiaryText)
                .lineLimit(2)
                .truncationMode(.middle)
        }
    }

    /// iOS 安装桥：系统框架，无需也无法手动指定路径。
    private func bridgeRow(_ kind: ToolKind) -> some View {
        let info = app.toolInfos[kind]
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                StatusDot(color: statusColor(info))
                Text(kind.displayName)
                    .font(.system(size: 12, weight: .medium))
                Text(info?.source.label ?? "未探测")
                    .font(.system(size: 10, weight: .medium))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(Color(nsColor: .textBackgroundColor).opacity(0.8),
                                in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                Spacer(minLength: 0)
                Text(info?.isReady == true ? "就绪" : "缺失")
                    .font(.system(size: 11))
                    .foregroundStyle(statusColor(info))
            }
            Text(info?.isReady == true
                 ? "系统框架：/System/Library/PrivateFrameworks/MobileDevice.framework（随 macOS 提供，无需 Xcode，无需配置）"
                 : (info?.note ?? "系统 MobileDevice 框架加载失败"))
                .font(.system(size: 10))
                .foregroundStyle(Theme.tertiaryText)
                .lineLimit(3)
                .truncationMode(.middle)
        }
    }

    private func chooseExecutable() -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.title = "选择可执行文件"
        panel.prompt = "选择"
        return panel.runModal() == .OK ? panel.url : nil
    }
}

// MARK: - 安装

private struct InstallSettingsTab: View {
    var app: AppState
    @ObservedObject var settings: AppSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Toggle(isOn: Binding(
                get: { settings.allowOverwrite },
                set: { settings.allowOverwrite = $0 }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("覆盖安装")
                        .font(.system(size: 12, weight: .medium))
                    Text("对应 hdc install -r / adb install -r；关闭后已安装同一包名将直接失败")
                        .font(.system(size: 10))
                        .foregroundStyle(Theme.secondaryText)
                }
            }
            .toggleStyle(.switch)

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("安装超时")
                        .font(.system(size: 12, weight: .medium))
                    Spacer(minLength: 0)
                    Text("\(Int(settings.installTimeout)) 秒")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(Theme.secondaryText)
                }
                Slider(value: Binding(
                    get: { settings.installTimeout },
                    set: { settings.installTimeout = $0 }
                ), in: 60...600, step: 10)
                Text("默认 180 秒。安装进程超时后会被强制终止并判定为失败。")
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.tertiaryText)
            }

            Divider()

            VStack(alignment: .leading, spacing: 4) {
                Text("设备扫描")
                    .font(.system(size: 12, weight: .medium))
                Text("界面每 5 秒做一次轻量刷新（只读设备列表，不重复读取型号详情），安装过程中暂停刷新。")
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)
        }
        .padding(16)
    }
}

// MARK: - 日志

private struct LogSettingsTab: View {
    var app: AppState
    @ObservedObject var settings: AppSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("日志保留行数")
                        .font(.system(size: 12, weight: .medium))
                    Spacer(minLength: 0)
                    Text("\(settings.logLimit) 行")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(Theme.secondaryText)
                }
                Slider(value: Binding(
                    get: { Double(settings.logLimit) },
                    set: { settings.logLimit = Int($0) }
                ), in: 200...10000, step: 200)
                Text("超出上限后自动丢弃最早的日志。")
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.tertiaryText)
            }

            HStack(spacing: 8) {
                Button("清空日志") {
                    app.clearLog()
                }
                Spacer(minLength: 0)
                Text("当前 \(app.log.entries.count) 行")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.secondaryText)
            }

            Spacer(minLength: 0)
        }
        .padding(16)
        .onChange(of: settings.logLimit) { _, newValue in
            app.log.limit = newValue
        }
    }
}
