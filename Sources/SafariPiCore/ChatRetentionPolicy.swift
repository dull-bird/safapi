import Foundation

public enum ChatRetentionConfigurationError: Error, Equatable, Sendable {
    case invalidEncoding
    case invalidDays
}

/// App-private chat retention; does not configure Pi, reading memory, or backups.
public enum ChatRetentionPolicy: Equatable, Sendable {
    case days(Int)
    case forever

    public static let defaultPolicy: Self = .days(30)
    public static let maximumDays = 36_500

    public static func customDays(_ input: String) throws -> Self {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.utf8.allSatisfy({ (48...57).contains($0) }),
              let days = Int(value), (1...maximumDays).contains(days) else { throw ChatRetentionConfigurationError.invalidDays }
        return .days(days)
    }

    public init(preference: String?) throws {
        guard let preference else { self = .defaultPolicy; return }
        if preference == "v1:forever" { self = .forever; return }
        guard preference.hasPrefix("v1:days:") else { throw ChatRetentionConfigurationError.invalidEncoding }
        let digits = String(preference.dropFirst("v1:days:".count))
        let value = try Self.customDays(digits)
        guard case .days(let days) = value, String(days) == digits else { throw ChatRetentionConfigurationError.invalidEncoding }
        self = value
    }

    public func encodedPreference() throws -> String {
        switch self {
        case .forever: return "v1:forever"
        case .days(let count):
            guard (1...Self.maximumDays).contains(count) else { throw ChatRetentionConfigurationError.invalidDays }
            return "v1:days:\(count)"
        }
    }

    public enum KeepReason: String, Equatable, Sendable {
        case forever, notExpired, noActivity, unfinished, futureActivity, invalidDate, invalidPolicy
    }
    public enum Eligibility: Equatable, Sendable {
        case expired(lastActivity: Date)
        case keep(KeepReason)
    }

    /// Strict cutoff. Metadata/mtime, notices, tool-only/thinking-only output never renew activity.
    public func eligibility(entries: [ChatEntry], now: Date, isStreaming: Bool = false) -> Eligibility {
        guard case .days(let days) = self else { return .keep(.forever) }
        guard (1...Self.maximumDays).contains(days) else { return .keep(.invalidPolicy) }
        guard now.timeIntervalSince1970.isFinite else { return .keep(.invalidDate) }
        if isStreaming || entries.contains(where: { $0.isStreaming || $0.blocks.contains(where: { block in
            switch block.kind {
            case .text(_, let streaming), .thinking(_, let streaming): return streaming
            case .toolCall(_, _, _, _, let running, _, _): return running
            }
        }) }) { return .keep(.unfinished) }
        var last: Date?
        for entry in entries {
            let text = entry.plainText.trimmingCharacters(in: .whitespacesAndNewlines)
            let substantive: Bool
            switch entry.role {
            case .user: substantive = !text.isEmpty || !entry.attachments.isEmpty
            case .assistant: substantive = !text.isEmpty
            case .notice: substantive = false
            }
            guard substantive else { continue }
            guard entry.timestamp.timeIntervalSince1970.isFinite else { return .keep(.invalidDate) }
            guard entry.timestamp <= now else { return .keep(.futureActivity) }
            last = max(last ?? entry.timestamp, entry.timestamp)
        }
        guard let last else { return .keep(.noActivity) }
        let cutoff = now.addingTimeInterval(-Double(days) * 86_400)
        return last < cutoff ? .expired(lastActivity: last) : .keep(.notExpired)
    }
}
