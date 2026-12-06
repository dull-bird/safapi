import Foundation

public struct ChatAttachmentSummary: Identifiable, Equatable, Sendable, Codable {
    public enum Kind: String, Equatable, Sendable, Codable {
        case tabLink
        case pageBody
        case workspaceTabs
        case image
        case video
        case audio
        case file
    }

    public let id: String
    public let label: String
    public let detail: String
    public let kind: Kind

    public init(id: String, label: String, detail: String, kind: Kind) {
        self.id = id
        self.label = label
        self.detail = detail
        self.kind = kind
    }
}

public struct ChatAssistantBlock: Identifiable, Equatable, Sendable, Codable {
    public enum Kind: Equatable, Sendable, Codable {
        case thinking(text: String, isStreaming: Bool)
        case text(text: String, isStreaming: Bool)
        case toolCall(
            toolCallId: String,
            name: String,
            argsPreview: String,
            outputPreview: String,
            isRunning: Bool,
            isError: Bool,
            durationMs: Int?
        )
    }

    public let id: String
    public let contentIndex: Int
    public var kind: Kind

    public init(id: String, contentIndex: Int, kind: Kind) {
        self.id = id
        self.contentIndex = contentIndex
        self.kind = kind
    }
}

public enum NoticeSeverity: String, Equatable, Sendable, Codable {
    case info
    case warning
    case error
}

public struct ChatEntry: Identifiable, Equatable, Sendable, Codable {
    public enum Role: Equatable, Sendable, Codable {
        case user
        case assistant
        case notice(NoticeSeverity)
    }

    public let id: String
    public let role: Role
    public var text: String
    public var attachments: [ChatAttachmentSummary]
    public var blocks: [ChatAssistantBlock]
    public var isStreaming: Bool
    public var stopReason: String?
    public var errorMessage: String?
    public var modelName: String?
    public var usage: PiUsageSummary?
    public var preparationID: String?
    public let timestamp: Date

    public init(
        id: String = UUID().uuidString,
        role: Role,
        text: String = "",
        attachments: [ChatAttachmentSummary] = [],
        blocks: [ChatAssistantBlock] = [],
        isStreaming: Bool = false,
        stopReason: String? = nil,
        errorMessage: String? = nil,
        modelName: String? = nil,
        usage: PiUsageSummary? = nil,
        timestamp: Date = Date(),
        preparationID: String? = nil
    ) {
        self.id = id
        self.role = role
        self.text = text
        self.attachments = attachments
        self.blocks = blocks
        self.isStreaming = isStreaming
        self.stopReason = stopReason
        self.errorMessage = errorMessage
        self.modelName = modelName
        self.usage = usage
        self.preparationID = preparationID
        self.timestamp = timestamp
    }

    public var plainText: String {
        switch role {
        case .user, .notice:
            return text
        case .assistant:
            let joined = blocks.compactMap { block -> String? in
                if case .text(let value, _) = block.kind {
                    return value
                }
                return nil
            }.joined(separator: "\n")
            return joined.isEmpty ? text : joined
        }
    }
}

/// Pure, testable state reducer mapping Pi RPC events into UI-ready chat entries.
public struct PiChatTranscript: Equatable, Sendable, Codable {
    public static let maxToolOutputPreviewChars = 4_000

    public private(set) var entries: [ChatEntry] = []
    public private(set) var isStreaming: Bool = false
    public private(set) var activeStatusNote: String? = nil

    private var pendingLocalUserEchoCount: Int = 0
    private var activeAssistantEntryIndex: Int? = nil

    public init() {}

    public mutating func appendLocalUserMessage(
        displayText: String,
        attachments: [ChatAttachmentSummary] = [],
        id: String = UUID().uuidString,
        timestamp: Date = Date()
    ) {
        entries.append(
            ChatEntry(
                id: id,
                role: .user,
                text: displayText,
                attachments: attachments,
                isStreaming: false,
                timestamp: timestamp
            )
        )
        pendingLocalUserEchoCount += 1
    }

    public func hasPreparedIntro(forURL url: String) -> Bool {
        guard !url.isEmpty else { return false }
        return entries.contains { entry in
            entry.preparationID != nil &&
            entry.attachments.contains { $0.kind == .tabLink && CompanionPrivacy.sameDocumentURL($0.detail, url) }
        }
    }

    public mutating func upsertPreparedAssistant(
        text: String,
        model: String,
        id: String,
        timestamp: Date = Date(),
        sourceTitle: String = "",
        sourceURL: String = "",
        replaceExistingForSameURL: Bool
    ) {
        let hasChatHistory = entries.contains { entry in
            switch entry.role {
            case .user:
                return true
            case .assistant:
                return entry.preparationID == nil
            case .notice:
                return false
            }
        }
        if replaceExistingForSameURL && !hasChatHistory && !sourceURL.isEmpty {
            entries.removeAll { entry in
                entry.preparationID != nil &&
                entry.attachments.contains { $0.kind == .tabLink && CompanionPrivacy.sameDocumentURL($0.detail, sourceURL) }
            }
            activeAssistantEntryIndex = entries.lastIndex(where: { $0.role == .assistant && $0.isStreaming })
        }
        appendPreparedAssistant(text: text, model: model, id: id, timestamp: timestamp, sourceTitle: sourceTitle, sourceURL: sourceURL)
    }

    public mutating func appendPreparedAssistant(text: String, model: String, id: String, timestamp: Date = Date(), sourceTitle: String = "", sourceURL: String = "") {
        guard !entries.contains(where: { $0.id == id }) else { return }
        let attachment = sourceURL.isEmpty ? [] : [ChatAttachmentSummary(id: id + "-source", label: sourceTitle, detail: sourceURL, kind: .tabLink)]
        let row = ChatEntry(id: id, role: .assistant, attachments: attachment, blocks: [.init(id: id + "-text", contentIndex: 0, kind: .text(text: text, isStreaming: false))], stopReason: "stop", modelName: model, timestamp: timestamp, preparationID: id)
        let position = entries.firstIndex { $0.timestamp > timestamp } ?? entries.endIndex
        entries.insert(row, at: position)
        if let active = activeAssistantEntryIndex, active >= position { activeAssistantEntryIndex = active + 1 }
    }

    public mutating func appendNotice(
        _ text: String,
        severity: NoticeSeverity = .info,
        id: String = UUID().uuidString,
        timestamp: Date = Date()
    ) {
        entries.append(
            ChatEntry(
                id: id,
                role: .notice(severity),
                text: text,
                isStreaming: false,
                timestamp: timestamp
            )
        )
    }

    public mutating func reset() {
        entries.removeAll()
        isStreaming = false
        activeStatusNote = nil
        pendingLocalUserEchoCount = 0
        activeAssistantEntryIndex = nil
    }

    public mutating func apply(_ record: PiRpcRecord, language: ResolvedAppLanguage = .zh) {
        switch record {
        case .agentStart:
            isStreaming = true

        case .messageStart(let msg):
            handleMessageStart(msg)

        case .messageUpdate(let delta, let usage):
            handleMessageUpdate(delta: delta, usage: usage)

        case .messageEnd(let msg):
            handleMessageEnd(msg)

        case .toolExecutionStart(let callId, let name, let argsPreview):
            updateToolBlock(
                toolCallId: callId,
                toolName: name,
                argsPreview: argsPreview,
                outputPreview: nil,
                isRunning: true,
                isError: false,
                durationMs: nil
            )

        case .toolExecutionUpdate(let callId, let name, let partialText):
            updateToolBlock(
                toolCallId: callId,
                toolName: name,
                argsPreview: nil,
                outputPreview: Self.boundedPreview(partialText, language: language),
                isRunning: true,
                isError: false,
                durationMs: nil
            )

        case .toolExecutionEnd(let callId, let name, let resultText, let isError, let durationMs):
            updateToolBlock(
                toolCallId: callId,
                toolName: name,
                argsPreview: nil,
                outputPreview: Self.boundedPreview(resultText, language: language),
                isRunning: false,
                isError: isError,
                durationMs: durationMs
            )

        case .autoRetryStart(let attempt, let maxAttempts, _, _):
            activeStatusNote = language == .en ? "Retrying (\(attempt)/\(maxAttempts))…" : "正在重试 (\(attempt)/\(maxAttempts))…"

        case .autoRetryEnd(let success, _, let finalError):
            activeStatusNote = nil
            if !success, let finalError, !finalError.isEmpty {
                appendNotice(language == .en ? "Auto-retry failed: \(finalError)" : "自动重试失败：\(finalError)", severity: .error)
            }

        case .compactionStart:
            activeStatusNote = language == .en ? "Compacting context…" : "正在压缩上下文…"

        case .compactionEnd(let aborted, let errorMessage):
            activeStatusNote = nil
            if let errorMessage, !errorMessage.isEmpty, !aborted {
                appendNotice(language == .en ? "Context compaction failed: \(errorMessage)" : "上下文压缩失败：\(errorMessage)", severity: .warning)
            }

        case .agentSettled(let aborted):
            isStreaming = false
            activeStatusNote = nil
            finalizeAnyStreamingAssistant(markAborted: aborted)

        case .extensionError(_, let error):
            appendNotice(language == .en ? "Extension error: \(error)" : "扩展异常：\(error)", severity: .warning)

        case .response, .agentEnd, .turnStart, .turnEnd, .thinkingLevelChanged,
             .sessionInfoChanged, .queueUpdate, .extensionUIRequest, .unknown:
            break
        }
    }

    // MARK: - Private Reducers

    private mutating func handleMessageStart(_ msg: PiWireMessage) {
        switch msg.role {
        case "user":
            if pendingLocalUserEchoCount > 0 {
                pendingLocalUserEchoCount -= 1
            } else if !msg.text.isEmpty {
                entries.append(ChatEntry(role: .user, text: msg.text))
            }
        case "assistant":
            isStreaming = true
            let entry = ChatEntry(
                role: .assistant,
                blocks: Self.blocksFromWire(msg.blocks, existingToolBlocks: [:]),
                isStreaming: true,
                modelName: msg.model,
                usage: msg.usage
            )
            entries.append(entry)
            activeAssistantEntryIndex = entries.index(before: entries.endIndex)
        default:
            break
        }
    }

    private mutating func handleMessageUpdate(delta: PiAssistantDelta, usage: PiUsageSummary?) {
        let idx = ensureActiveAssistantIndex()
        isStreaming = true

        if let usage {
            entries[idx].usage = usage
        }

        switch delta {
        case .textStart(let contentIndex):
            upsertTextBlock(in: idx, contentIndex: contentIndex, appendDelta: nil, replaceText: "", isStreaming: true)

        case .textDelta(let contentIndex, let chunk):
            upsertTextBlock(in: idx, contentIndex: contentIndex, appendDelta: chunk, replaceText: nil, isStreaming: true)

        case .textEnd(let contentIndex, let content):
            upsertTextBlock(in: idx, contentIndex: contentIndex, appendDelta: nil, replaceText: content, isStreaming: false)

        case .thinkingStart(let contentIndex):
            upsertThinkingBlock(in: idx, contentIndex: contentIndex, appendDelta: nil, replaceText: "", isStreaming: true)

        case .thinkingDelta(let contentIndex, let chunk):
            upsertThinkingBlock(in: idx, contentIndex: contentIndex, appendDelta: chunk, replaceText: nil, isStreaming: true)

        case .thinkingEnd(let contentIndex, let content):
            upsertThinkingBlock(in: idx, contentIndex: contentIndex, appendDelta: nil, replaceText: content, isStreaming: false)

        case .toolCallStart(let contentIndex, let id, let toolName):
            upsertStreamedToolCallBlock(
                in: idx,
                contentIndex: contentIndex,
                toolCallId: id,
                toolName: toolName,
                appendArgsDelta: nil,
                finalArgsJSON: nil
            )

        case .toolCallDelta(let contentIndex, let chunk):
            upsertStreamedToolCallBlock(
                in: idx,
                contentIndex: contentIndex,
                toolCallId: nil,
                toolName: nil,
                appendArgsDelta: chunk,
                finalArgsJSON: nil
            )

        case .toolCallEnd(let contentIndex, let id, let toolName, let argumentsJSON):
            upsertStreamedToolCallBlock(
                in: idx,
                contentIndex: contentIndex,
                toolCallId: id,
                toolName: toolName,
                appendArgsDelta: nil,
                finalArgsJSON: argumentsJSON
            )

        case .error(let reason, let message):
            entries[idx].stopReason = reason ?? "error"
            if let message, !message.isEmpty {
                entries[idx].errorMessage = message
            }

        case .other:
            break
        }
    }

    private mutating func handleMessageEnd(_ msg: PiWireMessage) {
        guard msg.role == "assistant" else { return }
        let idx = ensureActiveAssistantIndex()

        // Preserve any tool execution state (running/output/isError/durationMs) matched by toolCallId.
        var existingTools: [String: ChatAssistantBlock.Kind] = [:]
        for block in entries[idx].blocks {
            if case .toolCall(let callId, _, _, _, _, _, _) = block.kind {
                existingTools[callId] = block.kind
            }
        }

        let rebuiltBlocks = Self.blocksFromWire(msg.blocks, existingToolBlocks: existingTools)
        if !rebuiltBlocks.isEmpty {
            entries[idx].blocks = rebuiltBlocks
        } else if !msg.text.isEmpty {
            entries[idx].blocks = [
                ChatAssistantBlock(
                    id: "text-0",
                    contentIndex: 0,
                    kind: .text(text: msg.text, isStreaming: false)
                )
            ]
        }

        entries[idx].text = msg.text
        entries[idx].stopReason = msg.stopReason
        if let errMsg = msg.errorMessage, !errMsg.isEmpty {
            entries[idx].errorMessage = errMsg
        }
        if let model = msg.model, !model.isEmpty {
            entries[idx].modelName = model
        }
        if let usage = msg.usage {
            entries[idx].usage = usage
        }
        entries[idx].isStreaming = false
        activeAssistantEntryIndex = nil
    }

    private mutating func ensureActiveAssistantIndex() -> Int {
        if let idx = activeAssistantEntryIndex, entries.indices.contains(idx) {
            return idx
        }
        let entry = ChatEntry(role: .assistant, isStreaming: true)
        entries.append(entry)
        let idx = entries.index(before: entries.endIndex)
        activeAssistantEntryIndex = idx
        return idx
    }

    private mutating func finalizeAnyStreamingAssistant(markAborted: Bool) {
        for idx in entries.indices where entries[idx].role == .assistant && entries[idx].isStreaming {
            entries[idx].isStreaming = false
            for bIdx in entries[idx].blocks.indices {
                switch entries[idx].blocks[bIdx].kind {
                case .text(let text, true):
                    entries[idx].blocks[bIdx].kind = .text(text: text, isStreaming: false)
                case .thinking(let text, true):
                    entries[idx].blocks[bIdx].kind = .thinking(text: text, isStreaming: false)
                case .toolCall(let callId, let name, let args, let output, true, let isError, let durationMs):
                    entries[idx].blocks[bIdx].kind = .toolCall(
                        toolCallId: callId,
                        name: name,
                        argsPreview: args,
                        outputPreview: output,
                        isRunning: false,
                        isError: isError,
                        durationMs: durationMs
                    )
                default:
                    break
                }
            }
            if markAborted && entries[idx].stopReason == nil {
                entries[idx].stopReason = "aborted"
            }
        }
        activeAssistantEntryIndex = nil
    }

    private mutating func upsertTextBlock(
        in entryIndex: Int,
        contentIndex: Int,
        appendDelta: String?,
        replaceText: String?,
        isStreaming: Bool
    ) {
        if let blockIdx = entries[entryIndex].blocks.firstIndex(where: { $0.contentIndex == contentIndex }) {
            let currentText: String
            if case .text(let existing, _) = entries[entryIndex].blocks[blockIdx].kind {
                currentText = existing
            } else {
                currentText = ""
            }
            let updated = replaceText ?? (currentText + (appendDelta ?? ""))
            entries[entryIndex].blocks[blockIdx].kind = .text(text: updated, isStreaming: isStreaming)
        } else {
            let initial = replaceText ?? (appendDelta ?? "")
            entries[entryIndex].blocks.append(
                ChatAssistantBlock(
                    id: "block-\(contentIndex)-text",
                    contentIndex: contentIndex,
                    kind: .text(text: initial, isStreaming: isStreaming)
                )
            )
        }
    }

    private mutating func upsertThinkingBlock(
        in entryIndex: Int,
        contentIndex: Int,
        appendDelta: String?,
        replaceText: String?,
        isStreaming: Bool
    ) {
        if let blockIdx = entries[entryIndex].blocks.firstIndex(where: { $0.contentIndex == contentIndex }) {
            let currentText: String
            if case .thinking(let existing, _) = entries[entryIndex].blocks[blockIdx].kind {
                currentText = existing
            } else {
                currentText = ""
            }
            let updated = replaceText ?? (currentText + (appendDelta ?? ""))
            entries[entryIndex].blocks[blockIdx].kind = .thinking(text: updated, isStreaming: isStreaming)
        } else {
            let initial = replaceText ?? (appendDelta ?? "")
            entries[entryIndex].blocks.append(
                ChatAssistantBlock(
                    id: "block-\(contentIndex)-thinking",
                    contentIndex: contentIndex,
                    kind: .thinking(text: initial, isStreaming: isStreaming)
                )
            )
        }
    }

    private mutating func upsertStreamedToolCallBlock(
        in entryIndex: Int,
        contentIndex: Int,
        toolCallId: String?,
        toolName: String?,
        appendArgsDelta: String?,
        finalArgsJSON: String?
    ) {
        if let blockIdx = entries[entryIndex].blocks.firstIndex(where: { $0.contentIndex == contentIndex }),
           case .toolCall(let existingId, let existingName, let existingArgs, let output, let isRunning, let isError, let durationMs) = entries[entryIndex].blocks[blockIdx].kind {
            let nextId = (toolCallId?.isEmpty == false) ? toolCallId! : existingId
            let nextName = (toolName?.isEmpty == false) ? toolName! : existingName
            let nextArgs = finalArgsJSON ?? (existingArgs + (appendArgsDelta ?? ""))
            entries[entryIndex].blocks[blockIdx].kind = .toolCall(
                toolCallId: nextId,
                name: nextName,
                argsPreview: nextArgs,
                outputPreview: output,
                isRunning: isRunning,
                isError: isError,
                durationMs: durationMs
            )
        } else {
            let callId = toolCallId ?? "call-\(contentIndex)"
            let name = toolName ?? "tool"
            let args = finalArgsJSON ?? (appendArgsDelta ?? "")
            entries[entryIndex].blocks.append(
                ChatAssistantBlock(
                    id: "tool-\(callId)",
                    contentIndex: contentIndex,
                    kind: .toolCall(
                        toolCallId: callId,
                        name: name,
                        argsPreview: args,
                        outputPreview: "",
                        isRunning: false,
                        isError: false,
                        durationMs: nil
                    )
                )
            )
        }
    }

    private mutating func updateToolBlock(
        toolCallId: String,
        toolName: String,
        argsPreview: String?,
        outputPreview: String?,
        isRunning: Bool,
        isError: Bool,
        durationMs: Int?
    ) {
        // Search from newest assistant entry backward to match toolCallId even after message_end finalized it.
        for eIdx in entries.indices.reversed() where entries[eIdx].role == .assistant {
            if let bIdx = entries[eIdx].blocks.firstIndex(where: { block in
                if case .toolCall(let id, _, _, _, _, _, _) = block.kind {
                    return id == toolCallId
                }
                return false
            }), case .toolCall(let id, let existingName, let existingArgs, let existingOutput, _, _, let existingDuration) = entries[eIdx].blocks[bIdx].kind {
                entries[eIdx].blocks[bIdx].kind = .toolCall(
                    toolCallId: id,
                    name: toolName.isEmpty ? existingName : toolName,
                    argsPreview: (argsPreview?.isEmpty == false) ? argsPreview! : existingArgs,
                    outputPreview: outputPreview ?? existingOutput,
                    isRunning: isRunning,
                    isError: isError,
                    durationMs: durationMs ?? existingDuration
                )
                return
            }
        }

        // Fallback: attach to active/latest assistant entry if tool_execution_* arrived before toolcall block.
        let targetIndex = ensureActiveAssistantIndex()
        let nextContentIdx = (entries[targetIndex].blocks.map(\.contentIndex).max() ?? -1) + 1
        entries[targetIndex].blocks.append(
            ChatAssistantBlock(
                id: "tool-\(toolCallId)",
                contentIndex: nextContentIdx,
                kind: .toolCall(
                    toolCallId: toolCallId,
                    name: toolName,
                    argsPreview: argsPreview ?? "",
                    outputPreview: outputPreview ?? "",
                    isRunning: isRunning,
                    isError: isError,
                    durationMs: durationMs
                )
            )
        )
    }

    private static func blocksFromWire(
        _ wireBlocks: [PiWireContentBlock],
        existingToolBlocks: [String: ChatAssistantBlock.Kind]
    ) -> [ChatAssistantBlock] {
        wireBlocks.enumerated().map { idx, block in
            switch block {
            case .text(let value):
                return ChatAssistantBlock(
                    id: "block-\(idx)-text",
                    contentIndex: idx,
                    kind: .text(text: value, isStreaming: false)
                )
            case .thinking(let value):
                return ChatAssistantBlock(
                    id: "block-\(idx)-thinking",
                    contentIndex: idx,
                    kind: .thinking(text: value, isStreaming: false)
                )
            case .toolCall(let callId, let name, let argsJSON):
                if case .toolCall(_, _, let existingArgs, let output, let isRunning, let isError, let durationMs) = existingToolBlocks[callId] {
                    return ChatAssistantBlock(
                        id: "tool-\(callId)",
                        contentIndex: idx,
                        kind: .toolCall(
                            toolCallId: callId,
                            name: name,
                            argsPreview: argsJSON.isEmpty ? existingArgs : argsJSON,
                            outputPreview: output,
                            isRunning: isRunning,
                            isError: isError,
                            durationMs: durationMs
                        )
                    )
                }
                return ChatAssistantBlock(
                    id: "tool-\(callId)",
                    contentIndex: idx,
                    kind: .toolCall(
                        toolCallId: callId,
                        name: name,
                        argsPreview: argsJSON,
                        outputPreview: "",
                        isRunning: false,
                        isError: false,
                        durationMs: nil
                    )
                )
            }
        }
    }

    private static func boundedPreview(_ text: String, language: ResolvedAppLanguage = .zh) -> String {
        guard text.count > maxToolOutputPreviewChars else { return text }
        let prefix = text.prefix(maxToolOutputPreviewChars)
        return language == .en
            ? "\(prefix)\n… (truncated, \(text.count) chars total)"
            : "\(prefix)\n…（已截断，共 \(text.count) 字符）"
    }
}
