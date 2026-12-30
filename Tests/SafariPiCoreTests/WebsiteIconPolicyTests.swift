import Foundation
import Testing
@testable import SafariPiCore

struct WebsiteIconPolicyTests {
    @Test func sameOriginRasterOnlyAndOriginFallbackDoesNotLeakPagePath() {
        let page = "https://papers.example.org/private-reading-title?v=2#part"
        #expect(WebsiteIconPolicy.resourceURL(nil, pageURL: page)?.absoluteString == "https://papers.example.org/favicon.ico")
        #expect(WebsiteIconPolicy.resourceURL("https://papers.example.org/assets/icon.png?v=3#unused", pageURL: page)?.absoluteString == "https://papers.example.org/assets/icon.png?v=3")
        for bad in ["https://lookup.example.com/icon.png", "http://papers.example.org/icon.png", "https://user:pass@papers.example.org/icon.ico", "https://papers.example.org/icon.svg", "data:image/png;base64,AA", "https://papers.example.org:8443/icon.ico", "https://papers.example.org/icon.png?token=secret", "https://papers.example.org/icon.png?user_id=123"] {
            #expect(WebsiteIconPolicy.resourceURL(bad, pageURL: page) == nil)
        }
    }
    @Test func sensitiveOrLocalPagesDoNotCauseAnyIconRequest() {
        for page in ["file:///tmp/test.html", "https://localhost/read", "http://127.0.0.1/", "https://mail.google.com/mail/u/0", "https://example.org/login", "https://example.org/read?access_token=secret", "http://example.org/", "https://example.org:8443/"] {
            #expect(WebsiteIconPolicy.resourceURL(nil, pageURL: page) == nil)
            #expect(WebsiteIconPolicy.hostFallbackURLs(for: page).isEmpty)
        }
    }

    @Test func declaredCandidatesRedirectsAndFallbacksRespectPrivacyBoundaries() {
        let page = "https://zhuanlan.zhihu.com/p/12345"
        #expect(WebsiteIconPolicy.registrableDomain(for: "static.zhihu.com") == "zhihu.com")
        #expect(WebsiteIconPolicy.registrableDomain(for: "docs.example.com.cn") == "example.com.cn")
        #expect(WebsiteIconPolicy.isSameSiteHost("zhuanlan.zhihu.com", "static.zhihu.com"))
        #expect(!WebsiteIconPolicy.isSameSiteHost("zhuanlan.zhihu.com", "tracker.example.net"))

        #expect(WebsiteIconPolicy.safeDeclaredIconURL("https://static.zhihu.com/heifetz/favicon.ico?v=1.2.3", pageURL: page)?.absoluteString == "https://static.zhihu.com/heifetz/favicon.ico?v=1.2.3")
        #expect(WebsiteIconPolicy.safeDeclaredIconURL("https://github.githubassets.com/favicons/favicon.png", pageURL: "https://github.com/apple/swift")?.absoluteString == "https://github.githubassets.com/favicons/favicon.png")
        #expect(WebsiteIconPolicy.safeDeclaredIconURL("https://example.org/icon?size=32", pageURL: "https://example.org/docs")?.absoluteString == "https://example.org/icon?size=32")

        for rejected in [
            "https://www.google.com/s2/favicons?domain=zhihu.com",
            "https://icons.duckduckgo.com/ip3/zhihu.com.ico",
            "https://static.zhihu.com/logo.svg",
            "https://static.zhihu.com/icon.png?token=abc",
            "http://static.zhihu.com/favicon.ico",
            "https://user:pass@static.zhihu.com/favicon.ico"
        ] {
            #expect(WebsiteIconPolicy.safeDeclaredIconURL(rejected, pageURL: page) == nil)
        }

        let src = URL(string: "https://arxiv.org/favicon.ico")!
        #expect(WebsiteIconPolicy.allowsRedirect(from: src, to: URL(string: "https://static.arxiv.org/icons/favicon.ico")!))
        #expect(!WebsiteIconPolicy.allowsRedirect(from: src, to: URL(string: "https://tracker.example.net/favicon.ico")!))
        #expect(!WebsiteIconPolicy.allowsRedirect(from: src, to: URL(string: "http://static.arxiv.org/icons/favicon.ico")!))

        let fallbacks = WebsiteIconPolicy.hostFallbackURLs(for: "https://docs.github.com/en/get-started")
        #expect(fallbacks.map(\.absoluteString).contains("https://docs.github.com/favicon.ico"))
        #expect(fallbacks.map(\.absoluteString).contains("https://github.com/favicon.ico"))

        #expect(WebsiteIconPolicy.monogramText(for: "https://www.github.com/apple/swift") == "G")
        #expect(WebsiteIconPolicy.monogramHue(for: "github.com") == WebsiteIconPolicy.monogramHue(for: "https://www.github.com/foo"))
    }
}
