import Foundation
import SafariPiCore

/// Crash-recoverable archive-only transaction. Native sessions are NEVER unlinked here.
/// Not scheduled or connected to production yet; callers must supply fresh policy/protection/cache-eviction authority.
@MainActor final class ChatRetentionTransaction {
    enum Failure: Error { case invalidJournal, invalidIndex, protectedOrIneligible, capacity, permissionChanged }
    private struct Victim: Codable {
        let id: String
        let identity: PrivateChatDirectory.Identity
        let sha256: String
    }
    private struct Journal: Codable {
        let version: Int
        let transaction: String
        let victims: [Victim]
    }
    private struct IndexShape: Decodable {
        let version: Int
        let records: [String: ConversationRecord]
        let activeBindings: [String: String]
    }
    private let root: PrivateChatDirectory
    private let journalName = ".retention-journal.json"
    var fault: ((String) throws -> Void)? // Isolated-directory test injection; no production caller installed.
    init(root: URL) throws { self.root = try PrivateChatDirectory(root: root) }

    private func index() throws -> ([String: Any], PrivateChatDirectory.Snapshot?) {
        guard try root.contains("index.json") else { return (["version": 1, "records": [:], "activeBindings": [:]], nil) }
        let snapshot = try root.read("index.json", maximumBytes: 4_000_000)
        let shape = try JSONDecoder().decode(IndexShape.self, from: snapshot.data)
        guard shape.version == 1, shape.records.allSatisfy({ ConversationArchive.isValidScopeKey($0.key) && $0.value.id == $0.key }),
              shape.activeBindings.values.allSatisfy(ConversationArchive.isValidScopeKey),
              let dictionary = try JSONSerialization.jsonObject(with: snapshot.data) as? [String: Any] else { throw Failure.invalidIndex }
        if let raw = dictionary["expiredScopes"] {
            guard let ids = raw as? [String], ids.allSatisfy(ConversationArchive.isValidScopeKey) else { throw Failure.invalidIndex }
        }
        if let raw = dictionary["retentionCommit"] {
            guard let id = raw as? String, UUID(uuidString: id) != nil else { throw Failure.invalidIndex }
        }
        return (dictionary, snapshot)
    }
    private func matches(_ snapshot: PrivateChatDirectory.Snapshot, _ victim: Victim) -> Bool {
        snapshot.identity == victim.identity && snapshot.sha256 == victim.sha256
    }
    private func stageName(_ transaction: String) -> String { ".retention-stage-" + transaction }

    /// Recover before ordinary archive/index reconciliation or any save/binding mutation.
    func recover() throws {
        try root.withExclusiveLock { try recoverLocked() }
    }
    private func recoverLocked() throws {
        guard try root.contains(journalName) else { return }
        let raw = try root.read(journalName, maximumBytes: 64_000)
        let journal = try JSONDecoder().decode(Journal.self, from: raw.data)
        guard journal.version == 1, UUID(uuidString: journal.transaction) != nil,
              !journal.victims.isEmpty, journal.victims.count <= 16,
              Set(journal.victims.map(\.id)).count == journal.victims.count,
              journal.victims.allSatisfy({ ConversationArchive.isValidScopeKey($0.id) && $0.sha256.count == 64 }) else { throw Failure.invalidJournal }
        let (current, _) = try index()
        let committed = current["retentionCommit"] as? String == journal.transaction
        let stageID = stageName(journal.transaction)
        if try root.contains(stageID) {
            let stage = try root.childDirectory(stageID)
            // Reaffirm the directory barrier before making committed deletion irreversible.
            if committed { try root.synchronize() }
            for victim in journal.victims {
                let name = victim.id + ".json"
                if try stage.contains(name) {
                    let snapshot = try stage.read(name)
                    guard matches(snapshot, victim) else { throw Failure.invalidJournal }
                    if committed { try stage.remove(name, expected: snapshot) }
                    else { try stage.move(name, to: root, expected: snapshot) } // EXCL: never overwrite replacements.
                } else if !committed {
                    guard try root.contains(name), matches(try root.read(name), victim) else { throw Failure.invalidJournal }
                }
            }
            try root.removeEmptyDirectory(stageID) // Unknown stage files are preserved, never recursively removed.
        } else if !committed {
            for victim in journal.victims {
                guard try root.contains(victim.id + ".json"), matches(try root.read(victim.id + ".json"), victim) else { throw Failure.invalidJournal }
            }
        }
        try root.remove(journalName, expected: raw)
    }

    /// Fresh snapshots are exact capabilities for these archives, not mtime-only expiry evidence.
    /// `stillPermitted` is checked again just before commit; it must include policy generation and all current scope leases.
    func execute(
        snapshots: [String: PrivateChatDirectory.Snapshot], policy: ChatRetentionPolicy, now: Date,
        protectedScopes: Set<String>, stillPermitted: () -> Bool
    ) throws -> Set<String> {
        try root.withExclusiveLock {
            try recoverLocked()
            guard !snapshots.isEmpty else { return [] }
            guard snapshots.count <= 16, snapshots.values.reduce(0, { $0 + $1.data.count }) <= 8_000_000 else { throw Failure.capacity }
            guard stillPermitted() else { throw Failure.permissionChanged }
            var victims: [Victim] = []
            for id in snapshots.keys.sorted() {
                guard ConversationArchive.isValidScopeKey(id), !protectedScopes.contains(id), let snapshot = snapshots[id],
                      try root.read(id + ".json") == snapshot else { throw Failure.protectedOrIneligible }
                let saved = try JSONDecoder().decode(SavedConversation.self, from: snapshot.data)
                guard case .expired = policy.eligibility(entries: saved.transcript.entries, now: now, isStreaming: saved.transcript.isStreaming) else { throw Failure.protectedOrIneligible }
                victims.append(Victim(id: id, identity: snapshot.identity, sha256: snapshot.sha256))
            }
            var (nextIndex, indexSnapshot) = try index()
            let oldExpired = nextIndex["expiredScopes"] as? [String] ?? []
            guard oldExpired.allSatisfy(ConversationArchive.isValidScopeKey), oldExpired.count + victims.count <= 65_536 else { throw Failure.capacity }
            let ids = Set(victims.map(\.id))
            guard ids.isDisjoint(with: oldExpired) else { throw Failure.protectedOrIneligible }
            nextIndex["records"] = (nextIndex["records"] as? [String: Any] ?? [:]).filter { !ids.contains($0.key) }
            nextIndex["activeBindings"] = (nextIndex["activeBindings"] as? [String: String] ?? [:]).filter { !ids.contains($0.value) }
            let transaction = UUID().uuidString
            nextIndex["retentionCommit"] = transaction
            nextIndex["expiredScopes"] = Array(Set(oldExpired).union(ids)).sorted()
            let nextData = try JSONSerialization.data(withJSONObject: nextIndex, options: [.sortedKeys])
            guard nextData.count <= 4_000_000 else { throw Failure.capacity }
            let journal = Journal(version: 1, transaction: transaction, victims: victims)
            try root.writeAtomic(journalName, data: JSONEncoder().encode(journal))
            try fault?("journal")
            let stage = try root.childDirectory(stageName(transaction), create: true)
            for victim in victims {
                try root.move(victim.id + ".json", to: stage, expected: snapshots[victim.id]!)
                try fault?("stage")
            }
            guard stillPermitted() else { throw Failure.permissionChanged }
            try fault?("before-index")
            try root.writeAtomic("index.json", data: nextData, replacing: indexSnapshot)
            try fault?("committed")
            // Journal + commit marker remain if any cleanup fails; recovery finishes only verified staged files.
            try recoverLocked()
            return ids
        }
    }
}
