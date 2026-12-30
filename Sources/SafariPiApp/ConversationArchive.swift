import Combine
import Foundation
import SafariPiCore

struct ConversationContextHint: Equatable, Sendable {
    var title: String?
    var url: String?
    var nativeTabGroup: String?
}

struct ConversationRecord: Identifiable, Codable, Equatable, Sendable {
    let id: String
    var title: String
    var preview: String
    var pageKey: String?
    var siteHost: String?
    var pageURL: String?
    var nativeTabGroup: String?
    var messageCount: Int
    var userMessageCount: Int
    var createdAt: Date
    var updatedAt: Date
    var sessionFile: String?
    var workspaceFolderPath: String? = nil
    var linkedPageKeys: [String]? = nil
}

enum ConversationHistoryScopeFilter: String, CaseIterable, Identifiable {
    case currentContext
    case sameSite
    case all

    var id: String { rawValue }
}

struct SavedConversation: Codable {
    var transcript: PiChatTranscript
    var sessionFile: String?
    var metadata: ConversationRecord?

    init(transcript: PiChatTranscript, sessionFile: String? = nil, metadata: ConversationRecord? = nil) {
        self.transcript = transcript
        self.sessionFile = sessionFile
        self.metadata = metadata
    }
}

private struct ConversationArchiveIndex: Codable {
    var version: Int = 1
    var records: [String: ConversationRecord] = [:]
    var activeBindings: [String: String] = [:]
    var workspaceBindings: [String: String] = [:]
    var pinnedBookmarkIDs: [String] = []

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        records = try c.decodeIfPresent([String: ConversationRecord].self, forKey: .records) ?? [:]
        activeBindings = try c.decodeIfPresent([String: String].self, forKey: .activeBindings) ?? [:]
        workspaceBindings = try c.decodeIfPresent([String: String].self, forKey: .workspaceBindings) ?? [:]
        pinnedBookmarkIDs = try c.decodeIfPresent([String].self, forKey: .pinnedBookmarkIDs) ?? []
    }
}

@MainActor
final class ConversationArchive: ObservableObject {
    @Published private(set) var revision: Int = 0

    private let root: URL
    private let sessionsRoot: URL
    private let attachmentsRoot: URL
    private var transient: [String: Data] = [:]
    private var transientIndex = ConversationArchiveIndex()
    private var persistentIndex = ConversationArchiveIndex()
    private var persistentIndexLoaded = false

    init(
        root: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/SafariPi/conversations"),
        sessionsRoot: URL? = nil,
        attachmentsRoot: URL? = nil
    ) {
        self.root = root
        self.sessionsRoot = sessionsRoot ?? root.deletingLastPathComponent().appendingPathComponent("sessions")
        self.attachmentsRoot = attachmentsRoot ?? root.deletingLastPathComponent().appendingPathComponent("attachments")
    }

    private func file(_ key: String) throws -> URL {
        guard Self.isValidScopeKey(key) else { throw CocoaError(.fileWriteInvalidFileName) }
        return root.appendingPathComponent(key + ".json")
    }

    private var indexFile: URL {
        root.appendingPathComponent("index.json")
    }

    static func isValidScopeKey(_ key: String) -> Bool {
        key == "standalone" || UUID(uuidString: key) != nil
    }

    static func hasSubstantiveMessages(_ transcript: PiChatTranscript) -> Bool {
        transcript.entries.contains { entry in
            switch entry.role {
            case .user:
                return !entry.plainText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !entry.attachments.isEmpty
            case .assistant:
                return !entry.plainText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            case .notice:
                return false
            }
        }
    }

    func save(
        _ transcript: PiChatTranscript,
        key: String,
        ephemeral: Bool,
        sessionFile: String? = nil,
        context: ConversationContextHint? = nil
    ) throws {
        let target = try file(key)
        if !ephemeral { ensurePersistentIndexLoaded() }

        let existingRecord = ephemeral ? transientIndex.records[key] : persistentIndex.records[key]
        let effectiveSessionFile = ephemeral ? nil : (sessionFile ?? existingRecord?.sessionFile)
        let record = buildRecord(
            key: key,
            transcript: transcript,
            sessionFile: effectiveSessionFile,
            context: context,
            existing: existingRecord,
            fallbackDate: Date()
        )
        let saved = SavedConversation(transcript: transcript, sessionFile: effectiveSessionFile, metadata: record)
        let data = try JSONEncoder().encode(saved)
        guard data.count <= 8_000_000 else { throw CocoaError(.fileWriteOutOfSpace) }

        if ephemeral {
            let other = transient.filter { $0.key != key }.values.reduce(0) { $0 + $1.count }
            guard other + data.count <= 16_000_000, transient[key] != nil || transient.count < 64 else {
                throw CocoaError(.fileWriteOutOfSpace)
            }
            transient[key] = data
            if record.messageCount > 0 {
                transientIndex.records[key] = record
            } else {
                transientIndex.records.removeValue(forKey: key)
            }
            if let ws = record.workspaceFolderPath, !ws.isEmpty {
                transientIndex.workspaceBindings[key] = ws
            }
            revision += 1
            return
        }

        try ensureRootDirectory()
        try data.write(to: target, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)

        if record.messageCount > 0 {
            persistentIndex.records[key] = record
        } else {
            persistentIndex.records.removeValue(forKey: key)
        }
        if let ws = record.workspaceFolderPath, !ws.isEmpty {
            persistentIndex.workspaceBindings[key] = ws
        }
        try? persistIndexLocked()
        revision += 1
    }

    func clearTransient() {
        transient.removeAll()
        transientIndex = ConversationArchiveIndex()
        revision += 1
    }

    func load(key: String, ephemeral: Bool) throws -> SavedConversation {
        let target = try file(key)
        let data: Data
        if ephemeral {
            guard let value = transient[key] else { return SavedConversation(transcript: .init()) }
            data = value
        } else {
            guard FileManager.default.fileExists(atPath: target.path) else {
                return SavedConversation(transcript: .init())
            }
            let size = (try FileManager.default.attributesOfItem(atPath: target.path)[.size] as? NSNumber)?.intValue ?? 0
            guard size <= 8_000_000 else { throw CocoaError(.fileReadTooLarge) }
            data = try Data(contentsOf: target)
        }
        return try JSONDecoder().decode(SavedConversation.self, from: data)
    }

    func activeScope(forBinding bindingKey: String, ephemeral: Bool) -> String? {
        if ephemeral { return transientIndex.activeBindings[bindingKey] }
        ensurePersistentIndexLoaded()
        return persistentIndex.activeBindings[bindingKey]
    }

    func setActiveScope(_ scopeID: String, forBinding bindingKey: String, ephemeral: Bool) {
        guard Self.isValidScopeKey(scopeID), !bindingKey.isEmpty else { return }
        if ephemeral {
            if transientIndex.activeBindings[bindingKey] != scopeID {
                transientIndex.activeBindings[bindingKey] = scopeID
                revision += 1
            }
            return
        }
        ensurePersistentIndexLoaded()
        guard persistentIndex.activeBindings[bindingKey] != scopeID else { return }
        persistentIndex.activeBindings[bindingKey] = scopeID
        try? persistIndexLocked()
        revision += 1
    }

    func workspaceFolder(for key: String, ephemeral: Bool) -> String? {
        if ephemeral {
            return transientIndex.workspaceBindings[key] ?? transientIndex.records[key]?.workspaceFolderPath
        }
        ensurePersistentIndexLoaded()
        return persistentIndex.workspaceBindings[key] ?? persistentIndex.records[key]?.workspaceFolderPath
    }

    func setWorkspaceFolder(
        _ path: String?,
        for key: String,
        ephemeral: Bool
    ) throws {
        guard Self.isValidScopeKey(key) else { throw CocoaError(.fileWriteInvalidFileName) }
        let validated: String?
        if let path, !path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            validated = try WorkspacePathPolicy.validateWorkspaceRoot(path).get().path
        } else {
            validated = nil
        }

        if ephemeral {
            if let validated {
                transientIndex.workspaceBindings[key] = validated
            } else {
                transientIndex.workspaceBindings.removeValue(forKey: key)
            }
            if var rec = transientIndex.records[key] {
                rec.workspaceFolderPath = validated
                transientIndex.records[key] = rec
            }
            revision += 1
            return
        }

        ensurePersistentIndexLoaded()
        if let validated {
            persistentIndex.workspaceBindings[key] = validated
        } else {
            persistentIndex.workspaceBindings.removeValue(forKey: key)
        }
        if var rec = persistentIndex.records[key] {
            rec.workspaceFolderPath = validated
            persistentIndex.records[key] = rec
        }
        let target = try file(key)
        if FileManager.default.fileExists(atPath: target.path), var saved = try? load(key: key, ephemeral: false) {
            if var meta = saved.metadata {
                meta.workspaceFolderPath = validated
                saved.metadata = meta
                if let encoded = try? JSONEncoder().encode(saved), encoded.count <= 8_000_000 {
                    try? encoded.write(to: target, options: .atomic)
                    try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
                }
            }
        }
        try? persistIndexLocked()
        revision += 1
    }

    func recordLinkedPageKey(_ pageKey: String, for scopeID: String, ephemeral: Bool) {
        guard Self.isValidScopeKey(scopeID), !pageKey.isEmpty else { return }
        setActiveScope(scopeID, forBinding: "page:" + pageKey, ephemeral: ephemeral)
        if ephemeral {
            guard var rec = transientIndex.records[scopeID] else { return }
            var keys = rec.linkedPageKeys ?? []
            if !keys.contains(pageKey) {
                keys.append(pageKey)
                rec.linkedPageKeys = Array(keys.suffix(32))
                transientIndex.records[scopeID] = rec
                revision += 1
            }
            return
        }
        ensurePersistentIndexLoaded()
        guard var rec = persistentIndex.records[scopeID] else { return }
        var keys = rec.linkedPageKeys ?? []
        if !keys.contains(pageKey) {
            keys.append(pageKey)
            rec.linkedPageKeys = Array(keys.suffix(32))
            persistentIndex.records[scopeID] = rec
            try? persistIndexLocked()
            revision += 1
        }
    }

    func removeLinkedPageKey(_ pageKey: String, for scopeID: String, ephemeral: Bool) {
        guard !pageKey.isEmpty else { return }
        let bKey = "page:" + pageKey
        if activeScope(forBinding: bKey, ephemeral: ephemeral) == scopeID {
            clearBinding(bKey, ephemeral: ephemeral)
        }
        if ephemeral {
            if var rec = transientIndex.records[scopeID], var keys = rec.linkedPageKeys {
                keys.removeAll { $0 == pageKey }
                rec.linkedPageKeys = keys.isEmpty ? nil : keys
                transientIndex.records[scopeID] = rec
                revision += 1
            }
            return
        }
        ensurePersistentIndexLoaded()
        if var rec = persistentIndex.records[scopeID], var keys = rec.linkedPageKeys {
            keys.removeAll { $0 == pageKey }
            rec.linkedPageKeys = keys.isEmpty ? nil : keys
            persistentIndex.records[scopeID] = rec
            try? persistIndexLocked()
            revision += 1
        }
    }

    func recentWorkspaceRecords(ephemeral: Bool, limit: Int = 6) -> [ConversationRecord] {
        if ephemeral {
            return transientIndex.records.values
                .filter { ($0.workspaceFolderPath ?? transientIndex.workspaceBindings[$0.id]) != nil }
                .sorted { $0.updatedAt > $1.updatedAt }
                .prefix(limit)
                .map { $0 }
        }
        ensurePersistentIndexLoaded()
        var merged: [String: ConversationRecord] = [:]
        for (id, folder) in persistentIndex.workspaceBindings {
            if var rec = persistentIndex.records[id] {
                rec.workspaceFolderPath = folder
                merged[id] = rec
            } else {
                merged[id] = ConversationRecord(
                    id: id,
                    title: URL(fileURLWithPath: folder).lastPathComponent,
                    preview: WorkspacePathPolicy.displayPath(folder),
                    pageKey: nil,
                    siteHost: nil,
                    pageURL: nil,
                    nativeTabGroup: nil,
                    messageCount: 0,
                    userMessageCount: 0,
                    createdAt: Date(),
                    updatedAt: Date(),
                    sessionFile: nil,
                    workspaceFolderPath: folder
                )
            }
        }
        for rec in persistentIndex.records.values where rec.workspaceFolderPath != nil && merged[rec.id] == nil {
            merged[rec.id] = rec
        }
        return merged.values.sorted { $0.updatedAt > $1.updatedAt }.prefix(limit).map { $0 }
    }

    func clearBinding(_ bindingKey: String, ephemeral: Bool) {
        guard !bindingKey.isEmpty else { return }
        if ephemeral {
            if transientIndex.activeBindings.removeValue(forKey: bindingKey) != nil {
                revision += 1
            }
            return
        }
        ensurePersistentIndexLoaded()
        guard persistentIndex.activeBindings.removeValue(forKey: bindingKey) != nil else { return }
        try? persistIndexLocked()
        revision += 1
    }

    func record(for key: String, ephemeral: Bool) -> ConversationRecord? {
        if ephemeral { return transientIndex.records[key] }
        ensurePersistentIndexLoaded()
        return persistentIndex.records[key]
    }

    func hasSubstantiveUserConversation(forScope key: String, ephemeral: Bool) -> Bool {
        (record(for: key, ephemeral: ephemeral)?.userMessageCount ?? 0) > 0
    }

    func hasDistinctSavedConversation(forPageKey pageKey: String, excluding scopeID: String, ephemeral: Bool) -> Bool {
        guard !pageKey.isEmpty else { return false }
        let bKey = "page:" + pageKey
        if let active = activeScope(forBinding: bKey, ephemeral: ephemeral),
           active != scopeID,
           let rec = record(for: active, ephemeral: ephemeral),
           rec.messageCount > 0 {
            return true
        }
        let all = listConversations(ephemeral: ephemeral)
        return all.contains { rec in
            rec.id != scopeID && rec.messageCount > 0 && rec.pageKey == pageKey
        }
    }

    func isBookmarked(_ scopeID: String, ephemeral: Bool) -> Bool {
        if ephemeral { return transientIndex.pinnedBookmarkIDs.contains(scopeID) }
        ensurePersistentIndexLoaded()
        return persistentIndex.pinnedBookmarkIDs.contains(scopeID)
    }

    @discardableResult
    func toggleBookmark(_ scopeID: String, ephemeral: Bool) -> Bool {
        let next = !isBookmarked(scopeID, ephemeral: ephemeral)
        setBookmarked(next, for: scopeID, ephemeral: ephemeral)
        return next
    }

    func setBookmarked(_ bookmarked: Bool, for scopeID: String, ephemeral: Bool) {
        guard Self.isValidScopeKey(scopeID) else { return }
        if ephemeral {
            if bookmarked {
                if !transientIndex.pinnedBookmarkIDs.contains(scopeID) {
                    transientIndex.pinnedBookmarkIDs.append(scopeID)
                    if transientIndex.pinnedBookmarkIDs.count > 24 {
                        transientIndex.pinnedBookmarkIDs.removeFirst(transientIndex.pinnedBookmarkIDs.count - 24)
                    }
                    revision += 1
                }
            } else if let idx = transientIndex.pinnedBookmarkIDs.firstIndex(of: scopeID) {
                transientIndex.pinnedBookmarkIDs.remove(at: idx)
                revision += 1
            }
            return
        }
        ensurePersistentIndexLoaded()
        if bookmarked {
            guard !persistentIndex.pinnedBookmarkIDs.contains(scopeID) else { return }
            persistentIndex.pinnedBookmarkIDs.append(scopeID)
            if persistentIndex.pinnedBookmarkIDs.count > 24 {
                persistentIndex.pinnedBookmarkIDs.removeFirst(persistentIndex.pinnedBookmarkIDs.count - 24)
            }
        } else {
            guard let idx = persistentIndex.pinnedBookmarkIDs.firstIndex(of: scopeID) else { return }
            persistentIndex.pinnedBookmarkIDs.remove(at: idx)
        }
        try? persistIndexLocked()
        revision += 1
    }

    /// Returns user-pinned bookmarks (in pinned order) and recent non-bookmarked conversations for the bookmark strip.
    func stripConversations(
        ephemeral: Bool,
        recentLimit: Int = 10
    ) -> (bookmarked: [ConversationRecord], recent: [ConversationRecord]) {
        let all = listConversations(ephemeral: ephemeral)
        let byID = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
        let pinnedIDs: [String]
        if ephemeral {
            pinnedIDs = transientIndex.pinnedBookmarkIDs
        } else {
            ensurePersistentIndexLoaded()
            pinnedIDs = persistentIndex.pinnedBookmarkIDs
        }
        var bookmarked: [ConversationRecord] = []
        var pinnedSet = Set<String>()
        for id in pinnedIDs {
            if let rec = byID[id] {
                bookmarked.append(rec)
                pinnedSet.insert(id)
            }
        }
        let recent = all.filter { !pinnedSet.contains($0.id) }.prefix(max(0, recentLimit)).map { $0 }
        return (bookmarked, recent)
    }

    func listConversations(ephemeral: Bool) -> [ConversationRecord] {
        if ephemeral {
            return transientIndex.records.values
                .filter { $0.messageCount > 0 }
                .sorted { $0.updatedAt > $1.updatedAt }
        }
        ensurePersistentIndexLoaded()
        return persistentIndex.records.values
            .filter { $0.messageCount > 0 }
            .sorted { $0.updatedAt > $1.updatedAt }
    }

    func filteredConversations(
        ephemeral: Bool,
        filter: ConversationHistoryScopeFilter,
        activeScopeID: String,
        currentURL: String?,
        nativeTabGroup: String?,
        query: String
    ) -> [ConversationRecord] {
        let all = listConversations(ephemeral: ephemeral)
        let identity = currentURL.flatMap { WebConversationIdentity.identify($0) }
        let cleanGroup = nativeTabGroup?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedGroup = (cleanGroup?.isEmpty == false) ? cleanGroup : nil

        let scoped: [ConversationRecord]
        switch filter {
        case .all:
            scoped = all
        case .currentContext:
            scoped = all.filter { rec in
                if rec.id == activeScopeID { return true }
                if let resolvedGroup, rec.nativeTabGroup == resolvedGroup { return true }
                if resolvedGroup == nil, let pageKey = identity?.pageKey {
                    if rec.pageKey == pageKey { return true }
                    if rec.linkedPageKeys?.contains(pageKey) == true { return true }
                }
                return false
            }
        case .sameSite:
            guard let host = identity?.siteHost else {
                scoped = []
                break
            }
            scoped = all.filter { $0.siteHost == host }
        }

        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return scoped }
        return scoped.filter { rec in
            rec.title.lowercased().contains(needle)
                || rec.preview.lowercased().contains(needle)
                || (rec.siteHost?.lowercased().contains(needle) ?? false)
                || (rec.pageURL?.lowercased().contains(needle) ?? false)
                || (rec.nativeTabGroup?.lowercased().contains(needle) ?? false)
        }
    }

    func nextConversation(forBinding bindingKey: String, excluding excludedScopeID: String, ephemeral: Bool) -> String? {
        let all = listConversations(ephemeral: ephemeral).filter { $0.id != excludedScopeID }
        if bindingKey.hasPrefix("tabgroup:") {
            let group = String(bindingKey.dropFirst("tabgroup:".count))
            return all.first(where: { $0.nativeTabGroup == group })?.id
        }
        if bindingKey.hasPrefix("page:") {
            let pageKey = String(bindingKey.dropFirst("page:".count))
            return all.first(where: { $0.pageKey == pageKey })?.id
        }
        return nil
    }

    func deleteConversation(key: String, ephemeral: Bool) throws {
        let target = try file(key)
        if ephemeral {
            transient.removeValue(forKey: key)
            transientIndex.records.removeValue(forKey: key)
            transientIndex.activeBindings = transientIndex.activeBindings.filter { $0.value != key }
            transientIndex.workspaceBindings.removeValue(forKey: key)
            transientIndex.pinnedBookmarkIDs.removeAll { $0 == key }
            AttachmentStagingService(rootDirectory: attachmentsRoot).removeAttachments(for: key)
            revision += 1
            return
        }

        ensurePersistentIndexLoaded()
        let existingRecord = persistentIndex.records.removeValue(forKey: key)
        var sessionPath = existingRecord?.sessionFile
        if sessionPath == nil, FileManager.default.fileExists(atPath: target.path),
           let loaded = try? load(key: key, ephemeral: false) {
            sessionPath = loaded.sessionFile
        }
        if FileManager.default.fileExists(atPath: target.path) {
            try FileManager.default.removeItem(at: target)
        }
        persistentIndex.activeBindings = persistentIndex.activeBindings.filter { $0.value != key }
        persistentIndex.workspaceBindings.removeValue(forKey: key)
        persistentIndex.pinnedBookmarkIDs.removeAll { $0 == key }
        AttachmentStagingService(rootDirectory: attachmentsRoot).removeAttachments(for: key)
        try? persistIndexLocked()

        if let sessionPath, !sessionPath.isEmpty {
            removeOrphanSessionFileIfSafe(sessionPath)
        }
        revision += 1
    }

    func reconcileLegacyArchivesIfNeeded() {
        ensurePersistentIndexLoaded()
    }

    // MARK: - Index Loading & Legacy Recovery

    private func ensurePersistentIndexLoaded() {
        guard !persistentIndexLoaded else { return }
        persistentIndexLoaded = true

        var loaded = ConversationArchiveIndex()
        if FileManager.default.fileExists(atPath: indexFile.path),
           let attrs = try? FileManager.default.attributesOfItem(atPath: indexFile.path),
           ((attrs[.size] as? NSNumber)?.intValue ?? 0) <= 4_000_000,
           let data = try? Data(contentsOf: indexFile),
           let decoded = try? JSONDecoder().decode(ConversationArchiveIndex.self, from: data) {
            loaded = decoded
        }

        var changed = false
        let fm = FileManager.default
        if let files = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.contentModificationDateKey, .creationDateKey, .fileSizeKey], options: [.skipsHiddenFiles]) {
            var presentKeys = Set<String>()
            for url in files where url.pathExtension == "json" {
                let key = url.deletingPathExtension().lastPathComponent
                guard key != "index", Self.isValidScopeKey(key) else { continue }
                presentKeys.insert(key)

                let resourceValues = try? url.resourceValues(forKeys: [.contentModificationDateKey, .creationDateKey, .fileSizeKey])
                let fileSize = resourceValues?.fileSize ?? 0
                guard fileSize > 0, fileSize <= 8_000_000 else { continue }
                let mtime = resourceValues?.contentModificationDate ?? Date()

                if let existing = loaded.records[key], abs(existing.updatedAt.timeIntervalSince(mtime)) <= 2, existing.messageCount > 0 {
                    continue
                }

                guard let data = try? Data(contentsOf: url),
                      let saved = try? JSONDecoder().decode(SavedConversation.self, from: data) else {
                    continue
                }

                let inferred = buildRecord(
                    key: key,
                    transcript: saved.transcript,
                    sessionFile: saved.sessionFile,
                    context: nil,
                    existing: saved.metadata ?? loaded.records[key],
                    fallbackDate: mtime
                )
                if inferred.messageCount > 0 {
                    loaded.records[key] = inferred
                    changed = true
                } else if loaded.records.removeValue(forKey: key) != nil {
                    changed = true
                }
            }

            // Backfill workspaceBindings from recovered metadata if missing.
            for rec in loaded.records.values {
                if let ws = rec.workspaceFolderPath, !ws.isEmpty, loaded.workspaceBindings[rec.id] == nil {
                    loaded.workspaceBindings[rec.id] = ws
                    changed = true
                }
            }
            // Prune deleted archive files from index (keep records with no messages only if bound? No, records store messageCount > 0; workspaceBindings stays).
            for existingKey in Array(loaded.records.keys) where !presentKeys.contains(existingKey) {
                loaded.records.removeValue(forKey: existingKey)
                changed = true
            }
            // Bind recovered legacy pages to their most recent conversation if no binding exists yet.
            let sortedByRecent = loaded.records.values.sorted { $0.updatedAt > $1.updatedAt }
            for rec in sortedByRecent {
                guard let sessionFile = rec.sessionFile, fm.fileExists(atPath: sessionFile) else { continue }
                if let group = rec.nativeTabGroup, !group.isEmpty {
                    let bKey = "tabgroup:" + group
                    if loaded.activeBindings[bKey] == nil {
                        loaded.activeBindings[bKey] = rec.id
                        changed = true
                    }
                } else if let pageKey = rec.pageKey, !pageKey.isEmpty {
                    let bKey = "page:" + pageKey
                    if loaded.activeBindings[bKey] == nil {
                        loaded.activeBindings[bKey] = rec.id
                        changed = true
                    }
                }
            }
        }

        // Drop stale bindings whose target neither exists on disk nor matches a valid scope key.
        let filteredBindings = loaded.activeBindings.filter { _, scope in
            Self.isValidScopeKey(scope)
        }
        if filteredBindings.count != loaded.activeBindings.count {
            loaded.activeBindings = filteredBindings
            changed = true
        }

        persistentIndex = loaded
        if changed, fm.fileExists(atPath: root.path) {
            try? persistIndexLocked()
        }
    }

    private func ensureRootDirectory() throws {
        try FileManager.default.createDirectory(
            at: root,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
    }

    private func persistIndexLocked() throws {
        try ensureRootDirectory()
        let data = try JSONEncoder().encode(persistentIndex)
        guard data.count <= 4_000_000 else { throw CocoaError(.fileWriteOutOfSpace) }
        try data.write(to: indexFile, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: indexFile.path)
    }

    private func removeOrphanSessionFileIfSafe(_ rawPath: String) {
        let isStillReferenced = persistentIndex.records.values.contains { $0.sessionFile == rawPath }
        guard !isStillReferenced else { return }

        let resolvedSessions = sessionsRoot.resolvingSymlinksInPath().standardizedFileURL.path
        let candidateURL = URL(fileURLWithPath: rawPath).resolvingSymlinksInPath().standardizedFileURL
        guard candidateURL.pathExtension.lowercased() == "jsonl" else { return }
        guard candidateURL.path.hasPrefix(resolvedSessions + "/") else { return }
        try? FileManager.default.removeItem(at: candidateURL)
    }

    // MARK: - Metadata Inference

    private func buildRecord(
        key: String,
        transcript: PiChatTranscript,
        sessionFile: String?,
        context: ConversationContextHint?,
        existing: ConversationRecord?,
        fallbackDate: Date
    ) -> ConversationRecord {
        let userEntries = transcript.entries.filter {
            $0.role == .user && (!$0.plainText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !$0.attachments.isEmpty)
        }
        let assistantEntries = transcript.entries.filter {
            $0.role == .assistant && !$0.plainText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        let messageCount = userEntries.count + assistantEntries.count

        // Resolve web identity from explicit context, existing metadata, or transcript attachments.
        let cleanContextGroup = context?.nativeTabGroup?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedGroup = (cleanContextGroup?.isEmpty == false ? cleanContextGroup : nil) ?? existing?.nativeTabGroup

        let inferredAttachment = firstPublicAttachment(in: transcript)
        let candidateURL = context?.url ?? existing?.pageURL ?? inferredAttachment?.url
        let identity = candidateURL.flatMap { WebConversationIdentity.identify($0) }

        let pageKey = identity?.pageKey ?? existing?.pageKey
        let siteHost = identity?.siteHost ?? existing?.siteHost
        let pageURL = identity != nil ? candidateURL : existing?.pageURL

        let firstUserText = userEntries.first.map { Self.singleLine($0.plainText, maxLength: 42) } ?? ""
        let contextTitle = context?.title.map { Self.singleLine($0, maxLength: 42) } ?? ""
        let attachmentTitle = inferredAttachment.map { Self.singleLine($0.title, maxLength: 42) } ?? ""
        let firstAssistantText = assistantEntries.first.map { Self.singleLine($0.plainText, maxLength: 42) } ?? ""
        let existingTitle = existing?.title ?? ""

        let title: String
        if !firstUserText.isEmpty {
            title = firstUserText
        } else if !existingTitle.isEmpty && existingTitle != "历史对话" && existingTitle != "新对话" {
            title = existingTitle
        } else if let resolvedGroup, !resolvedGroup.isEmpty {
            title = "标签页组：\(resolvedGroup)"
        } else if !contextTitle.isEmpty {
            title = contextTitle
        } else if !attachmentTitle.isEmpty {
            title = attachmentTitle
        } else if !firstAssistantText.isEmpty {
            title = firstAssistantText
        } else if let siteHost, !siteHost.isEmpty {
            title = siteHost
        } else {
            title = "历史对话"
        }

        let lastSubstantive = transcript.entries.reversed().first { entry in
            switch entry.role {
            case .user, .assistant:
                return !entry.plainText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            case .notice:
                return false
            }
        }
        let preview = lastSubstantive.map { Self.singleLine($0.plainText, maxLength: 96) } ?? existing?.preview ?? ""

        let timestamps = transcript.entries.map(\.timestamp)
        let createdAt = existing?.createdAt ?? timestamps.min() ?? fallbackDate
        let updatedAt = max(existing?.updatedAt ?? .distantPast, timestamps.max() ?? fallbackDate)

        let boundFolder = existing?.workspaceFolderPath ?? (existing == nil ? persistentIndex.workspaceBindings[key] : nil)

        return ConversationRecord(
            id: key,
            title: title,
            preview: preview,
            pageKey: pageKey,
            siteHost: siteHost,
            pageURL: pageURL,
            nativeTabGroup: resolvedGroup,
            messageCount: messageCount,
            userMessageCount: userEntries.count,
            createdAt: createdAt,
            updatedAt: updatedAt,
            sessionFile: sessionFile,
            workspaceFolderPath: boundFolder,
            linkedPageKeys: existing?.linkedPageKeys
        )
    }

    private func firstPublicAttachment(in transcript: PiChatTranscript) -> (title: String, url: String)? {
        for entry in transcript.entries {
            for attachment in entry.attachments {
                let raw = attachment.detail.trimmingCharacters(in: .whitespacesAndNewlines)
                if WebConversationIdentity.identify(raw) != nil {
                    return (attachment.label, raw)
                }
            }
        }
        return nil
    }

    private static func singleLine(_ text: String, maxLength: Int) -> String {
        let collapsed = text
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\t", with: " ")
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard collapsed.count > maxLength else { return collapsed }
        return String(collapsed.prefix(maxLength)) + "…"
    }
}
