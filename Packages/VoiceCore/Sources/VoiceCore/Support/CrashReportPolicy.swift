import Foundation

/// What a crash report may carry. Long free text could be transcript or dictation text, so it is
/// dropped whole rather than shortened.
public enum CrashReportPolicy {
    public static let maxTextLength = 200

    public static func keep(_ text: String?) -> String? {
        guard let text, text.count <= maxTextLength else {
            return nil
        }
        return text
    }
}
