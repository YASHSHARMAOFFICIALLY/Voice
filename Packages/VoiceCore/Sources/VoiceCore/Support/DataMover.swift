import Foundation

public enum DataMoveError: Error, Equatable, LocalizedError {
    case sameFolder
    case nestedFolders
    case destinationNotEmpty
    case verificationFailed(String)

    public var errorDescription: String? {
        switch self {
        case .sameFolder:
            "That is already the data folder."
        case .nestedFolders:
            "The new folder cannot be inside the current data folder, or contain it."
        case .destinationNotEmpty:
            "Choose an empty folder."
        case .verificationFailed(let reason):
            "The copy could not be verified: \(reason). Nothing was changed."
        }
    }
}

/// Moves the data folder: copy, verify, switch the root, then delete the old copy.
///
/// Until the switch the old folder is untouched and stays the active root, so a failure or a
/// crash part-way leaves the app exactly as it was.
public struct DataMover: Sendable {
    public typealias Copy = @Sendable (_ source: URL, _ destination: URL) throws -> Void

    private let copy: Copy

    public init(copy: @escaping Copy = { try FileManager.default.copyItem(at: $0, to: $1) }) {
        self.copy = copy
    }

    /// Returns the new paths. `progress` gets the fraction of bytes copied.
    @discardableResult
    public func move(
        from source: URL,
        to destination: URL,
        defaults: UserDefaults = .standard,
        progress: @Sendable (Double) -> Void = { _ in }
    ) throws -> AppPaths {
        let source = source.standardizedFileURL.resolvingSymlinksInPath()
        let destination = destination.standardizedFileURL.resolvingSymlinksInPath()
        try Self.validate(source: source, destination: destination)

        let files = FileManager.default
        let existed = files.fileExists(atPath: destination.path)
        let relativePaths = Self.relativeFiles(under: source)
        let totalBytes = max(1, DiskUsage.bytes(at: source))
        do {
            try files.createDirectory(at: destination, withIntermediateDirectories: true)
            var copied: Int64 = 0
            for path in relativePaths {
                let target = destination.appendingPathComponent(path)
                try files.createDirectory(
                    at: target.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                try copy(source.appendingPathComponent(path), target)
                let size = try? target.resourceValues(forKeys: [.fileSizeKey]).fileSize
                copied += Int64(size ?? 0)
                progress(min(1, Double(copied) / Double(totalBytes)))
            }
            try Self.verify(source: source, destination: destination)
        } catch {
            Self.removeCopy(at: destination, keepFolder: existed)
            throw error
        }

        // The switch. Everything before this line left the old root active.
        defaults.set(destination.path, forKey: SettingsKeys.dataRootPath)
        do {
            try files.removeItem(at: source)
        } catch {
            // The move itself worked; the old copy only wastes space.
            Log.storage.error("Old data folder not removed: \(error.localizedDescription, privacy: .public)")
        }
        return AppPaths(root: destination)
    }

    static func validate(source: URL, destination: URL) throws {
        let from = source.path.hasSuffix("/") ? source.path : source.path + "/"
        let target = destination.path.hasSuffix("/") ? destination.path : destination.path + "/"
        guard from != target else {
            throw DataMoveError.sameFolder
        }
        guard !target.hasPrefix(from), !from.hasPrefix(target) else {
            throw DataMoveError.nestedFolders
        }
        let contents = (try? FileManager.default.contentsOfDirectory(atPath: destination.path)) ?? []
        guard contents.allSatisfy({ $0 == ".DS_Store" }) else {
            throw DataMoveError.destinationNotEmpty
        }
    }

    static func verify(source: URL, destination: URL) throws {
        let counts = (DiskUsage.fileCount(at: source), DiskUsage.fileCount(at: destination))
        guard counts.0 == counts.1 else {
            throw DataMoveError.verificationFailed("\(counts.1) of \(counts.0) files were copied")
        }
        let bytes = (DiskUsage.bytes(at: source), DiskUsage.bytes(at: destination))
        guard bytes.0 == bytes.1 else {
            throw DataMoveError.verificationFailed("\(bytes.1) of \(bytes.0) bytes were copied")
        }
    }

    /// Paths of the regular files under `root`, relative to it.
    static func relativeFiles(under root: URL) -> [String] {
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey]
        ) else {
            return []
        }
        let prefix = root.resolvingSymlinksInPath().path + "/"
        var paths: [String] = []
        for case let file as URL in enumerator
        where (try? file.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true {
            let path = file.resolvingSymlinksInPath().path
            if path.hasPrefix(prefix) {
                paths.append(String(path.dropFirst(prefix.count)))
            }
        }
        return paths.sorted()
    }

    private static func removeCopy(at destination: URL, keepFolder: Bool) {
        let files = FileManager.default
        if keepFolder {
            for name in (try? files.contentsOfDirectory(atPath: destination.path)) ?? [] {
                try? files.removeItem(at: destination.appendingPathComponent(name))
            }
        } else {
            try? files.removeItem(at: destination)
        }
    }
}
