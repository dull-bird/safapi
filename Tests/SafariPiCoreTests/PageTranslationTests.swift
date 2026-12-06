import Testing
@testable import SafariPiCore

struct PageTranslationTests {
    @Test func autoLanguageResolvesOppositeBetweenCJKAndEnglish() {
        #expect(PageTranslationTargetLanguage.auto.resolve(sampleText: "Safari is Apple's native browser with low memory usage.") == .zhHans)
        #expect(PageTranslationTargetLanguage.auto.resolve(sampleText: "Safari 是苹果原生的浏览器，在 macOS 上速度很快且非常节省内存。") == .en)
        #expect(PageTranslationTargetLanguage.ja.resolve(sampleText: "Any English text") == .ja)
    }

    @Test func plannerPrioritizesViewportSkipsTargetLanguageAndChunksCleanly() {
        let blocks = [
            PageTranslationBlock(elementId: "above", kind: "p", text: "Older intro paragraph scrolled above the viewport.", inViewport: false, top: -600),
            PageTranslationBlock(elementId: "num", kind: "p", text: "2025-12-06 12:34", inViewport: true, top: 10),
            PageTranslationBlock(elementId: "alreadyZh", kind: "p", text: "这一段本来就已经是完整自然的简体中文内容了。", inViewport: true, top: 40),
            PageTranslationBlock(elementId: "below", kind: "p", text: "Future appendix paragraph waiting below the fold.", inViewport: false, top: 1400),
            PageTranslationBlock(elementId: "vis2", kind: "p", text: "Second visible paragraph inside current viewport.", inViewport: true, top: 320),
            PageTranslationBlock(elementId: "vis1", kind: "h1", text: "First visible heading inside current viewport.", inViewport: true, top: 120),
        ]

        let batches = PageTranslationPlanner.planBatches(
            blocks: blocks,
            target: .zhHans,
            maxBlocksPerBatch: 2,
            maxCharsPerBatch: 500
        )

        #expect(batches.count == 2)
        #expect(batches[0].items.map(\.elementId) == ["vis1", "vis2"])
        #expect(batches[1].items.map(\.elementId) == ["below", "above"])
    }

    @Test func compactFirstBatchAndViewportBatchesSkipFarParagraphs() {
        let blocks = [
            PageTranslationBlock(elementId: "v1", text: String(repeating: "a", count: 80), inViewport: true, nearViewport: true, top: 10),
            PageTranslationBlock(elementId: "v2", text: String(repeating: "b", count: 80), inViewport: true, nearViewport: true, top: 90),
            PageTranslationBlock(elementId: "v3", text: String(repeating: "c", count: 80), inViewport: true, nearViewport: true, top: 160),
            PageTranslationBlock(elementId: "near1", text: String(repeating: "d", count: 80), inViewport: false, nearViewport: true, top: 950),
            PageTranslationBlock(elementId: "far1", text: String(repeating: "e", count: 80), inViewport: false, nearViewport: false, top: 4500),
        ]

        let batches = PageTranslationPlanner.planViewportBatches(
            blocks: blocks,
            target: .zhHans,
            firstBatchMaxBlocks: 2,
            firstBatchMaxChars: 500,
            maxBlocksPerBatch: 6,
            maxCharsPerBatch: 1500
        )

        #expect(batches.count == 2)
        #expect(batches[0].items.map(\.elementId) == ["v1", "v2"])
        #expect(batches[1].items.map(\.elementId) == ["v3", "near1"])
    }

    @Test func modelSelectorPrefersFastNonDeprecatedCandidates() {
        let models: [(id: String, name: String)] = [
            (id: "gemini-4-pro", name: "Gemini 4 Pro"),
            (id: "gemini-2-flash-lite-deprecated", name: "Gemini 2 Flash Lite (Deprecated)"),
            (id: "claude-haiku-4", name: "Claude Haiku 4"),
            (id: "gemini-flash-lite", name: "Gemini Flash Lite"),
        ]
        let picked = PageTranslationModelSelector.selectFastestModel(from: models)
        #expect(picked?.id == "gemini-flash-lite")

        let secondary: [(id: String, name: String)] = [
            (id: "gpt-pro", name: "GPT Pro"),
            (id: "gpt-mini", name: "GPT Mini"),
            (id: "gemini-flash", name: "Gemini Flash"),
        ]
        #expect(PageTranslationModelSelector.selectFastestModel(from: secondary)?.id == "gpt-mini")
    }
}
