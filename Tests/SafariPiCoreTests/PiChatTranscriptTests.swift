import Foundation
import Testing
@testable import SafariPiCore

struct PiChatTranscriptTests {
    @Test func fullStreamingTurnDeduplicatesUserEchoAndPreservesToolOutputAcrossMessageEnd() {
        var transcript = PiChatTranscript()

        transcript.appendLocalUserMessage(
            displayText: "总结页面",
            attachments: [
                ChatAttachmentSummary(id: "a1", label: "正文：Paper", detail: "500 字符", kind: .pageBody)
            ]
        )
        #expect(transcript.entries.count == 1)

        transcript.apply(.agentStart)
        #expect(transcript.isStreaming == true)

        // Echoed user message from Pi should be consumed without creating a second user entry.
        transcript.apply(.messageStart(PiWireMessage(role: "user", text: "<safari_context>...</safari_context>\n\n总结页面", blocks: [])))
        #expect(transcript.entries.count == 1)

        // Assistant turn with thinking -> toolCall -> tool execution -> text
        transcript.apply(.messageStart(PiWireMessage(role: "assistant", text: "", blocks: [], model: "claude-sonnet-4")))
        transcript.apply(.messageUpdate(delta: .thinkingStart(contentIndex: 0), usage: nil))
        transcript.apply(.messageUpdate(delta: .thinkingDelta(contentIndex: 0, delta: "分析中"), usage: nil))
        transcript.apply(.messageUpdate(delta: .thinkingEnd(contentIndex: 0, content: "分析完成"), usage: nil))

        transcript.apply(.messageUpdate(delta: .toolCallStart(contentIndex: 1, id: "call_1", toolName: "read"), usage: nil))
        transcript.apply(.messageUpdate(delta: .toolCallEnd(contentIndex: 1, id: "call_1", toolName: "read", argumentsJSON: "{\"path\":\"a.txt\"}"), usage: nil))

        transcript.apply(.toolExecutionStart(toolCallId: "call_1", toolName: "read", argsPreview: "{\"path\":\"a.txt\"}"))
        transcript.apply(.toolExecutionUpdate(toolCallId: "call_1", toolName: "read", partialText: "part 1"))
        transcript.apply(.toolExecutionEnd(toolCallId: "call_1", toolName: "read", resultText: "file content", isError: false, durationMs: 18))

        transcript.apply(.messageUpdate(delta: .textStart(contentIndex: 2), usage: nil))
        transcript.apply(.messageUpdate(delta: .textDelta(contentIndex: 2, delta: "这是"), usage: nil))
        transcript.apply(.messageUpdate(delta: .textDelta(contentIndex: 2, delta: "总结。"), usage: nil))

        let usage = PiUsageSummary(input: 100, output: 20, totalTokens: 120)
        transcript.apply(.messageEnd(PiWireMessage(
            role: "assistant",
            text: "这是总结。",
            blocks: [
                .thinking("分析完成"),
                .toolCall(id: "call_1", name: "read", argumentsJSON: "{\"path\":\"a.txt\"}"),
                .text("这是总结。")
            ],
            stopReason: "stop",
            model: "claude-sonnet-4",
            usage: usage
        )))
        transcript.apply(.agentSettled(aborted: false))

        #expect(transcript.isStreaming == false)
        #expect(transcript.entries.count == 2)

        let assistant = transcript.entries[1]
        #expect(assistant.isStreaming == false)
        #expect(assistant.plainText == "这是总结。")
        #expect(assistant.usage?.totalTokens == 120)
        #expect(assistant.blocks.count == 3)

        if case .toolCall(let callId, let name, _, let output, let isRunning, let isError, let durationMs) = assistant.blocks[1].kind {
            #expect(callId == "call_1")
            #expect(name == "read")
            #expect(output == "file content")
            #expect(isRunning == false)
            #expect(isError == false)
            #expect(durationMs == 18)
        } else {
            Issue.record("Expected preserved toolCall block")
        }
    }

    @Test func retryCompactionAbortAndResetBehavior() {
        var transcript = PiChatTranscript()

        transcript.apply(.agentStart)
        transcript.apply(.messageStart(PiWireMessage(role: "assistant", text: "", blocks: [])))
        transcript.apply(.messageUpdate(delta: .textDelta(contentIndex: 0, delta: "部分输出"), usage: nil))
        transcript.apply(.autoRetryStart(attempt: 1, maxAttempts: 3, delayMs: 2000, errorMessage: "429"))
        #expect(transcript.activeStatusNote == "正在重试 (1/3)…")

        transcript.apply(.autoRetryEnd(success: false, attempt: 3, finalError: "rate limited"))
        #expect(transcript.activeStatusNote == nil)
        #expect(transcript.entries.last?.role == .notice(.error))

        transcript.apply(.compactionStart(reason: "threshold"))
        #expect(transcript.activeStatusNote == "正在压缩上下文…")
        transcript.apply(.compactionEnd(aborted: false, errorMessage: nil))
        #expect(transcript.activeStatusNote == nil)

        transcript.apply(.agentSettled(aborted: true))
        #expect(transcript.isStreaming == false)
        #expect(transcript.entries[0].isStreaming == false)
        #expect(transcript.entries[0].stopReason == "aborted")

        transcript.reset()
        #expect(transcript.entries.isEmpty)
        #expect(transcript.isStreaming == false)
        #expect(transcript.activeStatusNote == nil)
    }
}
