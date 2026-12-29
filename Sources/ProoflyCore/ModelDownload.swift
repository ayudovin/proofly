import CryptoKit
import Foundation

/// A model file with a fixed address, size and checksum.
public struct ModelFile: Sendable {
    public let name: String
    public let url: URL
    public let size: Int64
    public let sha256: String

    public init(name: String, url: URL, size: Int64, sha256: String) {
        self.name = name
        self.url = url
        self.size = size
        self.sha256 = sha256
    }

    /// Pinned to one revision, so the file cannot change under us.
    public static let standard = ModelFile(
        name: "Qwen3.5-4B-Q4_K_M.gguf",
        url: URL(string: "https://huggingface.co/unsloth/Qwen3.5-4B-GGUF/resolve/e87f176479d0855a907a41277aca2f8ee7a09523/Qwen3.5-4B-Q4_K_M.gguf")!,
        size: 2_740_937_888,
        sha256: "00fe7986ff5f6b463e62455821146049db6f9313603938a70800d1fb69ef11a4"
    )

    public func location(in folder: URL) -> URL { folder.appending(path: name) }
    func partial(in folder: URL) -> URL { folder.appending(path: name + ".part") }

    /// Bytes already on disk from an interrupted download.
    public func partialSize(in folder: URL) -> Int64 {
        let attributes = try? FileManager.default.attributesOfItem(atPath: partial(in: folder).path)
        return (attributes?[.size] as? NSNumber)?.int64Value ?? 0
    }
}

public enum DownloadError: LocalizedError, Equatable {
    case noSpace(needed: Int64), http(Int), incomplete, wrongChecksum

    public var errorDescription: String? {
        switch self {
        case .noSpace(let needed): return "Not enough disk space. Free up \(needed.formatted(.byteCount(style: .file))) and try again."
        case .http(let code): return "The download server returned an error (\(code)). Try again later."
        case .incomplete: return "The download stopped early. Try again to continue."
        case .wrongChecksum: return "The downloaded file was damaged and has been removed. Try again."
        }
    }
}

public enum DownloadProgress: Equatable, Sendable {
    case downloading(Int64), verifying
}

/// Downloads a model file. An interrupted download continues where it stopped, even after a restart.
public enum ModelDownloader {
    public static func freeSpace(at folder: URL) throws -> Int64? {
        try folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage
    }

    /// An earlier model stays on disk until this one works, so the free space must be enough without deleting anything.
    public static func download(_ file: ModelFile, to folder: URL, freeSpace: (URL) throws -> Int64? = Self.freeSpace,
                                progress: @escaping @Sendable (DownloadProgress) -> Void) async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let partial = file.partial(in: folder)
        if file.partialSize(in: folder) > file.size { try FileManager.default.removeItem(at: partial) }

        let offset = file.partialSize(in: folder)
        if offset < file.size {
            let needed = file.size - offset + 500_000_000
            if let free = try freeSpace(folder), free < needed { throw DownloadError.noSpace(needed: needed) }
            try await Transfer(file: file, partial: partial, offset: offset, progress: progress).run()
        }
        guard file.partialSize(in: folder) == file.size else { throw DownloadError.incomplete }

        progress(.verifying)
        guard try await checksum(of: partial) == file.sha256 else {
            try? FileManager.default.removeItem(at: partial)
            throw DownloadError.wrongChecksum
        }
        let destination = file.location(in: folder)
        if FileManager.default.fileExists(atPath: destination.path) { try FileManager.default.removeItem(at: destination) }
        try FileManager.default.moveItem(at: partial, to: destination)
    }

    /// Whether the finished file is there and has the right contents.
    static func isIntact(_ file: ModelFile, in folder: URL) async throws -> Bool {
        let location = file.location(in: folder)
        let size = try? FileManager.default.attributesOfItem(atPath: location.resolvingSymlinksInPath().path)[.size] as? NSNumber
        guard size?.int64Value == file.size else { return false }
        return try await checksum(of: location) == file.sha256
    }

    private static func checksum(of url: URL) async throws -> String {
        let task = Task.detached {
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            var hash = SHA256()
            while try autoreleasepool(invoking: {
                guard let data = try handle.read(upToCount: 8 << 20), !data.isEmpty else { return false }
                hash.update(data: data)
                return true
            }) { try Task.checkCancellation() }
            return hash.finalize().map { String(format: "%02x", $0) }.joined()
        }
        return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
    }
}

/// One HTTP request that appends to the partial file. State is touched on the session's serial queue only.
private final class Transfer: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let file: ModelFile
    private let partial: URL
    private let progress: @Sendable (DownloadProgress) -> Void
    private var offset: Int64
    private var handle: FileHandle?
    private var failure: Error?
    private var reported = Date.distantPast
    private var continuation: CheckedContinuation<Void, Error>?

    init(file: ModelFile, partial: URL, offset: Int64, progress: @escaping @Sendable (DownloadProgress) -> Void) {
        self.file = file
        self.partial = partial
        self.offset = offset
        self.progress = progress
    }

    func run() async throws {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 60
        let session = URLSession(configuration: config, delegate: self, delegateQueue: queue)
        defer { session.finishTasksAndInvalidate() }

        var request = URLRequest(url: file.url)
        if offset > 0 { request.setValue("bytes=\(offset)-", forHTTPHeaderField: "Range") }
        let task = session.dataTask(with: request)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                queue.addOperation {
                    self.continuation = continuation
                    task.resume()
                }
            }
        } onCancel: { task.cancel() }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        do {
            let http = response as? HTTPURLResponse
            let status = http?.statusCode ?? 0
            let range = http?.value(forHTTPHeaderField: "Content-Range") ?? ""
            let resumed = status == 206 && range.hasPrefix("bytes \(offset)-")
            guard status == 200 || resumed else { throw DownloadError.http(status) }

            if !FileManager.default.fileExists(atPath: partial.path) { FileManager.default.createFile(atPath: partial.path, contents: nil) }
            let handle = try FileHandle(forWritingTo: partial)
            self.handle = handle
            if resumed { try handle.seekToEnd() } else { try handle.truncate(atOffset: 0); offset = 0 }
            progress(.downloading(offset))
            completionHandler(.allow)
        } catch {
            failure = error
            completionHandler(.cancel)
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard failure == nil else { return }
        do {
            try handle?.write(contentsOf: data)
            offset += Int64(data.count)
            if offset > file.size { throw DownloadError.wrongChecksum }
            if Date().timeIntervalSince(reported) > 0.2 {
                reported = Date()
                progress(.downloading(offset))
            }
        } catch {
            failure = error
            dataTask.cancel()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        try? handle?.close()
        if failure as? DownloadError == .wrongChecksum { try? FileManager.default.removeItem(at: partial) }
        if let failure { continuation?.resume(throwing: failure) }
        else if let error { continuation?.resume(throwing: (error as? URLError)?.code == .cancelled ? CancellationError() : error) }
        else { continuation?.resume() }
        continuation = nil
    }
}
