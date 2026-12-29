import Foundation

/// Runs one model at a time.
public protocol ModelServer: Sendable {
    /// Stops the model that runs now and starts this one.
    func load(_ path: String) async throws
    /// Whether the running model gives a usable answer.
    func answers() async throws -> Bool
}

public enum ModelChangeError: Error, Equatable { case newModelFailed }

/// Decides which model file to use, and changes from an earlier standard model to the current one.
///
/// The earlier model stays in use, and its file on disk, until the current one is verified, runs and has answered.
/// All of that is read from the disk, so a change that was interrupted at any point continues at the next launch.
public struct ModelStore: Sendable {
    /// Standard models of earlier versions, the newest first. Only files with these names are ever deleted.
    /// The current model may be on the list; it is skipped.
    public static let earlierNames = ["Qwen3.5-4B-Q4_K_M.gguf"]

    public let folder: URL
    public let standard: ModelFile
    private let earlier: [String]
    private nonisolated(unsafe) let settings: UserDefaults  // safe to use from any thread
    private let version: String

    /// - Parameter version: The app's version. A model that did not start is tried once more in another version.
    public init(folder: URL, standard: ModelFile = .standard, earlier: [String] = Self.earlierNames, settings: UserDefaults, version: String) {
        self.folder = folder
        self.standard = standard
        self.earlier = earlier.filter { $0 != standard.name }
        self.settings = settings
        self.version = version
    }

    /// The user's own model. It is never replaced or deleted.
    private var own: String? { settings.string(forKey: "modelPath") }
    private var standardPath: String { standard.location(in: folder).path }

    /// The model to run now.
    public var path: String { own ?? earlierInUse ?? standardPath }
    public var hasModel: Bool { Self.isFile(path) }
    public var usesEarlier: Bool { own == nil && earlierInUse != nil }
    /// Whether the current model's file is there, although an earlier one is still in use.
    public var isDownloaded: Bool { usesEarlier && Self.isFile(standardPath) }
    /// Whether this version already tried the current model without success.
    public var hasFailed: Bool { isDownloaded && settings.string(forKey: "failedModel") == failure }

    private var failure: String { "\(standard.sha256) \(version)" }

    private var earlierInUse: String? {
        // Set only if the earlier file could not be deleted.
        if settings.string(forKey: "provenModel") == standard.sha256, Self.isFile(standardPath) { return nil }
        return earlier.map { folder.appending(path: $0).path }.first(where: Self.isFile)
    }

    /// Gets the current model and, if an earlier one is in use, changes to it.
    /// - Parameters:
    ///   - mayDownload: Whether the user agreed to the download. Without it, only a file that is already there is used.
    ///   - change: Calls `prove(on:)` with the server.
    /// - Returns: Whether the current model is now in use.
    public func update(mayDownload: Bool, freeSpace: (URL) throws -> Int64? = ModelDownloader.freeSpace,
                       progress: @escaping @Sendable (DownloadProgress) -> Void,
                       change: (ModelStore) async throws -> Void) async throws -> Bool {
        var isThere = false
        if isDownloaded {
            progress(.verifying)
            isThere = try await ModelDownloader.isIntact(standard, in: folder)
        }
        if !isThere {
            guard mayDownload else { return false }
            try await ModelDownloader.download(standard, to: folder, freeSpace: freeSpace, progress: progress)
        }
        if usesEarlier { try await change(self) }
        return true
    }

    /// Starts the current model and deletes the earlier ones if it answers. Otherwise goes back to the earlier one.
    /// Cancelling leaves both files, so the next launch tries again.
    public func prove(on server: some ModelServer) async throws {
        let before = path
        do {
            try await server.load(standardPath)
            guard try await server.answers() else { throw ModelChangeError.newModelFailed }
            try Task.checkCancellation()
        } catch {
            if Task.isCancelled { throw CancellationError() }
            // If the earlier one does not start either, the new file is not to blame, so the next launch tries it again.
            if (try? await server.load(before)) != nil { settings.set(failure, forKey: "failedModel") }
            throw ModelChangeError.newModelFailed
        }
        settings.removeObject(forKey: "failedModel")
        removeEarlier()
        if usesEarlier { settings.set(standard.sha256, forKey: "provenModel") }
    }

    /// Deletes regular files on the list. Anything else with such a name stays: a folder, a link, or what is behind a link.
    private func removeEarlier() {
        guard own == nil else { return }
        // macOS itself links these two.
        let isSystemLink = folder.path.hasPrefix("/tmp/") || folder.path.hasPrefix("/var/")
        let directory = open((isSystemLink ? "/private" : "") + folder.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY)
        guard directory >= 0 else { return }
        defer { close(directory) }
        for name in earlier where !name.contains("/") {
            var info = stat()
            guard fstatat(directory, name, &info, AT_SYMLINK_NOFOLLOW) == 0, info.st_mode & S_IFMT == S_IFREG else { continue }
            unlinkat(directory, name, 0)
        }
    }

    private static func isFile(_ path: String) -> Bool {
        var isFolder: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isFolder) && !isFolder.boolValue
    }
}
