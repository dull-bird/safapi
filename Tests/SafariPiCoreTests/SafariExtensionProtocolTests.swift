import Foundation
import Testing
@testable import SafariPiCore

struct SafariExtensionProtocolTests {
    @Test func physicalTabIDValidationAndDuplicateURLDisambiguation() {
        let gen = UUID().uuidString
        let valid = SafariPhysicalTabID(launchGeneration: gen, profileID: "default", tabID: 42)
        #expect(valid.isValid)
        #expect(valid.compositeKey == "ext:\(gen):default:42")

        #expect(!SafariPhysicalTabID(launchGeneration: "not-a-uuid", profileID: "default", tabID: 1).isValid)
        #expect(!SafariPhysicalTabID(launchGeneration: gen, profileID: "", tabID: 1).isValid)
        #expect(!SafariPhysicalTabID(launchGeneration: gen, profileID: "default", tabID: 0).isValid)

        let now = Date()
        let dupA = SafariExtensionTab(tabID: 101, windowID: 1, index: 0, url: "https://example.org/paper", title: "Paper", active: false, pinned: false, incognito: false)
        let dupB = SafariExtensionTab(tabID: 102, windowID: 1, index: 1, url: "https://example.org/paper#sec2", title: "Paper", active: true, pinned: false, incognito: false)
        let priv = SafariExtensionTab(tabID: 103, windowID: 2, index: 0, url: "https://example.org/paper", title: "Private", active: true, pinned: false, incognito: true)
        let snap = SafariExtensionSnapshot(updatedAt: now, launchGeneration: gen, profileID: "work", tabs: [dupA, dupB, priv])

        #expect(snap.isFresh(now: now))
        #expect(!snap.isFresh(now: now.addingTimeInterval(45)))
        // Even a plausible single active candidate is not cross-API identity proof.
        #expect(snap.matchActiveTab(tabIndex: 2, url: "https://example.org/paper") == nil)

        // Never disambiguate separate windows/profiles using positions or URL.
        let win2Active = SafariExtensionTab(tabID: 202, windowID: 2, index: 2, url: "https://example.org/paper", title: "Paper", active: true, pinned: false, incognito: false)
        let multi = SafariExtensionSnapshot(updatedAt: now, launchGeneration: gen, profileID: "work", tabs: [dupB, win2Active])
        #expect(multi.matchActiveTab(tabIndex: 3, url: "https://example.org/paper") == nil)
        #expect(multi.matchActiveTab(tabIndex: 2, url: "https://example.org/paper") == nil)
        #expect(multi.matchActiveTab(tabIndex: 9, url: "https://example.org/paper") == nil)
    }

    @Test func quoteReceiptValidatesEditabilityFreshnessAndPrivacy() {
        let now = Date()
        let gen = UUID().uuidString
        let tab = SafariPhysicalTabID(launchGeneration: gen, profileID: "default", tabID: 7)

        let good = SafariExtensionQuoteReceipt(
            capturedAt: now,
            physicalTab: tab,
            url: "https://docs.swift.org/swift-book/documentation/the-swift-programming-language/",
            title: "The Swift Programming Language",
            quote: "Actors protect their mutable state.",
            isEditable: false,
            selectionVerified: true,
            documentID: "captured-document-1"
        )
        let staged = good.validatedAttachment(now: now)
        #expect(staged != nil)
        if case .webSelection(let title, let url, let text) = staged {
            #expect(text == "Actors protect their mutable state.")
            #expect(title == "The Swift Programming Language")
            #expect(url.contains("docs.swift.org"))
        } else {
            Issue.record("Expected webSelection attachment")
        }

        let unverified = SafariExtensionQuoteReceipt(capturedAt: now, physicalTab: tab, url: good.url, title: good.title, quote: good.quote, isEditable: false)
        #expect(unverified.validatedAttachment(now: now) == nil)

        // Editable input selection MUST be rejected
        let editable = SafariExtensionQuoteReceipt(capturedAt: now, physicalTab: tab, url: good.url, title: good.title, quote: "draft secret", isEditable: true, selectionVerified: true, documentID: "captured-document-1")
        #expect(editable.validatedAttachment(now: now) == nil)

        // Stale quote (> 30s) MUST be rejected
        #expect(good.validatedAttachment(now: now.addingTimeInterval(60)) == nil)

        // Auth/private/localhost URL MUST be rejected
        let privateURL = SafariExtensionQuoteReceipt(capturedAt: now, physicalTab: tab, url: "https://example.org/login?token=abc", title: "Login", quote: "hello", isEditable: false, selectionVerified: true, documentID: "captured-document-1")
        #expect(privateURL.validatedAttachment(now: now) == nil)
        let localhost = SafariExtensionQuoteReceipt(capturedAt: now, physicalTab: tab, url: "http://localhost:3000/admin", title: "Admin", quote: "hello", isEditable: false, selectionVerified: true, documentID: "captured-document-1")
        #expect(localhost.validatedAttachment(now: now) == nil)
    }

    @Test func ownedTempTabTrackerIsStrictlyFailClosed() {
        let now = Date()
        let gen1 = UUID().uuidString
        let gen2 = UUID().uuidString
        var tracker = OwnedTempTabTracker()

        let ownedInactive = SafariPhysicalTabID(launchGeneration: gen1, profileID: "p1", tabID: 10)
        let ownedActive = SafariPhysicalTabID(launchGeneration: gen1, profileID: "p1", tabID: 11)
        let ownedPinned = SafariPhysicalTabID(launchGeneration: gen1, profileID: "p1", tabID: 12)
        let ownedNavigated = SafariPhysicalTabID(launchGeneration: gen1, profileID: "p1", tabID: 13)
        let ownedOtherScope = SafariPhysicalTabID(launchGeneration: gen1, profileID: "p1", tabID: 14)

        tracker.recordCreated(scopeID: "scope-A", physicalTab: ownedInactive, createdURL: "https://example.org/ref1", now: now)
        tracker.recordCreated(scopeID: "scope-A", physicalTab: ownedActive, createdURL: "https://example.org/ref2", now: now)
        tracker.recordCreated(scopeID: "scope-A", physicalTab: ownedPinned, createdURL: "https://example.org/ref3", now: now)
        tracker.recordCreated(scopeID: "scope-A", physicalTab: ownedNavigated, createdURL: "https://example.org/ref4", now: now)
        tracker.recordCreated(scopeID: "scope-B", physicalTab: ownedOtherScope, createdURL: "https://example.org/ref5", now: now)

        let snap = SafariExtensionSnapshot(
            updatedAt: now,
            launchGeneration: gen1,
            profileID: "p1",
            tabs: [
                // Pre-existing user tab #1 (never recorded -> never owned)
                SafariExtensionTab(tabID: 1, windowID: 1, index: 0, url: "https://example.org/user", title: "User", active: false, pinned: false, incognito: false),
                // Owned inactive unmodified tab #10 (with harmless hash change -> same document -> eligible)
                SafariExtensionTab(tabID: 10, windowID: 1, index: 1, url: "https://example.org/ref1#top", title: "Ref1", active: false, pinned: false, incognito: false),
                // Owned active tab #11 -> NOT eligible
                SafariExtensionTab(tabID: 11, windowID: 1, index: 2, url: "https://example.org/ref2", title: "Ref2", active: true, pinned: false, incognito: false),
                // Owned pinned tab #12 -> becomes userAdopted -> NOT eligible
                SafariExtensionTab(tabID: 12, windowID: 1, index: 3, url: "https://example.org/ref3", title: "Ref3", active: false, pinned: true, incognito: false),
                // Owned navigated tab #13 -> becomes userAdopted -> NOT eligible
                SafariExtensionTab(tabID: 13, windowID: 1, index: 4, url: "https://other.org/reading", title: "Other", active: false, pinned: false, incognito: false),
                // Other scope's owned tab #14 -> NOT eligible for scope-A
                SafariExtensionTab(tabID: 14, windowID: 1, index: 5, url: "https://example.org/ref5", title: "Ref5", active: false, pinned: false, incognito: false)
            ]
        )

        tracker.reconcile(with: snap)
        let eligible = tracker.eligibleForCleanup(scopeID: "scope-A", snapshot: snap, now: now)
        #expect(eligible.map(\.physicalTab.tabID) == [10])

        // Even if user unpins #12 or navigates #13 back to ref4 later, userAdopted stays sticky!
        let snapLater = SafariExtensionSnapshot(
            updatedAt: now,
            launchGeneration: gen1,
            profileID: "p1",
            tabs: [
                SafariExtensionTab(tabID: 10, windowID: 1, index: 1, url: "https://example.org/ref1", title: "Ref1", active: false, pinned: false, incognito: false),
                SafariExtensionTab(tabID: 12, windowID: 1, index: 3, url: "https://example.org/ref3", title: "Ref3", active: false, pinned: false, incognito: false),
                SafariExtensionTab(tabID: 13, windowID: 1, index: 4, url: "https://example.org/ref4", title: "Ref4", active: false, pinned: false, incognito: false)
            ]
        )
        #expect(tracker.eligibleForCleanup(scopeID: "scope-A", snapshot: snapLater, now: now).map(\.physicalTab.tabID) == [10])

        // Stale snapshot fails closed (returns empty)
        #expect(tracker.eligibleForCleanup(scopeID: "scope-A", snapshot: snapLater, now: now.addingTimeInterval(60)).isEmpty)

        // A different profile must not erase this profile's ownership ledger.
        tracker.reconcile(with: SafariExtensionSnapshot(updatedAt: now, launchGeneration: gen2, profileID: "other-profile", tabs: []))
        #expect(!tracker.records.isEmpty)

        // Same-profile instance reset with recycled tabID clears old ownership.
        let restartSnap = SafariExtensionSnapshot(
            updatedAt: now,
            launchGeneration: gen2,
            profileID: "p1",
            tabs: [
                SafariExtensionTab(tabID: 10, windowID: 1, index: 0, url: "https://example.org/ref1", title: "New Session Tab", active: false, pinned: false, incognito: false)
            ]
        )
        tracker.reconcile(with: restartSnap)
        #expect(tracker.records.isEmpty)
        #expect(tracker.eligibleForCleanup(scopeID: "scope-A", snapshot: restartSnap, now: now).isEmpty)
    }
}
