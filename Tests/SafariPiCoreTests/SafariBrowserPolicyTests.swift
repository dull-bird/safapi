import Foundation
import Testing
@testable import SafariPiCore

struct SafariBrowserPolicyTests {
    @Test func navigationDoesNotOpenScriptsFilesCredentialsOrLocalServices() {
        for raw in ["javascript:alert(1)", "file:///etc/passwd", "https://u:p@example.com", "http://127.0.0.1", "http://localhost", "http://foo.local", "http://[::1]", "safari-pi://toggle", "safapi://toggle"] {
            #expect(SafariBrowserPolicy.publicWebURL(raw) == nil)
        }
        #expect(SafariBrowserPolicy.publicWebURL("https://example.com/a?q=hello") != nil)
    }

    @Test func citationsRequireOpaqueHostUUIDAndNoExtraArguments() {
        let citation = SafariCitation(tabId: "1:2", url: "https://example.com", documentId: "doc", elementId: "e1", quote: "Exact quote")
        #expect(SafariCitation.citationId(from: URL(string: citation.link)!) == citation.id)
        for raw in ["safari-pi://cite/not-a-uuid", citation.link + "?url=https://evil.example", citation.link + "/extra", "https://example.com/cite"] {
            #expect(SafariCitation.citationId(from: URL(string: raw)!) == nil)
        }
    }

    @Test func rebrandedCitationsPreserveLegacyCompatibility() {
        let citation = SafariCitation(tabId: "1:1", url: "https://example.com", documentId: "doc", elementId: "e1", quote: "quote")
        #expect(citation.link.hasPrefix("safapi://cite/"))
        #expect(SafariCitation.citationId(from: URL(string: "safari-pi://cite/\(citation.id)")!) == citation.id)
        #expect(SafariCitation.citationId(from: URL(string: "safapi://cite/not-a-uuid")!) == nil)
    }

    @Test func safariProfileIsIsolatedAndDoesNotOverrideModelOrAuth() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let profile = try JSONDecoder().decode(SafariRuntimeProfile.self, from: Data(contentsOf: root.appendingPathComponent("Resources/safari-profile.json")))
        let args = profile.arguments(bridge: "/bridge.ts", prompt: "Safari prompt", sessionDirectory: "/private/sessions", ephemeral: true)
        for flag in ["--no-builtin-tools", "--no-extensions", "--no-skills", "--no-mcp", "--no-context-files", "--no-session"] { #expect(args.contains(flag)) }
        #expect(!args.contains("--model")); #expect(!args.contains("--provider"))
        #expect(profile.tools.contains("safari_fill_field")); #expect(!profile.tools.contains("bash"))
    }
}
