import Foundation
import Testing
@testable import SafariPiApp

@MainActor struct RuntimePolicyTests {
    @Test func hostOnlyScopeAndCredentialCommandsCannotBeSubmittedAsUserPrompts() async {
        let name = "SafaPiTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { defaults.removePersistentDomain(forName: name); try? FileManager.default.removeItem(at: root) }
        let client = PiRpcClient(preferences: CompanionPreferences(defaults: defaults), conversations: ConversationArchive(root: root))
        for command in ["/safapi-scope standalone", "/safapi-workspace none", "/safapi-translate batch", "/safapi-decision test", "/safapi-intro prepare", "/safapi-video-chapters prepare", "/safapi-original-search {}", "/safapi-analysis enable", "/safari-pi-selftest"] {
            let accepted = await client.sendPrompt(userText: command, attachments: [])
            #expect(!accepted && client.childPID == nil && client.connectionState == .stopped)
        }
        let before = client.transcript.entries.count
        await client.newSession()
        #expect(client.transcript.entries.count == before + 1 && client.connectionState == .stopped && client.childPID == nil)
        client.ephemeralSession.toggle()
        #expect(client.connectionState == .stopped && client.transcript.entries.isEmpty)
    }
}
