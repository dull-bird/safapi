import Foundation
import Testing
@testable import SafariPiCore

struct ChatPresentationTests {
    @Test func typographyAndFontFamiliesAreBoundedAndScaleInterfaceSmoothly() {
        #expect(ChatTypography.clamp(0) == 11)
        #expect(ChatTypography.clamp(100) == 24)
        #expect(ChatTypography.clamp(.nan) == 14)
        #expect(ChatTypography.clamp(17) == 17)
        #expect(ChatTypography.uiFontSize(for: 14) == 12)
        #expect(ChatTypography.uiFontSize(for: 22) == 18)
        #expect(ChatTypography.uiFontSize(for: 11) == 10)
        #expect(ChatTypography.uiSmallFontSize(for: 14) == 11)
        #expect(InterfaceFontFamily.from(raw: "serif") == .serif)
        #expect(InterfaceFontFamily.from(raw: "unknown") == .system)
        #expect(InterfaceFontFamily.allCases.allSatisfy { !$0.cssFontFamily.isEmpty && !$0.displayName.isEmpty })
    }

    @Test func normalToolOnlyAndIntermediateStreamingRowsDoNotFlashEmptyBubbles() {
        let tool = ChatAssistantBlock(id: "t", contentIndex: 0, kind: .toolCall(toolCallId: "x", name: "safari_read_tab", argsPreview: "{}", outputPreview: "done", isRunning: false, isError: false, durationMs: 10))
        var entry = ChatEntry(role: .assistant, blocks: [tool], isStreaming: true)
        #expect(!entry.isVisible(showDiagnostics: false))
        #expect(entry.isVisible(showDiagnostics: true))
        entry.blocks.append(.init(id: "err", contentIndex: 1, kind: .toolCall(toolCallId: "y", name: "read", argsPreview: "{}", outputPreview: "denied", isRunning: false, isError: true, durationMs: 10)))
        #expect(entry.isVisible(showDiagnostics: false) && entry.toolFailures.count == 1)

        var transcript = PiChatTranscript()
        #expect(transcript.liveActivityLabel(isPreparingPrompt: true) == "正在整理页面信息…")
        transcript.apply(.agentStart)
        #expect(transcript.liveActivityLabel(isPreparingPrompt: false) == "正在思考…")
        transcript.apply(.toolExecutionStart(toolCallId: "c1", toolName: "web_search", argsPreview: "{}"))
        #expect(transcript.liveActivityLabel(isPreparingPrompt: false) == "正在检索公开资料…")
        transcript.apply(.messageUpdate(delta: .textStart(contentIndex: 1), usage: nil))
        transcript.apply(.messageUpdate(delta: .textDelta(contentIndex: 1, delta: "回答正文"), usage: nil))
        #expect(transcript.liveActivityLabel(isPreparingPrompt: false) == "正在回复…")
        transcript.apply(.messageEnd(PiWireMessage(role: "assistant", text: "回答正文", blocks: [.text("回答正文")], stopReason: "toolUse")))
        #expect(transcript.isStreaming)
        #expect(transcript.liveActivityLabel(isPreparingPrompt: false) != nil) // A step boundary must not remove the whole-run status.
        transcript.apply(.messageStart(PiWireMessage(role: "assistant", text: "", blocks: [])))
        #expect(transcript.liveActivityLabel(isPreparingPrompt: false) == "正在思考…")
        transcript.apply(.agentSettled(aborted: false))
        #expect(transcript.liveActivityLabel(isPreparingPrompt: false) == nil)
    }

    @Test func inlineThinkingActivityDisappearsWhenVisibleTextBeginsStreaming() {
        var transcript = PiChatTranscript()
        #expect(transcript.inlineThinkingActivityLabel(isPreparingPrompt: true) == "正在整理页面信息…")
        transcript.apply(.agentStart)
        #expect(transcript.inlineThinkingActivityLabel(isPreparingPrompt: false) == "正在思考…")
        transcript.apply(.toolExecutionStart(toolCallId: "t1", toolName: "web_search", argsPreview: "{}"))
        #expect(transcript.inlineThinkingActivityLabel(isPreparingPrompt: false) == "正在检索公开资料…")
        transcript.apply(.messageUpdate(delta: .textStart(contentIndex: 1), usage: nil))
        transcript.apply(.messageUpdate(delta: .textDelta(contentIndex: 1, delta: "开始输出回答"), usage: nil))
        #expect(transcript.inlineThinkingActivityLabel(isPreparingPrompt: false) == nil)
        transcript.apply(.messageEnd(PiWireMessage(role: "assistant", text: "开始输出回答", blocks: [.text("开始输出回答")], stopReason: "stop")))
        transcript.apply(.agentSettled(aborted: false))
        #expect(transcript.inlineThinkingActivityLabel(isPreparingPrompt: false) == nil)
    }

    @Test func detectsArxivPDFEndpointsWithoutGuessingHTMLOrUnrelatedHosts() {
        for raw in ["https://arxiv.org/pdf/2310.15008", "https://arxiv.org/pdf/2310.15008v2#page=3",
                    "https://www.arxiv.org/pdf/2301.00001", "https://arxiv.org/pdf/hep-th/9901001",
                    "https://arxiv.org/pdf/math.AG/0309136v1"] {
            #expect(CompanionPrivacy.looksLikePDFURL(raw), "Expected native PDF route: \(raw)")
        }
        for raw in ["https://arxiv.org/abs/2310.15008", "https://arxiv.org/html/2310.15008",
                    "https://arxiv.org/pdf/2310.15008/other", "https://arxiv.org/pdf/invalid",
                    "https://arxiv.org.evil.example/pdf/2310.15008", "https://example.com/pdf/2310.15008",
                    "https://user:secret@arxiv.org/pdf/2310.15008", "file:///pdf/2310.15008"] {
            #expect(!CompanionPrivacy.looksLikePDFURL(raw), "Not a known PDF endpoint: \(raw)")
        }
    }

    @Test func sameDocumentURLIgnoresFragmentAndDetectsPublicPDF() {
        #expect(CompanionPrivacy.sameDocumentURL("https://example.com/paper.html#sec2", "https://example.com/paper.html"))
        #expect(CompanionPrivacy.sameDocumentURL("https://example.com", "https://example.com/"))
        #expect(!CompanionPrivacy.sameDocumentURL("https://example.com/a", "https://example.com/b"))
        #expect(CompanionPrivacy.looksLikePDFURL("https://www.eecs.tufts.edu/~dvotipka/files/papers/VotipkaGhidraEuroSP2021.pdf"))
        #expect(!CompanionPrivacy.looksLikePDFURL("http://localhost/local.pdf"))
        #expect(!CompanionPrivacy.looksLikePDFURL("https://example.com/article.html"))
    }
}
