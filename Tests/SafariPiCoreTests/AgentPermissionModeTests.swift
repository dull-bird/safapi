import Foundation
import Testing
@testable import SafariPiCore

struct AgentPermissionModeTests {
    @Test func twoTierModesExposeAskOnlyAndBrowserControlAndMigrateLegacyAssist() {
        #expect(AgentPermissionMode.allCases == [.askOnly, .browserControl])
        #expect(AgentPermissionMode.from(raw: "ask_only") == .askOnly)
        #expect(AgentPermissionMode.from(raw: "browser_control") == .browserControl)
        #expect(AgentPermissionMode.from(raw: "assist") == .browserControl)
        #expect(AgentPermissionMode.from(raw: nil) == .browserControl)
        #expect(AgentPermissionMode.from(raw: "unknown_value") == .browserControl)
    }

    @Test func askOnlyPermitsReadAndInteractiveCardsButBlocksAllPageOperations() {
        let mode = AgentPermissionMode.askOnly
        for op in ["ping", "current_tab", "list_tabs", "find_tabs", "read_tab", "inspect_tab", "safari_inspect_tab", "locate", "a2ui", "safari_a2ui", "history", "topic", "web_search", "web_read", "deep_analysis", "close_temp_tabs"] {
            #expect(mode.allows(operation: op), "Expected askOnly to allow \(op)")
        }
        for op in ["highlight_page", "safari_highlight_page", "translate_page", "video_danmaku", "seek_video", "open_url", "focus_tab", "pin_tab", "fill_field", "scroll_page", "safari_scroll_page", "navigate_tab", "safari_navigate_tab", "click_element", "safari_click_element"] {
            #expect(!mode.allows(operation: op), "Expected askOnly to block \(op)")
        }
    }

    @Test func browserControlAllowsReadingAidsAndNavigationWhileFailingClosedOnUnknown() {
        let mode = AgentPermissionMode.browserControl
        for op in ["inspect_tab", "a2ui", "highlight_page", "safari_highlight_page", "translate_page", "video_danmaku", "seek_video", "open_url", "focus_tab", "pin_tab", "fill_field", "scroll_page", "safari_scroll_page", "navigate_tab", "safari_navigate_tab", "click_element", "safari_click_element"] {
            #expect(mode.allows(operation: op), "Expected browserControl to allow \(op)")
        }
        for unknown in ["bash", "shell", "eval_js", "safari_unknown", "delete_all"] {
            #expect(!mode.allows(operation: unknown), "Expected unknown op \(unknown) to fail closed")
        }
        #expect(AgentPermissionMode.requiredMode(for: "read_tab") == .askOnly)
        #expect(AgentPermissionMode.requiredMode(for: "inspect_tab") == .askOnly)
        #expect(AgentPermissionMode.requiredMode(for: "a2ui") == .askOnly)
        #expect(AgentPermissionMode.requiredMode(for: "highlight_page") == .browserControl)
        #expect(AgentPermissionMode.requiredMode(for: "scroll_page") == .browserControl)
        #expect(AgentPermissionMode.requiredMode(for: "fill_field") == .browserControl)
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
