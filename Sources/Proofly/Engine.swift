import Foundation
import ProoflyCore

enum EngineError: LocalizedError {
    case noServer, noModel(String), didNotStart, badResponse
    var errorDescription: String? {
        switch self {
        case .noServer: return "The language engine is missing. Download or build Proofly again."
        case .noModel(let path): return "Model file not found: \(path)"
        case .didNotStart: return "The model did not start"
        case .badResponse: return "The model returned an invalid response"
        }
    }
}

/// Runs llama-server as a child process, reachable only from this Mac and only with a random key.
actor Engine: ModelServer {
    /// Where the standard model is downloaded to.
    static var modelFolder: URL {
        URL(fileURLWithPath: UserDefaults.standard.string(forKey: "modelFolder")
            ?? NSHomeDirectory() + "/Library/Application Support/Proofly/models")
    }

    static var store: ModelStore {
        ModelStore(folder: modelFolder, settings: .standard,
                   version: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "")
    }

    static var hasModel: Bool { store.hasModel }

    private var process: Process?
    private var starting: Task<Void, Error>?
    /// While another model is tried, checks wait here instead of failing.
    private var changing: Task<Void, Error>?
    private var requests = 0
    private var stops = 0
    private var base = URL(string: "http://127.0.0.1")!
    private let key = UUID().uuidString
    private let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 60
        config.connectionProxyDictionary = [:]
        return URLSession(configuration: config)
    }()

    func start() async throws {
        while let changing { _ = await changing.result }
        try Task.checkCancellation()
        if process?.isRunning == true, starting == nil { return }
        let task = starting ?? Task {
            defer { starting = nil }
            try await launch(Self.store.path)
        }
        starting = task
        try await task.value
        while let changing { _ = await changing.result }
    }

    func stop() {
        stops += 1
        changing?.cancel()
        terminate()
    }

    private func terminate() {
        process?.terminate()
        process = nil
    }

    // MARK: Changing the model

    /// Tries the new model after the running checks are done. Goes back to the earlier one if it does not work.
    func change(_ store: ModelStore) async throws {
        let before = stops
        while let starting { _ = await starting.result }
        guard stops == before else { throw CancellationError() }
        let task = Task {
            defer { changing = nil }
            while requests > 0 { try await Task.sleep(for: .milliseconds(50)) }
            try await store.prove(on: self)
        }
        changing = task
        try await task.value
    }

    func load(_ path: String) async throws {
        let old = process
        terminate()
        // Two models at a time may not fit in memory.
        for _ in 0..<50 where old?.isRunning == true { try await Task.sleep(for: .milliseconds(100)) }
        try await launch(path)
    }

    func answers() async throws -> Bool {
        try await ask("She go to school every day.", kind: .fix, language: .english) != nil
    }

    // MARK: Checking

    func check(_ text: String, kind: CheckKind, language: Language) async throws -> String? {
        try await start()
        requests += 1
        defer { requests -= 1 }
        try Task.checkCancellation()
        return try await ask(text, kind: kind, language: language)
    }

    private func ask(_ text: String, kind: CheckKind, language: Language) async throws -> String? {
        var messages = [["role": "system", "content": Prompts.system(kind, language: language)]]
        for example in Prompts.examples(kind, language: language) {
            messages.append(["role": "user", "content": Prompts.user(example.input)])
            messages.append(["role": "assistant", "content": example.output])
        }
        messages.append(["role": "user", "content": Prompts.user(text)])
        let body: [String: Any] = [
            "messages": messages,
            "temperature": 0,
            "max_tokens": text.utf8.count + 64,
            "cache_prompt": true,
            "chat_template_kwargs": ["enable_thinking": false],
        ]
        var request = URLRequest(url: base.appending(path: "v1/chat/completions"))
        request.httpMethod = "POST"
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await session.data(for: request)

        struct Reply: Decodable {
            struct Choice: Decodable {
                struct Message: Decodable { let content: String? }
                let message: Message
                let finish_reason: String?
            }
            let choices: [Choice]
        }
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let choice = try JSONDecoder().decode(Reply.self, from: data).choices.first
        else { throw EngineError.badResponse }
        guard choice.finish_reason == "stop", let content = choice.message.content else { return nil }
        return Prompts.accept(content, for: text, kind: kind)
    }

    private func launch(_ model: String) async throws {
        // The app carries its own copy. Homebrew's is for running without the app bundle, as in `swift run`.
        let candidates = [Bundle.main.bundlePath + "/Contents/Helpers/llama-server", "/opt/homebrew/bin/llama-server"]
        guard let server = candidates.first(where: FileManager.default.isExecutableFile) else { throw EngineError.noServer }
        guard FileManager.default.fileExists(atPath: model) else { throw EngineError.noModel(model) }

        let port = Self.freePort()
        base = URL(string: "http://127.0.0.1:\(port)")!
        // The shell stops the server if the app crashes, so no orphan keeps the memory.
        let script = """
        parent=$1; shift
        "$@" & child=$!
        trap 'kill $child; exit 0' TERM INT
        while kill -0 $parent 2>/dev/null && kill -0 $child 2>/dev/null; do sleep 1; done
        kill $child 2>/dev/null
        """
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", script, "proofly", "\(ProcessInfo.processInfo.processIdentifier)",
                             server, "-m", model, "--host", "127.0.0.1", "--port", "\(port)",
                             "-c", "8192", "-np", "2", "-ngl", "99", "--no-ui", "--offline",
                             "--reasoning", "off", "--sleep-idle-seconds", "300",
                             // Old prompts would otherwise take up to 8 GB. Each slot still reuses its own last prompt.
                             "--cache-ram", "0"]
        process.environment = ["LLAMA_API_KEY": key, "HOME": NSHomeDirectory(), "PATH": "/usr/bin:/bin"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try Task.checkCancellation()
        try process.run()
        self.process = process

        for _ in 0..<240 {
            guard process.isRunning else { break }
            if let (_, response) = try? await session.data(from: base.appending(path: "health")),
               (response as? HTTPURLResponse)?.statusCode == 200 { return }
            try await Task.sleep(for: .milliseconds(250))
        }
        terminate()
        throw EngineError.didNotStart
    }

    private static func freePort() -> UInt16 {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        defer { close(fd) }
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        var size = socklen_t(MemoryLayout<sockaddr_in>.size)
        withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                _ = bind(fd, $0, size)
                _ = getsockname(fd, $0, &size)
            }
        }
        return UInt16(bigEndian: address.sin_port)
    }
}
