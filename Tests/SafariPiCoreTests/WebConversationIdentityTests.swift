import Foundation
import Testing
@testable import SafariPiCore

struct WebConversationIdentityTests {
    @Test func normalizesTrackingParamsAndPreservesSemanticParams() {
        let a = WebConversationIdentity.identify("https://www.bilibili.com/video/BV1xx411c7mD/?spm_id_from=333.1007&vd_source=abc&p=2#reply")
        let b = WebConversationIdentity.identify("https://www.bilibili.com/video/BV1xx411c7mD?p=2&utm_source=share")
        let c = WebConversationIdentity.identify("https://www.bilibili.com/video/BV1xx411c7mD?p=3")
        #expect(a != nil && b != nil && c != nil)
        #expect(a?.pageKey == b?.pageKey)
        #expect(a?.pageKey != c?.pageKey)
        #expect(a?.siteHost == "bilibili.com")
        #expect(b?.siteHost == "bilibili.com")

        let yt1 = WebConversationIdentity.identify("https://www.youtube.com/watch?v=dQw4w9WgXcQ&t=45s&si=xyz")
        let yt2 = WebConversationIdentity.identify("https://www.youtube.com/watch?v=dQw4w9WgXcQ&feature=youtu.be")
        let ytOther = WebConversationIdentity.identify("https://www.youtube.com/watch?v=otherVideo99")
        #expect(yt1?.pageKey == yt2?.pageKey)
        #expect(yt1?.pageKey != ytOther?.pageKey)
        #expect(yt1?.siteHost == "youtube.com")

        let searchA = WebConversationIdentity.identify("https://www.google.com/search?q=swift+concurrency&rlz=1C5&ved=123")
        let searchB = WebConversationIdentity.identify("https://www.google.com/search?q=swift+concurrency&oq=swift")
        let searchC = WebConversationIdentity.identify("https://www.google.com/search?q=macos+accessibility")
        #expect(searchA?.pageKey == searchB?.pageKey)
        #expect(searchA?.pageKey != searchC?.pageKey)
        #expect(searchA?.siteHost == "google.com")
    }

    @Test func stripsSensitiveParamsAndRejectsNonPublicOrSensitivePages() {
        // CompanionPrivacy rejects explicit auth/token URLs outright.
        #expect(WebConversationIdentity.identify("https://docs.example.org/guide?page=3&access_token=secret123") == nil)

        // Non-blocked tracking/ephemeral params (like nonce/sig/utm_*) are stripped cleanly.
        let noisy = WebConversationIdentity.identify("https://docs.example.org/guide?page=3&nonce=xyz999&sig=abc&utm_campaign=fall")
        let clean = WebConversationIdentity.identify("https://docs.example.org/guide?page=3")
        #expect(noisy?.pageKey == clean?.pageKey)
        #expect(noisy?.pageKey.contains("xyz999") == false)
        #expect(noisy?.pageKey.contains("sig=") == false)

        #expect(WebConversationIdentity.identify("https://example.org/login") == nil)
        #expect(WebConversationIdentity.identify("http://localhost:8080/app") == nil)
        #expect(WebConversationIdentity.identify("file:///tmp/test.html") == nil)
        #expect(WebConversationIdentity.identify("about:blank") == nil)
    }

    @Test func bindingKeyPrefersNativeTabGroupAndDeterministicScopeIDIsValidUUID() {
        let groupKey = WebConversationIdentity.bindingKey(url: "https://example.org/a", nativeTabGroup: "论文阅读")
        #expect(groupKey == "tabgroup:论文阅读")

        let pageKey = WebConversationIdentity.bindingKey(url: "https://example.org/a/?utm_medium=email", nativeTabGroup: nil)
        let pageKey2 = WebConversationIdentity.bindingKey(url: "https://example.org/a", nativeTabGroup: "   ")
        #expect(pageKey == pageKey2)
        #expect(pageKey?.hasPrefix("page:") == true)

        let id1 = WebConversationIdentity.deterministicScopeID(forPageKey: "https://example.org/a")
        let id2 = WebConversationIdentity.deterministicScopeID(forPageKey: "https://example.org/a")
        let idOther = WebConversationIdentity.deterministicScopeID(forPageKey: "https://example.org/b")
        #expect(id1 == id2 && id1 != idOther)
        #expect(UUID(uuidString: id1) != nil)
        #expect(UUID(uuidString: idOther) != nil)
    }
}
