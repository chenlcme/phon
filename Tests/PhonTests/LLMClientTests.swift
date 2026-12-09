import Foundation
import PhonCore
import Testing

@Suite
struct LLMClientTests {
    private let arguments = JSONValue.object(["query": .string("Boards of Canada"), "limit": .int(3)])
    private let schema = JSONValue.object(["type": .string("object"), "required": .array([.string("query")])])

    private var tool: LLMToolDefinition {
        LLMToolDefinition(name: "search_tracks", description: "Search YouTube Music", parameters: schema)
    }

    @Test func openAIRequestEncodesFunctionCallsAndResults() throws {
        let call = LLMToolCall(id: "call_1", name: tool.name, arguments: arguments)
        let request = try LLMClient.buildRequest(
            config: LLMEndpointConfig(baseURL: "https://gateway.example/v1/"), apiKey: "test-key",
            messages: [.system("Music assistant"), .system("Stay concise."),
                       .user("Please find a track"),
                       .assistant(text: "Searching now", toolCalls: [call]),
                       .toolResult(toolCallId: call.id, name: call.name, content: "track result")], tools: [tool]
        )
        #expect(request.httpMethod == "POST")
        #expect(request.url?.absoluteString == "https://gateway.example/v1/responses")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer test-key")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        let body = try bodyOf(request)
        #expect(body["model"]?.stringValue == "gpt-4.1-mini")
        #expect(body["instructions"]?.stringValue == "Music assistant\n\nStay concise.")
        #expect(body["messages"] == nil)
        let tools = try #require(body["tools"]?.arrayValue)
        #expect(tools == [.object([
            "type": .string("function"),
            "name": .string(tool.name),
            "description": .string(tool.description),
            "parameters": schema,
        ])])
        let input = try #require(body["input"]?.arrayValue)
        try #require(input.count == 4)
        #expect(input[0] == .object(["type": .string("message"), "role": .string("user"), "content": .string("Please find a track")]))
        #expect(input[1] == .object(["type": .string("message"), "role": .string("assistant"), "content": .string("Searching now")]))
        #expect(input[2]["type"]?.stringValue == "function_call")
        #expect(input[2]["call_id"]?.stringValue == call.id)
        #expect(input[2]["name"]?.stringValue == call.name)
        let encodedArguments = try #require(input[2]["arguments"]?.stringValue)
        #expect(try JSONDecoder().decode(JSONValue.self, from: Data(encodedArguments.utf8)) == arguments)
        #expect(input[3] == .object([
            "type": .string("function_call_output"), "call_id": .string(call.id), "output": .string("track result"),
        ]))
    }

    @Test func localOpenAIRequestOmitsAuthorizationInstructionsAndEmptyTools() throws {
        let request = try LLMClient.buildRequest(config: LLMQuickPreset.ollama.config, apiKey: "",
                                                  messages: [.user("Hi")], tools: [])
        #expect(request.url?.absoluteString == "http://localhost:11434/v1/responses")
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
        let body = try bodyOf(request)
        #expect(body["instructions"] == nil)
        #expect(body["tools"] == nil)
        #expect(body["input"]?.arrayValue == [.object([
            "type": .string("message"), "role": .string("user"), "content": .string("Hi"),
        ])])
    }

    @Test func openAIParsesPlainOutputMessageAndFallbackOutputText() throws {
        let response = try LLMClient.parseResponse(protocolType: .openAICompatible, data: Data(#"""
            {"id":"resp_1","status":"completed","output":[
              {"type":"reasoning","summary":[]},
              {"type":"message","role":"assistant","content":[{"type":"output_text","text":"Some songs"}]}
            ]}
            """#.utf8), statusCode: 200)
        #expect(response == LLMResponse(text: "Some songs", toolCalls: [], stopReason: "completed"))

        let shorthand = try LLMClient.parseResponse(protocolType: .openAICompatible, data: Data(
            #"{"status":"completed","output":[],"output_text":"Fallback summary"}"#.utf8
        ), statusCode: 200)
        #expect(shorthand == LLMResponse(text: "Fallback summary", toolCalls: [], stopReason: "completed"))
    }

    @Test func openAIParsesOutputTextPartsAndMultipleFunctionCalls() throws {
        let response = try LLMClient.parseResponse(protocolType: .openAICompatible, data: Data(#"""
            {"status":"completed","output":[
              {"type":"message","role":"assistant","content":[
                {"type":"output_text","text":"Let me "},{"type":"output_text","text":"look."}
              ]},
              {"type":"function_call","id":"fc_1","call_id":"one","name":"get_current_track","arguments":"{}"},
              {"type":"function_call","id":"fc_2","call_id":"two","name":"get_playlist_tracks","arguments":"{\"limit\":3}"}
            ]}
            """#.utf8), statusCode: 200)
        #expect(response.text == "Let me look.")
        #expect(response.stopReason == "completed")
        #expect(response.toolCalls == [
            LLMToolCall(id: "one", name: "get_current_track", arguments: .object([:])),
            LLMToolCall(id: "two", name: "get_playlist_tracks", arguments: .object(["limit": .int(3)])),
        ])
    }

    @Test func invalidOpenAIArgumentsAreReported() {
        #expect(throws: LLMClientError.malformedToolArguments) {
            try LLMClient.parseResponse(protocolType: .openAICompatible, data: Data(#"""
                {"status":"completed","output":[
                  {"type":"function_call","call_id":"one","name":"get_current_track","arguments":"{bad json"}
                ]}
                """#.utf8), statusCode: 200)
        }
    }

    @Test func openAIExtractsHTTPError() {
        #expect(throws: LLMClientError.httpStatus(429, "try again later")) {
            try LLMClient.parseResponse(protocolType: .openAICompatible,
                data: Data(#"{"error":{"message":"try again later","type":"rate_limit_error"}}"#.utf8), statusCode: 429)
        }
    }

    @Test func claudeRequestEncodesToolBlocksAndGroupsResults() throws {
        let call = LLMToolCall(id: "toolu_search", name: tool.name, arguments: arguments)
        let second = LLMToolCall(id: "toolu_list", name: "list_playlists", arguments: .object([:]))
        let config = LLMEndpointConfig(protocolType: .claudeCompatible, baseURL: "https://gateway.example/v1",
                                       modelName: "claude-model")
        let request = try LLMClient.buildRequest(config: config, apiKey: "test-claude", messages: [
            .system("Music assistant"), .system("Use verified tracks."), .user("Find a track"),
            .assistant(text: "Searching", toolCalls: [call, second]),
            .toolResult(toolCallId: call.id, name: call.name, content: "one"),
            .toolResult(toolCallId: second.id, name: second.name, content: "two"),
            .assistant(text: "Found a track", toolCalls: []), .user("Thanks"),
        ], tools: [tool])
        #expect(request.url?.absoluteString == "https://gateway.example/v1/messages")
        #expect(request.value(forHTTPHeaderField: "anthropic-version") == "2023-06-01")
        #expect(request.value(forHTTPHeaderField: "x-api-key") == "test-claude")
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
        let body = try bodyOf(request)
        #expect(body["system"]?.stringValue == "Music assistant\n\nUse verified tracks.")
        #expect(body["max_tokens"]?.intValue == 2048)
        #expect(body["tools"]?.arrayValue == [.object([
            "name": .string(tool.name), "description": .string(tool.description), "input_schema": schema,
        ])])
        let messages = try #require(body["messages"]?.arrayValue)
        #expect(messages.compactMap { $0["role"]?.stringValue } == ["user", "assistant", "user", "assistant", "user"])
        let blocks = try #require(messages[1]["content"]?.arrayValue)
        try #require(blocks.count == 3)
        #expect(blocks[0] == .object(["type": .string("text"), "text": .string("Searching")]))
        #expect(blocks[1] == .object([
            "type": .string("tool_use"), "id": .string(call.id), "name": .string(call.name), "input": arguments,
        ]))
        #expect(messages[2]["content"]?.arrayValue == [
            .object(["type": .string("tool_result"), "tool_use_id": .string(call.id), "content": .string("one")]),
            .object(["type": .string("tool_result"), "tool_use_id": .string(second.id), "content": .string("two")]),
        ])
    }

    @Test func claudeRequestOmitsEmptyKeyAndFlushesTrailingToolResults() throws {
        let call = LLMToolCall(id: "toolu_list", name: "list_playlists", arguments: .object([:]))
        let config = LLMEndpointConfig(protocolType: .claudeCompatible, baseURL: "https://gateway.example")
        let request = try LLMClient.buildRequest(config: config, apiKey: "", messages: [
            .user("List playlists"), .assistant(text: "", toolCalls: [call]),
            .toolResult(toolCallId: call.id, name: call.name, content: "[]"),
        ], tools: [tool])
        #expect(request.value(forHTTPHeaderField: "x-api-key") == nil)
        #expect(request.url?.path == "/v1/messages")
        let messages = try #require(bodyOf(request)["messages"]?.arrayValue)
        #expect(messages.last?["content"]?.arrayValue?.first?["tool_use_id"]?.stringValue == call.id)
    }

    @Test func claudeParsesTextAndToolUse() throws {
        let response = try LLMClient.parseResponse(protocolType: .claudeCompatible, data: Data(#"""
            {"content":[{"type":"text","text":"I will search."},
              {"type":"tool_use","id":"toolu_a","name":"search_tracks","input":{"query":"Boards of Canada","limit":3}},
              {"type":"text","text":"Checking the library."},
              {"type":"tool_use","id":"toolu_b","name":"list_playlists","input":{}}],"stop_reason":"tool_use"}
            """#.utf8), statusCode: 200)
        #expect(response.text == "I will search.\n\nChecking the library.")
        #expect(response.stopReason == "tool_use")
        #expect(response.toolCalls == [
            LLMToolCall(id: "toolu_a", name: "search_tracks", arguments: arguments),
            LLMToolCall(id: "toolu_b", name: "list_playlists", arguments: .object([:])),
        ])
    }

    @Test func claudeExtractsHTTPError() {
        #expect(throws: LLMClientError.httpStatus(401, "invalid x-api-key")) {
            try LLMClient.parseResponse(protocolType: .claudeCompatible,
                data: Data(#"{"type":"error","error":{"type":"authentication_error","message":"invalid x-api-key"}}"#.utf8),
                statusCode: 401)
        }
    }

    @Test func requestRejectsMissingModelAndInvalidEndpoint() {
        #expect(throws: LLMClientError.missingModel) {
            try LLMClient.buildRequest(config: LLMEndpointConfig(modelName: "  "), apiKey: "", messages: [], tools: [])
        }
        #expect(throws: LLMClientError.invalidEndpoint) {
            try LLMClient.buildRequest(config: LLMEndpointConfig(baseURL: "file:///tmp/model"),
                                       apiKey: "", messages: [], tools: [])
        }
    }

    @Test func jsonValueRoundTripsNestedNativeJSON() throws {
        let original = JSONValue.object([
            "list": .array([.null, .bool(false), .int(7), .double(2.75), .string("音乐")]),
            "nested": .object(["enabled": .bool(true)]),
        ])
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(JSONValue.self, from: data)
        #expect(decoded == original)
        let values = try #require(decoded["list"]?.arrayValue)
        try #require(values.count == 5)
        #expect(values[1].boolValue == false)
        #expect(values[2].intValue == 7)
        #expect(values[4].stringValue == "音乐")
        #expect(decoded["nested"]?.objectValue?["enabled"]?.boolValue == true)
    }

    private func bodyOf(_ request: URLRequest) throws -> JSONValue {
        let data = try #require(request.httpBody)
        return try JSONDecoder().decode(JSONValue.self, from: data)
    }
}
