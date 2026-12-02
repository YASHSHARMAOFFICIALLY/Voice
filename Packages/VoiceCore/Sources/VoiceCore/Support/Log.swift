import Foundation
import os

/// Shared loggers, one per area. The subsystem is the app's bundle ID.
///
/// Never log transcript or dictation text at `.info` or above. When such text must be logged for
/// debugging, mark it `privacy: .private`.
public enum Log {
    public static let fallbackSubsystem = "com.example.voice"

    public static var subsystem: String {
        Bundle.main.bundleIdentifier ?? fallbackSubsystem
    }

    public static let app = make("app")
    public static let audio = make("audio")
    public static let transcription = make("transcription")
    public static let notes = make("notes")
    public static let dictation = make("dictation")
    public static let storage = make("storage")
    public static let licensing = make("licensing")

    public static let categories = [
        "app", "audio", "transcription", "notes", "dictation", "storage", "licensing"
    ]

    private static func make(_ category: String) -> Logger {
        Logger(subsystem: subsystem, category: category)
    }
}
