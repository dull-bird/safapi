import Foundation
import Testing
@testable import SafariPiApp
import SafariPiCore

@MainActor private final class LanguageTestBridge: ReadingObservationBridge {
    func pageOperation(tab: TrackedTabInfo, request: [String: Any]) async throws -> [String: Any] {
        [:]
    }
}

@MainActor struct AppLanguageTests {
    @Test func appLanguageResolutionPreservesChineseDefaultAndDetectsEnglish() {
        #expect(AppLanguage.from(raw: nil) == .zhHans)
        #expect(AppLanguage.from(raw: "unknown") == .zhHans)
        #expect(AppLanguage.zhHans.resolved(preferredLanguages: ["en-US"]) == .zh)
        #expect(AppLanguage.en.resolved(preferredLanguages: ["zh-Hans-CN"]) == .en)
        #expect(AppLanguage.system.resolved(preferredLanguages: ["en-US", "zh-Hans-CN"]) == .en)
        #expect(AppLanguage.system.resolved(preferredLanguages: ["zh-Hant-TW", "en-US"]) == .zh)
    }

    @Test func readingCompanionReflectsLiveLanguagePreferenceInStatusCopy() {
        let suite = "SafaPiLanguageTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let companion = ReadingCompanion(
            bridge: LanguageTestBridge(),
            defaults: defaults,
            profileFile: root.appendingPathComponent("profile.json"),
            memoryFile: root.appendingPathComponent("memory.json")
        )

        defaults.set(AppLanguage.en.rawValue, forKey: AppLanguage.defaultsKey)
        #expect(companion.resolvedLanguage == .en)
        #expect(companion.friendlyStatus(url: "") == "No webpage open.")

        defaults.set(AppLanguage.zhHans.rawValue, forKey: AppLanguage.defaultsKey)
        #expect(companion.resolvedLanguage == .zh)
        #expect(companion.friendlyStatus(url: "") == "未打开网页。")
    }

    @Test func pageIntentSuggestionsProvideEnglishChipsWhenRequested() {
        let chips = PageIntentSuggestions.localSuggestions(
            url: "https://github.com/apple/swift-collections",
            language: .en
        )
        #expect(chips.contains(where: { $0.label == "Understand Repo" }))
        #expect(chips.contains(where: { $0.label == "Quick Start" }))
        #expect(chips.contains(where: { $0.label == "Compare Alternatives" }))
    }

    @Test func attachmentsErrorsStatusAndSitePackCardsLocalizeInEnglish() throws {
        let sel = try #require(SafariContextAttachment.normalizedWebSelection(text: "Multi-head attention allows the model", title: "Attention Paper", url: "https://arxiv.org/abs/1706.03762"))
        let selEn = sel.summary(for: .en)
        #expect(selEn.label.hasPrefix("Selection: "))
        #expect(selEn.detail.contains("chars"))

        let tab = SafariTabMetadata(id: "1:1", windowId: 1, tabIndex: 1, title: "", url: "https://example.com", isActive: true)
        #expect(SafariContextAttachment.tabMetadata(tab).summary(for: .en).label == "Link: (Untitled)")

        #expect(SafariContextError.safariNotRunning.localizedMessage(for: .en) == "Safari is not running.")
        #expect(VideoSite.bilibili.displayName(for: .en) == "Bilibili")
        let decJSON = #"{"moduleLoaded":true,"provider":"openai-decision","model":"gpt-6-luna","keyConfigured":false,"attempts":0,"maxAttempts":20,"last":null}"#
        let decision = try DecisionStatus.decode(Data(decJSON.utf8))
        #expect(decision.summary(for: .en) == "API key not configured")

        let builtInURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Resources/SitePacks", isDirectory: true)
        let manager = SitePackManager(builtInDirectoryURL: builtInURL, userDirectoryURL: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let arxivPack = try #require(manager.matchedPack(for: "https://arxiv.org/abs/1706.03762"))
        let enCard = try #require(arxivPack.quickActions.first { $0.id == "study-card" }?.toChatQuickAction(packID: arxivPack.id, language: .en).a2uiSurfaceJSON)
        #expect(enCard.contains("Paper Study Options"))
        #expect(!enCard.contains("论文精读选项"))
        let zhCard = try #require(arxivPack.quickActions.first { $0.id == "study-card" }?.toChatQuickAction(packID: arxivPack.id, language: .zh).a2uiSurfaceJSON)
        #expect(zhCard.contains("论文精读选项"))
    }
}
