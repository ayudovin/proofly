import Foundation
import Network

/// A tiny local HTTP server for download checks.
final class TestServer: @unchecked Sendable {
    /// `cutShort` closes the connection right after sending half, `stall` sends half and waits for `cut()`.
    enum Mode { case ranges, noRanges, cutShort, stall, missing }
    var mode = Mode.ranges
    private(set) var requests: [String] = []
    private let body: Data
    private let listener: NWListener
    private let queue = DispatchQueue(label: "test-server")
    private var stalled: [NWConnection] = []
    var url: URL { URL(string: "http://127.0.0.1:\(listener.port!.rawValue)/model")! }

    init(body: Data) async throws {
        self.body = body
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [weak self] in self?.serve($0) }
        await withCheckedContinuation { ready in
            listener.stateUpdateHandler = { if case .ready = $0 { ready.resume() } }
            listener.start(queue: queue)
        }
    }

    /// Breaks the stalled connections.
    func cut() {
        queue.sync {
            stalled.forEach(close)
            stalled = []
        }
    }

    private func close(_ connection: NWConnection) {
        connection.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in connection.cancel() })
    }

    private func serve(_ connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [self] data, _, _, _ in
            let request = String(decoding: data ?? Data(), as: UTF8.self)
            requests.append(request)
            var status = "200 OK", extra = "", content = body
            if mode == .missing { status = "404 Not Found"; content = Data() }
            if mode != .noRanges, mode != .missing, let match = request.firstMatch(of: #/(?i)range: bytes=(\d+)-/#), let start = Int(match.1) {
                status = "206 Partial Content"
                extra = "Content-Range: bytes \(start)-\(body.count - 1)/\(body.count)\r\n"
                content = body.dropFirst(start)
            }
            let head = "HTTP/1.1 \(status)\r\nContent-Length: \(content.count)\r\n\(extra)Connection: close\r\n\r\n"
            let partial = mode == .cutShort || mode == .stall
            if mode == .stall { stalled.append(connection) }
            let closes = mode != .stall
            let sent = partial ? content.prefix(content.count / 2) : content
            connection.send(content: Data(head.utf8) + sent, completion: .contentProcessed { [self] _ in
                if closes { close(connection) }
            })
        }
    }
}
