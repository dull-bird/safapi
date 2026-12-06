import Foundation
import Testing
@testable import SafariPiApp
import SafariPiCore

@MainActor struct TranscriptPresentationTests {
    @Test func streamingPatchDoesNotResendLargeCompletedHistory() throws {
        var transcript = PiChatTranscript()
        for index in 0..<50 {
            transcript.appendPreparedAssistant(text: String(repeating: "Completed evidence ", count: 2_000),
                model: "synthetic", id: "history-\(index)")
        }
        transcript.apply(.agentStart)
        transcript.apply(.messageUpdate(delta: .textStart(contentIndex: 0), usage: nil))
        transcript.apply(.messageUpdate(delta: .textDelta(contentIndex: 0, delta: "Small current answer"), usage: nil))
        let cache = TranscriptPresentationCache()
        func snapshot() -> ChatTranscriptPayload {
            ChatTranscriptPayload(transcript: transcript, scopeKey: "A/g1", fontSize: 14, fontFamily: .system,
                                  showProcessRecords: false, collapsed: [], emptyWarning: nil, cache: cache)
        }
        let initial = snapshot()
        let full = try JSONEncoder().encode(ChatTranscriptUpdate(initial, previous: nil))
        #expect(full.count > 1_000_000)
        transcript.apply(.messageUpdate(delta: .textDelta(contentIndex: 0, delta: " with a short update"), usage: nil))
        let next = snapshot(), update = ChatTranscriptUpdate(snapshot(), previous: initial)
        #expect(next.entries.first?.revision == initial.entries.first?.revision)
        #expect(next.entries.last?.revision != initial.entries.last?.revision)
        #expect(update.patch && update.entries.count == 1 && update.order == nil)
        let delta = try JSONEncoder().encode(update)
        #expect(delta.count < 2_000)
        #expect(delta.count * 500 < full.count)
        #expect(next.entries.allSatisfy { $0.text.isEmpty }) // Assistant prose is transmitted once, not three times.
    }
    @Test func aggregateTextBudgetBoundsLargeSharedOriginalsBeforeBridgeEncoding() throws {
        var transcript = PiChatTranscript()
        let large = String(repeating: "阅读文本", count: 50_000)
        for index in 0..<1001 { transcript.appendPreparedAssistant(text: large, model: "synthetic", id: "large-\(index)") }
        let payload = ChatTranscriptPayload(transcript: transcript, scopeKey: "large/g1", fontSize: 14, fontFamily: .system,
            showProcessRecords: false, collapsed: [], emptyWarning: nil, cache: TranscriptPresentationCache())
        #expect(payload.entries.count == 1001)
        #expect(payload.entries.reduce(0) { $0 + $1.markdown.utf8.count + ($1.modelName?.utf8.count ?? 0) } <= TranscriptTextBudget.maximumBytes)
        #expect(payload.entries.allSatisfy { $0.presentationTruncated && $0.hasText })
        #expect(try JSONEncoder().encode(ChatTranscriptUpdate(payload, previous: nil)).count < 3_000_000)
        #expect(transcript.entries.first?.plainText == large) // No original is deleted or rewritten.
        #expect(TranscriptCopyPolicy.text(original: transcript.entries.last, supplied: nil) == large)
    }
    @Test func boundedHistoryPagesKeepOlderOriginalsReachableWithoutOversizedPayloads() {
        var transcript = PiChatTranscript()
        for index in 0..<2001 { transcript.appendPreparedAssistant(text: "entry \(index)", model: "synthetic", id: "e-\(index)") }
        func page(_ value: Int) -> ChatTranscriptPayload {
            ChatTranscriptPayload(transcript: transcript, scopeKey: "pages/g1", fontSize: 14, fontFamily: .system,
                showProcessRecords: false, collapsed: [], emptyWarning: nil, page: value)
        }
        let recent = page(0), older = page(1)
        #expect(recent.entries.count == 2000 && recent.entries.last?.id == "e-2000")
        #expect(older.entries.map(\.id) == ["e-0"])
        #expect(recent.historyPageCount == 2 && older.historyPage == 1)
        #expect(recent.scopeKey != older.scopeKey) // Old-page callbacks fail the same scope fence.
        #expect(page(.max).entries == older.entries)
        #expect(TranscriptTextBudget.prefix("A读B", bytes: 3) == "A")
    }
    @Test func originalCopyIsCompleteEvenWhenUTF8ExceedsPreviewBridgeLimit() {
        let original = ChatEntry(role: .assistant, text: String(repeating: "读", count: 300_000))
        #expect(original.plainText.utf8.count > 800_000)
        #expect(TranscriptCopyPolicy.text(original: original, supplied: nil) == original.plainText)
        #expect(TranscriptCopyPolicy.text(original: nil, supplied: original.plainText) == nil)
        #expect(TranscriptCopyPolicy.text(original: nil, supplied: "small code") == "small code")
    }
    @Test func hidesAutomaticPageBodyAttachmentChipOutsideDiagnosticsMode() {
        var transcript = PiChatTranscript()
        transcript.appendLocalUserMessage(
            displayText: "输入输出是什么",
            attachments: [
                ChatAttachmentSummary(id: "body:34205:27", label: "正文：3DDFA-V3", detail: "18394 字符", kind: .pageBody),
                ChatAttachmentSummary(id: "sel:abc123", label: "选区：demo.py", detail: "3DDFA-V3，120 字符", kind: .pageBody),
                ChatAttachmentSummary(id: "quote:Pi:1", label: "引用(Pi)：说明", detail: "20 字符", kind: .tabLink)
            ]
        )
        let normal = ChatTranscriptPayload(transcript: transcript, scopeKey: "chip/g1", fontSize: 14, fontFamily: .system,
            showProcessRecords: false, collapsed: [], emptyWarning: nil)
        #expect(normal.entries.first?.attachments == ["选区：demo.py", "引用(Pi)：说明"])

        let diagnostics = ChatTranscriptPayload(transcript: transcript, scopeKey: "chip/g1", fontSize: 14, fontFamily: .system,
            showProcessRecords: true, collapsed: [], emptyWarning: nil)
        #expect(diagnostics.entries.first?.attachments == ["正文：3DDFA-V3", "选区：demo.py", "引用(Pi)：说明"])
    }

    @Test func patchUpdatePropagatesLiveActivityTransitions() {
        var transcript = PiChatTranscript()
        transcript.appendLocalUserMessage(displayText: "解释这个设计", attachments: [])
        let cache = TranscriptPresentationCache()
        func makePayload(activity: String?) -> ChatTranscriptPayload {
            ChatTranscriptPayload(transcript: transcript, scopeKey: "think/g1", fontSize: 14, fontFamily: .system,
                                  showProcessRecords: false, collapsed: [], emptyWarning: nil, liveActivity: activity, cache: cache)
        }
        let p1 = makePayload(activity: "正在整理页面信息…")
        let u1 = ChatTranscriptUpdate(makePayload(activity: "正在思考…"), previous: p1)
        #expect(u1.patch && u1.liveActivity == "正在思考…")
        let u2 = ChatTranscriptUpdate(makePayload(activity: nil), previous: makePayload(activity: "正在思考…"))
        #expect(u2.patch && u2.liveActivity == nil)
    }
}
