import Foundation
import Testing
@testable import SafariPiCore

struct AgentPermissionModeTests {
    @Test func askOnlyPermitsReadAndInteractiveCardsButBlocksMutationsAndNavigation() {
        let mode = AgentPermissionMode.askOnly
        for op in ["ping", "current_tab", "list_tabs", "find_tabs", "read_tab", "inspect_tab", "safari_inspect_tab", "locate", "a2ui", "safari_a2ui", "history", "topic", "web_search", "web_read", "deep_analysis", "close_temp_tabs"] {
            #expect(mode.allows(operation: op), "Expected askOnly to allow \(op)")
        }
        for op in ["highlight_page", "safari_highlight_page", "translate_page", "scroll_page", "fill_field", "open_url", "navigate_tab", "safari_navigate_tab", "click_element", "safari_click_element"] {
            #expect(!mode.allows(operation: op), "Expected askOnly to block \(op)")
        }
    }

    @Test func assistPermitsReadingAidsAndScrollingButBlocksClickAndNavigate() {
        let mode = AgentPermissionMode.assist
        for op in ["inspect_tab", "a2ui", "highlight_page", "safari_highlight_page", "translate_page", "video_danmaku", "seek_video", "open_url", "focus_tab", "pin_tab", "fill_field", "scroll_page", "safari_scroll_page"] {
            #expect(mode.allows(operation: op), "Expected assist to allow \(op)")
        }
        for op in ["navigate_tab", "safari_navigate_tab", "click_element", "safari_click_element"] {
            #expect(!mode.allows(operation: op), "Expected assist to block \(op)")
        }
    }

    @Test func browserControlAllowsNavigationAndClickingWhileFailingClosedOnUnknown() {
        let mode = AgentPermissionMode.browserControl
        for op in ["navigate_tab", "safari_navigate_tab", "click_element", "safari_click_element", "scroll_page", "safari_scroll_page", "highlight_page", "a2ui"] {
            #expect(mode.allows(operation: op), "Expected browserControl to allow \(op)")
        }
        for unknown in ["bash", "shell", "eval_js", "safari_unknown", "delete_all"] {
            #expect(!mode.allows(operation: unknown), "Expected unknown op \(unknown) to fail closed")
        }
        #expect(AgentPermissionMode.requiredMode(for: "read_tab") == .askOnly)
        #expect(AgentPermissionMode.requiredMode(for: "highlight_page") == .assist)
        #expect(AgentPermissionMode.requiredMode(for: "scroll_page") == .assist)
        #expect(AgentPermissionMode.requiredMode(for: "navigate_tab") == .browserControl)
        #expect(AgentPermissionMode.requiredMode(for: "click_element") == .browserControl)
    }

    @Test func copyAndAwarenessStringsAreLocalizedAndMiddleDotFree() {
        for mode in AgentPermissionMode.allCases {
            for lang in [ResolvedAppLanguage.zh, ResolvedAppLanguage.en] {
                let texts = [
                    mode.label(for: lang),
                    mode.summary(for: lang),
                    mode.denialMessage(for: "click_element", language: lang),
                    mode.promptAwarenessLine(language: lang)
                ]
                for text in texts {
                    #expect(!text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    #expect(!text.contains("·"))
                    #expect(!text.contains("•"))
                }
                #expect(mode.promptAwarenessLine(language: lang).contains("[SafaPi Permission Mode: \(mode.rawValue)]"))
            }
        }
    }
}
