import Testing
@testable import SafariPiApp

@MainActor struct PermissionsManagerTests {
    @Test func refreshNeverPromptsAndRepeatedClicksPromptAtMostOnce() {
        var trusted = false, prompts = 0, settings = 0
        let manager = PermissionsManager(checkTrust: { trusted }, prompt: { prompts += 1 }, openSettings: { settings += 1 })
        defer { manager.stopPolling() }
        for _ in 0..<20 { manager.refresh() }
        #expect(prompts == 0)
        manager.requestAccessibilityPermission(); manager.requestAccessibilityPermission()
        #expect(prompts == 1 && settings == 2)
        trusted = true
        manager.refresh(); manager.requestAccessibilityPermission()
        #expect(manager.isAccessibilityTrusted && prompts == 1 && settings == 2)
    }
}
