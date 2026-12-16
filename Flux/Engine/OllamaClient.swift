import Foundation

enum JSONValue: Codable, Equatable, Sendable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case array([JSONValue])
    case object([String: JSONValue])
    case null

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(Double.self) { self = .number(v) }
        else if let v = try? c.decode(String.self) { self = .string(v) }
        else if let v = try? c.decode([JSONValue].self) { self = .array(v) }
        else { self = .object(try c.decode([String: JSONValue].self)) }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .string(let v): try c.encode(v)
        case .number(let v): try c.encode(v)
        case .bool(let v): try c.encode(v)
        case .array(let v): try c.encode(v)
        case .object(let v): try c.encode(v)
        case .null: try c.encodeNil()
        }
    }

    /// Small models send "3" where 3 was asked for, so every reader is lenient.
    var stringValue: String? {
        switch self {
        case .string(let v): v
        case .number(let v): v.isFinite && abs(v) < 1e15 && v == v.rounded() ? String(Int(v)) : String(v)
        case .bool(let v): String(v)
        default: nil
        }
    }

    var intValue: Int? {
        switch self {
        // A model can send any number; one too large for Int must not crash the app.
        case .number(let v): v.isFinite && abs(v) < 1e9 ? Int(v) : nil
        case .string(let v): Int(v.trimmingCharacters(in: .whitespaces))
        default: nil
        }
    }

    var any: Any {
        switch self {
        case .string(let v): v
        case .number(let v): v
        case .bool(let v): v
        case .array(let v): v.map(\.any)
        case .object(let v): v.mapValues(\.any)
        case .null: NSNull()
        }
    }
}

struct ToolCall: Codable, Equatable, Sendable {
    struct Function: Codable, Equatable, Sendable {
        var name: String
        var arguments: [String: JSONValue]

        init(name: String, arguments: [String: JSONValue]) {
            self.name = name
            self.arguments = arguments
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            name = try c.decode(String.self, forKey: .name)
            arguments = (try? c.decode([String: JSONValue].self, forKey: .arguments)) ?? [:]
        }
    }
    var function: Function
}

struct ChatMessage: Codable, Equatable, Sendable {
    var role: String
    var content: String
    var images: [String]?
    var tool_calls: [ToolCall]?
    var tool_name: String?

    static func system(_ text: String) -> ChatMessage { .init(role: "system", content: text) }
    static func user(_ text: String, images: [String]? = nil) -> ChatMessage { .init(role: "user", content: text, images: images) }
    static func assistant(_ text: String, calls: [ToolCall]? = nil) -> ChatMessage {
        .init(role: "assistant", content: text, tool_calls: calls?.isEmpty == false ? calls : nil)
    }
    static func tool(_ name: String, _ text: String) -> ChatMessage { .init(role: "tool", content: text, tool_name: name) }
}

enum ChatEvent: Sendable {
    case content(String)
    case toolCalls([ToolCall])
    case done(promptTokens: Int, outputTokens: Int)
}

enum KeepAlive: Sendable {
    case forever
    case minutes(Int)
    case unload

    var json: Any {
        switch self {
        case .forever: -1
        case .minutes(let m): "\(max(1, m))m"
        case .unload: 0
        }
    }
}

enum OllamaError: LocalizedError {
    case offline
    case http(Int, String)

    var errorDescription: String? {
        switch self {
        case .offline: "Ollama is not running."
        case .http(let code, let body): "Ollama answered \(code): \(body.prefix(200))"
        }
    }
}

struct OllamaClient: Sendable {
    var base = URL(string: "http://127.0.0.1:11434")!

    struct LoadedModel: Sendable {
        let name: String
        let bytes: Int64
    }

    func isUp() async -> Bool {
        var request = URLRequest(url: base.appendingPathComponent("api/version"))
        request.timeoutInterval = 2
        guard let (_, response) = try? await URLSession.shared.data(for: request) else { return false }
        return (response as? HTTPURLResponse)?.statusCode == 200
    }

    func installedModels() async -> [String] {
        guard let (data, _) = try? await URLSession.shared.data(from: base.appendingPathComponent("api/tags")),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let models = root["models"] as? [[String: Any]] else { return [] }
        return models.compactMap { $0["name"] as? String }
    }

    func loadedModels() async -> [LoadedModel] {
        guard let (data, _) = try? await URLSession.shared.data(from: base.appendingPathComponent("api/ps")),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let models = root["models"] as? [[String: Any]] else { return [] }
        return models.compactMap { m in
            guard let name = m["name"] as? String else { return nil }
            return LoadedModel(name: name, bytes: (m["size"] as? NSNumber)?.int64Value ?? 0)
        }
    }

    /// Loads the model into memory without generating. The context size must match later chats or Ollama reloads it.
    func preload(model: String, keepAlive: KeepAlive, contextSize: Int) async throws {
        let body: [String: Any] = ["model": model, "keep_alive": keepAlive.json, "options": ["num_ctx": contextSize]]
        _ = try await post("api/generate", body, timeout: 180)
    }

    func unload(model: String) async {
        _ = try? await post("api/generate", ["model": model, "keep_alive": 0], timeout: 20)
    }

    func chat(
        model: String,
        messages: [ChatMessage],
        tools: [[String: Any]],
        think: JSONValue,
        keepAlive: KeepAlive,
        contextSize: Int,
        temperature: Double = 0,
        maxTokens: Int? = nil
    ) -> AsyncThrowingStream<ChatEvent, Error> {
        let encodedMessages = (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(messages))) ?? []
        var body: [String: Any] = [
            "model": model,
            "messages": encodedMessages,
            "stream": true,
            "think": think.any,
            "keep_alive": keepAlive.json,
            "options": ["num_ctx": contextSize, "temperature": temperature],
        ]
        if !tools.isEmpty { body["tools"] = tools }
        if let maxTokens {
            var options = body["options"] as? [String: Any] ?? [:]
            options["num_predict"] = maxTokens
            body["options"] = options
        }
        let payload = try? JSONSerialization.data(withJSONObject: body)
        let url = base.appendingPathComponent("api/chat")

        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    var request = URLRequest(url: url)
                    request.httpMethod = "POST"
                    request.httpBody = payload
                    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                    request.timeoutInterval = 600
                    let (bytes, response) = try await URLSession.shared.bytes(for: request)
                    if let http = response as? HTTPURLResponse, http.statusCode != 200 {
                        var text = ""
                        for try await line in bytes.lines { text += line }
                        throw OllamaError.http(http.statusCode, text)
                    }
                    let decoder = JSONDecoder()
                    for try await line in bytes.lines {
                        guard let data = line.data(using: .utf8),
                              let chunk = try? decoder.decode(StreamChunk.self, from: data) else { continue }
                        if let error = chunk.error { throw OllamaError.http(500, error) }
                        if let text = chunk.message?.content, !text.isEmpty { continuation.yield(.content(text)) }
                        if let calls = chunk.message?.tool_calls, !calls.isEmpty { continuation.yield(.toolCalls(calls)) }
                        if chunk.done == true {
                            Trace.mark(String(format: "brain done: prompt %d tok in %.3fs (load %.3fs), output %d tok in %.3fs",
                                              chunk.prompt_eval_count ?? 0, Double(chunk.prompt_eval_duration ?? 0) / 1e9,
                                              Double(chunk.load_duration ?? 0) / 1e9, chunk.eval_count ?? 0, Double(chunk.eval_duration ?? 0) / 1e9))
                            continuation.yield(.done(promptTokens: chunk.prompt_eval_count ?? 0, outputTokens: chunk.eval_count ?? 0))
                        }
                    }
                    continuation.finish()
                } catch let error as URLError where error.code == .cannotConnectToHost {
                    continuation.finish(throwing: OllamaError.offline)
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private struct StreamChunk: Decodable {
        struct Message: Decodable {
            var content: String?
            var tool_calls: [ToolCall]?
        }
        var message: Message?
        var done: Bool?
        var error: String?
        var prompt_eval_count: Int?
        var eval_count: Int?
        var prompt_eval_duration: Int?
        var eval_duration: Int?
        var load_duration: Int?
    }

    private func post(_ path: String, _ body: [String: Any], timeout: TimeInterval) async throws -> Data {
        var request = URLRequest(url: base.appendingPathComponent(path))
        request.httpMethod = "POST"
        request.httpBody = try JSONSerialization.data(withJSONObject: body.merging(["stream": false]) { a, _ in a })
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = timeout
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            if let http = response as? HTTPURLResponse, http.statusCode != 200 {
                throw OllamaError.http(http.statusCode, String(decoding: data, as: UTF8.self))
            }
            return data
        } catch let error as URLError where error.code == .cannotConnectToHost {
            throw OllamaError.offline
        }
    }
}
