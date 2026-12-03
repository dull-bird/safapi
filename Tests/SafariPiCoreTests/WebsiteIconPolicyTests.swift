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
        }
    }
}
