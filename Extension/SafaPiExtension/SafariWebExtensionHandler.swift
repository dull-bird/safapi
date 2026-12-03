import Foundation
import SafariServices

/// Sandboxed Safari Web Extension native messaging handler.
/// Bridges WebExtension background events and App Group state/commands with `SafaPi.app`.
@objc(SafariWebExtensionHandler)
final class SafariWebExtensionHandler: NSObject, NSExtensionRequestHandling {
    private static let appGroupID = "YOUR_TEAM_ID.com.dullbird.safari-pi"
    private static let directoryName = "SafaPiExtension"
    private static let stateFileName = "state.json"
    private static let pendingQuoteFileName = "pending-quote.json"
    private static let pendingCommandFileName = "pending-command.json"
    private static let stateNotification = Notification.Name("com.dullbird.safari-pi.extension-state-changed")
    private static let quoteNotification = Notification.Name("com.dullbird.safari-pi.extension-quote")
    private static let commandResultNotification = Notification.Name("com.dullbird.safari-pi.extension-command-result")

    func beginRequest(with context: NSExtensionContext) {
        let item = context.inputItems.first as? NSExtensionItem
        let profileUUID = item?.userInfo?[SFExtensionProfileKey] as? UUID
        let profileID = profileUUID?.uuidString ?? "default"
        let message = item?.userInfo?[SFExtensionMessageKey] as? [String: Any] ?? [:]
        let kind = message["type"] as? String ?? ""

        let reply: [String: Any]
        switch kind {
        case "sync_tabs":
            reply = handleSyncTabs(message, profileID: profileID)
        case "quote_selection":
            reply = handleQuoteSelection(message, profileID: profileID)
        case "command_result":
            reply = handleCommandResult(message)
        case "poll_command":
            reply = handlePollCommand(profileID: profileID)
        default:
            reply = ["ok": false, "error": "unsupported_message_type"]
        }

        let response = NSExtensionItem()
        response.userInfo = [SFExtensionMessageKey: reply]
        context.completeRequest(returningItems: [response], completionHandler: nil)
    }

    private func sharedDirectory() throws -> URL {
        guard let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: Self.appGroupID) else {
            throw CocoaError(.fileNoSuchFile)
        }
        let dir = container
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("Application Support", isDirectory: true)
            .appendingPathComponent(Self.directoryName, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return dir
    }

    private func writeAtomicJSON(_ object: [String: Any], to url: URL) throws {
        let data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        guard data.count <= 2_000_000 else { throw CocoaError(.fileWriteOutOfSpace) }
        try data.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    private func handleSyncTabs(_ message: [String: Any], profileID: String) -> [String: Any] {
        guard let generation = message["launchGeneration"] as? String,
              UUID(uuidString: generation) != nil,
              let rawTabs = message["tabs"] as? [[String: Any]] else {
            return ["ok": false, "error": "invalid_sync_payload"]
        }

        var cleanTabs: [[String: Any]] = []
        cleanTabs.reserveCapacity(min(rawTabs.count, 250))
        for raw in rawTabs.prefix(250) {
            guard let tabID = raw["tabID"] as? Int, tabID > 0,
                  let windowID = raw["windowID"] as? Int,
                  let index = raw["index"] as? Int, index >= 0 else { continue }
            let incognito = (raw["incognito"] as? Bool) ?? false
            // Never persist private/incognito tab URLs or titles in shared storage.
            let url = incognito ? "" : String(((raw["url"] as? String) ?? "").prefix(2048))
            let title = incognito ? "" : String(((raw["title"] as? String) ?? "").prefix(240))
            var entry: [String: Any] = [
                "tabID": tabID,
                "windowID": windowID,
                "index": index,
                "url": url,
                "title": title,
                "active": (raw["active"] as? Bool) ?? false,
                "pinned": (raw["pinned"] as? Bool) ?? false,
                "incognito": incognito
            ]
            if let status = raw["status"] as? String, !status.isEmpty {
                entry["status"] = String(status.prefix(32))
            }
            cleanTabs.append(entry)
        }

        let payload: [String: Any] = [
            "schemaVersion": 1,
            "updatedAt": Date().timeIntervalSinceReferenceDate,
            "launchGeneration": generation,
            "profileID": profileID,
            "tabs": cleanTabs
        ]

        do {
            let dir = try sharedDirectory()
            try writeAtomicJSON(payload, to: dir.appendingPathComponent(Self.stateFileName))
            DistributedNotificationCenter.default().postNotificationName(Self.stateNotification, object: nil, userInfo: nil, deliverImmediately: true)
            var reply: [String: Any] = ["ok": true, "profileID": profileID]
            if let cmd = claimPendingCommand(in: dir, profileID: profileID) {
                reply["command"] = cmd
            }
            return reply
        } catch {
            return ["ok": false, "error": "state_write_failed"]
        }
    }

    private func handleQuoteSelection(_ message: [String: Any], profileID: String) -> [String: Any] {
        guard let generation = message["launchGeneration"] as? String,
              UUID(uuidString: generation) != nil,
              let tabID = message["tabID"] as? Int, tabID > 0,
              let url = message["url"] as? String, !url.isEmpty,
              let rawQuote = message["quote"] as? String else {
            return ["ok": false, "error": "invalid_quote_payload"]
        }
        guard message["selectionVerified"] as? Bool == true,
              let documentID = message["documentID"] as? String,
              !documentID.isEmpty, documentID.count <= 256 else {
            return ["ok": false, "error": "selection_not_verified"]
        }
        let isEditable = (message["isEditable"] as? Bool) ?? true
        if isEditable {
            return ["ok": false, "error": "editable_field_rejected"]
        }
        let quote = String(rawQuote.trimmingCharacters(in: .whitespacesAndNewlines).prefix(8_000))
        guard !quote.isEmpty else { return ["ok": false, "error": "empty_quote"] }

        let receipt: [String: Any] = [
            "receiptID": UUID().uuidString,
            "capturedAt": Date().timeIntervalSinceReferenceDate,
            "physicalTab": [
                "launchGeneration": generation,
                "profileID": profileID,
                "tabID": tabID
            ],
            "url": String(url.prefix(2048)),
            "title": String(((message["title"] as? String) ?? "").prefix(240)),
            "quote": quote,
            "isEditable": false,
            "selectionVerified": true,
            "documentID": documentID
        ]

        do {
            let dir = try sharedDirectory()
            try writeAtomicJSON(receipt, to: dir.appendingPathComponent(Self.pendingQuoteFileName))
            DistributedNotificationCenter.default().postNotificationName(Self.quoteNotification, object: nil, userInfo: nil, deliverImmediately: true)
            return ["ok": true]
        } catch {
            return ["ok": false, "error": "quote_write_failed"]
        }
    }

    private func handleCommandResult(_ message: [String: Any]) -> [String: Any] {
        guard let commandID = message["commandID"] as? String,
              UUID(uuidString: commandID) != nil else {
            return ["ok": false, "error": "invalid_command_id"]
        }
        var result: [String: Any] = [
            "commandID": commandID,
            "ok": (message["ok"] as? Bool) ?? false
        ]
        if let err = message["error"] as? String { result["error"] = String(err.prefix(240)) }
        if let gen = message["launchGeneration"] as? String { result["launchGeneration"] = gen }
        if let profile = message["profileID"] as? String { result["profileID"] = profile }
        if let tabID = message["tabID"] as? Int { result["tabID"] = tabID }
        if let windowID = message["windowID"] as? Int { result["windowID"] = windowID }
        if let index = message["index"] as? Int { result["index"] = index }
        if let url = message["url"] as? String { result["url"] = String(url.prefix(2048)) }
        if let closed = message["closed"] as? Bool { result["closed"] = closed }

        do {
            let dir = try sharedDirectory()
            let target = dir.appendingPathComponent("command-result-\(commandID).json")
            try writeAtomicJSON(result, to: target)
            DistributedNotificationCenter.default().postNotificationName(Self.commandResultNotification, object: commandID, userInfo: nil, deliverImmediately: true)
            return ["ok": true]
        } catch {
            return ["ok": false, "error": "command_result_write_failed"]
        }
    }

    private func handlePollCommand(profileID: String) -> [String: Any] {
        do {
            let dir = try sharedDirectory()
            var reply: [String: Any] = ["ok": true, "profileID": profileID]
            if let cmd = claimPendingCommand(in: dir, profileID: profileID) {
                reply["command"] = cmd
            }
            return reply
        } catch {
            return ["ok": false, "error": "poll_failed"]
        }
    }

    private func claimPendingCommand(in dir: URL, profileID: String) -> [String: Any]? {
        let file = dir.appendingPathComponent(Self.pendingCommandFileName)
        guard FileManager.default.fileExists(atPath: file.path),
              let data = try? Data(contentsOf: file),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        // Mutating commands remain disabled in both native and browser endpoints.
        guard obj["action"] as? String == "sync_now",
              let id = obj["id"] as? String, UUID(uuidString: id) != nil,
              let issued = obj["issuedAt"] as? Double else {
            try? FileManager.default.removeItem(at: file)
            return nil
        }
        let age = Date().timeIntervalSinceReferenceDate - issued
        if age > 3 || age < -5 {
            try? FileManager.default.removeItem(at: file)
            return nil
        }
        if let expectedProfile = obj["expectedProfile"] as? String,
           !expectedProfile.isEmpty,
           expectedProfile != profileID {
            return nil
        }
        try? FileManager.default.removeItem(at: file)
        return obj
    }
}
