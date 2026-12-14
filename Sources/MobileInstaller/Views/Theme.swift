import SwiftUI
import AppKit

/// 统一配色与通用小组件，全部使用语义色以适配深浅色模式。
enum Theme {

    static let cornerRadius: CGFloat = 8
    static let sidebarWidth: CGFloat = 280
    static let sidebarCollapsedWidth: CGFloat = 64
    static let minWindowWidth: CGFloat = 960
    static let minWindowHeight: CGFloat = 620
    static let defaultWindowWidth: CGFloat = 1120
    static let defaultWindowHeight: CGFloat = 720
    static let dropZoneMinHeight: CGFloat = 160
    static let logMinHeight: CGFloat = 120

    static var panelBackground: Color { Color(nsColor: .controlBackgroundColor) }
    static var windowBackground: Color { Color(nsColor: .windowBackgroundColor) }
    static var border: Color { Color(nsColor: .separatorColor) }
    static var primaryText: Color { Color(nsColor: .labelColor) }
    static var secondaryText: Color { Color(nsColor: .secondaryLabelColor) }
    static var tertiaryText: Color { Color(nsColor: .tertiaryLabelColor) }

    static func color(for status: CheckStatus) -> Color {
        switch status {
        case .passed: return Color(nsColor: .systemGreen)
        case .warning: return Color(nsColor: .systemOrange)
        case .failed: return Color(nsColor: .systemRed)
        case .skipped: return Color(nsColor: .tertiaryLabelColor)
        }
    }

    static func color(for level: LogLevel) -> Color {
        switch level {
        case .info, .output: return Color(nsColor: .secondaryLabelColor)
        case .command: return Color(nsColor: .systemBlue)
        case .success: return Color(nsColor: .systemGreen)
        case .warning: return Color(nsColor: .systemOrange)
        case .error: return Color(nsColor: .systemRed)
        }
    }

    static func color(for state: DeviceConnectionState) -> Color {
        switch state {
        case .online: return Color(nsColor: .systemGreen)
        case .unauthorized: return Color(nsColor: .systemOrange)
        case .offline: return Color(nsColor: .systemRed)
        }
    }

    static func color(for phase: InstallPhase) -> Color {
        switch phase {
        case .idle: return Color(nsColor: .secondaryLabelColor)
        case .validating: return Color(nsColor: .systemBlue)
        case .installing: return Color(nsColor: .systemBlue)
        case .success: return Color(nsColor: .systemGreen)
        case .failed: return Color(nsColor: .systemRed)
        }
    }

    static func color(for kind: DeviceKind) -> Color {
        switch kind {
        case .harmony: return Color(nsColor: .systemIndigo)
        case .android: return Color(nsColor: .systemGreen)
        case .ios: return Color(nsColor: .secondaryLabelColor)
        }
    }
}

/// 状态圆点。
struct StatusDot: View {
    var color: Color
    var size: CGFloat = 8

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: size, height: size)
    }
}

/// 小号状态胶囊（文字 + 背景）。
struct StatusPill: View {
    var text: String
    var color: Color

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(color)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
    }
}

/// 分组标题。
struct SectionLabel: View {
    var text: String
    var trailing: String?

    var body: some View {
        HStack(spacing: 6) {
            Text(text)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.secondaryText)
            Spacer(minLength: 0)
            if let trailing {
                Text(trailing)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.tertiaryText)
            }
        }
        .textCase(.uppercase)
    }
}

/// 一行的键值展示。
struct KeyValueRow: View {
    var key: String
    var value: String
    var monospaced: Bool = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(key)
                .font(.system(size: 11))
                .foregroundStyle(Theme.tertiaryText)
                .frame(width: 62, alignment: .leading)
            Text(value)
                .font(.system(size: 12, design: monospaced ? .monospaced : .default))
                .foregroundStyle(Theme.primaryText)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
            Spacer(minLength: 0)
        }
    }
}
