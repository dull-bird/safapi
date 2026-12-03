import Foundation
import Testing
@testable import SafariPiCore

struct SafariContextComposerTests {
    @Test func pageContentParserNormalizesWhitespaceAndTruncatesAtBudget() throws {
        let longBody = (0..<50).map { "Paragraph \($0) line" }.joined(separator: "\r\n\r\n\r\n")
        let payload: [String: Any] = [
            "windowId": 7,
            "tabIndex": 2,
            "title": "Research Paper",
            "url": "https://arxiv.org/abs/2501.00001",
            "selection": "  selected snippet  \r\n\r\n\r\nmore  ",
            "bodyText": longBody
        ]
        let data = try JSONSerialization.data(withJSONObject: payload)

        let parsed = try SafariPageContentParser.parseJSON(data, maxChars: 250)
        #expect(parsed.tabId == "7:2")
        #expect(parsed.selectionText == "selected snippet\n\nmore")
        #expect(parsed.truncated == true)
        #expect(parsed.excerptText.count == 250)
        #expect(parsed.originalCharCount > 250)
    }

    @Test func composePromptReturnsRawInputWhenNoAttachmentsExist() {
        let out = SafariContextComposer.composePrompt(userInput: "你好 Pi", attachments: [])
        #expect(out == "你好 Pi")
    }

    @Test func composePromptFormatsMetadataPageBodyAndWorkspaceTabs() {
        let tab = SafariTabMetadata(
            id: "1:1",
            windowId: 1,
            tabIndex: 1,
            title: "Swift Docs",
            url: "https://swift.org",
            isActive: true
        )
        let page = SafariPageContent(
            tabId: "1:2",
            windowId: 1,
            tabIndex: 2,
            title: "Paper PDF",
            url: "https://example.org/paper",
            selectionText: "Key Theorem",
            excerptText: "Main body excerpt",
            originalCharCount: 17,
            truncated: false
        )
        let composed = SafariContextComposer.composePrompt(
            userInput: "对比这两页",
            attachments: [
                .tabMetadata(tab),
                .pageContent(page),
                .workspaceTabs([tab]),
                .chatQuote(role: "Pi", text: "之前结论")
            ],
            awarenessHeader: "<safari_awareness>\nactive_tab: [1:1]\n</safari_awareness>"
        )

        #expect(composed.hasPrefix("<safari_awareness>"))
        #expect(composed.contains("<safari_context>"))
        #expect(composed.contains("<tab_metadata>"))
        #expect(composed.contains("url: https://swift.org"))
        #expect(composed.contains("<selection>\nKey Theorem\n</selection>"))
        #expect(composed.contains("<page_excerpt truncated=\"false\" original_chars=\"17\">"))
        #expect(composed.contains("<open_tabs count=\"1\">"))
        #expect(composed.contains("1. [1:1] [active] Swift Docs — https://swift.org"))
        #expect(composed.contains("<chat_quote role=\"Pi\">\n之前结论\n</chat_quote>"))
        #expect(composed.hasSuffix("\n\n对比这两页"))
    }

    @Test func pageContentSlicedPaginatesCleanly() {
        let content = SafariPageContent(
            tabId: "1:1",
            windowId: 1,
            tabIndex: 1,
            title: "Long",
            url: "https://example.org",
            selectionText: "",
            excerptText: String(repeating: "a", count: 550),
            originalCharCount: 550,
            truncated: false
        )
        let first = content.sliced(offset: 0, length: 300)
        #expect(first.excerpt.count == 300)
        #expect(first.nextOffset == 300)
        #expect(first.truncated == true)

        let second = content.sliced(offset: 300, length: 300)
        #expect(second.excerpt.count == 250)
        #expect(second.nextOffset == nil)
    }

    @Test func webSelectionNormalizesDeduplicatesAndFormatsPromptCleanly() throws {
        #expect(SafariContextAttachment.normalizedWebSelection(text: "   \n  ") == nil)
        let first = try #require(SafariContextAttachment.normalizedWebSelection(
            text: "  关键结论\r\n\r\n\r\n第二句  ",
            title: "NASA Lift Guide",
            url: "https://grc.nasa.gov/lift"
        ))
        let duplicate = try #require(SafariContextAttachment.normalizedWebSelection(
            text: "关键结论\n\n第二句",
            title: "NASA Lift Guide",
            url: "https://grc.nasa.gov/lift"
        ))
        #expect(first.id == duplicate.id)
        #expect(first.summary.label.hasPrefix("选区："))
        #expect(!first.summary.detail.contains("·"))

        let composed = SafariContextComposer.composePrompt(userInput: "解释这段", attachments: [first])
        #expect(composed.contains("<web_selection>"))
        #expect(composed.contains("title: NASA Lift Guide"))
        #expect(composed.contains("url: https://grc.nasa.gov/lift"))
        #expect(composed.contains("<text>\n关键结论\n\n第二句\n</text>"))
        #expect(composed.hasSuffix("\n\n解释这段"))

        let oversized = try #require(SafariContextAttachment.normalizedWebSelection(text: String(repeating: "a", count: 10_000)))
        if case .webSelection(_, _, let stored) = oversized {
            #expect(stored.count == 8_000)
        } else {
            Issue.record("Expected webSelection attachment")
        }
    }
}
