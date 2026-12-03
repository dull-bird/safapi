import Foundation
import Testing
@testable import SafariPiCore

struct OriginalVideoSourceTests {
    @Test func explicitDescriptionLinksNormalizeWithoutGuessingUploadAlignment() {
        let urls = OriginalVideoSourcePolicy.linkedURLs(description: "原版 https://www.youtube.com/watch?v=iXWSYlAX5Lg。中英字幕由本频道制作。", links: ["https://youtu.be/iXWSYlAX5Lg?si=tracking"])
        #expect(urls.map(\.absoluteString) == ["https://www.youtube.com/watch?v=iXWSYlAX5Lg"])
        #expect(OriginalVideoSourcePolicy.youtubeURL("https://m.youtube.com/shorts/iXWSYlAX5Lg")?.host == "www.youtube.com")
        for bad in ["https://youtube.com.evil.example/watch?v=iXWSYlAX5Lg", "https://www.youtube.com:444/watch?v=iXWSYlAX5Lg", "https://user:pass@www.youtube.com/watch?v=iXWSYlAX5Lg", "https://www.youtube.com/watch?v=iXWSYlAX5Lg&v=abcdefghijk", "https://www.youtube.com/feed/subscriptions", "https://www.youtube.com/watch?v=too-short"] {
            #expect(OriginalVideoSourcePolicy.youtubeURL(bad) == nil)
        }
    }
    @Test func discoveryIsBoundedAndMultipleLinksRemainAmbiguous() {
        let links = ["https://youtu.be/abcdefghijk", "https://youtu.be/1234567890_", "https://youtu.be/ABCDEFGHIJK", "https://youtu.be/zyxwvutsrqp"]
        #expect(OriginalVideoSourcePolicy.linkedURLs(description: "", links: links).count == 3)
        #expect(OriginalVideoSourcePolicy.searchQuery(title: "  Public\nvideo  title ") == "Public video title YouTube original video")
        #expect(OriginalVideoSourcePolicy.searchQuery(title: "") == nil)
    }
}
