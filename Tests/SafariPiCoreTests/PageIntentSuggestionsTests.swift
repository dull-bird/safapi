import Foundation
import Testing
@testable import SafariPiCore

struct PageIntentSuggestionsTests {
    @Test func detectsMailPaperCodeSearchVideoAndLivePagesWithTailoredSuggestions() {
        let mail = PageIntentSuggestions.localSuggestions(url: "https://mail.google.com/mail/u/0/#inbox/FMfcgz", title: "Gmail 收件箱")
        #expect(mail.map(\.label).contains("撰写回复"))
        let reply = mail.first { $0.label == "撰写回复" }
        #expect(reply?.requiresClarification == true)
        #expect(reply?.prompt.contains("问我") == true)
        #expect(reply?.prompt.contains("不要提前擅自编造") == true)

        let paper = PageIntentSuggestions.localSuggestions(url: "https://arxiv.org/abs/2401.12345", title: "Attention Paper")
        #expect(paper.map(\.label).contains("总结全文"))
        #expect(paper.first?.requiresClarification == false)

        let issue = PageIntentSuggestions.localSuggestions(url: "https://github.com/apple/swift/issues/42", title: "Crash on macOS")
        #expect(issue.map(\.label).contains("定位问题根因"))
        #expect(issue.first(where: { $0.label == "起草跟进回复" })?.requiresClarification == true)

        let repo = PageIntentSuggestions.localSuggestions(url: "https://github.com/apple/swift", title: "swift")
        #expect(repo.map(\.label).contains("看懂这个项目"))

        let search = PageIntentSuggestions.localSuggestions(url: "https://www.google.com/search?q=wing+lift")
        #expect(search.map(\.label).contains("挑出最靠谱来源"))

        let video = PageIntentSuggestions.localSuggestions(url: "https://www.bilibili.com/video/BV1xx411c7mD", hasVideo: true)
        #expect(video.first?.label == "时间轴总结")
        #expect(video.map(\.label).contains("总结目前看点"))

        let videoEn = PageIntentSuggestions.localSuggestions(url: "https://www.youtube.com/watch?v=abcdefghijk", hasVideo: true, language: .en)
        #expect(videoEn.first?.label == "Timeline Summary")
        #expect(videoEn.first?.prompt.contains("[MM:SS - MM:SS]") == true)

        let live = PageIntentSuggestions.localSuggestions(url: "https://example.org/dashboard", isLiveUpdating: true)
        #expect(live.map(\.label).contains("目前页面在干嘛"))

        #expect(PageIntentSuggestions.localSuggestions(url: "about:blank").isEmpty)
        #expect(PageIntentSuggestions.localSuggestions(url: "").isEmpty)
    }

    @Test func parsesSanitizesAndBoundsAISuggestedActions() {
        let raw: [[String: Any]] = [
            ["label": "对比 9010 与 9020", "prompt": "帮我对比这页里麒麟 9010 和 9020 的核心规格差异。", "needsClarification": false],
            ["label": "撰写回复", "prompt": "先概括邮件要点并问我怎么回，不要擅自编造。", "needsClarification": true],
            ["label": "对比 9010 与 9020", "prompt": "重复项应该被去重"],
            ["label": "A", "prompt": "过短标签忽略"],
            ["label": "含中点\u{00B7}清理", "prompt": "检查参数\u{2022}并给出建议", "icon": "not.an.allowed.symbol"],
            ["label": "第四条被截断", "prompt": "最多只保留 3 条快捷按钮"]
        ]
        let parsed = PageIntentSuggestions.parseAISuggestions(raw)
        #expect(parsed.count == 3)
        #expect(parsed[0].source == .ai)
        #expect(parsed[0].label == "对比 9010 与 9020")
        #expect(parsed[1].requiresClarification == true)
        #expect(parsed[1].icon == "questionmark.bubble")
        #expect(!parsed[2].label.contains("\u{00B7}"))
        #expect(!parsed[2].prompt.contains("\u{2022}"))
        #expect(parsed[2].icon == "sparkles")
    }

    @Test func persistentHighlightChipsMatchEligibilityAndActiveCount() {
        #expect(PageIntentSuggestions.supportsPageHighlight(url: "https://arxiv.org/abs/2401.12345"))
        #expect(PageIntentSuggestions.supportsPageHighlight(url: "https://console.volcengine.com/finance/overview"))
        #expect(!PageIntentSuggestions.supportsPageHighlight(url: "https://mail.google.com/mail/u/0/"))
        #expect(!PageIntentSuggestions.supportsPageHighlight(url: "https://arxiv.org/pdf/2401.12345", pageKind: "pdf"))
        #expect(!PageIntentSuggestions.supportsPageHighlight(url: "https://www.youtube.com/watch?v=abcdefghijk", hasVideo: true))
        #expect(!PageIntentSuggestions.supportsPageHighlight(url: "about:blank"))

        let freshZh = PageIntentSuggestions.highlightPageAction(activeCount: 0, language: .zh)
        let activeZh = PageIntentSuggestions.highlightPageAction(activeCount: 4, language: .zh)
        let clearZh = PageIntentSuggestions.clearHighlightsAction(language: .zh)
        #expect(freshZh.id == PageIntentSuggestions.persistentHighlightActionID)
        #expect(freshZh.label == "网页标重点")
        #expect(activeZh.label == "重标重点 (4)")
        #expect(clearZh.id == PageIntentSuggestions.persistentClearHighlightsActionID)
        #expect(clearZh.label == "清除高亮")

        let freshEn = PageIntentSuggestions.highlightPageAction(activeCount: 0, language: .en)
        let activeEn = PageIntentSuggestions.highlightPageAction(activeCount: 2, language: .en)
        let clearEn = PageIntentSuggestions.clearHighlightsAction(language: .en)
        #expect(freshEn.label == "Highlight Page")
        #expect(activeEn.label == "Re-highlight (2)")
        #expect(clearEn.label == "Clear Highlights")
    }
}
