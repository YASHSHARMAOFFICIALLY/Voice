import Foundation

/// Text shown for a meeting in the menu and the live notes panel.
public enum MeetingFormat {
    /// The default title of a new meeting, for example "Meeting 2 Dec 2026 at 3:04 PM".
    public static func defaultTitle(
        for date: Date,
        locale: Locale = .current,
        timeZone: TimeZone = .current
    ) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = timeZone
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return "Meeting \(formatter.string(from: date))"
    }

    /// Elapsed time as `m:ss`, or `h:mm:ss` from one hour.
    public static func elapsed(_ interval: TimeInterval) -> String {
        let total = max(0, Int(interval))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let seconds = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%d:%02d", minutes, seconds)
    }
}
