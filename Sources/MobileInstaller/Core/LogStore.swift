import Foundation
import Combine

/// 日志级别。
enum LogLevel: String, Sendable {
    case info
    case command
    case output
    case success
    case warning
    case error

    var symbolName: String {
        switch self {
        case .info: return "info.circle"
        case .command: return "terminal"
        case .output: return "text.alignleft"
        case .success: return "checkmark.circle"
        case .warning: return "exclamationmark.triangle"
        case .error: return "xmark.octagon"
        }
    }
}

/// 一条日志。
struct LogEntry: Identifiable, Hashable, Sendable {
    let id = UUID()
    var timestamp: Date
    var text: String
    var level: LogLevel

    var formattedTime: String {
        LogEntry.timeFormatter.string(from: timestamp)
    }

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss.SSS"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter
    }()
}

/// 日志缓冲，按设置保留固定条数。
@MainActor
final class LogStore: ObservableObject {
    @Published private(set) var entries: [LogEntry] = []
    var limit: Int = 2000

    func append(_ text: String, level: LogLevel = .info, at date: Date = Date()) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        entries.append(LogEntry(timestamp: date, text: trimmed, level: level))
        if entries.count > limit {
            entries.removeFirst(entries.count - limit)
        }
    }

    func clear() {
        entries.removeAll()
    }

    /// 纯文本导出（用于结果弹窗中的完整日志）。
    func plainText() -> String {
        entries.map { "[\($0.formattedTime)] \($0.text)" }.joined(separator: "\n")
    }
}
