import AppKit
import CoreGraphics
import Foundation
import Testing
import SafariPiCore
@testable import SafariPiApp

struct CanvasVisionOCRTests {
    /// Renders a clean synthetic high-contrast book page image in memory to verify real Apple Vision OCR.
    private func renderSyntheticBookPagePNG(lines: [String], width: Int = 900, height: Int = 600) throws -> Data {
        let rep = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: width,
            pixelsHigh: height,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ))
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        let ctx = try #require(NSGraphicsContext(bitmapImageRep: rep))
        NSGraphicsContext.current = ctx
        NSColor.white.setFill()
        NSRect(x: 0, y: 0, width: width, height: height).fill()

        let font = NSFont(name: "PingFang SC", size: 32) ?? NSFont.systemFont(ofSize: 32)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.black,
        ]
        for (idx, line) in lines.enumerated() {
            // NSGraphicsContext uses bottom-left origin; draw from top downward.
            let y = CGFloat(height - 90 - idx * 62)
            NSString(string: line).draw(at: NSPoint(x: 60, y: y), withAttributes: attrs)
        }
        return try #require(rep.representation(using: .png, properties: [:]))
    }

    @Test func visionRecognizesSyntheticBookPageAndReturnsHighlightBoundingBoxes() async throws {
        let png = try renderSyntheticBookPagePNG(lines: [
            "Caffeine blocks adenosine receptors in the brain.",
            "咖啡因会阻断大脑中的腺苷受体，暂时掩盖困意。"
        ])
        let dataURL = "data:image/png;base64," + png.base64EncodedString()
        let parsed = CanvasVisionOCR.parseCapturedSurfaces(from: [[
            "surfaceId": "canvas_0",
            "index": 0,
            "canvasWidth": 900.0,
            "canvasHeight": 600.0,
            "clipInCanvas": ["left": 0.0, "top": 0.0, "width": 900.0, "height": 600.0],
            "viewportRect": ["left": 100.0, "top": 60.0, "width": 900.0, "height": 600.0],
            "tainted": false,
            "dataURL": dataURL,
        ]])
        #expect(parsed.count == 1)
        let paragraphs = await CanvasVisionOCR.recognize(surfaces: parsed)
        #expect(!paragraphs.isEmpty)
        let joined = paragraphs.map(\.text).joined(separator: "\n")
        #expect(joined.localizedCaseInsensitiveContains("Caffeine"))
        #expect(joined.contains("咖啡因"))

        if let zhPara = paragraphs.first(where: { $0.text.contains("咖啡因") }) {
            let rects = CanvasOCRLayout.matchQuoteRects(in: zhPara, quote: "咖啡因会阻断")
            #expect(rects != nil)
            #expect(rects?.first?.width ?? 0 > 20)
            #expect(rects?.first?.height ?? 0 > 10)
        }
    }

    @Test func taintedSurfacesReturnEmptyGracefullyAndCacheBoundsEntries() async {
        let parsed = CanvasVisionOCR.parseCapturedSurfaces(from: [[
            "surfaceId": "canvas_0",
            "index": 0,
            "canvasWidth": 720.0,
            "canvasHeight": 1100.0,
            "clipInCanvas": ["left": 0.0, "top": 0.0, "width": 720.0, "height": 1100.0],
            "viewportRect": ["left": 200.0, "top": 70.0, "width": 720.0, "height": 1100.0],
            "tainted": true,
        ]])
        #expect(parsed.count == 1)
        #expect(parsed[0].tainted == true)
        let paragraphs = await CanvasVisionOCR.recognize(surfaces: parsed)
        #expect(paragraphs.isEmpty)

        let cache = CanvasOCRSnapshotCache(maxEntries: 2)
        let s1 = CanvasOCRSnapshot(url: "https://weread.qq.com/web/reader/1", documentId: "d1", fingerprint: "f1", bookTitle: "Book", chapterTitle: "Ch1", pageInfo: "", layoutMode: "horizontal", paragraphs: [], totalSurfaceCount: 2, taintedSurfaceCount: 0, capturedAt: Date())
        let s2 = CanvasOCRSnapshot(url: "https://weread.qq.com/web/reader/1", documentId: "d1", fingerprint: "f2", bookTitle: "Book", chapterTitle: "Ch1", pageInfo: "", layoutMode: "horizontal", paragraphs: [], totalSurfaceCount: 2, taintedSurfaceCount: 0, capturedAt: Date())
        let s3 = CanvasOCRSnapshot(url: "https://weread.qq.com/web/reader/1", documentId: "d1", fingerprint: "f3", bookTitle: "Book", chapterTitle: "Ch1", pageInfo: "", layoutMode: "horizontal", paragraphs: [], totalSurfaceCount: 2, taintedSurfaceCount: 0, capturedAt: Date())
        cache.put(s1); cache.put(s2); cache.put(s3)
        #expect(cache.latest(forURL: s3.url, documentId: "d1")?.fingerprint == "f3")
        #expect(cache.get(url: s1.url, documentId: "d1", fingerprint: "f1") == nil)
        #expect(cache.get(url: s2.url, documentId: "d1", fingerprint: "f2") != nil)
        #expect(cache.latest(forURL: s3.url, documentId: "d1")?.fingerprint == "f2")
    }

    @Test @MainActor func readingCompanionRecognizesWeReadCanvasWithoutBackgroundProactiveAI() async {
        final class MockWeReadBridge: ReadingObservationBridge {
            func pageOperation(tab: TrackedTabInfo, request: [String: Any]) async throws -> [String: Any] {
                [
                    "url": tab.url,
                    "documentId": "doc-weread-1",
                    "preparationId": "prep-1",
                    "revision": 0,
                    "quietMs": 2500.0,
                    "readyState": "complete",
                    "blocks": [],
                    "canvasReader": [
                        "site": "weread",
                        "bookTitle": "我们为什么要睡觉？",
                        "chapterTitle": "第 02 章",
                        "layoutMode": "horizontal",
                        "fingerprint": "wr_1234",
                        "surfaceCount": 2,
                    ]
                ]
            }
        }
        let suite = "SafaPiWeReadTest." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defaults.set(true, forKey: "SafaPi.globalObservation")
        defaults.set(true, forKey: "SafaPi.proactiveEnabled")
        defer { defaults.removePersistentDomain(forName: suite) }

        let companion = ReadingCompanion(bridge: MockWeReadBridge(), defaults: defaults)
        let tab = TrackedTabInfo(
            id: "1:1",
            windowId: 1,
            tabIndex: 1,
            title: "我们为什么要睡觉？-微信读书",
            url: "https://weread.qq.com/web/reader/abc123",
            host: "weread.qq.com",
            isActive: true
        )
        await companion.prepare(tab, force: true)
        #expect(companion.hasCanvasReader == true)
        #expect(companion.waitingForPage == false)
        #expect(companion.automaticAIEnabled == false)
        #expect(companion.friendlyStatus(url: tab.url).contains("微信读书"))

        companion.updateCanvasChapterStatus(screensCount: 8, isComplete: true, chapterTitle: "第 02 章", url: tab.url)
        #expect(companion.canvasChapterScreensCount == 8)
        #expect(companion.canvasChapterComplete == true)
        #expect(companion.friendlyStatus(url: tab.url).contains("8"))
    }
}
