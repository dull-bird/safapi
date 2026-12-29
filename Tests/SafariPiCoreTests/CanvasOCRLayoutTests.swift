import Foundation
import Testing
@testable import SafariPiCore

struct CanvasOCRLayoutTests {
    @Test func visionNormalizedCoordinatesMapToCanvasLocalCSSWithScrollClip() {
        let clip = CanvasCSSRect(left: 0, top: 400, width: 700, height: 1000)
        // Vision bottom-left origin: y=0.80, h=0.05 means top is at 1 - 0.85 = 0.15 of clip height.
        let mapped = CanvasOCRLayout.visionNormalizedToCanvasCSS(
            x: 0.10,
            y: 0.80,
            width: 0.60,
            height: 0.05,
            clipInCanvas: clip
        )
        #expect(abs(mapped.left - 70.0) < 0.01)
        #expect(abs(mapped.top - 550.0) < 0.01)
        #expect(abs(mapped.width - 420.0) < 0.01)
        #expect(abs(mapped.height - 50.0) < 0.01)
    }

    @Test func reconstructParagraphsOrdersDualPageSpreadAndClustersIndentedChineseParagraphs() {
        let leftSurface = CanvasOCRSurfaceLines(
            surfaceId: "canvas_0",
            index: 0,
            canvasWidth: 720,
            canvasHeight: 1100,
            clipInCanvas: CanvasCSSRect(left: 0, top: 0, width: 720, height: 1100),
            viewportRect: CanvasCSSRect(left: 200, top: 70, width: 720, height: 1100),
            lines: [
                CanvasOCRLineInput(text: "第 02 章 咖啡因与睡眠节奏", rect: CanvasCSSRect(left: 60, top: 80, width: 420, height: 34)),
                CanvasOCRLineInput(text: "咖啡因会占据大脑中的腺苷受体，", rect: CanvasCSSRect(left: 108, top: 150, width: 520, height: 24)),
                CanvasOCRLineInput(text: "从而暂时屏蔽持续积累的睡眠压力。", rect: CanvasCSSRect(left: 60, top: 184, width: 560, height: 24)),
                CanvasOCRLineInput(text: "它的平均半衰期大约为五到七小时。", rect: CanvasCSSRect(left: 108, top: 222, width: 480, height: 24)),
                CanvasOCRLineInput(text: "3/18", rect: CanvasCSSRect(left: 340, top: 1055, width: 44, height: 16)),
            ]
        )
        let rightSurface = CanvasOCRSurfaceLines(
            surfaceId: "canvas_1",
            index: 1,
            canvasWidth: 720,
            canvasHeight: 1100,
            clipInCanvas: CanvasCSSRect(left: 0, top: 0, width: 720, height: 1100),
            viewportRect: CanvasCSSRect(left: 980, top: 70, width: 720, height: 1100),
            lines: [
                CanvasOCRLineInput(text: "褪黑激素则像发令枪一样发出入睡信号。", rect: CanvasCSSRect(left: 108, top: 120, width: 520, height: 24)),
            ]
        )

        // Pass right surface before left to verify viewport left-to-right sorting.
        let paragraphs = CanvasOCRLayout.reconstructParagraphs(from: [rightSurface, leftSurface])
        #expect(paragraphs.count == 4)
        #expect(paragraphs[0].surfaceId == "canvas_0")
        #expect(paragraphs[0].kind == "heading")
        #expect(paragraphs[0].text == "第 02 章 咖啡因与睡眠节奏")
        #expect(paragraphs[1].text == "咖啡因会占据大脑中的腺苷受体，从而暂时屏蔽持续积累的睡眠压力。")
        #expect(paragraphs[2].text == "它的平均半衰期大约为五到七小时。")
        #expect(paragraphs[3].surfaceId == "canvas_1")
        #expect(paragraphs[3].text.contains("褪黑激素"))
        // Bottom margin page number "3/18" must be filtered out.
        #expect(!paragraphs.contains { $0.text.contains("3/18") })
    }

    @Test func matchQuoteRectsFindsExactAndPunctuationTolerantMultiLineMatches() {
        let surface = CanvasOCRSurfaceLines(
            surfaceId: "canvas_0",
            index: 0,
            canvasWidth: 720,
            canvasHeight: 1100,
            clipInCanvas: CanvasCSSRect(left: 0, top: 0, width: 720, height: 1100),
            viewportRect: CanvasCSSRect(left: 200, top: 70, width: 720, height: 1100),
            lines: [
                CanvasOCRLineInput(text: "咖啡因会占据大脑中的腺苷受体，", rect: CanvasCSSRect(left: 108, top: 150, width: 450, height: 24)),
                CanvasOCRLineInput(text: "从而暂时屏蔽“睡眠压力”信号。", rect: CanvasCSSRect(left: 60, top: 184, width: 420, height: 24)),
            ]
        )
        let paragraphs = CanvasOCRLayout.reconstructParagraphs(from: [surface])
        #expect(paragraphs.count == 1)
        let para = paragraphs[0]

        // Cross-line match with straight quotes instead of curly quotes.
        let rects = CanvasOCRLayout.matchQuoteRects(in: para, quote: "腺苷受体,从而暂时屏蔽\"睡眠压力\"")
        #expect(rects != nil)
        #expect(rects?.count == 2)
        if let rects, rects.count == 2 {
            // Line 1 highlight should start after the leading characters (not from left=108).
            #expect(rects[0].left > 250)
            #expect(rects[1].left < 120)
            #expect(rects[0].top < rects[1].top)
        }
        // Unrelated text must fail closed and return nil.
        #expect(CanvasOCRLayout.matchQuoteRects(in: para, quote: "完全不存在于这一段的句子") == nil)
    }

    @Test func deduplicateSequentialExcerptsRemovesVerticalScrollOverlap() {
        let merged = CanvasOCRLayout.deduplicateSequentialExcerpts([
            "第一段内容\n第二段内容\n第三段临界行",
            "第二段内容\n第三段临界行\n第四段新内容\n第五段结尾"
        ])
        #expect(!merged.truncated)
        #expect(merged.text == "第一段内容\n第二段内容\n第三段临界行\n第四段新内容\n第五段结尾")
    }

    @Test func weReadChapterBufferTracksFullChapterScansDedupsAndBoundsMemory() {
        var buffer = WeReadChapterBuffer()
        let url = "https://weread.qq.com/web/reader/abc123def"

        let count = buffer.storeChapterScan(
            scopeID: "scope-a",
            url: url,
            chapterIndex: 7,
            chapterTitle: "第 02 章",
            bookTitle: "我们为什么要睡觉？",
            catalog: ["序言", "第 01 章", "第 02 章"],
            orderedScreens: [
                BufferedCanvasScreen(fingerprint: "fp1", bookTitle: "我们为什么要睡觉？", chapterTitle: "第 02 章", excerpt: "这是第一屏正文内容，长度超过二十个字符以便被记录。"),
                BufferedCanvasScreen(fingerprint: "fp1", bookTitle: "我们为什么要睡觉？", chapterTitle: "第 02 章", excerpt: "这是第一屏正文内容，长度超过二十个字符以便被记录。"),
                BufferedCanvasScreen(fingerprint: "fp2", bookTitle: "我们为什么要睡觉？", chapterTitle: "第 02 章", excerpt: "这是第二屏正文内容，讲述褪黑激素与昼夜节律的协同。"),
            ],
            isCompleteChapter: true,
            truncated: false
        )
        #expect(count == 2)
        let meta = buffer.chapterScanMeta(scopeID: "scope-a", url: url, chapterIndex: 7, chapterTitle: "第 02 章")
        #expect(meta?.isCompleteChapter == true)
        #expect(meta?.scannedScreenCount == 2)
        #expect(buffer.chapterScanMeta(scopeID: "scope-a", url: url, chapterIndex: 8, chapterTitle: "第 03 章") == nil)
        #expect(buffer.chapterScanMeta(scopeID: "scope-b", url: url, chapterIndex: 7, chapterTitle: "第 02 章") == nil)

        let full = buffer.fullChapterText(scopeID: "scope-a", url: url)
        #expect(full?.screenCount == 2)
        #expect(full?.text.contains("第一屏正文") == true)
        #expect(full?.text.contains("第二屏正文") == true)

        buffer.clear(scopeID: "scope-a")
        #expect(buffer.screenCount(scopeID: "scope-a", url: url) == 0)
    }

    @Test func weReadURLDetectionAndSuggestionsWorkBilingually() {
        let readerURL = "https://weread.qq.com/web/reader/1234567890"
        #expect(PageIntentSuggestions.isWeReadReaderURL(readerURL))
        #expect(!PageIntentSuggestions.isWeReadReaderURL("https://weread.qq.com/"))
        #expect(PageIntentSuggestions.supportsPageHighlight(url: readerURL))

        let zhActions = PageIntentSuggestions.localSuggestions(url: readerURL, language: .zh)
        let enActions = PageIntentSuggestions.localSuggestions(url: readerURL, language: .en)
        #expect(zhActions.contains { $0.id == "local-weread-chapter" })
        #expect(enActions.contains { $0.id == "local-weread-chapter" })

        let scanAction = PageIntentSuggestions.scanChapterAction(scannedScreens: 6, isComplete: true, isScanning: false, language: .zh)
        #expect(scanAction.id == PageIntentSuggestions.persistentScanChapterActionID)
        #expect(scanAction.label.contains("6"))
    }
}
