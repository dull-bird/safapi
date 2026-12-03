import AppKit
import Combine
import Darwin
import Foundation
import SafariPiCore
import SwiftUI
import WebKit

/// Synthetic existing subtitles/progress only: no browser or network access.
@MainActor private final class GuiVideoBridge: ReadingObservationBridge {
    private var polls = 0
    private let rows: [[String: Any]] = [
        ["id": "cue_0", "start": 10.0, "end": 14.0, "revealAt": 14.0, "evidence": "定义一个概念，需要先确认已知量。", "message": "这里引入了一个概念：定义一个概念，需要先确认已知量。", "source": "subtitle rule"],
        ["id": "cue_1", "start": 120.0, "end": 124.0, "revealAt": 124.0, "evidence": "能量守恒需要边界条件。", "message": "留意这个因果关系：能量守恒需要边界条件。", "source": "subtitle rule"],
        ["id": "cue_2", "start": 240.0, "end": 244.0, "revealAt": 244.0, "evidence": "尚未播放的合成内容，不应出现在控件里。", "message": "未来提示不应提前显示。", "source": "subtitle rule"]
    ]
    func pageOperation(tab: TrackedTabInfo, request: [String: Any]) async throws -> [String: Any] {
        let op = request["operation"] as? String ?? ""
        var result: [String: Any] = ["url": tab.url, "documentId": "gui-video", "preparationId": "gui-video-prepare", "revision": 0,
            "quietMs": 2000.0, "title": "合成视频：概念与边界条件", "blocks": [["text": "合成课程字幕，不是用户视频。"]],
            "outline": [], "video": ["currentTime": 0.0, "duration": 300.0, "paused": false],
            "status": "ready", "planId": "gui-video-plan", "paused": false, "currentTime": 0.0, "duration": 300.0]
        if op == "timeline_plan" || op == "timeline_set" { result["entries"] = rows }
        if op == "timeline_poll" {
            polls += 1
            result["currentTime"] = polls == 1 ? 14.0 : polls == 2 ? 124.0 : 2.0
            result["paused"] = polls > 2
            result["revealed"] = rows.prefix(min(2, polls)).map { row in row.merging(["reachedAt": row["end"]!]) { _, new in new } }
        }
        return result
    }
}

@MainActor private func fixtureWebViews(in view: NSView) -> [WKWebView] {
    if let web = view as? WKWebView { return [web] }
    return view.subviews.flatMap { fixtureWebViews(in: $0) }
}

/// Isolated full-panel GUI fixture for testing real CompanionView, RichMarkdownView,
/// ChatComposerTextView, CompanionSettingsView, and AppMainMenu shortcuts without touching
/// UserDefaults.standard, Application Support, Safari, Pi subprocesses, or production SafaPi.
@MainActor
func runGuiSelfTest() async -> Int32 {
    let suite = "com.dullbird.safari-pi.gui-check.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }

    let tempRoot = FileManager.default.temporaryDirectory.appendingPathComponent("safapi-gui-check-" + UUID().uuidString)
    try? FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempRoot) }

    let preferences = CompanionPreferences(defaults: defaults)
    preferences.autoStartPi = false
    preferences.autoTrackTabs = false
    preferences.piEphemeralSession = true
    preferences.automaticPanelWidth = true
    preferences.preferredPanelWidth = 420

    let menu = AppMainMenuController(preferences: preferences)
    menu.install()

    let permissions = PermissionsManager(checkTrust: { true }, prompt: {}, openSettings: {})
    let tracker = SafariWindowTracker()
    let bridge = AppleEventsSafariBridge()
    let memoryURL = tempRoot.appendingPathComponent("companion-memory.json")
    var seedStore = CompanionMemoryStore(file: memoryURL)
    try? seedStore.record(url: "https://example.com/guide", title: "合成旧阅读记录", text: "用于验证关闭保存时仍可查看与删除旧记忆。", kind: "reading", scopeID: "standalone")
    let companion = ReadingCompanion(
        bridge: GuiVideoBridge(),
        defaults: defaults,
        profileFile: tempRoot.appendingPathComponent("learning-profile.json"),
        memoryFile: memoryURL
    )
    companion.globalObservation = true
    defer { companion.reset() }
    let syntheticTab = TrackedTabInfo(id: "gui-video-tab", windowId: 0, tabIndex: 0,
        title: "合成视频：概念与边界条件", url: "https://www.youtube.com/watch?v=safapi_fixture", host: "www.youtube.com", isActive: true)
    await companion.prepare(syntheticTab)
    let tabMonitor = SafariTabMonitor(bridge: bridge, tracker: tracker, preferences: preferences, companion: companion)
    let piBackend = PiRpcClient(preferences: preferences, conversations: ConversationArchive(root: tempRoot.appendingPathComponent("conversations")))
    piBackend.disableChildLaunch = true
    let performance = PerformanceMonitor(defaults: defaults, logFile: tempRoot.appendingPathComponent("performance.jsonl"))

    let sampleMarkdown = """
    ## 合成公式与宽表验证

    行内公式 $E = mc^2$ 与块级公式：

    $$\\int_0^1 x^2\\,dx = \\frac{1}{3}$$

    | 指标名称 | 方案甲说明 | 方案乙说明 | 宽表横向滚动验证列 |
    | --- | --- | --- | --- |
    | 响应延迟 | 12ms | 18ms | 宽表格超宽列内容用于测试420pt侧栏横向滚动 |

    ```swift
    let safapiFixture = "ok"
    ```
    """
    piBackend.seedFixtureTranscript { transcript in
        transcript.appendLocalUserMessage(displayText: "请对比两种方案并附带公式与宽表")
        transcript.apply(.agentStart)
        transcript.apply(.messageUpdate(delta: .thinkingStart(contentIndex: 0), usage: nil))
        transcript.apply(.messageUpdate(delta: .thinkingDelta(contentIndex: 0, delta: "合成思考过程：默认隐藏，开启诊断可见"), usage: nil))
        transcript.apply(.messageUpdate(delta: .thinkingEnd(contentIndex: 0, content: "合成思考过程：默认隐藏，开启诊断可见"), usage: nil))
        transcript.apply(.toolExecutionStart(toolCallId: "fixture-ok", toolName: "safari_current_tab", argsPreview: "{}"))
        transcript.apply(.toolExecutionEnd(toolCallId: "fixture-ok", toolName: "safari_current_tab", resultText: "合成成功工具记录", isError: false, durationMs: 12))
        transcript.apply(.toolExecutionStart(toolCallId: "fixture-err", toolName: "safari_read_tab", argsPreview: "{}"))
        transcript.apply(.toolExecutionEnd(toolCallId: "fixture-err", toolName: "safari_read_tab", resultText: "合成失败工具提示始终可见", isError: true, durationMs: 19))
        transcript.apply(.messageUpdate(delta: .textStart(contentIndex: 1), usage: nil))
        transcript.apply(.messageUpdate(delta: .textDelta(contentIndex: 1, delta: sampleMarkdown), usage: nil))
        transcript.apply(.messageUpdate(delta: .textEnd(contentIndex: 1, content: sampleMarkdown), usage: nil))
        transcript.apply(.agentSettled(aborted: false))
        for turn in 2...4 {
            transcript.appendLocalUserMessage(displayText: "第 \(turn) 轮合成追问：给出更长的解释")
            transcript.apply(.agentStart)
            let long = (1...14).map { "段落 \($0)：这是一段用于验证回复内部滚动和跨轮划选的合成内容。保持鼠标停在文字上，应能自由上下滚动。" }.joined(separator: "\n\n")
            transcript.apply(.messageUpdate(delta: .textStart(contentIndex: 0), usage: nil))
            transcript.apply(.messageUpdate(delta: .textDelta(contentIndex: 0, delta: long), usage: nil))
            transcript.apply(.messageUpdate(delta: .textEnd(contentIndex: 0, content: long), usage: nil))
            transcript.apply(.agentSettled(aborted: false))
        }
    }

    let controller = CompanionPanelController(
        tracker: tracker,
        permissions: permissions,
        safariBridge: bridge,
        tabMonitor: tabMonitor,
        piBackend: piBackend,
        performance: performance,
        preferences: preferences,
        defaults: defaults,
        bringSafariForward: { false }
    )
    let panel = controller.fixturePanel
    panel.title = "SafaPi GUI fixture"
    guard controller.automaticPanelWidth, preferences.automaticPanelWidth else {
        fputs("GUI self-test failed: init clobbered automaticPanelWidth\n", stderr)
        return 1
    }
    let recommendedWidth = controller.dockingConfig.preferredPanelWidth
    controller.applyFixtureFrame(NSRect(x: 160, y: 140, width: recommendedWidth, height: 680))

    let report = titlebarGeometry(panel)
    guard report.passed, controller.automaticPanelWidth, preferences.automaticPanelWidth else {
        fputs("GUI self-test failed: titlebar geometry or automaticPanelWidth invalid\n", stderr)
        return 1
    }

    var lastState = ""
    let emitState: () -> Void = {
        let show = defaults.bool(forKey: "SafaPi.showProcessRecords")
        let line = "GUI_STATE fontSize=\(Int(preferences.chatFontSize)) showProcessRecords=\(show) autoWidth=\(preferences.automaticPanelWidth) preferredWidth=\(Int(preferences.preferredPanelWidth.rounded()))\n"
        if line != lastState {
            lastState = line
            print(line, terminator: ""); fflush(stdout)
        }
    }
    var cancellables: Set<AnyCancellable> = []
    NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification, object: defaults)
        .sink { _ in emitState() }
        .store(in: &cancellables)
    companion.$learningProfile.dropFirst().sink { profile in
        print("GUI_PROFILE goalsCount=\(profile.goals.count) interestsCount=\(profile.interests.count)\n", terminator: ""); fflush(stdout)
    }.store(in: &cancellables)
    companion.$memoryCount.dropFirst().sink { count in
        print("GUI_MEMORY count=\(count) remembers=\(companion.remembers)\n", terminator: ""); fflush(stdout)
    }.store(in: &cancellables)

    let live = CommandLine.arguments.contains("--show-fixture")
    if live {
        panel.center()
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: false)
        emitState()
        let ready = "GUI_FIXTURE_READY pid=\(ProcessInfo.processInfo.processIdentifier) window=\(panel.windowNumber) visible=\(panel.isVisible) lifetimeSeconds=180\n"
        print(ready, terminator: ""); fflush(stdout)
        if let raw = ProcessInfo.processInfo.environment["SAFAPI_FIXTURE_READY_FD"], let fd = Int32(raw) {
            ready.withCString { _ = Darwin.write(fd, $0, strlen($0)) }; Darwin.close(fd)
        }
        let timer = Task { try? await Task.sleep(for: .seconds(180)) }
        let trace = Task { @MainActor in
            var previous = ""
            for _ in 0..<90 {
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
                guard let root = panel.contentView, let web = fixtureWebViews(in: root).first else { continue }
                let metrics = try? await web.evaluateJavaScript("JSON.stringify({scroll:document.getElementById('content').scrollTop,height:document.getElementById('content').clientHeight,total:document.getElementById('content').scrollHeight,selection:getSelection().toString().length,turns:document.querySelectorAll('.turn-tick').length,font:getComputedStyle(document.getElementById('content')).fontSize})") as? String
                let line = "GUI_TRANSCRIPT \(metrics ?? "not_ready") videoTime=\(companion.videoProgress.currentTime) revealed=\(companion.videoProgress.moments.count)"
                if line != previous { print(line); fflush(stdout); previous = line }
            }
        }
        defer { trace.cancel() }
        controller.onHide = { timer.cancel() }
        await timer.value
        withExtendedLifetime((menu, controller, cancellables)) {}
    }
    panel.orderOut(nil)
    print("GUI_FIXTURE_OK isolated full panel, no production data")
    return 0
}
