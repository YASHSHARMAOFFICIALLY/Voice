import Foundation

/// Where Voice keeps its files. The database stores paths relative to `root`, so the folder can move.
public struct AppPaths: Equatable, Sendable {
    public static let rootDefaultsKey = SettingsKeys.dataRootPath

    public let root: URL

    public init(root: URL) {
        self.root = root.standardizedFileURL
    }

    /// The user's chosen data folder, or `~/Library/Application Support/Voice`.
    public static func current(defaults: UserDefaults = .standard) -> AppPaths {
        if let custom = defaults.string(forKey: rootDefaultsKey), !custom.isEmpty {
            return AppPaths(root: URL(fileURLWithPath: custom, isDirectory: true))
        }
        return AppPaths(root: defaultRoot)
    }

    public static var defaultRoot: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return support.appendingPathComponent("Voice", isDirectory: true)
    }

    public var databaseURL: URL {
        root.appendingPathComponent("voice.sqlite")
    }

    public var recordingsRoot: URL {
        root.appendingPathComponent("Recordings", isDirectory: true)
    }

    public var modelsDir: URL {
        root.appendingPathComponent("Models", isDirectory: true)
    }

    public var whisperModelsDir: URL {
        modelsDir.appendingPathComponent("whisper", isDirectory: true)
    }

    public var llmModelsDir: URL {
        modelsDir.appendingPathComponent("llm", isDirectory: true)
    }

    public func recordingsDir(_ meetingID: String) -> URL {
        recordingsRoot.appendingPathComponent(meetingID, isDirectory: true)
    }

    /// Creates the directory if needed and returns it.
    @discardableResult
    public func ensure(_ directory: URL) throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    /// The path of `url` relative to the root, or nil when `url` is outside the root.
    public func relative(_ url: URL) -> String? {
        let rootParts = root.pathComponents
        let parts = url.standardizedFileURL.pathComponents
        guard parts.count > rootParts.count, Array(parts.prefix(rootParts.count)) == rootParts else {
            return nil
        }
        return parts.dropFirst(rootParts.count).joined(separator: "/")
    }

    public func absolute(_ relativePath: String) -> URL {
        root.appendingPathComponent(relativePath).standardizedFileURL
    }
}
