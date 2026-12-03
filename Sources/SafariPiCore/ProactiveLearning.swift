import Foundation
import CryptoKit

public struct LearningProfile: Codable, Equatable, Sendable {
    public var goals: String
    public var interests: String
    public init(goals: String = "", interests: String = "") { self.goals = goals; self.interests = interests }
}
public struct LearningProfileStore: Sendable {
    public let file: URL
    public init(file: URL) { self.file = file }
    public func load() throws -> LearningProfile {
        guard FileManager.default.fileExists(atPath: file.path) else { return .init() }
        let size = (try FileManager.default.attributesOfItem(atPath: file.path)[.size] as? NSNumber)?.intValue ?? 0
        guard size <= 16_384 else { throw CocoaError(.fileReadTooLarge) }
        let profile = try JSONDecoder().decode(LearningProfile.self, from: Data(contentsOf: file))
        guard profile.goals.count <= 2000, profile.interests.count <= 2000 else { throw CocoaError(.coderInvalidValue) }
        return profile
    }
    public func save(_ profile: LearningProfile) throws {
        guard profile.goals.count <= 2000, profile.interests.count <= 2000 else { throw CocoaError(.fileWriteOutOfSpace) }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let data = try JSONEncoder().encode(profile)
        guard data.count <= 16_384 else { throw CocoaError(.fileWriteOutOfSpace) }
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.deletingLastPathComponent().path)
        try data.write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
    public func clear() throws { if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) } }
}

/// One automatic preparation per distinct page/scope with no time, hourly, or daily quota caps.
public struct ProactiveLearningGate: Sendable {
    public static let maxTrackedPages = 2048
    public private(set) var attempts: [Date]
    private var seen: Set<String> = []
    private var seenOrder: [String] = []
    public init(attempts: [Date] = []) { self.attempts = attempts }
    public enum Eligibility: Equatable, Sendable { case available, alreadyAttempted }
    /// Separate from memory canonicalization: search queries distinguish navigation, never persist raw terms.
    public static func pageKey(scope: String, url: String) -> String? {
        guard CompanionPrivacy.canonicalURL(url) != nil, var parts = URLComponents(string: url) else { return nil }
        parts.fragment = nil
        parts.queryItems = parts.queryItems?.filter { ["q", "query", "search_query", "v", "p", "bvid"].contains($0.name.lowercased()) }
        if parts.queryItems?.isEmpty == true { parts.queryItems = nil }
        guard let identity = parts.string else { return nil }
        return scope + "\n" + SHA256.hash(data: Data(identity.utf8)).map { String(format: "%02x", $0) }.joined()
    }
    public func eligibility(key: String, now: Date = Date()) -> Eligibility {
        _ = now
        if seen.contains(key) { return .alreadyAttempted }
        return .available
    }
    public func canAdmit(key: String, now: Date = Date()) -> Bool { eligibility(key: key, now: now) == .available }
    public mutating func admit(key: String, now: Date = Date()) -> Bool {
        guard canAdmit(key: key, now: now) else { return false }
        if seenOrder.count >= Self.maxTrackedPages, let oldest = seenOrder.first {
            seenOrder.removeFirst()
            seen.remove(oldest)
        }
        seen.insert(key)
        seenOrder.append(key)
        attempts.append(now)
        if attempts.count > 64 { attempts.removeFirst(attempts.count - 64) }
        return true
    }
    public mutating func forget(key: String) {
        seen.remove(key)
        seenOrder.removeAll { $0 == key }
    }
}
