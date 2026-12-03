import Foundation
import SafariPiCore

/// Maps local extraction into existing bounded reading contracts without inventing DOM element IDs.
enum PublicPDFContext {
    static func preparation(_ document: PublicPDFReader.Document, now: Date = Date()) -> [String: Any] {
        let capture = "pdf-" + UUID().uuidString
        let blocks: [[String: Any]] = document.blocks.map { block in
            var components = URLComponents(url: document.sourceURL, resolvingAgainstBaseURL: false)
            components?.fragment = "page=\(block.page)"
            return ["kind": "paragraph", "page": block.page, "text": block.text,
                    "sourceURL": components?.url?.absoluteString ?? document.sourceURL.absoluteString]
        }
        return ["url": document.sourceURL.absoluteString, "title": document.title, "documentId": capture,
                "preparationId": capture, "revision": 0, "extractions": 1, "quietMs": 1_000_000.0,
                "kind": "pdf", "pageCount": document.pageCount, "blocks": blocks, "outline": [],
                "characters": document.characters, "truncated": document.truncated,
                "excerpt": String(document.blocks.map(\.text).joined(separator: "\n").prefix(60_000)),
                "fields": [], "links": [], "videos": [], "selection": "", "liveCaptions": "",
                "capturedAt": ISO8601DateFormatter().string(from: now),
                "limitations": ["Public URL downloaded without cookies, credentials, redirects or OCR; local PDFKit extraction, not model comprehension.",
                    "Page numbers are original PDF indices; reading order is extraction-dependent. Text and blocks are bounded; see truncated.",
                    "This capture ID identifies the URL download, not Safari's embedded PDF document. DOM locate/fill/seek are unavailable.",
                    "Automatic preparation is cached for the current visit; changes to the remote PDF are not monitored."]]
    }
    static func pageContent(_ document: PublicPDFReader.Document, windowID: Int, tabIndex: Int, maxChars: Int) -> SafariPageContent {
        let text = document.blocks.map { "[PDF 第 \($0.page) 页] " + $0.text }.joined(separator: "\n")
        let limit = max(200, min(100_000, maxChars))
        return SafariPageContent(tabId: "\(windowID):\(tabIndex)", windowId: windowID, tabIndex: tabIndex,
            title: document.title, url: document.sourceURL.absoluteString, selectionText: "",
            excerptText: String(text.prefix(limit)), originalCharCount: text.count,
            truncated: document.truncated || text.count > limit)
    }
}
