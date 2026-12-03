import AppKit
import Foundation
import SafariPiCore

func runHeadlessSelfTest() -> Int32 {
    let display = DisplayGeometry(
        frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
        visibleFrame: CGRect(x: 0, y: 70, width: 1512, height: 874)
    )
    let maximizedSafari = display.visibleFrame
    let plan = DockingGeometry.computeLayout(
        safariFrame: maximizedSafari,
        isFullScreen: false,
        displays: [display],
        config: DockingConfig()
    )

    guard plan.mode == .shrunkSafariSideBySide,
          let adjusted = plan.adjustedSafariFrame,
          abs(adjusted.maxX - plan.panelFrame.minX) <= 1,
          plan.panelFrame.maxX <= display.visibleFrame.maxX else {
        fputs("Self-test failed: unexpected layout plan\n", stderr)
        return 1
    }

    let axRoundTrip = DockingGeometry.axToAppKit(
        DockingGeometry.appKitToAX(maximizedSafari, primaryScreenHeight: display.frame.height),
        primaryScreenHeight: display.frame.height
    )
    guard !DockingGeometry.shouldApplyFrame(current: maximizedSafari, target: axRoundTrip, tolerance: 0.5) else {
        fputs("Self-test failed: AX<->AppKit round-trip mismatch\n", stderr)
        return 1
    }

    // Verify Stage 1 Pi RPC framing, parser, transcript reducer, and Safari context composer without spawning Pi.
    var splitter = JsonlLineSplitter()
    let sampleEvent = #"{"type":"message_update","assistantMessageEvent":{"type":"text_delta","contentIndex":0,"delta":"你好\u2028世界"}}"# + "\n"
    let splitLines = splitter.append(Data(sampleEvent.utf8))
    guard splitLines.count == 1,
          let parsed = try? PiRpcParser.parseLine(splitLines[0]) else {
        fputs("Self-test failed: Pi RPC JSONL framing/parser check\n", stderr)
        return 1
    }

    var transcript = PiChatTranscript()
    transcript.appendLocalUserMessage(displayText: "测试")
    transcript.apply(parsed)
    transcript.apply(.agentSettled(aborted: false))
    guard transcript.entries.count == 2,
          transcript.entries[1].plainText == "你好\u{2028}世界" else {
        fputs("Self-test failed: PiChatTranscript reducer check\n", stderr)
        return 1
    }

    let tab = SafariTabMetadata(id: "1:1", windowId: 1, tabIndex: 1, title: "Example Paper 2501.00001", url: "https://arxiv.org/abs/2501.00001", isActive: true)
    let tab2 = SafariTabMetadata(id: "1:2", windowId: 1, tabIndex: 2, title: "AlphaXiv 2501.00001", url: "https://alphaxiv.org/abs/2501.00001", isActive: false)
    var registry = SafariTabRegistry()
    _ = registry.update(from: SafariWorkspaceSnapshot(source: .appleEventsMetadataOnly, windows: [
        SafariWindowMetadata(id: 1, name: "Safari", tabs: [tab, tab2])
    ]))
    let awareness = registry.buildCompactAwarenessHeader()
    let related = registry.relatedTabs(for: "1:1")
    let composed = SafariContextComposer.composePrompt(userInput: "总结一下", attachments: [.tabMetadata(tab)], awarenessHeader: awareness)
    let mdBlocks = MarkdownParser.parse("## Title\n\n```swift\nlet x = 1\n```")
    guard let awareness,
          awareness.contains("<safari_awareness>"),
          related.count == 1,
          composed.contains("<safari_context>") && composed.contains("https://arxiv.org/abs/2501.00001"),
          mdBlocks.count == 2 else {
        fputs("Self-test failed: Stage 2 registry/composer/markdown check\n", stderr)
        return 1
    }

    let mem = MemoryMetrics.currentProcess()
    let piPath = PiRpcClient.locatePiBinary()
    let bridgePath = PiRpcClient.locateBridgeExtensionPath()
    let report: [String: Any] = [
        "status": "ok",
        "layout_mode": plan.mode.rawValue,
        "adjusted_safari_width": Int(adjusted.width),
        "panel_width": Int(plan.panelFrame.width),
        "pi_cli_detected": piPath != nil,
        "pi_cli_path": piPath ?? NSNull(),
        // This resource is the isolated Pi RPC bridge, not a Safari Web Extension.
        "pi_rpc_bridge_detected": bridgePath != nil,
        "safari_extension_bundled": Bundle.main.object(forInfoDictionaryKey: "SafaPiSafariExtensionBundled") as? Bool ?? false,
        "stage2_self_checks": "passed",
        "phys_footprint_mb": mem.map { round($0.physicalFootprintMB * 10) / 10 } ?? NSNull(),
        "resident_mb": mem.map { round($0.residentMB * 10) / 10 } ?? NSNull()
    ]

    if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]),
       let json = String(data: data, encoding: .utf8) {
        print(json)
    }
    return 0
}

// A stale/unsupported self-test flag must not fall through to the real app and user stores.
let safapiModes: Set<String> = ["--self-test", "--rpc-self-test", "--browser-self-test", "--favicon-self-test", "--titlebar-self-test", "--gui-self-test"]
let safapiOptions: Set<String> = safapiModes.union(["--persistent", "--metadata-only", "--show-fixture", "--backend-pi", "--backend-agy"])
let safapiFlags = CommandLine.arguments.dropFirst().filter { $0.hasPrefix("--") }
if safapiFlags.contains(where: { !safapiOptions.contains($0) }) || (!safapiFlags.isEmpty && safapiModes.isDisjoint(with: safapiFlags)) || safapiModes.intersection(safapiFlags).count > 1 {
    fputs("Unsupported SafaPi option combination; normal app launch was not attempted.\n", stderr)
    exit(64)
}

if CommandLine.arguments.contains("--self-test") {
    exit(runHeadlessSelfTest())
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    if CommandLine.arguments.contains("--rpc-self-test") {
        app.setActivationPolicy(.prohibited)
        Task { @MainActor in exit(await runRpcSelfTest()) }
        app.run()
        exit(1)
    }
    if CommandLine.arguments.contains("--titlebar-self-test") {
        app.setActivationPolicy(CommandLine.arguments.contains("--show-fixture") ? .regular : .prohibited)
        Task { @MainActor in exit(await runTitlebarSelfTest()) }
        app.run()
        exit(1)
    }
    if CommandLine.arguments.contains("--gui-self-test") {
        app.setActivationPolicy(CommandLine.arguments.contains("--show-fixture") ? .regular : .prohibited)
        Task { @MainActor in exit(await runGuiSelfTest()) }
        app.run()
        exit(1)
    }
    if CommandLine.arguments.contains("--favicon-self-test") {
        app.setActivationPolicy(.prohibited)
        Task { @MainActor in exit(await runFaviconSelfTest()) }
        app.run()
        exit(1)
    }
    if CommandLine.arguments.contains("--browser-self-test") {
        app.setActivationPolicy(.prohibited)
        Task { @MainActor in exit(await runBrowserSelfTest()) }
        app.run()
        exit(1)
    }
    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
}
