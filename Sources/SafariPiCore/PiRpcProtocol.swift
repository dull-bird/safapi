import Foundation

/// Splits a streaming UTF-8 byte sequence strictly on LF (`0x0A`), stripping optional preceding CR (`0x0D`).
/// Never splits on Unicode line/paragraph separators (`U+2028` / `U+2029`), which are valid inside JSON strings.
public struct JsonlLineSplitter: Sendable {
    private var buffer = Data()

    public init() {}

    public mutating func append(_ chunk: Data) -> [Data] {
        guard !chunk.isEmpty else { return [] }
        buffer.append(chunk)

        var lines: [Data] = []
        var searchStart = buffer.startIndex

        while let newlineIndex = buffer[searchStart...].firstIndex(of: 0x0A) {
            var lineEnd = newlineIndex
            if lineEnd > searchStart && buffer[buffer.index(before: lineEnd)] == 0x0D {
                lineEnd = buffer.index(before: lineEnd)
            }
            if lineEnd > searchStart {
                lines.append(Data(buffer[searchStart..<lineEnd]))
            }
            searchStart = buffer.index(after: newlineIndex)
        }

        if searchStart > buffer.startIndex {
            if searchStart < buffer.endIndex {
                buffer = Data(buffer[searchStart...])
            } else {
                buffer.removeAll(keepingCapacity: true)
            }
        }

        return lines
    }

    public mutating func flushRemaining() -> Data? {
        guard !buffer.isEmpty else { return nil }
        var end = buffer.endIndex
        if end > buffer.startIndex && buffer[buffer.index(before: end)] == 0x0D {
            end = buffer.index(before: end)
        }
        defer { buffer.removeAll(keepingCapacity: false) }
        guard end > buffer.startIndex else { return nil }
        return Data(buffer[buffer.startIndex..<end])
    }
}

// MARK: - Protocol DTOs

public struct PiModelInfo: Equatable, Codable, Sendable, Identifiable {
    public let provider: String
    public let id: String
    public let name: String
    public let reasoning: Bool
    public let contextWindow: Int?

    public var displayName: String {
        name.isEmpty ? id : name
    }

    public var qualifiedKey: String {
        "\(provider)/\(id)"
    }

    public init(
        provider: String,
        id: String,
        name: String,
        reasoning: Bool = false,
        contextWindow: Int? = nil
    ) {
        self.provider = provider
        self.id = id
        self.name = name
        self.reasoning = reasoning
        self.contextWindow = contextWindow
    }
}

public struct PiUsageSummary: Equatable, Codable, Sendable {
    public let input: Int
    public let output: Int
    public let cacheRead: Int
    public let cacheWrite: Int
    public let totalTokens: Int
    public let costTotal: Double

    public init(
        input: Int = 0,
        output: Int = 0,
        cacheRead: Int = 0,
        cacheWrite: Int = 0,
        totalTokens: Int = 0,
        costTotal: Double = 0
    ) {
        self.input = input
        self.output = output
        self.cacheRead = cacheRead
        self.cacheWrite = cacheWrite
        self.totalTokens = totalTokens
        self.costTotal = costTotal
    }
}

public struct PiSessionState: Equatable, Codable, Sendable {
    public let model: PiModelInfo?
    public let thinkingLevel: String
    public let isStreaming: Bool
    public let isCompacting: Bool
    public let sessionId: String?
    public let sessionFile: String?
    public let sessionName: String?
    public let messageCount: Int
    public let pendingMessageCount: Int

    public init(
        model: PiModelInfo?,
        thinkingLevel: String,
        isStreaming: Bool,
        isCompacting: Bool,
        sessionId: String?,
        sessionFile: String?,
        sessionName: String?,
        messageCount: Int,
        pendingMessageCount: Int
    ) {
        self.model = model
        self.thinkingLevel = thinkingLevel
        self.isStreaming = isStreaming
        self.isCompacting = isCompacting
        self.sessionId = sessionId
        self.sessionFile = sessionFile
        self.sessionName = sessionName
        self.messageCount = messageCount
        self.pendingMessageCount = pendingMessageCount
    }
}

public struct PiContextUsage: Equatable, Codable, Sendable {
    public let tokens: Int?
    public let contextWindow: Int
    public let percent: Double?

    public init(tokens: Int?, contextWindow: Int, percent: Double?) {
        self.tokens = tokens
        self.contextWindow = contextWindow
        self.percent = percent
    }
}

public struct PiSessionStats: Equatable, Codable, Sendable {
    public let userMessages: Int
    public let assistantMessages: Int
    public let toolCalls: Int
    public let totalTokens: Int
    public let cost: Double
    public let contextUsage: PiContextUsage?

    public init(
        userMessages: Int,
        assistantMessages: Int,
        toolCalls: Int,
        totalTokens: Int,
        cost: Double,
        contextUsage: PiContextUsage?
    ) {
        self.userMessages = userMessages
        self.assistantMessages = assistantMessages
        self.toolCalls = toolCalls
        self.totalTokens = totalTokens
        self.cost = cost
        self.contextUsage = contextUsage
    }
}

public struct PiNewSessionResult: Decodable, Equatable, Sendable {
    public let cancelled: Bool
}

public enum PiPromptDisposition: Equatable, Sendable {
    case started
    case queued
    case handled
    case unknown(String)
}

public enum PiStreamingBehavior: String, Codable, Sendable {
    case steer
    case followUp
}

public struct PiRpcResponse: Equatable, Sendable {
    public let id: String?
    public let command: String
    public let success: Bool
    public let error: String?
    public let dataJSON: Data?

    public init(id: String?, command: String, success: Bool, error: String?, dataJSON: Data?) {
        self.id = id
        self.command = command
        self.success = success
        self.error = error
        self.dataJSON = dataJSON
    }
}

public enum PiWireContentBlock: Equatable, Sendable {
    case text(String)
    case thinking(String)
    case toolCall(id: String, name: String, argumentsJSON: String)
}

public struct PiWireMessage: Equatable, Sendable {
    public let role: String
    public let text: String
    public let blocks: [PiWireContentBlock]
    public let stopReason: String?
    public let errorMessage: String?
    public let model: String?
    public let usage: PiUsageSummary?
    public let timestampMs: Int64?

    public init(
        role: String,
        text: String,
        blocks: [PiWireContentBlock],
        stopReason: String? = nil,
        errorMessage: String? = nil,
        model: String? = nil,
        usage: PiUsageSummary? = nil,
        timestampMs: Int64? = nil
    ) {
        self.role = role
        self.text = text
        self.blocks = blocks
        self.stopReason = stopReason
        self.errorMessage = errorMessage
        self.model = model
        self.usage = usage
        self.timestampMs = timestampMs
    }
}

public enum PiAssistantDelta: Equatable, Sendable {
    case textStart(contentIndex: Int)
    case textDelta(contentIndex: Int, delta: String)
    case textEnd(contentIndex: Int, content: String)
    case thinkingStart(contentIndex: Int)
    case thinkingDelta(contentIndex: Int, delta: String)
    case thinkingEnd(contentIndex: Int, content: String)
    case toolCallStart(contentIndex: Int, id: String, toolName: String)
    case toolCallDelta(contentIndex: Int, delta: String)
    case toolCallEnd(contentIndex: Int, id: String, toolName: String, argumentsJSON: String)
    case error(reason: String?, message: String?)
    case other(String)
}

public struct PiExtensionUIRequest: Equatable, Sendable, Identifiable {
    public let id: String
    public let method: String
    public let title: String?
    public let message: String?
    public let options: [String]
    public let placeholder: String?
    public let prefill: String?
    public let notifyType: String?
    public let statusKey: String?
    public let statusText: String?
    public let timeoutMs: Int?

    public var isDialog: Bool {
        method == "select" || method == "confirm" || method == "input" || method == "editor"
    }

    public init(
        id: String,
        method: String,
        title: String? = nil,
        message: String? = nil,
        options: [String] = [],
        placeholder: String? = nil,
        prefill: String? = nil,
        notifyType: String? = nil,
        statusKey: String? = nil,
        statusText: String? = nil,
        timeoutMs: Int? = nil
    ) {
        self.id = id
        self.method = method
        self.title = title
        self.message = message
        self.options = options
        self.placeholder = placeholder
        self.prefill = prefill
        self.notifyType = notifyType
        self.statusKey = statusKey
        self.statusText = statusText
        self.timeoutMs = timeoutMs
    }
}

public enum PiRpcRecord: Equatable, Sendable {
    case response(PiRpcResponse)
    case agentStart
    case agentEnd(willRetry: Bool)
    case agentSettled(aborted: Bool)
    case turnStart
    case turnEnd
    case messageStart(PiWireMessage)
    case messageUpdate(delta: PiAssistantDelta, usage: PiUsageSummary?)
    case messageEnd(PiWireMessage)
    case toolExecutionStart(toolCallId: String, toolName: String, argsPreview: String)
    case toolExecutionUpdate(toolCallId: String, toolName: String, partialText: String)
    case toolExecutionEnd(toolCallId: String, toolName: String, resultText: String, isError: Bool, durationMs: Int?)
    case autoRetryStart(attempt: Int, maxAttempts: Int, delayMs: Int, errorMessage: String)
    case autoRetryEnd(success: Bool, attempt: Int, finalError: String?)
    case compactionStart(reason: String)
    case compactionEnd(aborted: Bool, errorMessage: String?)
    case thinkingLevelChanged(level: String)
    case sessionInfoChanged(name: String?)
    case queueUpdate(steeringCount: Int, followUpCount: Int)
    case extensionUIRequest(PiExtensionUIRequest)
    case extensionError(extensionPath: String?, error: String)
    case unknown(type: String)
}

public enum PiRpcProtocolError: Error, LocalizedError, Equatable, Sendable {
    case invalidJSON(String)
    case missingField(String)
    case encodingFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidJSON(let detail):
            return "Pi RPC JSON 解析失败：\(detail)"
        case .missingField(let field):
            return "Pi RPC 缺少必要字段：\(field)"
        case .encodingFailed(let detail):
            return "Pi RPC 指令编码失败：\(detail)"
        }
    }
}

// MARK: - Command Encoder

public enum PiRpcEncoder {
    public static func prompt(
        id: String,
        message: String,
        images: [PromptImageBlock] = [],
        audio: [PromptAudioBlock] = [],
        streamingBehavior: PiStreamingBehavior? = nil
    ) throws -> Data {
        var dict: [String: Any] = [
            "id": id,
            "type": "prompt",
            "message": message
        ]
        if !images.isEmpty {
            dict["images"] = images.map(\.dictionary)
        }
        if !audio.isEmpty {
            dict["audio"] = audio.map(\.dictionary)
        }
        if let streamingBehavior {
            dict["streamingBehavior"] = streamingBehavior.rawValue
        }
        return try encodeLine(dict)
    }

    public static func steer(id: String, message: String, images: [PromptImageBlock] = []) throws -> Data {
        var dict: [String: Any] = ["id": id, "type": "steer", "message": message]
        if !images.isEmpty {
            dict["images"] = images.map(\.dictionary)
        }
        return try encodeLine(dict)
    }

    public static func followUp(id: String, message: String, images: [PromptImageBlock] = []) throws -> Data {
        var dict: [String: Any] = ["id": id, "type": "follow_up", "message": message]
        if !images.isEmpty {
            dict["images"] = images.map(\.dictionary)
        }
        return try encodeLine(dict)
    }

    public static func abort(id: String) throws -> Data {
        try encodeLine(["id": id, "type": "abort"])
    }

    public static func clearQueue(id: String) throws -> Data {
        try encodeLine(["id": id, "type": "clear_queue"])
    }

    public static func newSession(id: String) throws -> Data {
        try encodeLine(["id": id, "type": "new_session"])
    }

    public static func getState(id: String) throws -> Data {
        try encodeLine(["id": id, "type": "get_state"])
    }

    public static func getMessages(id: String) throws -> Data {
        try encodeLine(["id": id, "type": "get_messages"])
    }

    public static func getAvailableModels(id: String) throws -> Data {
        try encodeLine(["id": id, "type": "get_available_models"])
    }

    public static func setModel(id: String, provider: String, modelId: String) throws -> Data {
        try encodeLine([
            "id": id,
            "type": "set_model",
            "provider": provider,
            "modelId": modelId
        ])
    }

    public static func getAvailableThinkingLevels(id: String) throws -> Data {
        try encodeLine(["id": id, "type": "get_available_thinking_levels"])
    }

    public static func setThinkingLevel(id: String, level: String) throws -> Data {
        try encodeLine([
            "id": id,
            "type": "set_thinking_level",
            "level": level
        ])
    }

    public static func getSessionStats(id: String) throws -> Data {
        try encodeLine(["id": id, "type": "get_session_stats"])
    }

    public static func extensionUIValueResponse(id: String, value: String) throws -> Data {
        try encodeLine([
            "type": "extension_ui_response",
            "id": id,
            "value": value
        ])
    }

    public static func extensionUIConfirmResponse(id: String, confirmed: Bool) throws -> Data {
        try encodeLine([
            "type": "extension_ui_response",
            "id": id,
            "confirmed": confirmed
        ])
    }

    public static func extensionUICancelResponse(id: String) throws -> Data {
        try encodeLine([
            "type": "extension_ui_response",
            "id": id,
            "cancelled": true
        ])
    }

    private static func encodeLine(_ object: [String: Any]) throws -> Data {
        guard JSONSerialization.isValidJSONObject(object) else {
            throw PiRpcProtocolError.encodingFailed("非法的 JSON 对象")
        }
        do {
            var data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
            data.append(0x0A)
            return data
        } catch {
            throw PiRpcProtocolError.encodingFailed(error.localizedDescription)
        }
    }
}

// MARK: - Parser

public enum PiRpcParser {
    public static func parseLine(_ data: Data) throws -> PiRpcRecord {
        let rawObj: Any
        do {
            rawObj = try JSONSerialization.jsonObject(with: data, options: [])
        } catch {
            throw PiRpcProtocolError.invalidJSON(error.localizedDescription)
        }

        guard let obj = rawObj as? [String: Any] else {
            throw PiRpcProtocolError.invalidJSON("顶层记录不是 JSON 对象")
        }
        guard let type = obj["type"] as? String else {
            throw PiRpcProtocolError.missingField("type")
        }

        switch type {
        case "response":
            return .response(parseResponse(obj))
        case "agent_start":
            return .agentStart
        case "agent_end":
            return .agentEnd(willRetry: (obj["willRetry"] as? Bool) ?? false)
        case "agent_settled":
            return .agentSettled(aborted: (obj["aborted"] as? Bool) ?? false)
        case "turn_start":
            return .turnStart
        case "turn_end":
            return .turnEnd
        case "message_start":
            guard let msgObj = obj["message"] as? [String: Any] else {
                throw PiRpcProtocolError.missingField("message")
            }
            return .messageStart(parseWireMessage(msgObj))
        case "message_update":
            guard let deltaObj = obj["assistantMessageEvent"] as? [String: Any] else {
                throw PiRpcProtocolError.missingField("assistantMessageEvent")
            }
            let usage = (obj["usage"] as? [String: Any]).map(parseUsage)
            return .messageUpdate(delta: parseAssistantDelta(deltaObj), usage: usage)
        case "message_end":
            guard let msgObj = obj["message"] as? [String: Any] else {
                throw PiRpcProtocolError.missingField("message")
            }
            return .messageEnd(parseWireMessage(msgObj))
        case "tool_execution_start":
            let callId = (obj["toolCallId"] as? String) ?? ""
            let name = (obj["toolName"] as? String) ?? "tool"
            let argsPreview = stringifyJSONValue(obj["args"])
            return .toolExecutionStart(toolCallId: callId, toolName: name, argsPreview: argsPreview)
        case "tool_execution_update":
            let callId = (obj["toolCallId"] as? String) ?? ""
            let name = (obj["toolName"] as? String) ?? "tool"
            let partialText = extractToolResultText(obj["partialResult"])
            return .toolExecutionUpdate(toolCallId: callId, toolName: name, partialText: partialText)
        case "tool_execution_end":
            let callId = (obj["toolCallId"] as? String) ?? ""
            let name = (obj["toolName"] as? String) ?? "tool"
            let resultText = extractToolResultText(obj["result"])
            let isError = (obj["isError"] as? Bool) ?? false
            let durationMs = intValue(obj["durationMs"])
            return .toolExecutionEnd(
                toolCallId: callId,
                toolName: name,
                resultText: resultText,
                isError: isError,
                durationMs: durationMs
            )
        case "auto_retry_start":
            return .autoRetryStart(
                attempt: intValue(obj["attempt"]) ?? 1,
                maxAttempts: intValue(obj["maxAttempts"]) ?? 1,
                delayMs: intValue(obj["delayMs"]) ?? 0,
                errorMessage: (obj["errorMessage"] as? String) ?? ""
            )
        case "auto_retry_end":
            return .autoRetryEnd(
                success: (obj["success"] as? Bool) ?? false,
                attempt: intValue(obj["attempt"]) ?? 1,
                finalError: obj["finalError"] as? String
            )
        case "compaction_start":
            return .compactionStart(reason: (obj["reason"] as? String) ?? "threshold")
        case "compaction_end":
            return .compactionEnd(
                aborted: (obj["aborted"] as? Bool) ?? false,
                errorMessage: obj["errorMessage"] as? String
            )
        case "thinking_level_changed":
            return .thinkingLevelChanged(level: (obj["level"] as? String) ?? "off")
        case "session_info_changed":
            return .sessionInfoChanged(name: obj["name"] as? String)
        case "queue_update":
            let steering = (obj["steering"] as? [Any])?.count ?? 0
            let followUp = (obj["followUp"] as? [Any])?.count ?? 0
            return .queueUpdate(steeringCount: steering, followUpCount: followUp)
        case "extension_ui_request":
            return .extensionUIRequest(parseExtensionUIRequest(obj))
        case "extension_error":
            return .extensionError(
                extensionPath: obj["extensionPath"] as? String,
                error: (obj["error"] as? String) ?? "扩展执行异常"
            )
        default:
            return .unknown(type: type)
        }
    }

    // MARK: - Typed Response Data Decoders

    public static func decodeNewSessionResult(from data: Data) throws -> PiNewSessionResult {
        try JSONDecoder().decode(PiNewSessionResult.self, from: data)
    }

    public static func decodeState(from data: Data) throws -> PiSessionState {
        let obj = try parseDictionary(data)
        let model = (obj["model"] as? [String: Any]).flatMap(parseModelInfo)
        return PiSessionState(
            model: model,
            thinkingLevel: (obj["thinkingLevel"] as? String) ?? "off",
            isStreaming: (obj["isStreaming"] as? Bool) ?? false,
            isCompacting: (obj["isCompacting"] as? Bool) ?? false,
            sessionId: obj["sessionId"] as? String,
            sessionFile: obj["sessionFile"] as? String,
            sessionName: obj["sessionName"] as? String,
            messageCount: intValue(obj["messageCount"]) ?? 0,
            pendingMessageCount: intValue(obj["pendingMessageCount"]) ?? 0
        )
    }

    public static func decodeAvailableModels(from data: Data) throws -> [PiModelInfo] {
        let obj = try parseDictionary(data)
        guard let rawModels = obj["models"] as? [[String: Any]] else {
            return []
        }
        return rawModels.compactMap(parseModelInfo)
    }

    public static func decodeThinkingLevels(from data: Data) throws -> [String] {
        let obj = try parseDictionary(data)
        return (obj["levels"] as? [String]) ?? ["off"]
    }

    public static func decodeSessionStats(from data: Data) throws -> PiSessionStats {
        let obj = try parseDictionary(data)
        let tokensObj = obj["tokens"] as? [String: Any]
        let totalTokens = intValue(tokensObj?["total"]) ?? 0

        var contextUsage: PiContextUsage?
        if let ctxObj = obj["contextUsage"] as? [String: Any],
           let window = intValue(ctxObj["contextWindow"]) {
            contextUsage = PiContextUsage(
                tokens: intValue(ctxObj["tokens"]),
                contextWindow: window,
                percent: doubleValue(ctxObj["percent"])
            )
        }

        return PiSessionStats(
            userMessages: intValue(obj["userMessages"]) ?? 0,
            assistantMessages: intValue(obj["assistantMessages"]) ?? 0,
            toolCalls: intValue(obj["toolCalls"]) ?? 0,
            totalTokens: totalTokens,
            cost: doubleValue(obj["cost"]) ?? 0,
            contextUsage: contextUsage
        )
    }

    public static func decodePromptDisposition(from data: Data) throws -> PiPromptDisposition {
        let obj = try parseDictionary(data)
        let raw = (obj["disposition"] as? String) ?? ""
        switch raw {
        case "started": return .started
        case "queued": return .queued
        case "handled": return .handled
        default: return .unknown(raw)
        }
    }

    // MARK: - Internal Helpers

    private static func parseDictionary(_ data: Data) throws -> [String: Any] {
        let raw = try JSONSerialization.jsonObject(with: data, options: [])
        guard let dict = raw as? [String: Any] else {
            throw PiRpcProtocolError.invalidJSON("响应 data 不是 JSON 对象")
        }
        return dict
    }

    private static func parseResponse(_ obj: [String: Any]) -> PiRpcResponse {
        let id = obj["id"] as? String
        let command = (obj["command"] as? String) ?? ""
        let success = (obj["success"] as? Bool) ?? false
        let error = obj["error"] as? String
        var dataJSON: Data?
        if let rawData = obj["data"], !(rawData is NSNull) {
            if JSONSerialization.isValidJSONObject(rawData) {
                dataJSON = try? JSONSerialization.data(withJSONObject: rawData, options: [])
            } else {
                // Scalar/fragment fallback
                dataJSON = try? JSONSerialization.data(withJSONObject: rawData, options: [.fragmentsAllowed])
            }
        }
        return PiRpcResponse(id: id, command: command, success: success, error: error, dataJSON: dataJSON)
    }

    private static func parseModelInfo(_ obj: [String: Any]) -> PiModelInfo? {
        guard let id = obj["id"] as? String,
              let provider = obj["provider"] as? String else {
            return nil
        }
        let name = (obj["name"] as? String) ?? id
        let reasoning = (obj["reasoning"] as? Bool) ?? false
        let contextWindow = intValue(obj["contextWindow"])
        return PiModelInfo(
            provider: provider,
            id: id,
            name: name,
            reasoning: reasoning,
            contextWindow: contextWindow
        )
    }

    private static func parseUsage(_ obj: [String: Any]) -> PiUsageSummary {
        let costObj = obj["cost"] as? [String: Any]
        return PiUsageSummary(
            input: intValue(obj["input"]) ?? 0,
            output: intValue(obj["output"]) ?? 0,
            cacheRead: intValue(obj["cacheRead"]) ?? 0,
            cacheWrite: intValue(obj["cacheWrite"]) ?? 0,
            totalTokens: intValue(obj["totalTokens"]) ?? 0,
            costTotal: doubleValue(costObj?["total"]) ?? 0
        )
    }

    private static func parseWireMessage(_ obj: [String: Any]) -> PiWireMessage {
        let role = (obj["role"] as? String) ?? "unknown"
        let stopReason = obj["stopReason"] as? String
        let errorMessage = obj["errorMessage"] as? String
        let model = (obj["responseModel"] as? String) ?? (obj["model"] as? String)
        let usage = (obj["usage"] as? [String: Any]).map(parseUsage)
        let timestampMs = int64Value(obj["timestamp"])

        var blocks: [PiWireContentBlock] = []
        var plainParts: [String] = []

        if let strContent = obj["content"] as? String {
            plainParts.append(strContent)
            if !strContent.isEmpty {
                blocks.append(.text(strContent))
            }
        } else if let rawBlocks = obj["content"] as? [[String: Any]] {
            for block in rawBlocks {
                let blockType = (block["type"] as? String) ?? ""
                switch blockType {
                case "text":
                    let text = (block["text"] as? String) ?? ""
                    plainParts.append(text)
                    blocks.append(.text(text))
                case "thinking":
                    let thinking = (block["thinking"] as? String) ?? ""
                    blocks.append(.thinking(thinking))
                case "toolCall":
                    let id = (block["id"] as? String) ?? UUID().uuidString
                    let name = (block["name"] as? String) ?? "tool"
                    let argsJSON = stringifyJSONValue(block["arguments"])
                    blocks.append(.toolCall(id: id, name: name, argumentsJSON: argsJSON))
                default:
                    break
                }
            }
        }

        return PiWireMessage(
            role: role,
            text: plainParts.joined(),
            blocks: blocks,
            stopReason: stopReason,
            errorMessage: errorMessage,
            model: model,
            usage: usage,
            timestampMs: timestampMs
        )
    }

    private static func parseAssistantDelta(_ obj: [String: Any]) -> PiAssistantDelta {
        let kind = (obj["type"] as? String) ?? ""
        let index = intValue(obj["contentIndex"]) ?? 0

        switch kind {
        case "text_start":
            return .textStart(contentIndex: index)
        case "text_delta":
            return .textDelta(contentIndex: index, delta: (obj["delta"] as? String) ?? "")
        case "text_end":
            return .textEnd(contentIndex: index, content: (obj["content"] as? String) ?? "")
        case "thinking_start":
            return .thinkingStart(contentIndex: index)
        case "thinking_delta":
            return .thinkingDelta(contentIndex: index, delta: (obj["delta"] as? String) ?? "")
        case "thinking_end":
            return .thinkingEnd(contentIndex: index, content: (obj["content"] as? String) ?? "")
        case "toolcall_start":
            return .toolCallStart(
                contentIndex: index,
                id: (obj["id"] as? String) ?? UUID().uuidString,
                toolName: (obj["toolName"] as? String) ?? "tool"
            )
        case "toolcall_delta":
            return .toolCallDelta(contentIndex: index, delta: (obj["delta"] as? String) ?? "")
        case "toolcall_end":
            let tc = obj["toolCall"] as? [String: Any]
            let id = (tc?["id"] as? String) ?? (obj["id"] as? String) ?? ""
            let name = (tc?["name"] as? String) ?? (obj["toolName"] as? String) ?? "tool"
            let argsJSON = stringifyJSONValue(tc?["arguments"])
            return .toolCallEnd(contentIndex: index, id: id, toolName: name, argumentsJSON: argsJSON)
        case "error":
            let errObj = obj["error"] as? [String: Any]
            let msg = (errObj?["errorMessage"] as? String) ?? (obj["error"] as? String)
            return .error(reason: obj["reason"] as? String, message: msg)
        default:
            return .other(kind)
        }
    }

    private static func parseExtensionUIRequest(_ obj: [String: Any]) -> PiExtensionUIRequest {
        PiExtensionUIRequest(
            id: (obj["id"] as? String) ?? UUID().uuidString,
            method: (obj["method"] as? String) ?? "",
            title: obj["title"] as? String,
            message: obj["message"] as? String,
            options: (obj["options"] as? [String]) ?? [],
            placeholder: obj["placeholder"] as? String,
            prefill: obj["prefill"] as? String,
            notifyType: obj["notifyType"] as? String,
            statusKey: obj["statusKey"] as? String,
            statusText: obj["statusText"] as? String,
            timeoutMs: intValue(obj["timeout"])
        )
    }

    private static func extractToolResultText(_ rawResult: Any?) -> String {
        guard let resultDict = rawResult as? [String: Any] else {
            return stringifyJSONValue(rawResult)
        }
        if let contentBlocks = resultDict["content"] as? [[String: Any]] {
            let texts = contentBlocks.compactMap { block -> String? in
                guard (block["type"] as? String) == "text" else { return nil }
                return block["text"] as? String
            }
            if !texts.isEmpty {
                return texts.joined(separator: "\n")
            }
        }
        if let str = resultDict["text"] as? String {
            return str
        }
        return stringifyJSONValue(rawResult)
    }

    private static func stringifyJSONValue(_ value: Any?) -> String {
        guard let value, !(value is NSNull) else { return "" }
        if let str = value as? String { return str }
        guard JSONSerialization.isValidJSONObject(value),
              let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]),
              let text = String(data: data, encoding: .utf8) else {
            return String(describing: value)
        }
        return text
    }

    private static func intValue(_ value: Any?) -> Int? {
        if let int = value as? Int { return int }
        if let num = value as? NSNumber { return num.intValue }
        return nil
    }

    private static func int64Value(_ value: Any?) -> Int64? {
        if let int = value as? Int64 { return int }
        if let int = value as? Int { return Int64(int) }
        if let num = value as? NSNumber { return num.int64Value }
        return nil
    }

    private static func doubleValue(_ value: Any?) -> Double? {
        if let dbl = value as? Double { return dbl }
        if let num = value as? NSNumber { return num.doubleValue }
        return nil
    }
}
