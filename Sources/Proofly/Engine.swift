import Foundation
import LightweightCodeRequirements
import ProoflyCore

enum EngineError: LocalizedError {
    case noServer, changed, noModel(String), didNotStart, badResponse
    var errorDescription: String? {
        switch self {
        case .noServer: return "The language engine is missing. Download or build Proofly again."
        case .changed: return "Proofly was changed or is damaged. Quit and open it again. If that does not help, install it again."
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

    /// Read once, at launch, see main.swift.
    static let signature = Result { try AppSignature.ofRunningApp() }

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

    /// Returns once the server is gone and its memory is free. The server gets three seconds to stop by itself.
    func stop() async {
        guard let process else { return }
        self.process = nil
        process.terminate()
        for _ in 0..<60 where process.isRunning { try? await Task.sleep(for: .milliseconds(50)) }
        guard process.isRunning else { return }
        kill(process.processIdentifier, SIGKILL)
        for _ in 0..<20 where process.isRunning { try? await Task.sleep(for: .milliseconds(50)) }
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
        let app = Bundle.main.bundleURL, helper = "Contents/Helpers/llama-server"
        var server = app.appending(path: helper), isInApp = true
        #if DEBUG
        // `swift run` has no app around it and uses Homebrew's copy. Release builds, as from build.sh, do not have this.
        if app.path == Bundle.main.executableURL?.deletingLastPathComponent().path {
            (server, isInApp) = (URL(fileURLWithPath: "/opt/homebrew/bin/llama-server"), false)
        }
        #endif
        guard FileManager.default.isExecutableFile(atPath: server.path) else { throw EngineError.noServer }
        let model = Self.modelPath
        guard FileManager.default.fileExists(atPath: model) else { throw EngineError.noModel(model) }

        let port = Self.freePort()
        base = URL(string: "http://127.0.0.1:\(port)")!
        let process = Process()
        process.executableURL = server
        process.arguments = ["-m", model, "--host", "127.0.0.1", "--port", "\(port)",
                             "-c", "8192", "-np", "2", "-ngl", "99", "--no-ui", "--offline",
                             "--reasoning", "off", "--sleep-idle-seconds", "300",
                             // Old prompts would otherwise take up to 8 GB. Each slot still reuses its own last prompt.
                             "--cache-ram", "0"]
        process.environment = ["LLAMA_API_KEY": key, "HOME": NSHomeDirectory(), "PATH": "/usr/bin:/bin"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        // Last, so that the server starts right after the check. macOS then starts only the program that was checked.
        // Nothing here waits, so `stop()` cannot come in between.
        if isInApp {
            do { process.launchRequirement = try Self.signature.get().check(app, starting: helper) } catch { throw EngineError.changed }
        }
        try process.run()
        self.process = process
        do { try Self.stopWithApp(process) } catch { await stop(); throw error }

        for _ in 0..<240 {
            guard process.isRunning else { break }
            if let (_, response) = try? await session.data(from: base.appending(path: "health")),
               (response as? HTTPURLResponse)?.statusCode == 200 { return }
            try await Task.sleep(for: .milliseconds(250))
        }
        await stop()
        throw EngineError.didNotStart
    }

    /// A shell stops the server if the app crashes, so no orphan keeps the memory.
    private static func stopWithApp(_ server: Process) throws {
        let shell = Process()
        shell.executableURL = URL(fileURLWithPath: "/bin/sh")
        shell.arguments = ["-c", "while kill -0 $2; do kill -0 $1 || { kill $2; exit; }; sleep 1; done", "proofly",
                           "\(ProcessInfo.processInfo.processIdentifier)", "\(server.processIdentifier)"]
        shell.environment = ["PATH": "/usr/bin:/bin"]
        shell.standardOutput = FileHandle.nullDevice
        shell.standardError = FileHandle.nullDevice
        try shell.run()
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
