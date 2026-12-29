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
actor Engine {
    /// Where the standard model is downloaded to.
    static var modelFolder: URL {
        URL(fileURLWithPath: UserDefaults.standard.string(forKey: "modelFolder")
            ?? NSHomeDirectory() + "/Library/Application Support/Proofly/models")
    }

    /// The user's own model, or the standard one.
    static var modelPath: String {
        UserDefaults.standard.string(forKey: "modelPath") ?? ModelFile.standard.location(in: modelFolder).path
    }

    static var hasModel: Bool { FileManager.default.fileExists(atPath: modelPath) }

    private var process: Process?
    private var quitting = false
    private var starting: Task<Void, Error>?
    private var base = URL(string: "http://127.0.0.1")!
    private let key = UUID().uuidString
    private let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 60
        config.connectionProxyDictionary = [:]
        return URLSession(configuration: config)
    }()

    func start() async throws {
        if process?.isRunning == true, starting == nil { return }
        if let starting { return try await starting.value }
        let task = Task { try await launch() }
        starting = task
        defer { starting = nil }
        try await task.value
    }

    /// Returns once the server is gone and its memory is free.
    func stop() async {
        guard let process else { return }
        self.process = nil
        process.terminate()
        for _ in 0..<100 where process.isRunning { try? await Task.sleep(for: .milliseconds(50)) }
    }

    /// Like `stop()`, but no waiting check can start the server again.
    func quit() async {
        quitting = true
        await stop()
    }

    func check(_ text: String, kind: CheckKind, language: Language) async throws -> String? {
        try await start()
        try Task.checkCancellation()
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

    private func launch() async throws {
        guard !quitting else { throw CancellationError() }
        // The app carries its own copy. Homebrew's is for running without the app bundle, as in `swift run`.
        let candidates = [Bundle.main.bundlePath + "/Contents/Helpers/llama-server", "/opt/homebrew/bin/llama-server"]
        guard let server = candidates.first(where: FileManager.default.isExecutableFile) else { throw EngineError.noServer }
        let model = Self.modelPath
        guard FileManager.default.fileExists(atPath: model) else { throw EngineError.noModel(model) }

        let port = Self.freePort()
        base = URL(string: "http://127.0.0.1:\(port)")!
        // The shell stops the server if the app crashes, so no orphan keeps the memory. It ends only after the server,
        // which gets three seconds to stop by itself. It waits for `sleep` in the background, because a signal would otherwise wait for it too.
        let script = """
        parent=$1; shift
        "$@" & child=$!
        finish() {
            trap '' TERM INT
            kill $child 2>/dev/null
            for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do kill -0 $child 2>/dev/null || exit 0; sleep 0.2; done
            kill -9 $child 2>/dev/null
            exit 0
        }
        trap finish TERM INT
        while kill -0 $parent 2>/dev/null && kill -0 $child 2>/dev/null; do sleep 1 & wait $!; done
        finish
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
        try process.run()
        self.process = process

        for _ in 0..<240 {
            guard process.isRunning else { break }
            if let (_, response) = try? await session.data(from: base.appending(path: "health")),
               (response as? HTTPURLResponse)?.statusCode == 200 { return }
            try await Task.sleep(for: .milliseconds(250))
        }
        await stop()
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
