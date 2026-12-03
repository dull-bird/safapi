import Foundation

public enum SafariExtensionConfig {
    public static let appGroupID = "YOUR_TEAM_ID.com.dullbird.safari-pi"
    public static let extensionBundleID = "com.dullbird.safari-pi.extension"
    public static let directoryName = "SafaPiExtension"
    public static let stateFileName = "state.json"
    public static let pendingQuoteFileName = "pending-quote.json"
    public static let pendingCommandFileName = "pending-command.json"
    public static let stateNotificationName = "com.dullbird.safari-pi.extension-state-changed"
    public static let quoteNotificationName = "com.dullbird.safari-pi.extension-quote"
    public static let commandResultNotificationName = "com.dullbird.safari-pi.extension-command-result"
}

/// Opaque identity supplied by the bundled Safari Web Extension.
/// The current wire field `launchGeneration` is a background-instance token,
/// NOT proven Safari-session lifetime. Automatic host attribution is disabled.
public struct SafariPhysicalTabID: Equatable, Hashable, Codable, Sendable {
    public let launchGeneration: String
    public let profileID: String
    public let tabID: Int

    public init(launchGeneration: String, profileID: String, tabID: Int) {
        self.launchGeneration = launchGeneration
        self.profileID = profileID
        self.tabID = tabID
    }

    public var isValid: Bool {
        UUID(uuidString: launchGeneration) != nil && !profileID.isEmpty && profileID.count <= 128 && tabID > 0
    }

    public var compositeKey: String {
        "ext:\(launchGeneration):\(profileID):\(tabID)"
    }
}

public struct SafariExtensionTab: Identifiable, Equatable, Codable, Sendable {
    public let tabID: Int
    public let windowID: Int
    /// Zero-based tab index as reported by WebExtension `tabs.Tab.index`.
    public let index: Int
    public let url: String
    public let title: String
    public let active: Bool
    public let pinned: Bool
    public let incognito: Bool
    public let status: String?

    public var id: Int { tabID }
    public var oneBasedIndex: Int { index + 1 }

    public init(
        tabID: Int,
        windowID: Int,
        index: Int,
        url: String,
        title: String,
        active: Bool,
        pinned: Bool,
        incognito: Bool,
        status: String? = nil
    ) {
        self.tabID = tabID
        self.windowID = windowID
        self.index = index
        self.url = url
        self.title = title
        self.active = active
        self.pinned = pinned
        self.incognito = incognito
        self.status = status
    }
}

public struct SafariExtensionSnapshot: Equatable, Codable, Sendable {
    public let schemaVersion: Int
    public let updatedAt: Date
    public let launchGeneration: String
    public let profileID: String
    public let tabs: [SafariExtensionTab]

    public init(
        schemaVersion: Int = 1,
        updatedAt: Date = Date(),
        launchGeneration: String,
        profileID: String = "default",
        tabs: [SafariExtensionTab]
    ) {
        self.schemaVersion = schemaVersion
        self.updatedAt = updatedAt
        self.launchGeneration = launchGeneration
        self.profileID = profileID
        self.tabs = tabs
    }

    public var isValid: Bool {
        schemaVersion == 1 && UUID(uuidString: launchGeneration) != nil && !profileID.isEmpty && profileID.count <= 128
    }

    public func isFresh(now: Date = Date(), maxAge: TimeInterval = 30) -> Bool {
        guard isValid else { return false }
        let age = now.timeIntervalSince(updatedAt)
        return age >= -5 && age <= maxAge
    }

    public func physicalID(for tab: SafariExtensionTab) -> SafariPhysicalTabID {
        SafariPhysicalTabID(launchGeneration: launchGeneration, profileID: profileID, tabID: tab.tabID)
    }

    /// Metadata is not identity proof across AppleEvents and WebExtension namespaces.
    /// Kept as a fail-closed compatibility entry point until window/profile/document
    /// correlation is implemented; never guess from URL, index, or active state.
    public func matchActiveTab(tabIndex: Int, url: String) -> SafariExtensionTab? {
        nil
    }
}

/// Authenticated selection receipt delivered from the Safari Web Extension context menu ("引用到 SafaPi").
public struct SafariExtensionQuoteReceipt: Identifiable, Equatable, Codable, Sendable {
    public let receiptID: String
    public let capturedAt: Date
    public let physicalTab: SafariPhysicalTabID
    public let url: String
    public let title: String
    public let quote: String
    public let isEditable: Bool
    public let selectionVerified: Bool
    public let documentID: String?

    public var id: String { receiptID }

    public init(
        receiptID: String = UUID().uuidString,
        capturedAt: Date = Date(),
        physicalTab: SafariPhysicalTabID,
        url: String,
        title: String,
        quote: String,
        isEditable: Bool,
        selectionVerified: Bool = false,
        documentID: String? = nil
    ) {
        self.receiptID = receiptID
        self.capturedAt = capturedAt
        self.physicalTab = physicalTab
        self.url = url
        self.title = title
        self.quote = quote
        self.isEditable = isEditable
        self.selectionVerified = selectionVerified
        self.documentID = documentID
    }

    /// Validates privacy, editability, freshness, and physical-tab identity before staging into draft.
    /// Never auto-sends.
    public func validatedAttachment(now: Date = Date(), maxAge: TimeInterval = 30) -> SafariContextAttachment? {
        guard selectionVerified, !isEditable, physicalTab.isValid,
              let documentID, !documentID.isEmpty, documentID.count <= 256 else { return nil }
        let age = now.timeIntervalSince(capturedAt)
        guard age >= -5 && age <= maxAge else { return nil }
        guard CompanionPrivacy.canonicalURL(url) != nil else { return nil }
        return SafariContextAttachment.normalizedWebSelection(text: quote, title: title, url: url)
    }
}

public struct SafariExtensionCommand: Identifiable, Equatable, Codable, Sendable {
    public enum Action: String, Codable, Sendable {
        case openOwnedTempTab = "open_owned_temp_tab"
        case closeOwnedTempTab = "close_owned_temp_tab"
        case syncNow = "sync_now"
    }

    public let id: String
    public let action: Action
    public let issuedAt: Date
    public let url: String?
    public let tabID: Int?
    public let expectedGeneration: String?
    public let expectedProfile: String?
    public let expectedURL: String?
    public let activate: Bool?

    public init(
        id: String = UUID().uuidString,
        action: Action,
        issuedAt: Date = Date(),
        url: String? = nil,
        tabID: Int? = nil,
        expectedGeneration: String? = nil,
        expectedProfile: String? = nil,
        expectedURL: String? = nil,
        activate: Bool? = nil
    ) {
        self.id = id
        self.action = action
        self.issuedAt = issuedAt
        self.url = url
        self.tabID = tabID
        self.expectedGeneration = expectedGeneration
        self.expectedProfile = expectedProfile
        self.expectedURL = expectedURL
        self.activate = activate
    }
}

public struct SafariExtensionCommandResult: Equatable, Codable, Sendable {
    public let commandID: String
    public let ok: Bool
    public let error: String?
    public let launchGeneration: String?
    public let profileID: String?
    public let tabID: Int?
    public let windowID: Int?
    public let index: Int?
    public let url: String?
    public let closed: Bool?

    public init(
        commandID: String,
        ok: Bool,
        error: String? = nil,
        launchGeneration: String? = nil,
        profileID: String? = nil,
        tabID: Int? = nil,
        windowID: Int? = nil,
        index: Int? = nil,
        url: String? = nil,
        closed: Bool? = nil
    ) {
        self.commandID = commandID
        self.ok = ok
        self.error = error
        self.launchGeneration = launchGeneration
        self.profileID = profileID
        self.tabID = tabID
        self.windowID = windowID
        self.index = index
        self.url = url
        self.closed = closed
    }
}

public struct OwnedTempTabRecord: Identifiable, Equatable, Codable, Sendable {
    public let id: String
    public let scopeID: String
    public let physicalTab: SafariPhysicalTabID
    public let createdURL: String
    public let createdAt: Date
    public var userAdopted: Bool

    public init(
        id: String = UUID().uuidString,
        scopeID: String,
        physicalTab: SafariPhysicalTabID,
        createdURL: String,
        createdAt: Date = Date(),
        userAdopted: Bool = false
    ) {
        self.id = id
        self.scopeID = scopeID
        self.physicalTab = physicalTab
        self.createdURL = createdURL
        self.createdAt = createdAt
        self.userAdopted = userAdopted
    }
}

/// Fail-closed ownership ledger for temporary tabs explicitly created by SafaPi during a task.
/// Never infers ownership from URL, index, or pre-existing tabs; clears on Safari restart.
public struct OwnedTempTabTracker: Sendable {
    public private(set) var records: [OwnedTempTabRecord] = []

    public init() {}

    public mutating func recordCreated(
        scopeID: String,
        physicalTab: SafariPhysicalTabID,
        createdURL: String,
        now: Date = Date()
    ) {
        guard physicalTab.isValid, SafariBrowserPolicy.publicWebURL(createdURL) != nil else { return }
        records.removeAll { $0.physicalTab == physicalTab }
        records.append(OwnedTempTabRecord(
            scopeID: scopeID,
            physicalTab: physicalTab,
            createdURL: createdURL,
            createdAt: now,
            userAdopted: false
        ))
        if records.count > 64 {
            records.removeFirst(records.count - 64)
        }
    }

    /// Reconciles ownership against a fresh extension snapshot:
    /// - Clears records from prior Safari launches (prevents recycled tabID confusion).
    /// - Removes tabs already closed by the user.
    /// - Marks a tab `userAdopted` if user navigated it elsewhere, pinned it, or moved it private.
    public mutating func reconcile(with snapshot: SafariExtensionSnapshot) {
        guard snapshot.isValid else { return }
        let liveByID = Dictionary(uniqueKeysWithValues: snapshot.tabs.map { ($0.tabID, $0) })
        var kept: [OwnedTempTabRecord] = []
        for var rec in records {
            guard rec.physicalTab.profileID == snapshot.profileID else {
                kept.append(rec)
                continue
            }
            if rec.physicalTab.launchGeneration != snapshot.launchGeneration {
                continue
            }
            guard let live = liveByID[rec.physicalTab.tabID] else {
                continue
            }
            if live.pinned || live.incognito || (!live.url.isEmpty && !CompanionPrivacy.sameDocumentURL(live.url, rec.createdURL)) {
                rec.userAdopted = true
            }
            kept.append(rec)
        }
        records = kept
    }

    public mutating func markClosed(_ physicalTab: SafariPhysicalTabID) {
        records.removeAll { $0.physicalTab == physicalTab }
    }

    public mutating func clearAll() {
        records.removeAll()
    }

    /// Returns strictly eligible inactive, unpinned, unmodified, non-adopted temporary tabs owned by `scopeID`.
    public func eligibleForCleanup(
        scopeID: String,
        snapshot: SafariExtensionSnapshot,
        requestedTabIDs: Set<Int>? = nil,
        now: Date = Date()
    ) -> [OwnedTempTabRecord] {
        guard snapshot.isFresh(now: now) else { return [] }
        let liveByID = Dictionary(uniqueKeysWithValues: snapshot.tabs.map { ($0.tabID, $0) })
        return records.filter { rec in
            guard rec.scopeID == scopeID,
                  !rec.userAdopted,
                  rec.physicalTab.launchGeneration == snapshot.launchGeneration,
                  rec.physicalTab.profileID == snapshot.profileID,
                  let live = liveByID[rec.physicalTab.tabID],
                  !live.active,
                  !live.pinned,
                  !live.incognito,
                  CompanionPrivacy.sameDocumentURL(live.url, rec.createdURL) else {
                return false
            }
            if let requestedTabIDs {
                return requestedTabIDs.contains(rec.physicalTab.tabID)
            }
            return true
        }
    }
}
