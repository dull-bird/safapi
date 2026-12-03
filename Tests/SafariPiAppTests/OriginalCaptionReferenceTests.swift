import Foundation
import Testing
@testable import SafariPiApp

private actor ReferenceFetches {
    var calls: [URL] = []
    func fetch(_ url: URL) -> PublicYouTubeCaptionsReader.Document {
        calls.append(url)
        return .init(sourceURL: url, videoID: "abcdefghijk", title: "Original", channel: "Creator", duration: 600,
                     languageCode: "en", isAutomatic: true, cues: [.init(start: 500, end: 505, text: "A future original cue")], characters: 21, truncated: false)
    }
}
@MainActor struct OriginalCaptionReferenceTests {
    private func settle(_ reference: OriginalCaptionReference) async throws {
        for _ in 0..<300 {
            if !reference.status.hasSuffix("…") { return }
            try await Task.sleep(for: .milliseconds(1))
        }
        throw CocoaError(.fileReadUnknown)
    }
    @Test func explicitOriginalLinkFetchesOnceWithoutSearchAndRemainsReferenceOnly() async throws {
        let recorder = ReferenceFetches()
        let reference = OriginalCaptionReference(fetch: { await recorder.fetch($0) })
        var searches = 0
        reference.search = { _ in searches += 1; return [] }
        let metadata: [String: Any] = ["description": "原版 https://youtu.be/abcdefghijk"]
        reference.consider(key: "doc-a", url: "https://bilibili.com/video/BV1D1Wo63ExH/", title: "Lesson", metadata: metadata, verify: { true })
        try await settle(reference)
        #expect(reference.document != nil && searches == 0)
        #expect(await recorder.calls.count == 1)
        let context = reference.context(for: "https://bilibili.com/video/BV1D1Wo63ExH/")
        #expect(context?["referenceOnly"] as? Bool == true)
        #expect(context?["timelineAlignment"] as? String != nil)
        #expect(reference.context(for: "https://bilibili.com/") == nil)
        reference.consider(key: "doc-a", url: "https://bilibili.com/video/BV1D1Wo63ExH/", title: "Lesson", metadata: metadata, verify: { true })
        #expect(await recorder.calls.count == 1)
        reference.cancel()
        #expect(reference.document == nil && reference.status.isEmpty)
    }
    @Test func ambiguousDescriptionAndSearchCandidatesAreNotArbitrarilyDownloaded() async throws {
        let recorder = ReferenceFetches()
        let reference = OriginalCaptionReference(fetch: { await recorder.fetch($0) })
        var searches = 0
        reference.search = { _ in searches += 1; return ["https://youtu.be/abcdefghijk", "https://youtu.be/1234567890_"] }
        reference.consider(key: "doc-a", url: "https://bilibili.com/video/BV1D1Wo63ExH/", title: "Lesson",
                           metadata: ["links": ["https://youtu.be/abcdefghijk", "https://youtu.be/1234567890_"]], verify: { true })
        try await settle(reference)
        #expect(searches == 0 && reference.candidates.count == 2)
        #expect(await recorder.calls.isEmpty)
        reference.cancel()
        reference.consider(key: "doc-b", url: "https://bilibili.com/video/BV1D1Wo63ExH/", title: "Public title", metadata: [:], verify: { true })
        try await settle(reference)
        #expect(searches == 1 && reference.candidates.count == 2 && reference.document == nil)
        #expect(await recorder.calls.isEmpty)
        reference.cancel()
    }
    @Test func revokedSourceDoesNotSearchOrFetchAndFailureDoesNotBecomeAbsence() async throws {
        let recorder = ReferenceFetches()
        let reference = OriginalCaptionReference(fetch: { await recorder.fetch($0) })
        var searches = 0
        reference.search = { _ in searches += 1; return [] }
        reference.consider(key: "stale", url: "https://bilibili.com/video/BV1D1Wo63ExH/", title: "Lesson", metadata: [:], verify: { false })
        try await settle(reference)
        #expect(searches == 0 && reference.document == nil)
        #expect(!reference.status.hasSuffix("…"))
        #expect(await recorder.calls.isEmpty)
        let denied = OriginalCaptionReference(fetch: { _ in throw PublicYouTubeCaptionsReader.Failure.accessRestricted })
        denied.consider(key: "denied", url: "https://bilibili.com/video/BV1D1Wo63ExH/", title: "Lesson",
                        metadata: ["links": ["https://youtu.be/abcdefghijk"]], verify: { true })
        try await settle(denied)
        #expect(denied.status.contains("拒绝公开访问") && denied.document == nil)
        reference.cancel(); denied.cancel()
    }
}
