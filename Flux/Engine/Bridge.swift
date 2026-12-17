import Foundation
import Network

/// Lets Claude Code or Codex use Flux's own gated Mac tools. The app runs a tiny local server;
/// `Flux --mcp-bridge` is the stdio MCP server those CLIs launch, and it forwards every tool call here,
/// so the spoken-confirmation gate applies to them exactly as it does to the fast brain.
@MainActor
final class BridgeServer {
    private var listener: NWListener?
    let token = UUID().uuidString + UUID().uuidString
    private let toolbox: Toolbox

    /// Tool calls are refused unless a delegation is in progress.
    private(set) var launchID = UUID().uuidString
    var answersOnly = false
    var isOpen = false {
        didSet {
            if isOpen {
                attemptedAction = false
                turn = Diagnostics.turn
            } else if oldValue {
                // This is an operation identifier, not an authentication secret. A retired
                // MCP worker must never acquire tools again by reading the new config.
                launchID = UUID().uuidString
                for call in calls.values { call.cancel() }
            }
        }
    }

    func permitsTool(launch: String?) -> Bool {
        isOpen && !answersOnly && launch == launchID
    }
    private(set) var attemptedAction = false
    /// Calls arrive over a socket, outside the task of the turn they belong to.
    private var turn = 0
    var onCall: (String, [String: JSONValue]) -> Void = { _, _ in }
    var onDeclined: () -> Void = {}
    private var calls: [UUID: Task<Data, Never>] = [:]

    /// Ends a job's access at once: no new tool call is accepted, and the ones still running
    /// see a cancelled task, so they neither act nor ask the user anything.
    func shut() {
        isOpen = false
        for call in calls.values { call.cancel() }
    }

    nonisolated static var configURL: URL { Paths.supportDirectory.appendingPathComponent("bridge.json") }

    init(toolbox: Toolbox) {
        self.toolbox = toolbox
    }

    func start() {
        guard listener == nil else { return }
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: .any)
        guard let listener = try? NWListener(using: parameters) else { return }
        self.listener = listener
        listener.newConnectionHandler = { [weak self] connection in
            connection.start(queue: .global())
            Self.receive(on: connection, buffer: Data()) { [weak self] request in
                Task { @MainActor in
                    guard let self else {
                        connection.send(content: Self.http(503, ["error": "closed"]), completion: .contentProcessed { _ in connection.cancel() })
                        return
                    }
                    let id = UUID()
                    let work = Task { @MainActor in await self.handle(request) }
                    self.calls[id] = work
                    let response = await work.value
                    self.calls[id] = nil
                    connection.send(content: response, completion: .contentProcessed { _ in connection.cancel() })
                }
            }
        }
        listener.stateUpdateHandler = { [weak self] state in
            guard case .ready = state, let port = listener.port?.rawValue else { return }
            Task { @MainActor in self?.writeConfig(port: Int(port)) }
        }
        listener.start(queue: .global())
    }

    private func writeConfig(port: Int) {
        let config: [String: Any] = ["port": port, "token": token]
        guard let data = try? JSONSerialization.data(withJSONObject: config) else { return }
        let url = Self.configURL
        try? data.write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    struct Request {
        var method = ""
        var path = ""
        var headers: [String: String] = [:]
        var body = Data()
    }

    private nonisolated static func receive(on connection: NWConnection, buffer: Data, completion: @escaping @Sendable (Request) -> Void) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { data, _, isComplete, error in
            var buffer = buffer
            if let data { buffer.append(data) }
            if let request = parse(buffer) {
                completion(request)
            } else if isComplete || error != nil || buffer.count > 8 << 20 {
                connection.cancel()
            } else {
                receive(on: connection, buffer: buffer, completion: completion)
            }
        }
    }

    private nonisolated static func parse(_ data: Data) -> Request? {
        guard let headerEnd = data.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let head = String(decoding: data[..<headerEnd.lowerBound], as: UTF8.self)
        var lines = head.components(separatedBy: "\r\n")
        let start = lines.removeFirst().split(separator: " ")
        guard start.count >= 2 else { return nil }
        var request = Request(method: String(start[0]), path: String(start[1]))
        for line in lines {
            guard let colon = line.firstIndex(of: ":") else { continue }
            request.headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        let length = Int(request.headers["content-length"] ?? "0") ?? 0
        let bodyStart = headerEnd.upperBound
        // A negative or absurd length is treated as an empty body, never used to slice the data.
        guard (0...(8 << 20)).contains(length) else { return request }
        guard data.count - bodyStart >= length else { return nil }
        request.body = data.subdata(in: bodyStart..<(bodyStart + length))
        return request
    }

    func handle(_ request: Request) async -> Data {
        guard request.headers["x-flux-token"] == token else { return Self.http(401, ["error": "unauthorized"]) }
        switch (request.method, request.path) {
        case ("GET", "/tools"):
            let tools = Toolbox.specs.map { spec -> [String: Any] in
                let function = spec.schema["function"] as? [String: Any] ?? [:]
                return ["name": spec.name, "description": spec.description, "inputSchema": function["parameters"] ?? [:]]
            }
            return Self.http(200, ["tools": tools])
        case ("POST", "/call"):
            guard permitsTool(launch: request.headers["x-flux-launch"]), !Task.isCancelled else {
                return Self.http(403, ["error": "This turn cannot operate the Mac."])
            }
            guard let call = try? JSONDecoder().decode(ToolCall.Function.self, from: request.body),
                  Toolbox.specs.contains(where: { $0.name == call.name }) else {
                return Self.http(400, ["error": "unknown tool"])
            }
            if !Toolbox.harmless.contains(call.name) { attemptedAction = true }
            let outcome = await Diagnostics.$turn.withValue(turn) {
                onCall(call.name, call.arguments)
                return await toolbox.execute(call.name, call.arguments)
            }
            if outcome.declined {
                if let added = outcome.addition { toolbox.putBack(added) }
                // A no ends the job here. The bridge closes, and the runner stops the CLI.
                isOpen = false
                onDeclined()
                return Self.http(200, ["text": "The user said no. The job is stopped; do nothing else."])
            }
            var payload: [String: Any] = ["text": outcome.text, "isError": Toolbox.isFailure(outcome.text)]
            if let image = outcome.imageBase64 { payload["image"] = image }
            let added = [outcome.addition.map(toolbox.told), outcome.aside].compactMap { $0 }
            if !added.isEmpty { payload["addition"] = added.joined(separator: "\n") }
            return Self.http(200, payload)
        default:
            return Self.http(404, ["error": "not found"])
        }
    }

    private nonisolated static func http(_ status: Int, _ object: [String: Any]) -> Data {
        let body = (try? JSONSerialization.data(withJSONObject: object)) ?? Data("{}".utf8)
        var data = Data("HTTP/1.1 \(status) OK\r\nContent-Type: application/json\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n".utf8)
        data.append(body)
        return data
    }
}

/// The process Claude Code or Codex starts: speaks MCP on stdin/stdout and relays to the running app.
enum MCPBridge {
    static func run() -> Never {
        setvbuf(stdout, nil, _IOLBF, 0)
        while let line = readLine(strippingNewline: true) {
            guard let data = line.data(using: .utf8),
                  let message = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let method = message["method"] as? String else { continue }
            let id = message["id"]
            let params = message["params"] as? [String: Any] ?? [:]

            switch method {
            case "initialize":
                reply(id, result: [
                    "protocolVersion": params["protocolVersion"] as? String ?? "2024-11-05",
                    "capabilities": ["tools": [String: Any]()],
                    "serverInfo": ["name": "flux", "version": "1.0"],
                ])
            case "ping":
                reply(id, result: [String: Any]())
            case "tools/list":
                let tools = (request("GET", "/tools", body: nil)?["tools"] as? [[String: Any]]) ?? []
                reply(id, result: ["tools": tools])
            case "tools/call":
                let body: [String: Any] = ["name": params["name"] ?? "", "arguments": params["arguments"] ?? [String: Any]()]
                guard let answer = request("POST", "/call", body: body) else {
                    reply(id, result: ["content": [["type": "text", "text": "Flux is not running."]], "isError": true])
                    continue
                }
                if let error = answer["error"] as? String {
                    reply(id, result: ["content": [["type": "text", "text": error]], "isError": true])
                    continue
                }
                var content: [[String: Any]] = [["type": "text", "text": answer["text"] as? String ?? ""]]
                if let image = answer["image"] as? String {
                    content.append(["type": "image", "data": image, "mimeType": "image/png"])
                }
                if let added = answer["addition"] as? String { content.append(["type": "text", "text": added]) }
                reply(id, result: ["content": content, "isError": answer["isError"] as? Bool ?? true])
            default:
                if id != nil {
                    reply(id, error: ["code": -32601, "message": "Method not found: \(method)"])
                }
            }
        }
        exit(0)
    }

    private static func reply(_ id: Any?, result: [String: Any]? = nil, error: [String: Any]? = nil) {
        guard let id else { return }
        var message: [String: Any] = ["jsonrpc": "2.0", "id": id]
        if let result { message["result"] = result }
        if let error { message["error"] = error }
        guard let data = try? JSONSerialization.data(withJSONObject: message),
              let text = String(data: data, encoding: .utf8) else { return }
        print(text)
    }

    private static func request(_ method: String, _ path: String, body: [String: Any]?) -> [String: Any]? {
        // The app that launched the job says where its bridge file is; the default is the usual place.
        let arguments = CommandLine.arguments
        let given = arguments.firstIndex(of: "--bridge-config").flatMap { $0 + 1 < arguments.count ? arguments[$0 + 1] : nil }
        let configURL = given.map { URL(fileURLWithPath: $0) } ?? BridgeServer.configURL
        guard let data = try? Data(contentsOf: configURL),
              let config = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let port = config["port"] as? Int, let token = config["token"] as? String,
              let url = URL(string: "http://127.0.0.1:\(port)\(path)") else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 180
        request.setValue(token, forHTTPHeaderField: "x-flux-token")
        if let i = arguments.firstIndex(of: "--bridge-launch"), i+1 < arguments.count {
            request.setValue(arguments[i+1], forHTTPHeaderField: "x-flux-launch")
        }
        if let body {
            request.httpBody = try? JSONSerialization.data(withJSONObject: body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let semaphore = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var result: [String: Any]?
        URLSession.shared.dataTask(with: request) { data, _, _ in
            if let data { result = try? JSONSerialization.jsonObject(with: data) as? [String: Any] }
            semaphore.signal()
        }.resume()
        semaphore.wait()
        return result
    }
}
