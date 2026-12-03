import Foundation
import Testing
import SafariPiCore
@testable import SafariPiApp

@MainActor private final class RetentionTransactionFixture {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let id = UUID().uuidString
    let now = Date(timeIntervalSince1970: 2_000_000_000)
    var root: URL { base.appendingPathComponent("conversations") }
    let archive: ConversationArchive
    let native: URL
    init() throws {
        native = base.appendingPathComponent("sessions/private.jsonl")
        try FileManager.default.createDirectory(at: native.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try Data("PRIVATE_NATIVE_PRESERVE".utf8).write(to: native)
        archive = ConversationArchive(root: base.appendingPathComponent("conversations"))
        var transcript = PiChatTranscript()
        transcript.appendLocalUserMessage(displayText: "PRIVATE_OLD_QUESTION", timestamp: now.addingTimeInterval(-40 * 86_400))
        try archive.save(transcript, key: id, ephemeral: false, sessionFile: native.path)
        archive.setActiveScope(id, forBinding: "page:test", ephemeral: false)
    }
    func cleanup() { try? FileManager.default.removeItem(at: base) }
    func snapshots() throws -> [String: PrivateChatDirectory.Snapshot] {
        [id: try PrivateChatDirectory(root: root).read(id + ".json")]
    }
    func index() throws -> [String: Any] {
        try JSONSerialization.jsonObject(with: Data(contentsOf: root.appendingPathComponent("index.json"))) as! [String: Any]
    }
}

@MainActor struct ChatRetentionTransactionTests {
    private enum Stop: Error { case injected }

    @Test func commitsVerifiedArchiveAndBindingsButNeverNativeOrCorruptNeighbor() throws {
        let f = try RetentionTransactionFixture(); defer { f.cleanup() }
        let directory = try PrivateChatDirectory(root: f.root)
        let corrupt = UUID().uuidString + ".json"
        try directory.writeAtomic(corrupt, data: Data("CORRUPT_PRESERVE".utf8))
        let store = try ChatRetentionTransaction(root: f.root)
        let deleted = try store.execute(snapshots: f.snapshots(), policy: .days(30), now: f.now, protectedScopes: [], stillPermitted: { true })
        #expect(deleted == [f.id])
        #expect(!FileManager.default.fileExists(atPath: f.root.appendingPathComponent(f.id + ".json").path))
        let index = try f.index()
        #expect((index["records"] as? [String: Any])?[f.id] == nil)
        #expect((index["activeBindings"] as? [String: String])?.values.contains(f.id) == false)
        #expect((index["expiredScopes"] as? [String])?.contains(f.id) == true)
        #expect(try directory.read(corrupt).data == Data("CORRUPT_PRESERVE".utf8))
        #expect(try Data(contentsOf: f.native) == Data("PRIVATE_NATIVE_PRESERVE".utf8))
        try store.recover(); try store.recover()
    }

    @Test func precommitFaultsRollbackBeforeOrdinaryReconciliationAndJournalHasNoConversationContent() throws {
        for phase in ["journal", "stage", "before-index"] {
            let f = try RetentionTransactionFixture(); defer { f.cleanup() }
            let original = try f.snapshots(), originalIndex = try Data(contentsOf: f.root.appendingPathComponent("index.json"))
            let store = try ChatRetentionTransaction(root: f.root)
            store.fault = { if $0 == phase { throw Stop.injected } }
            #expect(throws: Stop.self) { try store.execute(snapshots: original, policy: .days(30), now: f.now, protectedScopes: [], stillPermitted: { true }) }
            let journal = try Data(contentsOf: f.root.appendingPathComponent(".retention-journal.json"))
            #expect(!String(decoding: journal, as: UTF8.self).contains("PRIVATE_OLD_QUESTION"))
            try ChatRetentionTransaction(root: f.root).recover()
            #expect(try f.snapshots() == original)
            #expect(try Data(contentsOf: f.root.appendingPathComponent("index.json")) == originalIndex)
            #expect(!FileManager.default.fileExists(atPath: f.root.appendingPathComponent(".retention-journal.json").path))
        }
    }

    @Test func committedFaultRecoversForwardWithoutResurrectingOrDeletingNative() throws {
        let f = try RetentionTransactionFixture(); defer { f.cleanup() }
        let store = try ChatRetentionTransaction(root: f.root)
        store.fault = { if $0 == "committed" { throw Stop.injected } }
        #expect(throws: Stop.self) { try store.execute(snapshots: f.snapshots(), policy: .days(30), now: f.now, protectedScopes: [], stillPermitted: { true }) }
        #expect((try f.index()["expiredScopes"] as? [String])?.contains(f.id) == true)
        try ChatRetentionTransaction(root: f.root).recover()
        #expect(!FileManager.default.fileExists(atPath: f.root.appendingPathComponent(f.id + ".json").path))
        #expect(try Data(contentsOf: f.native) == Data("PRIVATE_NATIVE_PRESERVE".utf8))
        #expect(!FileManager.default.fileExists(atPath: f.root.appendingPathComponent(".retention-journal.json").path))
    }

    @Test func policyProtectionAndPayloadReplacementRefuseBeforeAnyStage() throws {
        let f = try RetentionTransactionFixture(); defer { f.cleanup() }
        let store = try ChatRetentionTransaction(root: f.root), original = try f.snapshots()
        #expect(throws: (any Error).self) { try store.execute(snapshots: original, policy: .days(30), now: f.now, protectedScopes: [f.id], stillPermitted: { true }) }
        #expect(throws: (any Error).self) { try store.execute(snapshots: original, policy: .forever, now: f.now, protectedScopes: [], stillPermitted: { true }) }
        #expect(throws: (any Error).self) { try store.execute(snapshots: original, policy: .days(30), now: f.now, protectedScopes: [], stillPermitted: { false }) }
        try Data("NEW_UNKNOWN_FILE_PRESERVE".utf8).write(to: f.root.appendingPathComponent(f.id + ".json"), options: .atomic)
        #expect(throws: (any Error).self) { try store.execute(snapshots: original, policy: .days(30), now: f.now, protectedScopes: [], stillPermitted: { true }) }
        #expect(try Data(contentsOf: f.root.appendingPathComponent(f.id + ".json")) == Data("NEW_UNKNOWN_FILE_PRESERVE".utf8))
    }

    @Test func protectionChangedAfterStageRollsBackAndRecoveryNeverOverwritesReplacement() throws {
        let f = try RetentionTransactionFixture(); defer { f.cleanup() }
        let original = try f.snapshots(), store = try ChatRetentionTransaction(root: f.root)
        var permitted = true
        store.fault = { if $0 == "stage" { permitted = false } }
        #expect(throws: (any Error).self) { try store.execute(snapshots: original, policy: .days(30), now: f.now, protectedScopes: [], stillPermitted: { permitted }) }
        // A separate writer recreated the logical name: rollback must not overwrite it.
        try Data("REPLACEMENT_PRESERVE".utf8).write(to: f.root.appendingPathComponent(f.id + ".json"))
        #expect(throws: (any Error).self) { try ChatRetentionTransaction(root: f.root).recover() }
        #expect(try Data(contentsOf: f.root.appendingPathComponent(f.id + ".json")) == Data("REPLACEMENT_PRESERVE".utf8))
        #expect(FileManager.default.fileExists(atPath: f.root.appendingPathComponent(".retention-journal.json").path))
    }
}
