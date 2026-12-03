import Testing
@testable import SafariPiCore

struct WebsiteCategoryTests {
    @Test func detectsCommonWebsiteTypesAccurately() {
        #expect(WebsiteCategory.detect(url: "https://www.google.com/search?q=NASA+wing+lift") == .search)
        #expect(WebsiteCategory.detect(url: "https://www.baidu.com/s?wd=升力原理") == .search)
        #expect(WebsiteCategory.detect(url: "https://github.com/search?q=safapi") == .search)
        #expect(WebsiteCategory.detect(url: "https://arxiv.org/search/?query=attention") == .search)

        #expect(WebsiteCategory.detect(url: "https://arxiv.org/abs/2401.12345") == .paper)
        #expect(WebsiteCategory.detect(url: "https://example.org/file.pdf") == .paper)
        #expect(WebsiteCategory.detect(url: "https://example.org/report", pageKind: "pdf") == .paper)
        #expect(WebsiteCategory.detect(url: "https://openreview.net/forum?id=abc") == .paper)

        #expect(WebsiteCategory.detect(url: "https://github.com/apple/swift/pull/1234") == .code)
        #expect(WebsiteCategory.detect(url: "https://gitlab.com/org/repo") == .code)

        #expect(WebsiteCategory.detect(url: "https://developer.apple.com/documentation/swiftui") == .docs)
        #expect(WebsiteCategory.detect(url: "https://developer.mozilla.org/en-US/docs/Web/API/CSS_Custom_Highlight_API") == .docs)
        #expect(WebsiteCategory.detect(url: "https://docs.python.org/3/library/asyncio.html") == .docs)
        #expect(WebsiteCategory.detect(url: "https://example.org/en/docs/getting-started") == .docs)

        #expect(WebsiteCategory.detect(url: "https://zh.wikipedia.org/wiki/伯努利定律") == .encyclopedia)
        #expect(WebsiteCategory.detect(url: "https://wiki.archlinux.org/title/Systemd") == .encyclopedia)

        #expect(WebsiteCategory.detect(url: "https://stackoverflow.com/questions/12345/swift") == .discussion)
        #expect(WebsiteCategory.detect(url: "https://www.zhihu.com/question/123456") == .discussion)
        #expect(WebsiteCategory.detect(url: "https://www.reddit.com/r/swift/comments/abc/test") == .discussion)

        #expect(WebsiteCategory.detect(url: "https://zhuanlan.zhihu.com/p/123456") == .newsArticle)
        #expect(WebsiteCategory.detect(url: "https://sspai.com/post/99999") == .newsArticle)
        #expect(WebsiteCategory.detect(url: "https://example.org/blog/how-wings-work") == .newsArticle)

        #expect(WebsiteCategory.detect(url: "https://www.bilibili.com/video/BV1xx411c7mD") == .video)
        #expect(WebsiteCategory.detect(url: "https://www.youtube.com/watch?v=abcdefghijk") == .video)
        #expect(WebsiteCategory.detect(url: "https://example.org/lesson", hasVideo: true) == .video)

        #expect(WebsiteCategory.detect(url: "https://example.org/about") == .general)
        #expect(WebsiteCategory.detect(url: "http://localhost:8000/docs") == .general)
        #expect(WebsiteCategory.detect(url: "javascript:alert(1)") == .general)
    }
}
