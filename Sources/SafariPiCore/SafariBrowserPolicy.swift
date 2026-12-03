import Foundation

public enum SafariBrowserPolicy {
    /// Navigation is deliberately narrower than NSWorkspace.open: no scripts,
    /// files, local services, credential-bearing URLs or arbitrary app schemes.
    public static func publicWebURL(_ raw: String) -> URL? {
        guard let url = URL(string: raw), let scheme = url.scheme?.lowercased(),
              ["http", "https"].contains(scheme), let host = url.host?.lowercased(),
              url.user == nil, url.password == nil, !host.isEmpty,
              host != "localhost", !host.hasSuffix(".localhost"), !host.hasSuffix(".local"),
              !host.contains(":"), !host.allSatisfy({ $0.isNumber || $0 == "." }) else { return nil }
        return url
    }
}

public struct SafariCitation: Equatable, Sendable {
    public let id: String
    public let tabId: String
    public let url: String
    public let documentId: String
    public let elementId: String
    public let quote: String
    public var link: String { "safapi://cite/\(id)" }

    public init(id: String = UUID().uuidString, tabId: String, url: String, documentId: String, elementId: String, quote: String) {
        self.id = id; self.tabId = tabId; self.url = url; self.documentId = documentId; self.elementId = elementId; self.quote = quote
    }

    public static func citationId(from url: URL) -> String? {
        guard ["safapi", "safari-pi"].contains(url.scheme?.lowercased() ?? ""), url.host == "cite", url.query == nil, url.fragment == nil else { return nil }
        let parts = url.pathComponents.filter { $0 != "/" }
        guard parts.count == 1, UUID(uuidString: parts[0]) != nil else { return nil }
        return parts[0]
    }
}

public struct SafariRuntimeProfile: Decodable, Sendable {
    public let id: String
    public let tools: [String]

    public func arguments(bridge: String, prompt: String, sessionDirectory: String, ephemeral: Bool) -> [String] {
        ["--mode", "rpc", "--offline", "--no-approve", "--no-builtin-tools", "--no-extensions",
         "--no-mcp", "--no-skills", "--no-context-files", "--no-prompt-templates", "--no-themes",
         "--extension", bridge, "--tools", tools.joined(separator: ","), "--system-prompt", prompt,
         "--session-dir", sessionDirectory] + (ephemeral ? ["--no-session"] : [])
    }
}
