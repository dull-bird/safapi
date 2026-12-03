import Foundation
import Testing
@testable import SafariPiCore

struct ChatRetentionPolicyTests {
    private let now = Date(timeIntervalSince1970: 2_000_000_000)
    private func user(_ date: Date, text: String = "question") -> ChatEntry { ChatEntry(role: .user, text: text, timestamp: date) }

    @Test func preferenceDefaultsRoundTripsAndRejectsMalformedOrDestructiveCoercion() throws {
        #expect(try ChatRetentionPolicy(preference: nil) == .days(30))
        for policy in [ChatRetentionPolicy.days(1), .days(30), .days(36_500), .forever] {
            #expect(try ChatRetentionPolicy(preference: policy.encodedPreference()) == policy)
        }
        for raw in ["", "30", "v2:days:30", "v1:days:0", "v1:days:-1", "v1:days:30.0", "v1:days: 30", "v1:days:030", "v1:days:36501", "v1:days:999999999999999999999999999", "v1:forever "] {
            #expect(throws: (any Error).self) { try ChatRetentionPolicy(preference: raw) }
        }
        #expect(try ChatRetentionPolicy.customDays(" 0030 ") == .days(30))
        for raw in ["-1", "+30", "1.5", "0", "３０", "3 0"] {
            #expect(throws: (any Error).self) { try ChatRetentionPolicy.customDays(raw) }
        }
        #expect(throws: (any Error).self) { try ChatRetentionPolicy.days(0).encodedPreference() }
    }

    @Test func cutoffIsStrictAndNotArchiveMtimeOrMetadata() {
        let cutoff = now.addingTimeInterval(-30 * 86_400)
        #expect(ChatRetentionPolicy.days(30).eligibility(entries: [user(cutoff)], now: now) == .keep(.notExpired))
        #expect(ChatRetentionPolicy.days(30).eligibility(entries: [user(cutoff.addingTimeInterval(-0.01))], now: now) == .expired(lastActivity: cutoff.addingTimeInterval(-0.01)))
        #expect(ChatRetentionPolicy.forever.eligibility(entries: [user(.distantPast)], now: now) == .keep(.forever))
        #expect(ChatRetentionPolicy.days(Int.max).eligibility(entries: [user(.distantPast)], now: now) == .keep(.invalidPolicy))
    }

    @Test func noticesToolsErrorsAndThinkingDoNotRefreshSubstantiveClock() {
        let old = now.addingTimeInterval(-40 * 86_400)
        let ignored = [ChatEntry(role: .notice(.info), text: "reconnected", timestamp: now),
            ChatEntry(role: .assistant, errorMessage: "provider error", timestamp: now),
            ChatEntry(role: .assistant, blocks: [.init(id: "thought", contentIndex: 0, kind: .thinking(text: "thinking", isStreaming: false))], timestamp: now),
            ChatEntry(role: .assistant, blocks: [.init(id: "tool", contentIndex: 0, kind: .toolCall(toolCallId: "t", name: "safari_read_tab", argsPreview: "", outputPreview: "output", isRunning: false, isError: false, durationMs: 1))], timestamp: now)]
        #expect(ChatRetentionPolicy.days(30).eligibility(entries: [user(old)] + ignored, now: now) == .expired(lastActivity: old))
        #expect(ChatRetentionPolicy.days(30).eligibility(entries: ignored, now: now) == .keep(.noActivity))
    }

    @Test func attachmentsPreparedRepliesAndPartialRenderedAnswersAreSubstantive() {
        let old = now.addingTimeInterval(-40 * 86_400)
        let attachment = ChatAttachmentSummary(id: "a", label: "Reference", detail: "https://example.test/", kind: .tabLink)
        let withAttachment = ChatEntry(role: .user, attachments: [attachment], timestamp: now)
        #expect(ChatRetentionPolicy.days(30).eligibility(entries: [user(old), withAttachment], now: now) == .keep(.notExpired))
        var transcript = PiChatTranscript()
        transcript.appendPreparedAssistant(text: "Prepared summary", model: "test/model", id: "p", timestamp: now)
        #expect(ChatRetentionPolicy.days(30).eligibility(entries: [user(old)] + transcript.entries, now: now) == .keep(.notExpired))
        let partial = ChatEntry(role: .assistant, text: "Partial answer", stopReason: "error", errorMessage: "stream failed", timestamp: now)
        #expect(ChatRetentionPolicy.days(30).eligibility(entries: [user(old), partial], now: now) == .keep(.notExpired))
    }

    @Test func futureInvalidDatesAndUnfinishedPayloadsCannotAuthorizeExpiry() {
        let policy = ChatRetentionPolicy.days(30)
        #expect(policy.eligibility(entries: [user(now.addingTimeInterval(1))], now: now) == .keep(.futureActivity))
        #expect(policy.eligibility(entries: [user(Date(timeIntervalSince1970: .nan))], now: now) == .keep(.invalidDate))
        #expect(policy.eligibility(entries: [user(.distantPast)], now: Date(timeIntervalSince1970: .infinity)) == .keep(.invalidDate))
        #expect(policy.eligibility(entries: [user(.distantPast)], now: now, isStreaming: true) == .keep(.unfinished))
        #expect(policy.eligibility(entries: [ChatEntry(role: .assistant, text: "unfinished", isStreaming: true, timestamp: .distantPast)], now: now) == .keep(.unfinished))
    }
}
