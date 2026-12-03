import Foundation
import Testing
@testable import SafariPiCore

struct VideoCompanionStateTests {
    @Test func siteDetectionIsHostBoundAndDoesNotImplyReadingConsent() {
        #expect(VideoSite.detect("https://www.bilibili.com/video/BV1xx411c7mD") == .bilibili)
        #expect(VideoSite.detect("https://m.youtube.com/watch?v=abcdefghijk") == .youtube)
        #expect(VideoSite.detect("https://youtube.com.evil.example/video") == nil)
        #expect(VideoSite.detect("http://127.0.0.1/video") == nil)
        #expect(VideoSite.detect("https://example.com/video") == nil)
        for url in ["https://www.bilibili.com/", "https://www.bilibili.com/v/dynamic", "https://youtube.com/", "https://youtube.com/feed/subscriptions", "https://youtube.com/watch", "https://youtube.com/shorts", "https://youtu.be/abcdefghijk"] {
            #expect(VideoSite.detect(url) == nil)
            #expect(!VideoSite.permitsDefaultProbe(url))
            #expect(VideoSite.isFeed(url))
        }
        #expect(VideoSite.detect("https://youtube.com/shorts/abcdefghijk") == .youtube)
        #expect(VideoSite.isFeed("https://example.org/feed"))
    }
    @Test func rewindRetainsSeenPromptsAndSkippedFuturePromptsRemainHidden() {
        var state = VideoCompanionState()
        let points: [VideoCompanionState.Point] = [
            .init(id: "cue_0", start: 10, end: 14, revealAt: 14),
            .init(id: "cue_1", start: 120, end: 124, revealAt: 124)
        ]
        let check1 = state.configure(documentID: "doc", planID: "plan", points: points)
        #expect(check1)
        let check2 = !state.reveal(documentID: "doc", planID: "plan", id: "cue_0", reachedAt: 10, message: "Too early", source: "subtitle rule")
        #expect(check2)
        let check3 = state.reveal(documentID: "doc", planID: "plan", id: "cue_0", reachedAt: 14, message: "已看过的定义", source: "subtitle rule")
        #expect(check3)
        state.progress(documentID: "doc", planID: "plan", time: 1, duration: 600, paused: true)
        #expect(state.moments.map(\.id) == ["cue_0"])
        state.progress(documentID: "doc", planID: "plan", time: 500, duration: 600, paused: false)
        #expect(state.moments.map(\.id) == ["cue_0"]) // Seek alone never unlocks skipped content.
        let check4 = !state.reveal(documentID: "old", planID: "plan", id: "cue_1", reachedAt: 500, message: "Stale", source: "")
        #expect(check4)
        let check5 = !state.reveal(documentID: "doc", planID: "plan", id: "invented", reachedAt: 500, message: "Invented", source: "")
        #expect(check5)
        let check6 = !state.reveal(documentID: "doc", planID: "plan", id: "cue_0", reachedAt: 14, message: "Must not rewrite old prompt", source: "model precomputed")
        #expect(check6)
        #expect(state.moments.first?.message == "已看过的定义")
        let check7 = state.configure(documentID: "doc", planID: "plan", points: points)
        #expect(check7)
        #expect(state.moments.count == 1)
        let check8 = state.configure(documentID: "new-doc", planID: "new-plan", points: points)
        #expect(check8)
        #expect(state.moments.isEmpty)
    }
    @Test func anEarlierNewlyWatchedCueBecomesCurrentWithoutRemovingLaterSeenHints() {
        var state = VideoCompanionState()
        let configured = state.configure(documentID: "doc", planID: "plan", points: [
            .init(id: "early", start: 10, end: 14, revealAt: 14), .init(id: "later", start: 120, end: 124, revealAt: 124)])
        #expect(configured)
        let later = state.reveal(documentID: "doc", planID: "plan", id: "later", reachedAt: 124, message: "已看过的后段", source: "subtitle excerpt")
        let earlier = state.reveal(documentID: "doc", planID: "plan", id: "early", reachedAt: 14, message: "回看时首次播放的前段", source: "subtitle excerpt")
        #expect(later && earlier)
        #expect(state.moments.map(\.id) == ["early", "later"])
        #expect(state.mostRecentMoment?.id == "early")
        state.progress(documentID: "doc", planID: "plan", time: 2, duration: 300, paused: true)
        #expect(state.moments.count == 2 && state.mostRecentMoment?.id == "early")
    }
    @Test func malformedPlansAndUnboundedTimesAreRejected() {
        var state = VideoCompanionState()
        let check9 = !state.configure(documentID: "doc", planID: "plan", points: [.init(id: "bad", start: 10, end: 4, revealAt: 4)])
        #expect(check9)
        let check10 = !state.configure(documentID: "doc", planID: "plan", points: [.init(id: "nan", start: .nan, end: 10, revealAt: 10)])
        #expect(check10)
        let point = VideoCompanionState.Point(id: "x", start: 0, end: 4, revealAt: 4)
        let check11 = !state.configure(documentID: "doc", planID: "plan", points: Array(repeating: point, count: 25))
        #expect(check11)
        #expect(VideoCompanionState.timestamp(.infinity) == "0:00")
        #expect(VideoCompanionState.timestamp(3661) == "1:01:01")
    }
}
