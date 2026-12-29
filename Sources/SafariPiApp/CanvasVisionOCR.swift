import CoreGraphics
import Foundation
import ImageIO
import SafariPiCore
import Vision

/// Raw visible `<canvas>` snapshot transferred from `safari-page.js` for on-device Apple Vision OCR.
struct CapturedCanvasSurface: Sendable {
    let surfaceId: String
    let index: Int
    let canvasWidth: Double
    let canvasHeight: Double
    let clipInCanvas: CanvasCSSRect
    let viewportRect: CanvasCSSRect
    let imageData: Data?
    let tainted: Bool
}

struct CanvasOCRSnapshot: Sendable {
    let url: String
    let documentId: String
    let fingerprint: String
    let bookTitle: String
    let chapterTitle: String
    let pageInfo: String
    let layoutMode: String
    let paragraphs: [CanvasOCRParagraph]
    let totalSurfaceCount: Int
    let taintedSurfaceCount: Int
    let capturedAt: Date

    var isAllTainted: Bool {
        totalSurfaceCount > 0 && taintedSurfaceCount >= totalSurfaceCount && paragraphs.isEmpty
    }
}

/// Runs local macOS Vision text recognition (`VNRecognizeTextRequest`) on visible Canvas captures.
/// Zero network requests, zero Screen Recording permissions, bounded to visible reading surfaces.
enum CanvasVisionOCR {
    static let maxDecodedImageBytes = 8 * 1024 * 1024

    static func parseCapturedSurfaces(from raw: [[String: Any]]) -> [CapturedCanvasSurface] {
        var result: [CapturedCanvasSurface] = []
        for (fallbackIdx, row) in raw.prefix(4).enumerated() {
            guard let surfaceId = row["surfaceId"] as? String, !surfaceId.isEmpty else { continue }
            let index = (row["index"] as? Int) ?? (row["index"] as? NSNumber)?.intValue ?? fallbackIdx
            let canvasWidth = doubleValue(row["canvasWidth"])
            let canvasHeight = doubleValue(row["canvasHeight"])
            guard canvasWidth > 10, canvasHeight > 10 else { continue }

            let clipDict = row["clipInCanvas"] as? [String: Any] ?? [:]
            let clip = CanvasCSSRect(
                left: doubleValue(clipDict["left"]),
                top: doubleValue(clipDict["top"]),
                width: doubleValue(clipDict["width"]),
                height: doubleValue(clipDict["height"])
            )
            let vpDict = row["viewportRect"] as? [String: Any] ?? [:]
            let viewport = CanvasCSSRect(
                left: doubleValue(vpDict["left"]),
                top: doubleValue(vpDict["top"]),
                width: doubleValue(vpDict["width"]),
                height: doubleValue(vpDict["height"])
            )
            let tainted = (row["tainted"] as? Bool) == true
            let imageData: Data? = (row["dataURL"] as? String).flatMap(decodeDataURL)
            result.append(CapturedCanvasSurface(
                surfaceId: surfaceId,
                index: index,
                canvasWidth: canvasWidth,
                canvasHeight: canvasHeight,
                clipInCanvas: clip.isValid ? clip : CanvasCSSRect(left: 0, top: 0, width: canvasWidth, height: canvasHeight),
                viewportRect: viewport.isValid ? viewport : CanvasCSSRect(left: 0, top: 0, width: canvasWidth, height: canvasHeight),
                imageData: imageData,
                tainted: tainted
            ))
        }
        return result
    }

    static func recognize(surfaces: [CapturedCanvasSurface]) async -> [CanvasOCRParagraph] {
        let readable = surfaces.filter { !$0.tainted && $0.imageData != nil }
        guard !readable.isEmpty else { return [] }

        let surfaceLines: [CanvasOCRSurfaceLines] = await withTaskGroup(of: CanvasOCRSurfaceLines?.self) { group in
            for surface in readable {
                group.addTask {
                    await Task.detached(priority: .userInitiated) {
                        recognizeSingleSurface(surface)
                    }.value
                }
            }
            var collected: [CanvasOCRSurfaceLines] = []
            for await item in group {
                if let item { collected.append(item) }
            }
            return collected
        }
        return CanvasOCRLayout.reconstructParagraphs(from: surfaceLines)
    }

    private static func recognizeSingleSurface(_ surface: CapturedCanvasSurface) -> CanvasOCRSurfaceLines? {
        guard let data = surface.imageData,
              data.count <= maxDecodedImageBytes,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return nil
        }

        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.recognitionLanguages = ["zh-Hans", "en-US", "zh-Hant"]

        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return nil
        }

        let observations = request.results ?? []
        var lines: [CanvasOCRLineInput] = []
        lines.reserveCapacity(observations.count)

        for obs in observations {
            guard let candidate = obs.topCandidates(1).first else { continue }
            let text = candidate.string
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            let lineRect = CanvasOCRLayout.visionNormalizedToCanvasCSS(
                x: Double(obs.boundingBox.origin.x),
                y: Double(obs.boundingBox.origin.y),
                width: Double(obs.boundingBox.size.width),
                height: Double(obs.boundingBox.size.height),
                clipInCanvas: surface.clipInCanvas
            )
            guard lineRect.isValid else { continue }

            var charRects: [CanvasCSSRect] = []
            charRects.reserveCapacity(text.count)
            let count = text.count
            let fallbackStep = lineRect.width / Double(max(1, count))
            var idx = text.startIndex
            var pos = 0
            while idx < text.endIndex {
                let nextIdx = text.index(after: idx)
                let charBox: CanvasCSSRect
                if let rectObs = try? candidate.boundingBox(for: idx..<nextIdx) {
                    let b = rectObs.boundingBox
                    let mapped = CanvasOCRLayout.visionNormalizedToCanvasCSS(
                        x: Double(b.origin.x),
                        y: Double(b.origin.y),
                        width: Double(b.size.width),
                        height: Double(b.size.height),
                        clipInCanvas: surface.clipInCanvas
                    )
                    if mapped.isValid {
                        charBox = mapped
                    } else {
                        charBox = CanvasCSSRect(
                            left: lineRect.left + Double(pos) * fallbackStep,
                            top: lineRect.top,
                            width: max(1.0, fallbackStep),
                            height: lineRect.height
                        )
                    }
                } else {
                    charBox = CanvasCSSRect(
                        left: lineRect.left + Double(pos) * fallbackStep,
                        top: lineRect.top,
                        width: max(1.0, fallbackStep),
                        height: lineRect.height
                    )
                }
                charRects.append(charBox)
                idx = nextIdx
                pos += 1
            }

            lines.append(CanvasOCRLineInput(text: text, rect: lineRect, charRects: charRects))
        }

        return CanvasOCRSurfaceLines(
            surfaceId: surface.surfaceId,
            index: surface.index,
            canvasWidth: surface.canvasWidth,
            canvasHeight: surface.canvasHeight,
            clipInCanvas: surface.clipInCanvas,
            viewportRect: surface.viewportRect,
            lines: lines
        )
    }

    private static func decodeDataURL(_ raw: String) -> Data? {
        guard raw.hasPrefix("data:image/"),
              let comma = raw.firstIndex(of: ",") else {
            return nil
        }
        let header = raw[..<comma]
        guard header.contains(";base64") else { return nil }
        let payload = String(raw[raw.index(after: comma)...])
        guard payload.utf8.count <= maxDecodedImageBytes * 4 / 3 + 64 else { return nil }
        return Data(base64Encoded: payload)
    }

    private static func doubleValue(_ raw: Any?) -> Double {
        if let d = raw as? Double { return d }
        if let i = raw as? Int { return Double(i) }
        if let n = raw as? NSNumber { return n.doubleValue }
        return 0
    }
}

/// Bounded in-memory LRU cache of recent Canvas OCR snapshots keyed by (url, documentId, fingerprint).
final class CanvasOCRSnapshotCache {
    private let maxEntries: Int
    private var storage: [String: CanvasOCRSnapshot] = [:]
    private var order: [String] = []

    init(maxEntries: Int = 6) {
        self.maxEntries = max(1, maxEntries)
    }

    static func cacheKey(url: String, documentId: String, fingerprint: String) -> String {
        "\(url)\n\(documentId)\n\(fingerprint)"
    }

    func get(url: String, documentId: String, fingerprint: String) -> CanvasOCRSnapshot? {
        let key = Self.cacheKey(url: url, documentId: documentId, fingerprint: fingerprint)
        guard let value = storage[key] else { return nil }
        order.removeAll { $0 == key }
        order.append(key)
        return value
    }

    func latest(forURL url: String, documentId: String) -> CanvasOCRSnapshot? {
        for key in order.reversed() {
            if let value = storage[key], value.url == url, value.documentId == documentId {
                return value
            }
        }
        return nil
    }

    func put(_ snapshot: CanvasOCRSnapshot) {
        let key = Self.cacheKey(url: snapshot.url, documentId: snapshot.documentId, fingerprint: snapshot.fingerprint)
        storage[key] = snapshot
        order.removeAll { $0 == key }
        order.append(key)
        while order.count > maxEntries {
            let evicted = order.removeFirst()
            storage.removeValue(forKey: evicted)
        }
    }

    func clear() {
        storage.removeAll()
        order.removeAll()
    }
}
