import Foundation

/// Explicit site scope, not an assertion that Safari private windows can be detected.
public enum CompanionPrivacy {
    public static func canonicalURL(_ raw: String) -> String? {
        guard raw.utf8.count <= 4096, let url = SafariBrowserPolicy.publicWebURL(raw), var c = URLComponents(url: url, resolvingAgainstBaseURL: false), let host = c.host?.lowercased() else { return nil }
        let sensitiveHosts = ["mail.google.com", "accounts.google.com", "outlook.live.com", "outlook.office.com", "icloud.com"]
        guard !sensitiveHosts.contains(where: { host == $0 || host.hasSuffix("." + $0) }),
              c.percentEncodedPath.range(of: "(?i)(?:^|/)(?:login|signin|oauth|auth|checkout|payment|inbox|messages|reset-password)(?:/|$)", options: .regularExpression) == nil,
              !(c.queryItems ?? []).contains(where: { $0.name.range(of: "(?i)token|secret|password|signature|credential|auth|code|key", options: .regularExpression) != nil }) else { return nil }
        c.host = host; c.fragment = nil
        c.queryItems = c.queryItems?.filter { ["v", "p", "bvid"].contains($0.name) && ($0.value ?? "").range(of: "^[A-Za-z0-9_-]{1,100}$", options: .regularExpression) != nil }
        if c.queryItems?.isEmpty == true { c.queryItems = nil }
        guard let canonical = c.string, canonical.utf8.count <= 4096 else { return nil }
        return canonical
    }
    /// Matches the same HTTP(S) document while ignoring pure #fragment differences between Safari and page JS.
    public static func sameDocumentURL(_ a: String, _ b: String) -> Bool {
        guard SafariBrowserPolicy.publicWebURL(a) != nil, SafariBrowserPolicy.publicWebURL(b) != nil else { return false }
        if a == b { return true }
        guard var ca = URLComponents(string: a), var cb = URLComponents(string: b),
              let sa = ca.scheme?.lowercased(), let sb = cb.scheme?.lowercased(), sa == sb,
              let ha = ca.host?.lowercased(), let hb = cb.host?.lowercased(), ha == hb,
              ca.port == cb.port else { return false }
        ca.scheme = sa; cb.scheme = sb; ca.host = ha; cb.host = hb
        ca.fragment = nil; cb.fragment = nil
        if ca.percentEncodedPath.isEmpty { ca.percentEncodedPath = "/" }
        if cb.percentEncodedPath.isEmpty { cb.percentEncodedPath = "/" }
        return ca.percentEncodedPath == cb.percentEncodedPath && ca.percentEncodedQuery == cb.percentEncodedQuery
    }

    /// A routing hint only; the PDF reader still validates the response magic, size and access rules.
    public static func looksLikePDFURL(_ raw: String) -> Bool {
        guard let url = SafariBrowserPolicy.publicWebURL(raw) else { return false }
        if url.pathExtension.lowercased() == "pdf" { return true }
        // arXiv's normal PDF endpoint has no .pdf suffix. Do not classify /abs, /html,
        // lookalike hosts or arbitrary /pdf paths as PDF downloads.
        guard ["arxiv.org", "www.arxiv.org"].contains(url.host?.lowercased() ?? ""),
              let path = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedPath else { return false }
        return path.range(of: #"^/pdf/(?:[0-9]{4}\.[0-9]{4,5}|[A-Za-z][A-Za-z0-9.-]{0,31}/[0-9]{7})(?:v[1-9][0-9]*)?$"#,
                          options: .regularExpression) != nil
    }

    public static func allows(_ raw: String, hosts: [String], global: Bool = false, excludedHosts: [String] = [], paused: Bool = false) -> Bool {
        guard !paused, canonicalURL(raw) != nil, let host = URL(string: raw)?.host?.lowercased() else { return false }
        // Excluding a domain excludes its subdomains too; an exact-site grant never overrides it.
        guard !excludedHosts.contains(where: { host == $0 || host.hasSuffix("." + $0) }) else { return false }
        return global || hosts.contains(host)
    }
}

public struct CompanionMemoryEntry: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public let url: String
    public let title: String
    public let text: String
    public let kind: String
    public let capturedAt: Date
    public let scopeID: String?
    public init(url: String, title: String, text: String, kind: String, capturedAt: Date = Date(), scopeID: String? = nil, id: UUID = UUID()) {
        self.id = id; self.url = url; self.title = String(title.prefix(240)); self.text = String(text.prefix(2000)); self.kind = kind; self.capturedAt = capturedAt; self.scopeID = scopeID
    }
}

public struct CompanionMemoryStore: Sendable {
    public private(set) var entries: [CompanionMemoryEntry] = []
    public let file: URL
    public init(file: URL) { self.file = file }
    public mutating func load(now: Date = Date()) throws {
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        let size = (try FileManager.default.attributesOfItem(atPath: file.path)[.size] as? NSNumber)?.intValue ?? 0
        guard size <= 1_000_000 else { throw CocoaError(.fileReadTooLarge) }
        entries = try JSONDecoder().decode([CompanionMemoryEntry].self, from: Data(contentsOf: file))
        let original = entries
        prune(now: now)
        if entries != original { try persist() }
    }
    public mutating func record(url: String, title: String, text: String, kind: String, now: Date = Date(), scopeID: String? = nil) throws {
        guard let canonical = CompanionPrivacy.canonicalURL(url), !text.isEmpty else { return }
        prune(now: now)
        if entries.last?.scopeID == scopeID && entries.last?.kind == kind && entries.last?.url == canonical && entries.last?.text == String(text.prefix(2000)) { return }
        entries.append(CompanionMemoryEntry(url: canonical, title: title, text: text, kind: kind, capturedAt: now, scopeID: scopeID))
        prune(now: now)
        try persist()
    }
    private mutating func prune(now: Date) {
        entries = Array(entries.filter { now.timeIntervalSince($0.capturedAt) < 30 * 86400 && CompanionPrivacy.canonicalURL($0.url) != nil }.suffix(150))
    }
    private mutating func persist(protecting id: UUID? = nil) throws {
        var data = try JSONEncoder().encode(entries)
        while data.count > 1_000_000, let index = entries.firstIndex(where: { $0.id != id }) { entries.remove(at: index); data = try JSONEncoder().encode(entries) }
        guard data.count <= 1_000_000 else { throw CocoaError(.fileWriteOutOfSpace) }
        let fm = FileManager.default
        try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try data.write(to: file, options: .atomic)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
    public func related(to raw: String, hosts: [String], global: Bool = false, excludedHosts: [String] = [], now: Date = Date(), scopeID: String? = nil) -> [CompanionMemoryEntry] {
        guard let canonical = CompanionPrivacy.canonicalURL(raw), CompanionPrivacy.allows(raw, hosts: hosts, global: global, excludedHosts: excludedHosts) else { return [] }
        let matching = entries.filter { (scopeID == nil || $0.scopeID == scopeID) && $0.url == canonical && now.timeIntervalSince($0.capturedAt) < 30 * 86400 && CompanionPrivacy.allows($0.url, hosts: hosts, global: global, excludedHosts: excludedHosts) }
        let discussions = Array(matching.filter { $0.kind == "discussion" }.suffix(2))
        return discussions + matching.filter { $0.kind != "discussion" }.suffix(3 - discussions.count)
    }
    public mutating func update(id: UUID, text: String) throws {
        guard !text.isEmpty, text.count <= 2000, text.utf8.count <= 12000, let index = entries.firstIndex(where: { $0.id == id }) else { throw CocoaError(.coderInvalidValue) }
        let original = entries, old = entries[index]
        entries[index] = CompanionMemoryEntry(url: old.url, title: old.title, text: text, kind: old.kind, capturedAt: old.capturedAt, scopeID: old.scopeID, id: old.id)
        do { try persist(protecting: id) } catch { entries = original; throw error }
    }
    public mutating func remove(id: UUID) throws {
        let original = entries
        entries.removeAll { $0.id == id }
        do { try persist() } catch { entries = original; throw error }
    }
    public mutating func forget(host: String? = nil) throws {
        if let host { entries.removeAll { URL(string: $0.url)?.host == host }; try persist() }
        else { if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }; entries = [] }
    }
}

public struct CompanionNudgeGate: Sendable {
    private var lastAt = Date.distantPast
    private var seen: Set<String> = []
    private var times: [Date] = []
    public init() {}
    public mutating func admit(key: String, now: Date = Date()) -> Bool {
        times.removeAll { now.timeIntervalSince($0) >= 3600 }
        guard !seen.contains(key), now.timeIntervalSince(lastAt) >= 180, times.count < 4 else { return false }
        lastAt = now; times.append(now); seen.insert(key)
        if seen.count > 500 { seen = [key] }
        return true
    }
}
