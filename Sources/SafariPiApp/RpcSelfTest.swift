import Foundation
import SafariPiCore

@MainActor
func runRpcSelfTest() async -> Int32 {
    let suite = "com.dullbird.safari-pi.rpc-check.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let preferences = CompanionPreferences(defaults: defaults)
    if CommandLine.arguments.contains("--backend-pi") {
        preferences.backendKind = .pi
    } else if CommandLine.arguments.contains("--backend-agy") {
        preferences.backendKind = .agy
    } else if let idx = CommandLine.arguments.firstIndex(of: "--backend"),
       idx + 1 < CommandLine.arguments.count,
       let kind = AgentBackendKind(rawValue: CommandLine.arguments[idx + 1]) {
        preferences.backendKind = kind
    }
    preferences.piEphemeralSession = !CommandLine.arguments.contains("--persistent")
    let archiveRoot = FileManager.default.temporaryDirectory.appendingPathComponent("safapi-rpc-check-" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: archiveRoot) }
    let client = PiRpcClient(preferences: preferences, conversations: ConversationArchive(root: archiveRoot))
    defer { client.stop() }
    do {
        try await client.startIfNeeded()
        guard client.sessionState != nil, !client.availableModels.isEmpty else {
            fputs("RPC self-test failed: missing session/model metadata\n", stderr); return 1
        }
        if let appChoice = preferences.chatModelChoice {
            guard client.sessionState?.model?.provider == appChoice.provider,
                  client.sessionState?.model?.id == appChoice.id,
                  client.sessionState?.thinkingLevel == appChoice.thinkingLevel else {
                fputs("RPC App model/thinking confirmation failed\n", stderr); return 1
            }
            print("RPC_APP_MODEL_OK backend=\(client.activeBackend.rawValue) \(appChoice.provider)/\(appChoice.id) thinking=\(appChoice.thinkingLevel) app-only")
        } else if let model = client.sessionState?.model {
            print("RPC_APP_MODEL_OK backend=\(client.activeBackend.rawValue) \(model.qualifiedKey) thinking=\(client.sessionState?.thinkingLevel ?? "off") user-default")
        } else {
            fputs("RPC App model/thinking confirmation failed\n", stderr); return 1
        }
        let scope = UUID().uuidString
        client.requestConversation(scope)
        guard client.displayedConversationScope == scope, client.isSwitchingConversation,
              client.captureConversationOrigin() == nil else { fputs("RPC visible scope/send gate failed\\n", stderr); return 1 }
        print("RPC_VISIBLE_SCOPE_OK immediate UI preview, sends blocked pending native ACK")
        for _ in 0..<100 {
            if !client.isSwitchingConversation { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        guard client.conversationScope == scope, client.displayedConversationScope == scope,
              client.displayedTranscript == client.transcript, !client.isSwitchingConversation else { fputs("RPC scope binding failed\n", stderr); return 1 }
        print("RPC_SCOPE_BOUND_OK " + (client.ephemeralSession ? "temporary" : "persistent"))
        let oldOrigin = client.captureConversationOrigin()
        let oldModel = client.sessionState?.model?.qualifiedKey, oldThinking = client.sessionState?.thinkingLevel
        let oldSession = client.sessionState?.sessionId
        await client.newSession()
        guard oldOrigin != nil, let freshOrigin = client.captureConversationOrigin(), freshOrigin != oldOrigin,
              freshOrigin.scope == scope, !client.isSwitchingConversation,
              oldModel == client.sessionState?.model?.qualifiedKey, oldThinking == client.sessionState?.thinkingLevel,
              oldSession != client.sessionState?.sessionId else { fputs("New-session scope/model fence failed\n", stderr); return 1 }
        print("RPC_NEW_SESSION_BOUND_OK same scope, fresh native session/generation/bookmark; model and thinking preserved")
        print("RPC_TRANSPORT_OK model=\(client.sessionState?.model?.qualifiedKey ?? "none") count=\(client.availableModels.count)")
        client.ephemeralSession.toggle()
        guard client.connectionState == .stopped, client.childPID == nil else { fputs("Storage policy did not stop old runtime\n", stderr); return 1 }
        print("SESSION_POLICY_OK mode change stopped old transport")
        return 0
    } catch {
        fputs("RPC self-test failed: \(error.localizedDescription)\n", stderr)
        for line in client.lastStderrLines { fputs("Diagnostic: \(line)\n", stderr) }
        return 1
    }
}
