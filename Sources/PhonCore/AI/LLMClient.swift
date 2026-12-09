import Foundation

public enum LLMClientError: Error, Equatable, Sendable {
    case invalidEndpoint
    case missingModel
    case httpStatus(Int, String)
    case invalidResponse
    case malformedToolArguments
    case toolLoopExceeded
}

public enum LLMClient {
    public static func buildRequest(config: LLMEndpointConfig, apiKey: String, messages: [LLMMessage],
                                    tools: [LLMToolDefinition]) throws -> URLRequest {
        guard let endpoint = try? config.resolvedEndpointURL() else { throw LLMClientError.invalidEndpoint }
        let model = config.modelName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !model.isEmpty else { throw LLMClientError.missingModel }

        var request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        var body: [String: JSONValue] = ["model": .string(model)]
        switch config.protocolType {
        case .openAICompatible:
            if !apiKey.isEmpty { request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization") }
            let instructions = messages.compactMap { if case .system(let text) = $0 { text } else { nil } }
            if !instructions.isEmpty { body["instructions"] = .string(instructions.joined(separator: "\n\n")) }
            body["input"] = .array(try openAIResponsesInput(messages))
            if !tools.isEmpty {
                body["tools"] = .array(tools.map { tool in
                    .object([
                        "type": .string("function"),
                        "name": .string(tool.name),
                        "description": .string(tool.description),
                        "parameters": tool.parameters,
                    ])
                })
            }
        case .claudeCompatible:
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            if !apiKey.isEmpty { request.setValue(apiKey, forHTTPHeaderField: "x-api-key") }
            let system = messages.compactMap { if case .system(let text) = $0 { text } else { nil } }
            if !system.isEmpty { body["system"] = .string(system.joined(separator: "\n\n")) }
            body["max_tokens"] = .int(2048)
            body["messages"] = .array(claudeMessages(messages))
            if !tools.isEmpty {
                body["tools"] = .array(tools.map { tool in
                    .object(["name": .string(tool.name), "description": .string(tool.description),
                             "input_schema": tool.parameters])
                })
            }
        }
        request.httpBody = try JSONEncoder().encode(body)
        return request
    }

    public static func parseResponse(protocolType: LLMProtocol, data: Data, statusCode: Int) throws -> LLMResponse {
        let decoder = JSONDecoder()
        let body = try? decoder.decode(JSONValue.self, from: data)
        guard (200..<300).contains(statusCode) else {
            let raw = String(decoding: data.prefix(1024), as: UTF8.self)
            let message = body?["error"]?["message"]?.stringValue ?? body?["error"]?.stringValue
                ?? body?["message"]?.stringValue ?? raw
            throw LLMClientError.httpStatus(statusCode, String(message.prefix(1024)))
        }
        guard let body else { throw LLMClientError.invalidResponse }
        switch protocolType {
        case .openAICompatible:
            let outputItems = body["output"]?.arrayValue
            let fallbackText = body["output_text"]?.stringValue
            guard outputItems != nil || fallbackText != nil else { throw LLMClientError.invalidResponse }

            var messageTexts: [String] = []
            var calls: [LLMToolCall] = []
            for item in outputItems ?? [] {
                switch item["type"]?.stringValue {
                case "message":
                    let content = item["content"]
                    if let plain = content?.stringValue {
                        messageTexts.append(plain)
                    } else if let parts = content?.arrayValue {
                        let combined = parts.compactMap { part -> String? in
                            switch part["type"]?.stringValue {
                            case "output_text", "text": part["text"]?.stringValue
                            case "refusal": part["refusal"]?.stringValue
                            default: nil
                            }
                        }.joined()
                        if !combined.isEmpty { messageTexts.append(combined) }
                    }
                case "function_call":
                    let callID = item["call_id"]?.stringValue ?? item["id"]?.stringValue
                    guard let id = callID, !id.isEmpty,
                          let name = item["name"]?.stringValue, !name.isEmpty else {
                        throw LLMClientError.invalidResponse
                    }
                    let arguments: JSONValue
                    if let raw = item["arguments"]?.stringValue {
                        guard let decoded = try? decoder.decode(JSONValue.self, from: Data(raw.utf8)),
                              decoded.objectValue != nil else { throw LLMClientError.malformedToolArguments }
                        arguments = decoded
                    } else if let object = item["arguments"], object.objectValue != nil {
                        arguments = object
                    } else {
                        throw LLMClientError.malformedToolArguments
                    }
                    calls.append(LLMToolCall(id: id, name: name, arguments: arguments))
                default:
                    break
                }
            }
            let text = messageTexts.isEmpty ? (fallbackText ?? "") : messageTexts.joined(separator: "\n\n")
            let stopReason = body["incomplete_details"]?["reason"]?.stringValue ?? body["status"]?.stringValue
            return LLMResponse(text: text, toolCalls: calls, stopReason: stopReason)
        case .claudeCompatible:
            guard let content = body["content"]?.arrayValue else { throw LLMClientError.invalidResponse }
            var text: [String] = []
            var calls: [LLMToolCall] = []
            for block in content {
                switch block["type"]?.stringValue {
                case "text":
                    guard let value = block["text"]?.stringValue else { throw LLMClientError.invalidResponse }
                    text.append(value)
                case "tool_use":
                    guard let id = block["id"]?.stringValue, !id.isEmpty,
                          let name = block["name"]?.stringValue, !name.isEmpty else {
                        throw LLMClientError.invalidResponse
                    }
                    guard let input = block["input"], input.objectValue != nil else {
                        throw LLMClientError.malformedToolArguments
                    }
                    calls.append(LLMToolCall(id: id, name: name, arguments: input))
                default: break
                }
            }
            return LLMResponse(text: text.joined(separator: "\n\n"), toolCalls: calls,
                               stopReason: body["stop_reason"]?.stringValue)
        }
    }

    public static func send(config: LLMEndpointConfig, apiKey: String, messages: [LLMMessage],
                            tools: [LLMToolDefinition], sessionConfiguration: URLSessionConfiguration) async throws
        -> LLMResponse {
        let request = try buildRequest(config: config, apiKey: apiKey, messages: messages, tools: tools)
        let session = URLSession(configuration: sessionConfiguration, delegate: RedirectDelegate(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw LLMClientError.invalidResponse }
        return try parseResponse(protocolType: config.protocolType, data: data, statusCode: response.statusCode)
    }

    private static func openAIResponsesInput(_ messages: [LLMMessage]) throws -> [JSONValue] {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        var items: [JSONValue] = []
        for message in messages {
            switch message {
            case .system:
                continue
            case .user(let text):
                items.append(.object(["type": .string("message"), "role": .string("user"), "content": .string(text)]))
            case .assistant(let text, let calls):
                if !text.isEmpty || calls.isEmpty {
                    items.append(.object([
                        "type": .string("message"), "role": .string("assistant"), "content": .string(text),
                    ]))
                }
                for call in calls {
                    let arguments = String(decoding: try encoder.encode(call.arguments), as: UTF8.self)
                    items.append(.object([
                        "type": .string("function_call"),
                        "call_id": .string(call.id),
                        "name": .string(call.name),
                        "arguments": .string(arguments),
                    ]))
                }
            case .toolResult(let id, _, let content):
                items.append(.object([
                    "type": .string("function_call_output"),
                    "call_id": .string(id),
                    "output": .string(content),
                ]))
            }
        }
        return items
    }

    private static func claudeMessages(_ messages: [LLMMessage]) -> [JSONValue] {
        var turns: [JSONValue] = []
        var results: [JSONValue] = []
        for message in messages {
            if case .system = message { continue }
            if case .toolResult(let id, _, let content) = message {
                results.append(.object(["type": .string("tool_result"), "tool_use_id": .string(id),
                                        "content": .string(content)]))
                continue
            }
            if !results.isEmpty {
                turns.append(turn("user", content: .array(results)))
                results.removeAll()
            }
            switch message {
            case .user(let text): turns.append(turn("user", content: .string(text)))
            case .assistant(let text, let calls):
                var blocks: [JSONValue] = []
                if !text.isEmpty { blocks.append(.object(["type": .string("text"), "text": .string(text)])) }
                blocks += calls.map { call in
                    .object(["type": .string("tool_use"), "id": .string(call.id),
                             "name": .string(call.name), "input": call.arguments])
                }
                turns.append(turn("assistant", content: .array(blocks)))
            case .system, .toolResult: break
            }
        }
        if !results.isEmpty { turns.append(turn("user", content: .array(results))) }
        return turns
    }

    private static func turn(_ role: String, content: JSONValue) -> JSONValue {
        .object(["role": .string(role), "content": content])
    }

    private final class RedirectDelegate: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest,
                        completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            let old = response.url
            let new = request.url
            let sameOrigin = old?.scheme == new?.scheme && old?.host == new?.host && port(old) == port(new)
            completionHandler(sameOrigin ? request : nil)
        }

        private func port(_ url: URL?) -> Int { url?.port ?? (url?.scheme == "https" ? 443 : 80) }
    }
}
