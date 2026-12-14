import SwiftUI
import AppKit

/// 底部日志控制台。
struct LogConsoleView: View {
    @EnvironmentObject private var app: AppState
    @State private var followTail = true

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            consoleBody
        }
        .background(Color(nsColor: .textBackgroundColor).opacity(0.25),
                    in: RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous)
                .stroke(Theme.border, lineWidth: 1)
        }
        .clipShape(RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous))
        .frame(minHeight: Theme.logMinHeight, idealHeight: 200)
    }

    private var header: some View {
        HStack(spacing: 8) {
            SectionLabel(text: "日志", trailing: "\(app.log.entries.count) 行")
            Spacer(minLength: 0)
            Toggle(isOn: $followTail) {
                Text("跟随")
                    .font(.system(size: 10))
            }
            .toggleStyle(.checkbox)
            .controlSize(.mini)

            Button {
                copyLog()
            } label: {
                Image(systemName: "doc.on.doc")
                    .font(.system(size: 10))
            }
            .buttonStyle(.borderless)
            .help("复制全部日志")

            Button {
                app.clearLog()
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 10))
            }
            .buttonStyle(.borderless)
            .help("清空日志")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
    }

    private var consoleBody: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: 1) {
                    if app.log.entries.isEmpty {
                        Text("暂无日志，载入安装包或执行安装后将在此显示过程输出。")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.tertiaryText)
                            .padding(.vertical, 4)
                    }
                    ForEach(app.log.entries) { entry in
                        entryRow(entry)
                    }
                    Color.clear.frame(height: 1).id(bottomAnchor)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .onChange(of: app.log.entries.count) { _, _ in
                guard followTail else { return }
                withAnimation(nil) {
                    proxy.scrollTo(bottomAnchor, anchor: .bottom)
                }
            }
        }
    }

    private var bottomAnchor: String { "log-bottom" }

    private func entryRow(_ entry: LogEntry) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Text(entry.formattedTime)
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(Theme.tertiaryText)
            Text(entry.text)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(Theme.color(for: entry.level))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }

    private func copyLog() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(app.log.plainText(), forType: .string)
        app.appendLog("日志已复制到剪贴板", level: .info)
    }
}
