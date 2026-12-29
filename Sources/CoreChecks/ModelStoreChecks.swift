import CryptoKit
import Foundation
import ProoflyCore

/// Stands in for llama-server: remembers what was started and asks nothing of the files.
private actor FakeServer: ModelServer {
    enum Fault { case none, doesNotStart, badAnswer, noAnswer, hangs }
    var loaded: [String] = []
    private let broken: String, fault: Fault
    /// What was in the folder at each start, to see that nothing is deleted too early.
    private(set) var present: [[String]] = []

    init(_ fault: Fault = .none, in broken: String = "new.gguf") { self.fault = fault; self.broken = broken }

    private struct Failure: Error {}
    var running: String? { loaded.last }

    func load(_ path: String) async throws {
        let url = URL(fileURLWithPath: path)
        loaded.append(url.lastPathComponent)
        present.append(files(url.deletingLastPathComponent()))
        if fault == .hangs { try await Task.sleep(for: .seconds(60)) }
        if fault == .doesNotStart, url.lastPathComponent == broken { throw Failure() }
    }

    func answers() async throws -> Bool {
        if running == broken, fault == .noAnswer { throw Failure() }
        return running != broken || fault != .badAnswer
    }
}

private func files(_ folder: URL) -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted() }

/// Changing from an earlier standard model to the current one, with small files and a local server.
func checkModelStore() async throws {
    let manager = FileManager.default
    let root = manager.temporaryDirectory.appending(path: "proofly-models-\(UUID().uuidString)")
    let suite = "local.proofly.checks.\(UUID().uuidString)"
    let settings = UserDefaults(suiteName: suite)!
    defer {
        try? manager.removeItem(at: root)
        settings.removePersistentDomain(forName: suite)
    }
    let body = Data((0..<1_000_000).map { UInt8(truncatingIfNeeded: $0 &* 17 ^ ($0 >> 7)) }), old = Data("old model".utf8)
    let server = try await TestServer(body: body)
    let digest = SHA256.hash(data: body).map { String(format: "%02x", $0) }.joined()

    /// A folder with the earlier model and a file that is not ours, and settings as after an update.
    func folder(_ name: String, new: Data? = nil, earlier: Bool = true) throws -> URL {
        for key in ["modelPath", "failedModel", "provenModel"] { settings.removeObject(forKey: key) }
        server.mode = .ranges
        let folder = root.appending(path: name)
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("other".utf8).write(to: folder.appending(path: "other.gguf"))
        if earlier { try old.write(to: folder.appending(path: "old.gguf")) }
        if let new { try new.write(to: folder.appending(path: "new.gguf")) }
        return folder
    }
    func store(_ folder: URL, sha256: String = digest, earlier: [String] = ["old.gguf"], version: String = "1") -> ModelStore {
        let file = ModelFile(name: "new.gguf", url: server.url, size: Int64(body.count), sha256: sha256)
        return ModelStore(folder: folder, standard: file, earlier: earlier, settings: settings, version: version)
    }
    func update(_ store: ModelStore, _ fake: FakeServer, mayDownload: Bool = true, freeSpace: Int64? = nil) async -> (inUse: Bool, error: Error?) {
        do {
            return (try await store.update(mayDownload: mayDownload, freeSpace: { try freeSpace ?? ModelDownloader.freeSpace(at: $0) },
                                           progress: { _ in }, change: { try await $0.prove(on: fake) }), nil)
        } catch { return (false, error) }
    }
    /// The earlier model is in use and intact, and nothing else ran.
    func keepsEarlier(_ store: ModelStore) -> Bool {
        store.hasModel && store.usesEarlier && store.path.hasSuffix("/old.gguf")
            && (try? Data(contentsOf: store.folder.appending(path: "old.gguf"))) == old
    }

    // This version pins the same model as before, so nothing changes.
    var place = try folder("same", earlier: false)
    try old.write(to: place.appending(path: ModelFile.standard.name))
    let same = ModelStore(folder: place, settings: settings, version: "1")
    check("model change: nothing to change in this version", ModelStore.earlierNames == ["Qwen3.5-4B-Q4_K_M.gguf"] && ModelFile.standard.name == "Qwen3.5-4B-Q4_K_M.gguf"
        && same.hasModel && !same.usesEarlier && !same.isDownloaded && same.path == place.appending(path: ModelFile.standard.name).path)

    // A new user.
    place = try folder("new-user", earlier: false)
    var models = store(place), fake = FakeServer()
    check("model change: a new user has no model yet", !models.hasModel && !models.usesEarlier)
    var count = server.requests.count
    var result = await update(models, fake)
    var loaded = await fake.loaded
    check("model change: a new user downloads only the current model", result.inUse && server.requests.count == count + 1
        && files(place) == ["new.gguf", "other.gguf"] && models.path.hasSuffix("/new.gguf") && loaded.isEmpty)

    // Refused: nothing is downloaded or started without the user's consent.
    place = try folder("refused")
    models = store(place); fake = FakeServer(); count = server.requests.count
    check("model change: the earlier model is used until then", keepsEarlier(models) && !models.isDownloaded)
    result = await update(models, fake, mayDownload: false)
    loaded = await fake.loaded
    check("model change: a refused download changes nothing", !result.inUse && result.error == nil && server.requests.count == count
        && keepsEarlier(models) && loaded.isEmpty && files(place) == ["old.gguf", "other.gguf"])

    // During the download, paused, then finished.
    place = try folder("paused")
    server.mode = .stall
    models = store(place); fake = FakeServer()
    let download = Task { [models, fake] in await update(models, fake) }
    let deadline = Date().addingTimeInterval(30)
    while models.standard.partialSize(in: place) != Int64(body.count / 2), Date() < deadline { try await Task.sleep(for: .milliseconds(10)) }
    check("model change: the earlier model is used during the download", keepsEarlier(models) && files(place) == ["new.gguf.part", "old.gguf", "other.gguf"])
    download.cancel()
    result = await download.value
    loaded = await fake.loaded
    check("model change: a paused download keeps the earlier model", result.error is CancellationError && keepsEarlier(models) && loaded.isEmpty)
    server.mode = .ranges
    result = await update(models, fake)
    loaded = await fake.loaded
    let present = await fake.present
    check("model change: only the new file remains, and other files are untouched", result.inUse && files(place) == ["new.gguf", "other.gguf"]
        && (try? Data(contentsOf: place.appending(path: "other.gguf"))) == Data("other".utf8))
    check("model change: the earlier file stays until the new model has answered", loaded == ["new.gguf"] && present.first?.contains("old.gguf") == true)
    check("model change: the new model is used afterwards", models.hasModel && !models.usesEarlier && models.path.hasSuffix("/new.gguf"))

    // Failed downloads.
    for (name, mode, sha256, expected) in [("server error", TestServer.Mode.missing, digest, DownloadError.http(404)), ("wrong checksum", .ranges, "00", .wrongChecksum)] {
        place = try folder(name)
        server.mode = mode
        models = store(place, sha256: sha256); fake = FakeServer()
        result = await update(models, fake)
        loaded = await fake.loaded
        check("model change: \(name) keeps the earlier model", result.error as? DownloadError == expected && keepsEarlier(models) && loaded.isEmpty
            && files(place) == ["old.gguf", "other.gguf"])
    }

    // Both files must fit, so the earlier one is not counted as free space.
    place = try folder("space")
    models = store(place); fake = FakeServer(); count = server.requests.count
    let needed = Int64(body.count) + 500_000_000
    result = await update(models, fake, freeSpace: needed - 1)
    check("model change: too little space for both files keeps the earlier model", result.error as? DownloadError == .noSpace(needed: needed)
        && server.requests.count == count && keepsEarlier(models) && files(place) == ["old.gguf", "other.gguf"])
    result = await update(models, fake, freeSpace: needed)
    check("model change: enough space for both files is enough", result.inUse)

    // The new model does not work.
    for (name, fault) in [("does not start", FakeServer.Fault.doesNotStart), ("gives a bad answer", .badAnswer), ("does not answer", .noAnswer)] {
        place = try folder(name)
        models = store(place); fake = FakeServer(fault)
        result = await update(models, fake)
        loaded = await fake.loaded
        check("model change: goes back if the new model \(name)", result.error as? ModelChangeError == .newModelFailed && loaded == ["new.gguf", "old.gguf"]
            && keepsEarlier(models) && files(place) == ["new.gguf", "old.gguf", "other.gguf"])
    }
    check("model change: a failed model is not tried again by itself in the same version", models.hasFailed && !store(place, version: "2").hasFailed)
    count = server.requests.count
    result = await update(models, FakeServer())
    check("model change: trying again needs no second download", result.inUse && server.requests.count == count && files(place) == ["new.gguf", "other.gguf"])

    // Quitting. A new store stands for the next launch.
    place = try folder("quit")
    models = store(place); fake = FakeServer(.hangs)
    let change = Task { [models, fake] in await update(models, fake) }
    while await fake.loaded.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
    change.cancel()
    result = await change.value
    loaded = await fake.loaded
    models = store(place)
    check("model change: quitting while the new model starts keeps both files", result.error is CancellationError && loaded == ["new.gguf"]
        && files(place) == ["new.gguf", "old.gguf", "other.gguf"])
    check("model change: the next launch uses the earlier model and may try again", keepsEarlier(models) && models.isDownloaded && !models.hasFailed)
    count = server.requests.count
    result = await update(models, FakeServer(), mayDownload: false)
    check("model change: the next launch finishes the change without a download", result.inUse && server.requests.count == count
        && files(place) == ["new.gguf", "other.gguf"] && store(place).path.hasSuffix("/new.gguf"))
    place = try folder("damaged", new: Data(body.reversed()))
    models = store(place); fake = FakeServer()
    result = await update(models, fake, mayDownload: false)
    loaded = await fake.loaded
    check("model change: a new file with other contents is never tried", !result.inUse && loaded.isEmpty && keepsEarlier(models))

    // Deleting. The new model works in each of these cases, but the earlier name is not a plain file of ours.
    let elsewhere = root.appending(path: "elsewhere")
    try manager.createDirectory(at: elsewhere, withIntermediateDirectories: true)
    let precious = elsewhere.appending(path: "old.gguf")
    try old.write(to: precious)
    func isSafe() -> Bool { (try? Data(contentsOf: precious)) == old }

    place = try folder("link", new: body, earlier: false)
    try manager.createSymbolicLink(at: place.appending(path: "old.gguf"), withDestinationURL: precious)
    models = store(place)
    check("model change: a linked earlier model is used", keepsEarlier(models))
    result = await update(models, FakeServer())
    check("model change: a link and its target are not deleted", result.inUse && isSafe() && files(place) == ["new.gguf", "old.gguf", "other.gguf"])
    check("model change: a file that stays does not bring the earlier model back", !store(place).usesEarlier && store(place).path.hasSuffix("/new.gguf"))
    try manager.removeItem(at: place.appending(path: "new.gguf"))
    check("model change: but it is used if the new file is gone", keepsEarlier(store(place)))

    _ = try folder("linked-folder")
    try body.write(to: elsewhere.appending(path: "new.gguf"))
    place = root.appending(path: "linked")
    try manager.createSymbolicLink(at: place, withDestinationURL: elsewhere)
    result = await update(store(place), FakeServer())
    check("model change: nothing is deleted if the model folder is a link", result.inUse && isSafe())
    let inner = elsewhere.appending(path: "models")
    try manager.createDirectory(at: inner, withIntermediateDirectories: true)
    for (name, data) in [("old.gguf", old), ("new.gguf", body)] { try data.write(to: inner.appending(path: name)) }
    settings.removeObject(forKey: "provenModel")
    result = await update(store(place.appending(path: "models")), FakeServer())
    check("model change: nothing is deleted if a folder above it is a link", result.inUse && files(inner) == ["new.gguf", "old.gguf"])

    place = try folder("directory", new: body, earlier: false)
    let directory = place.appending(path: "old.gguf")
    try manager.createDirectory(at: directory, withIntermediateDirectories: true)
    try old.write(to: directory.appending(path: "keep"))
    try old.write(to: place.appending(path: "older.gguf"))
    models = store(place, earlier: ["old.gguf", "older.gguf"])
    check("model change: a folder is not a model", models.path.hasSuffix("/older.gguf"))
    result = await update(models, FakeServer())
    check("model change: a folder with an earlier name is not deleted", result.inUse && files(directory) == ["keep"]
        && files(place) == ["new.gguf", "old.gguf", "other.gguf"])

    place = try folder("outside", new: body)
    result = await update(store(place, earlier: ["../elsewhere/old.gguf", "old.gguf"]), FakeServer())
    check("model change: nothing outside the folder is deleted", result.inUse && isSafe() && files(place).contains("old.gguf") == false)

    // The user's own model, even if it is the earlier file itself.
    place = try folder("own", new: body)
    models = store(place)
    settings.set(place.appending(path: "old.gguf").path, forKey: "modelPath")
    fake = FakeServer()
    result = await update(models, fake)
    loaded = await fake.loaded
    check("model change: a model set with modelPath is not replaced", !models.usesEarlier && !models.isDownloaded && models.path.hasSuffix("/old.gguf") && loaded.isEmpty)
    try await models.prove(on: FakeServer())
    check("model change: a model set with modelPath is not deleted", files(place) == ["new.gguf", "old.gguf", "other.gguf"])
}
