import Foundation

// MARK: - Tool definitions (shared by all providers)

/// Agent 可用的工具定义。描述写给模型看，要具体、可执行。
struct AgentToolDefinition {
    let name: String
    let description: String
    let parameters: [String: Any]

    static let all: [AgentToolDefinition] = [
        AgentToolDefinition(
            name: "observe_screen",
            description: "观察当前 iPhone 屏幕：返回可访问界面元素的文字树和屏幕状态。在操作前或操作后验证结果时调用。",
            parameters: ["type": "object", "properties": [:] as [String: Any], "required": [] as [String]]
        ),
        AgentToolDefinition(
            name: "screenshot",
            description: "获取当前屏幕截图。需要看清画面细节（图片、验证码样式、地图）时调用。返回 JPEG 图片。",
            parameters: ["type": "object", "properties": [:] as [String: Any], "required": [] as [String]]
        ),
        AgentToolDefinition(
            name: "tap",
            description: "点击屏幕上的一个点。坐标是屏幕逻辑点（0-390 宽，0-844 高，iPhone 13），x 为横坐标，y 为纵坐标。",
            parameters: [
                "type": "object",
                "properties": [
                    "x": ["type": "number", "description": "横坐标，0-390"],
                    "y": ["type": "number", "description": "纵坐标，0-844"],
                    "label": ["type": "string", "description": "要点的目标是什么，例如“设置里的 Wi-Fi 一行”"],
                ] as [String: Any],
                "required": ["x", "y"],
            ]
        ),
        AgentToolDefinition(
            name: "swipe",
            description: "在屏幕上滑动：从起点滑到终点，常用于滚动列表或翻页。",
            parameters: [
                "type": "object",
                "properties": [
                    "fromX": ["type": "number"], "fromY": ["type": "number"],
                    "toX": ["type": "number"], "toY": ["type": "number"],
                    "durationMs": ["type": "number", "description": "滑动耗时毫秒，默认 300"],
                ] as [String: Any],
                "required": ["fromX", "fromY", "toX", "toY"],
            ]
        ),
        AgentToolDefinition(
            name: "type_text",
            description: "在当前聚焦的输入框里输入文本。输入前先确认输入框已聚焦（点一下输入框）。不要往密码或验证码框里输内容。",
            parameters: [
                "type": "object",
                "properties": ["text": ["type": "string", "description": "要输入的文本"]],
                "required": ["text"],
            ]
        ),
        AgentToolDefinition(
            name: "press_key",
            description: "按一个系统按键。支持：home（回到主屏幕）、lock（锁屏）、volumeUp、volumeDown、back（返回）。",
            parameters: [
                "type": "object",
                "properties": ["key": ["type": "string", "description": "home / lock / volumeUp / volumeDown / back"]],
                "required": ["key"],
            ]
        ),
        AgentToolDefinition(
            name: "launch_app",
            description: "按 Bundle ID 启动一个应用，例如 com.apple.Preferences 打开设置、com.apple.mobilesafari 打开 Safari。不知道 Bundle ID 时先用 observe_screen 看当前应用。",
            parameters: [
                "type": "object",
                "properties": ["bundleId": ["type": "string", "description": "应用的 Bundle ID"]],
                "required": ["bundleId"],
            ]
        ),
        AgentToolDefinition(
            name: "wait",
            description: "等待一段时间让界面变化（加载、动画、网络请求），单位毫秒，最多 10000。",
            parameters: [
                "type": "object",
                "properties": ["ms": ["type": "number", "description": "等待毫秒数，默认 1000"]],
                "required": [],
            ]
        ),
        AgentToolDefinition(
            name: "request_approval",
            description: "需要用户授权才能继续时调用：发送消息、删除、购买、支付、发布内容、改重要设置、访问敏感信息。说明要做什么、为什么需要，等用户在手机上点允许或拒绝。",
            parameters: [
                "type": "object",
                "properties": [
                    "action": ["type": "string", "description": "要做的敏感操作，例如“给张三发消息：明天下午三点开会”"],
                    "risk": ["type": "string", "description": "low / medium / high"],
                ],
                "required": ["action"],
            ]
        ),
        AgentToolDefinition(
            name: "stop_task",
            description: "任务完成或无法继续时调用，附上一句给用户的总结。",
            parameters: [
                "type": "object",
                "properties": ["summary": ["type": "string", "description": "给用户的任务总结"]],
                "required": ["summary"],
            ]
        ),
    ]

    /// OpenAI / 兼容协议的 tools 数组。
    static var openAITools: [[String: Any]] {
        all.map { def in
            ["type": "function", "function": ["name": def.name, "description": def.description, "parameters": def.parameters]]
        }
    }

    /// Anthropic 的 tools 数组。
    static var anthropicTools: [[String: Any]] {
        all.map { def in
            ["name": def.name, "description": def.description, "input_schema": def.parameters]
        }
    }

    /// Gemini 的 tools 数组。
    static var geminiTools: [[String: Any]] {
        [["functionDeclarations": all.map { def in
            ["name": def.name, "description": def.description, "parameters": def.parameters]
        }]]
    }
}

// MARK: - Provider protocol

protocol AIProvider {
    var config: ProviderConfig { get }
    /// 流式对话（纯聊天用）。
    func stream(messages: [ChatMessage]) -> AsyncThrowingStream<StreamEvent, Error>
    /// 一次带工具的对话（Agent 循环用，非流式）：返回文本、工具调用、用量。
    func chatWithTools(messages: [ChatMessage]) async throws -> (text: String, toolCalls: [ToolCall], usage: Usage?)
    /// 连接测试：返回一句话结果。
    func testConnection() async -> String
}

enum ProviderFactory {
    static func make(config: ProviderConfig) -> any AIProvider {
        switch config.kind.adapter {
        case .anthropic:
            return AnthropicProvider(config: config)
        case .gemini:
            return GeminiProvider(config: config)
        case .openAICompatible:
            return OpenAICompatibleProvider(config: config)
        }
    }
}

// MARK: - Shared helpers

enum ProviderUtil {
    static func apiKey(for config: ProviderConfig) throws -> String {
        guard let key = KeychainStore.shared.load(forKey: config.keychainKey), !key.isEmpty else {
            throw APIError.missingKey
        }
        return key
    }

    static func openAIMessages(_ messages: [ChatMessage]) -> [[String: Any]] {
        messages.map { msg in
            var dict: [String: Any] = ["role": msg.role.rawValue, "content": msg.content]
            if let toolCallID = msg.toolCallID { dict["tool_call_id"] = toolCallID }
            if let toolCalls = msg.toolCalls, !toolCalls.isEmpty {
                dict["tool_calls"] = toolCalls.map { call in
                    ["id": call.id, "type": "function", "function": ["name": call.name, "arguments": call.argumentsJSON]]
                }
            }
            return dict
        }
    }

    static func usage(from obj: [String: Any]) -> Usage? {
        if let usageObj = JSONUtil.dict(obj, "usage") {
            let prompt = JSONUtil.int(usageObj, "prompt_tokens") ?? 0
            let completion = JSONUtil.int(usageObj, "completion_tokens") ?? 0
            let total = JSONUtil.int(usageObj, "total_tokens") ?? (prompt + completion)
            return Usage(promptTokens: prompt, completionTokens: completion, totalTokens: total)
        }
        return nil
    }

    static func toolCallFromJSON(_ obj: [String: Any]) -> ToolCall? {
        guard let id = JSONUtil.string(obj, "id"),
              let function = JSONUtil.dict(obj, "function"),
              let name = JSONUtil.string(function, "name") else { return nil }
        let args = JSONUtil.string(function, "arguments") ?? "{}"
        return ToolCall(id: id, name: name, argumentsJSON: args)
    }
}

// MARK: - OpenAI compatible (DeepSeek / OpenAI / 兼容)

final class OpenAICompatibleProvider: AIProvider {
    let config: ProviderConfig

    init(config: ProviderConfig) { self.config = config }

    private var base: String { config.baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/")) }

    private func headers(key: String) -> [String: String] {
        ["Authorization": "Bearer \(key)", "Content-Type": "application/json"]
    }

    func stream(messages: [ChatMessage]) -> AsyncThrowingStream<StreamEvent, Error> {
        AsyncThrowingStream { continuation in
            Task {
                do {
                    let key = try ProviderUtil.apiKey(for: config)
                    let url = URL(string: "\(base)/chat/completions")!
                    let body: [String: Any] = [
                        "model": config.model,
                        "messages": ProviderUtil.openAIMessages(messages),
                        "temperature": config.temperature,
                        "max_tokens": config.maxTokens,
                        "stream": true,
                        "stream_options": ["include_usage": true],
                    ]
                    var pendingCalls: [String: (name: String, args: String)] = [:]
                    var pendingOrder: [String] = []
                    for try await obj in APIClient.streamSSE(url: url, headers: headers(key: key), body: try JSONUtil.encode(body)) {
                        guard let choices = JSONUtil.array(obj, "choices"), let choice = choices.first else {
                            if let usage = ProviderUtil.usage(from: obj) { continuation.yield(.usage(usage)) }
                            continue
                        }
                        guard let delta = JSONUtil.dict(choice, "delta") else { continue }
                        if let text = JSONUtil.string(delta, "content"), !text.isEmpty {
                            continuation.yield(.delta(text))
                        }
                        if let toolCalls = JSONUtil.array(delta, "tool_calls") {
                            for call in toolCalls {
                                let index = JSONUtil.int(call, "index") ?? 0
                                let id = JSONUtil.string(call, "id") ?? "call-\(index)"
                                let key = pendingOrder.indices.contains(index) ? pendingOrder[index] : id
                                if !pendingOrder.contains(key) { pendingOrder.append(key) }
                                var entry = pendingCalls[key] ?? (name: "", args: "")
                                if let function = JSONUtil.dict(call, "function") {
                                    if let name = JSONUtil.string(function, "name") { entry.name = name }
                                    if let args = JSONUtil.string(function, "arguments") { entry.args += args }
                                }
                                pendingCalls[key] = entry
                                continuation.yield(.toolCallDelta(id: key, name: entry.name.isEmpty ? nil : entry.name, argumentsFragment: ""))
                            }
                        }
                        if let usage = ProviderUtil.usage(from: obj) { continuation.yield(.usage(usage)) }
                    }
                    // 把累积的工具调用以 usage 形式收尾（流式聊天不直接返回 tool_calls，Agent 循环用 chatWithTools）
                    continuation.yield(.done)
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
        }
    }

    func chatWithTools(messages: [ChatMessage]) async throws -> (text: String, toolCalls: [ToolCall], usage: Usage?) {
        let key = try ProviderUtil.apiKey(for: config)
        let url = URL(string: "\(base)/chat/completions")!
        let body: [String: Any] = [
            "model": config.model,
            "messages": ProviderUtil.openAIMessages(messages),
            "temperature": config.temperature,
            "max_tokens": config.maxTokens,
            "tools": AgentToolDefinition.openAITools,
            "tool_choice": "auto",
        ]
        let (data, _) = try await APIClient.postJSON(url: url, headers: headers(key: key), body: try JSONUtil.encode(body))
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = JSONUtil.array(obj, "choices"),
              let choice = choices.first,
              let message = JSONUtil.dict(choice, "message") else {
            throw APIError.emptyResponse
        }
        let text = JSONUtil.string(message, "content") ?? ""
        var calls: [ToolCall] = []
        if let rawCalls = JSONUtil.array(message, "tool_calls") {
            for raw in rawCalls {
                if let call = ProviderUtil.toolCallFromJSON(raw) { calls.append(call) }
            }
        }
        return (text, calls, ProviderUtil.usage(from: obj))
    }

    func testConnection() async -> String {
        do {
            let (text, _, _) = try await chatWithTools(messages: [
                ChatMessage(role: .user, content: "只回“连接成功”四个字。"),
            ])
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? "连接成功（无返回内容）" : trimmed
        } catch {
            return "连接失败：\(error.localizedDescription)"
        }
    }
}

// MARK: - Anthropic

final class AnthropicProvider: AIProvider {
    let config: ProviderConfig

    init(config: ProviderConfig) { self.config = config }

    private var base: String { config.baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/")) }

    private func headers(key: String) -> [String: String] {
        [
            "x-api-key": key,
            "anthropic-version": "2023-06-01",
            "Content-Type": "application/json",
        ]
    }

    private func anthropicMessages(_ messages: [ChatMessage]) -> [[String: Any]] {
        var out: [[String: Any]] = []
        for msg in messages {
            switch msg.role {
            case .system:
                continue
            case .user:
                out.append(["role": "user", "content": msg.content])
            case .assistant:
                if let toolCalls = msg.toolCalls, !toolCalls.isEmpty {
                    var content: [[String: Any]] = []
                    if !msg.content.isEmpty { content.append(["type": "text", "text": msg.content]) }
                    for call in toolCalls {
                        var args: [String: Any] = [:]
                        if let data = call.argumentsJSON.data(using: .utf8),
                           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] { args = obj }
                        content.append(["type": "tool_use", "id": call.id, "name": call.name, "input": args])
                    }
                    out.append(["role": "assistant", "content": content])
                } else {
                    out.append(["role": "assistant", "content": msg.content])
                }
            case .tool:
                out.append(["role": "user", "content": [
                    ["type": "tool_result", "tool_use_id": msg.toolCallID ?? "", "content": msg.content],
                ]])
            }
        }
        return out
    }

    private func systemPrompt(_ messages: [ChatMessage]) -> String {
        messages.filter { $0.role == .system }.map(\.content).joined(separator: "\n")
    }

    func stream(messages: [ChatMessage]) -> AsyncThrowingStream<StreamEvent, Error> {
        AsyncThrowingStream { continuation in
            Task {
                do {
                    let key = try ProviderUtil.apiKey(for: config)
                    let url = URL(string: "\(base)/messages")!
                    var body: [String: Any] = [
                        "model": config.model,
                        "messages": anthropicMessages(messages),
                        "max_tokens": config.maxTokens,
                        "temperature": config.temperature,
                        "stream": true,
                    ]
                    let system = systemPrompt(messages)
                    if !system.isEmpty { body["system"] = system }
                    for try await obj in APIClient.streamSSE(url: url, headers: headers(key: key), body: try JSONUtil.encode(body)) {
                        guard let type = JSONUtil.string(obj, "type") else { continue }
                        if type == "content_block_delta",
                           let delta = JSONUtil.dict(obj, "delta"),
                           let text = JSONUtil.string(delta, "text"), !text.isEmpty {
                            continuation.yield(.delta(text))
                        }
                        if type == "message_stop" { break }
                    }
                    continuation.yield(.done)
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
        }
    }

    func chatWithTools(messages: [ChatMessage]) async throws -> (text: String, toolCalls: [ToolCall], usage: Usage?) {
        let key = try ProviderUtil.apiKey(for: config)
        let url = URL(string: "\(base)/messages")!
        var body: [String: Any] = [
            "model": config.model,
            "messages": anthropicMessages(messages),
            "max_tokens": config.maxTokens,
            "temperature": config.temperature,
            "tools": AgentToolDefinition.anthropicTools,
        ]
        let system = systemPrompt(messages)
        if !system.isEmpty { body["system"] = system }
        let (data, _) = try await APIClient.postJSON(url: url, headers: headers(key: key), body: try JSONUtil.encode(body))
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let blocks = JSONUtil.array(obj, "content") else {
            throw APIError.emptyResponse
        }
        var text = ""
        var calls: [ToolCall] = []
        for block in blocks {
            let type = JSONUtil.string(block, "type") ?? ""
            if type == "text" {
                text += JSONUtil.string(block, "text") ?? ""
            } else if type == "tool_use" {
                let id = JSONUtil.string(block, "id") ?? UUID().uuidString
                let name = JSONUtil.string(block, "name") ?? ""
                var argsJSON = "{}"
                if let input = block["input"] {
                    if let data = try? JSONSerialization.data(withJSONObject: input) {
                        argsJSON = String(data: data, encoding: .utf8) ?? "{}"
                    }
                }
                calls.append(ToolCall(id: id, name: name, argumentsJSON: argsJSON))
            }
        }
        var usage: Usage?
        if let usageObj = JSONUtil.dict(obj, "usage") {
            let prompt = JSONUtil.int(usageObj, "input_tokens") ?? 0
            let completion = JSONUtil.int(usageObj, "output_tokens") ?? 0
            usage = Usage(promptTokens: prompt, completionTokens: completion, totalTokens: prompt + completion)
        }
        return (text, calls, usage)
    }

    func testConnection() async -> String {
        do {
            let (text, _, _) = try await chatWithTools(messages: [
                ChatMessage(role: .user, content: "只回“连接成功”四个字。"),
            ])
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? "连接成功（无返回内容）" : trimmed
        } catch {
            return "连接失败：\(error.localizedDescription)"
        }
    }
}

// MARK: - Gemini

final class GeminiProvider: AIProvider {
    let config: ProviderConfig

    init(config: ProviderConfig) { self.config = config }

    private var base: String { config.baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/")) }

    private func geminiContents(_ messages: [ChatMessage]) -> [[String: Any]] {
        var out: [[String: Any]] = []
        for msg in messages {
            switch msg.role {
            case .system:
                continue
            case .user:
                out.append(["role": "user", "parts": [["text": msg.content]]])
            case .assistant:
                out.append(["role": "model", "parts": [["text": msg.content]]])
            case .tool:
                out.append(["role": "function", "parts": [["functionResponse": ["name": "", "response": ["result": msg.content]]]]])
            }
        }
        return out
    }

    private func systemInstruction(_ messages: [ChatMessage]) -> [String: Any]? {
        let system = messages.filter { $0.role == .system }.map(\.content).joined(separator: "\n")
        guard !system.isEmpty else { return nil }
        return ["parts": [["text": system]]]
    }

    func stream(messages: [ChatMessage]) -> AsyncThrowingStream<StreamEvent, Error> {
        AsyncThrowingStream { continuation in
            Task {
                do {
                    let key = try ProviderUtil.apiKey(for: config)
                    let url = URL(string: "\(base)/models/\(config.model):streamGenerateContent?alt=sse&key=\(key)")!
                    var body: [String: Any] = [
                        "contents": geminiContents(messages),
                        "generationConfig": ["temperature": config.temperature, "maxOutputTokens": config.maxTokens],
                    ]
                    if let instruction = systemInstruction(messages) { body["systemInstruction"] = instruction }
                    for try await obj in APIClient.streamSSE(url: url, headers: ["Content-Type": "application/json"], body: try JSONUtil.encode(body)) {
                        guard let candidates = JSONUtil.array(obj, "candidates"),
                              let candidate = candidates.first,
                              let content = JSONUtil.dict(candidate, "content"),
                              let parts = JSONUtil.array(content, "parts") else { continue }
                        for part in parts {
                            if let text = JSONUtil.string(part, "text"), !text.isEmpty {
                                continuation.yield(.delta(text))
                            }
                        }
                    }
                    continuation.yield(.done)
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
        }
    }

    func chatWithTools(messages: [ChatMessage]) async throws -> (text: String, toolCalls: [ToolCall], usage: Usage?) {
        let key = try ProviderUtil.apiKey(for: config)
        let url = URL(string: "\(base)/models/\(config.model):generateContent?key=\(key)")!
        var body: [String: Any] = [
            "contents": geminiContents(messages),
            "generationConfig": ["temperature": config.temperature, "maxOutputTokens": config.maxTokens],
            "tools": AgentToolDefinition.geminiTools,
        ]
        if let instruction = systemInstruction(messages) { body["systemInstruction"] = instruction }
        let (data, _) = try await APIClient.postJSON(url: url, headers: ["Content-Type": "application/json"], body: try JSONUtil.encode(body))
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let candidates = JSONUtil.array(obj, "candidates"),
              let candidate = candidates.first,
              let content = JSONUtil.dict(candidate, "content"),
              let parts = JSONUtil.array(content, "parts") else {
            throw APIError.emptyResponse
        }
        var text = ""
        var calls: [ToolCall] = []
        for part in parts {
            if let t = JSONUtil.string(part, "text") { text += t }
            if let functionCall = JSONUtil.dict(part, "functionCall") {
                let name = JSONUtil.string(functionCall, "name") ?? ""
                var argsJSON = "{}"
                if let args = JSONUtil.dict(functionCall, "args"),
                   let data = try? JSONSerialization.data(withJSONObject: args) {
                    argsJSON = String(data: data, encoding: .utf8) ?? "{}"
                }
                calls.append(ToolCall(id: UUID().uuidString, name: name, argumentsJSON: argsJSON))
            }
        }
        var usage: Usage?
        if let meta = JSONUtil.dict(obj, "usageMetadata") {
            let prompt = JSONUtil.int(meta, "promptTokenCount") ?? 0
            let completion = JSONUtil.int(meta, "candidatesTokenCount") ?? 0
            usage = Usage(promptTokens: prompt, completionTokens: completion, totalTokens: prompt + completion)
        }
        return (text, calls, usage)
    }

    func testConnection() async -> String {
        do {
            let (text, _, _) = try await chatWithTools(messages: [
                ChatMessage(role: .user, content: "只回“连接成功”四个字。"),
            ])
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? "连接成功（无返回内容）" : trimmed
        } catch {
            return "连接失败：\(error.localizedDescription)"
        }
    }
}
