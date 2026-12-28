import Foundation

enum Fmt {
    static let placeholder = "—"

    static func percent(_ v: Double) -> String {
        let clamped = clampPercent(v)
        return String(format: "%.0f%%", locale: Locale.posix, clamped.rounded())
    }

    static func percent1(_ v: Double) -> String {
        let clamped = clampPercent(v)
        return String(format: "%.1f%%", locale: Locale.posix, clamped)
    }

    static func rate(_ bytesPerSec: Double) -> String {
        let v = sanitize(bytesPerSec)
        if v >= 1_000_000 {
            let mb = v / 1_000_000.0
            if mb >= 99.95 {
                return String(format: "%.0f MB/s", locale: Locale.posix, mb.rounded())
            }
            return String(format: "%.1f MB/s", locale: Locale.posix, mb)
        } else if v >= 1_000 {
            let kb = v / 1_000.0
            if kb >= 99.95 {
                return String(format: "%.0f KB/s", locale: Locale.posix, kb.rounded())
            }
            return String(format: "%.1f KB/s", locale: Locale.posix, kb)
        } else {
            return String(format: "%.0f B/s", locale: Locale.posix, v.rounded())
        }
    }

    /// For the menu bar: whole KB, so background chatter doesn't redraw the
    /// item every second.
    static func compactRate(_ bytesPerSec: Double) -> String {
        let v = sanitize(bytesPerSec)
        return v < 999_500 ? String(format: "%.0f KB/s", locale: Locale.posix, v / 1_000) : rate(max(v, 1_000_000))
    }

    static func bytes(_ b: UInt64) -> String {
        let v = Double(b)
        if v >= 1_000_000_000 {
            return String(format: "%.1f GB", locale: Locale.posix, v / 1_000_000_000.0)
        } else if v >= 1_000_000 {
            return String(format: "%.0f MB", locale: Locale.posix, v / 1_000_000.0)
        } else {
            return String(format: "%.0f KB", locale: Locale.posix, (v / 1_000.0).rounded())
        }
    }

    static func gb(_ b: UInt64, decimals: Int = 1) -> String {
        let gbVal = Double(b) / 1_073_741_824.0
        let d = max(0, decimals)
        return String(format: "%.*f GB", locale: Locale.posix, d, gbVal)
    }

    static func gbNumber(_ b: UInt64, decimals: Int = 1) -> String {
        let gbVal = Double(b) / 1_073_741_824.0
        let d = max(0, decimals)
        return String(format: "%.*f", locale: Locale.posix, d, gbVal)
    }

    /// "1.3 KB/s" → ("1.3", "KB/s"), to set the unit smaller.
    static func split(_ text: String) -> (number: String, unit: String) {
        guard let space = text.firstIndex(of: " ") else { return (text, "") }
        return (String(text[..<space]), String(text[text.index(after: space)...]))
    }

    /// Whole numbers from 10 up; one decimal below, where it still says something.
    static func share(_ v: Double) -> String {
        let value = v.isFinite ? max(0, v) : 0
        return String(format: value >= 9.95 ? "%.0f%%" : "%.1f%%", locale: Locale.posix, value)
    }

    static func watts(_ v: Double) -> String {
        String(format: "%.1f W", locale: Locale.posix, sanitize(v))
    }

    static func ago(_ seconds: TimeInterval) -> String {
        let s = Int(max(0, seconds).rounded())
        return s == 0 ? "Now" : s < 60 ? "\(s) s ago" : "\(s / 60) min ago"
    }

    static func minutes(_ total: Int) -> String {
        if total >= 1_440 { return "\(total / 1_440) d \(total % 1_440 / 60) h" }
        return total < 60 ? "\(total) min" : total % 60 == 0 ? "\(total / 60) h" : "\(total / 60) h \(total % 60) min"
    }

    @MainActor private static let clockFormatter: DateFormatter = {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("jmm")
        return f
    }()

    @MainActor private static let secondsFormatter: DateFormatter = {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("jmmss")
        return f
    }()

    /// Time of day the way the user's region writes it.
    @MainActor static func clock(_ time: TimeInterval, seconds: Bool = false) -> String {
        (seconds ? secondsFormatter : clockFormatter).string(from: Date(timeIntervalSinceReferenceDate: time))
    }

    static func uptime(_ seconds: TimeInterval) -> String {
        let totalSeconds = Int(max(0, seconds.isFinite ? seconds : 0))
        let days = totalSeconds / 86_400
        let hours = (totalSeconds % 86_400) / 3_600
        let minutes = (totalSeconds % 3_600) / 60
        return "\(days)d \(hours)h \(minutes)m"
    }

    static func load(_ l: LoadAverage) -> String {
        let one = sanitize(l.one)
        let five = sanitize(l.five)
        let fifteen = sanitize(l.fifteen)
        return String(format: "%.2f, %.2f, %.2f", locale: Locale.posix, one, five, fifteen)
    }

    private static func sanitize(_ v: Double) -> Double {
        guard v.isFinite else { return 0 }
        return max(0, v)
    }

    private static func clampPercent(_ v: Double) -> Double {
        guard v.isFinite else { return 0 }
        return min(100, max(0, v))
    }
}

private extension Locale {
    static let posix = Locale(identifier: "en_US_POSIX")
}
