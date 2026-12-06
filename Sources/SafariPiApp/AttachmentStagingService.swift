import AppKit
import AVFoundation
import CryptoKit
import Foundation
import ImageIO
import PDFKit
import SafariPiCore
import UniformTypeIdentifiers

enum AttachmentStagingError: LocalizedError {
    case fileNotFound(String)
    case directoryNotStageable(String)
    case fileTooLarge(String)
    case imageEncodingFailed

    var errorDescription: String? {
        switch self {
        case .fileNotFound(let name):
            return "找不到文件：\(name)"
        case .directoryNotStageable(let name):
            return "「\(name)」是文件夹；若要设为工作区，请使用工作区绑定按钮或单独拖入该文件夹。"
        case .fileTooLarge(let name):
            return "「\(name)」超过 500 MB 大小上限。"
        case .imageEncodingFailed:
            return "剪贴板图片编码失败，无法添加。"
        }
    }
}

final class AttachmentStagingService: Sendable {
    static let maxFileBytes: Int64 = 500 * 1024 * 1024
    private static let maxTextPreviewFileBytes: Int64 = 2 * 1024 * 1024
    private static let maxTextPreviewChars = 8_000
    private static let maxPDFPreviewChars = 12_000
    private static let maxInlineImageRawBytes = 10 * 1024 * 1024
    private static let maxInlineAudioRawBytes = 4 * 1024 * 1024
    private static let maxNormalizedImageBytes = 1_500_000
    private static let maxNormalizedImageEdge: CGFloat = 1_568

    let rootDirectory: URL

    init(
        rootDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/SafariPi/attachments", isDirectory: true)
    ) {
        self.rootDirectory = rootDirectory
    }

    func scopeDirectory(for scopeID: String) -> URL {
        rootDirectory.appendingPathComponent(WorkspaceToolService.sanitizedScopeSegment(scopeID), isDirectory: true)
    }

    func stageFiles(
        _ urls: [URL],
        scopeID: String,
        workspaceRoot: URL?
    ) async throws -> [LocalFileAttachment] {
        var results: [LocalFileAttachment] = []
        for url in urls {
            let item = try await stageSingleFile(url, scopeID: scopeID, workspaceRoot: workspaceRoot)
            results.append(item)
        }
        return results
    }

    func stagePastedImage(_ image: NSImage, scopeID: String) async throws -> LocalFileAttachment {
        guard let tiffData = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiffData),
              let pngData = bitmap.representation(using: .png, properties: [:]) else {
            throw AttachmentStagingError.imageEncodingFailed
        }
        let scopeDir = try ensureScopeDirectory(for: scopeID)
        let name = "clipboard-\(shortRandomHex()).png"
        let dest = scopeDir.appendingPathComponent(name)
        try pngData.write(to: dest, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: dest.path)
        return try await stageSingleFile(dest, scopeID: scopeID, workspaceRoot: nil, alreadyStaged: true)
    }

    func removeAttachments(for scopeID: String) {
        let dir = scopeDirectory(for: scopeID)
        if FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.removeItem(at: dir)
        }
    }

    static func buildPromptMedia(
        from attachments: [SafariContextAttachment],
        includeAudio: Bool
    ) -> (images: [PromptImageBlock], audio: [PromptAudioBlock]) {
        var images: [PromptImageBlock] = []
        var audio: [PromptAudioBlock] = []
        var imageBytesUsed = 0
        let fm = FileManager.default

        for attachment in attachments {
            guard case .localFile(let file) = attachment else { continue }
            if file.kind == .image || file.kind == .video {
                let candidatePaths = file.previewImagePaths.isEmpty && file.kind == .image
                    ? [file.stagedPath]
                    : file.previewImagePaths
                for rawPath in candidatePaths where images.count < 12 {
                    guard fm.isReadableFile(atPath: rawPath),
                          let data = try? Data(contentsOf: URL(fileURLWithPath: rawPath)),
                          !data.isEmpty else { continue }
                    let mime = detectedImageMimeType(path: rawPath, fallback: file.mimeType)
                    guard mime == "image/jpeg" || mime == "image/png" || mime == "image/webp" || mime == "image/gif" else { continue }
                    guard imageBytesUsed + data.count <= maxInlineImageRawBytes else { continue }
                    images.append(PromptImageBlock(data: data.base64EncodedString(), mimeType: mime))
                    imageBytesUsed += data.count
                }
            } else if includeAudio && file.kind == .audio && audio.count < 4 {
                guard fm.isReadableFile(atPath: file.stagedPath),
                      let data = try? Data(contentsOf: URL(fileURLWithPath: file.stagedPath)),
                      !data.isEmpty,
                      data.count <= maxInlineAudioRawBytes else { continue }
                audio.append(PromptAudioBlock(data: data.base64EncodedString(), mimeType: file.mimeType))
            }
        }
        return (images, audio)
    }

    private func stageSingleFile(
        _ inputURL: URL,
        scopeID: String,
        workspaceRoot: URL?,
        alreadyStaged: Bool = false
    ) async throws -> LocalFileAttachment {
        let fm = FileManager.default
        let fileURL = inputURL.isFileURL ? inputURL : URL(fileURLWithPath: inputURL.path)
        let canonicalInput = WorkspacePathPolicy.canonicalPath(forExisting: fileURL) ?? fileURL.path
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: canonicalInput, isDirectory: &isDir) else {
            throw AttachmentStagingError.fileNotFound(fileURL.lastPathComponent)
        }
        if isDir.boolValue {
            throw AttachmentStagingError.directoryNotStageable(fileURL.lastPathComponent)
        }

        let attrs = try fm.attributesOfItem(atPath: canonicalInput)
        let byteSize = (attrs[.size] as? NSNumber)?.int64Value ?? 0
        guard byteSize <= Self.maxFileBytes else {
            throw AttachmentStagingError.fileTooLarge(fileURL.lastPathComponent)
        }

        let resolvedURL = URL(fileURLWithPath: canonicalInput)
        let inWorkspace: Bool
        if let workspaceRoot,
           let validRoot = WorkspacePathPolicy.resolveWorkspaceRoot(workspaceRoot.path),
           WorkspacePathPolicy.isPath(canonicalInput, inside: validRoot.path) {
            inWorkspace = true
        } else {
            inWorkspace = false
        }

        let stagedURL: URL
        if inWorkspace || alreadyStaged {
            stagedURL = resolvedURL
        } else {
            let scopeDir = try ensureScopeDirectory(for: scopeID)
            let cleanName = sanitizedFileName(resolvedURL.lastPathComponent)
            let dest = scopeDir.appendingPathComponent("\(shortRandomHex())-\(cleanName)")
            if fm.fileExists(atPath: dest.path) {
                try? fm.removeItem(at: dest)
            }
            try fm.copyItem(at: resolvedURL, to: dest)
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: dest.path)
            let canonicalDest = WorkspacePathPolicy.canonicalPath(forExisting: dest) ?? dest.path
            stagedURL = URL(fileURLWithPath: canonicalDest)
        }

        let utType = UTType(filenameExtension: stagedURL.pathExtension)
        let mimeType = utType?.preferredMIMEType ?? fallbackMimeType(forExtension: stagedURL.pathExtension)
        let kind = classifyKind(utType: utType, ext: stagedURL.pathExtension)
        let stableID = stableDigest(stagedURL.path + "\n\(byteSize)")

        var imageWidth: Int?
        var imageHeight: Int?
        var durationSeconds: Double?
        var pageCount: Int?
        var lineCount: Int?
        var previewText: String?
        var textTruncated = false
        var previewPaths: [String] = []

        switch kind {
        case .image:
            let info = normalizeImageIfNeeded(url: stagedURL, scopeID: scopeID, mimeType: mimeType, byteSize: byteSize)
            imageWidth = info.width
            imageHeight = info.height
            previewPaths = info.previewPath.map { [$0] } ?? []

        case .video:
            let videoInfo = await inspectVideoAndSampleKeyframes(url: stagedURL, scopeID: scopeID)
            durationSeconds = videoInfo.duration
            imageWidth = videoInfo.width
            imageHeight = videoInfo.height
            previewPaths = videoInfo.keyframePaths

        case .audio:
            durationSeconds = await inspectAudioDuration(url: stagedURL)

        case .pdf:
            if let pdf = PDFDocument(url: stagedURL) {
                pageCount = pdf.pageCount
                var acc = ""
                for idx in 0..<pdf.pageCount {
                    if acc.count >= Self.maxPDFPreviewChars {
                        textTruncated = true
                        break
                    }
                    if let pageText = pdf.page(at: idx)?.string, !pageText.isEmpty {
                        acc += pageText + "\n"
                    }
                }
                let normalized = SafariPageContentParser.normalizeText(acc)
                if normalized.count > Self.maxPDFPreviewChars {
                    previewText = String(normalized.prefix(Self.maxPDFPreviewChars))
                    textTruncated = true
                } else if !normalized.isEmpty {
                    previewText = normalized
                }
            }

        case .document, .file:
            if byteSize > 0 && byteSize <= Self.maxTextPreviewFileBytes {
                if let extracted = extractUTF8Preview(url: stagedURL) {
                    lineCount = extracted.lineCount
                    previewText = extracted.preview
                    textTruncated = extracted.truncated
                }
            }
        }

        return LocalFileAttachment(
            id: stableID,
            fileName: resolvedURL.lastPathComponent,
            stagedPath: stagedURL.path,
            isInWorkspace: inWorkspace,
            mimeType: mimeType,
            byteSize: byteSize,
            kind: kind,
            imageWidth: imageWidth,
            imageHeight: imageHeight,
            durationSeconds: durationSeconds,
            pageCount: pageCount,
            lineCount: lineCount,
            extractedTextPreview: previewText,
            textTruncated: textTruncated,
            previewImagePaths: previewPaths
        )
    }

    private func ensureScopeDirectory(for scopeID: String) throws -> URL {
        let fm = FileManager.default
        try fm.createDirectory(at: rootDirectory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let dir = scopeDirectory(for: scopeID)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return dir
    }

    private func ensurePreviewsDirectory(for scopeID: String) throws -> URL {
        let scopeDir = try ensureScopeDirectory(for: scopeID)
        let previews = scopeDir.appendingPathComponent("previews", isDirectory: true)
        try FileManager.default.createDirectory(at: previews, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return previews
    }

    private func normalizeImageIfNeeded(
        url: URL,
        scopeID: String,
        mimeType: String,
        byteSize: Int64
    ) -> (width: Int?, height: Int?, previewPath: String?) {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            if let nsImg = NSImage(contentsOf: url) {
                return (Int(nsImg.size.width), Int(nsImg.size.height), nil)
            }
            return (nil, nil, nil)
        }
        let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]
        let width = (props?[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue
        let height = (props?[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue

        let directlySupported = ["image/jpeg", "image/png", "image/webp", "image/gif"].contains(mimeType.lowercased())
        let needsResize = max(width ?? 0, height ?? 0) > Int(Self.maxNormalizedImageEdge) || byteSize > Self.maxNormalizedImageBytes

        let canonicalPreviewFallback = WorkspacePathPolicy.canonicalPath(forExisting: url) ?? url.path
        if directlySupported && !needsResize {
            return (width, height, canonicalPreviewFallback)
        }

        let maxPixel = Int(Self.maxNormalizedImageEdge)
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceCreateThumbnailWithTransform: true
        ]
        guard let cgThumb = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary),
              let previewsDir = try? ensurePreviewsDirectory(for: scopeID) else {
            return (width, height, directlySupported ? canonicalPreviewFallback : nil)
        }

        let rep = NSBitmapImageRep(cgImage: cgThumb)
        let usePNG = mimeType == "image/png" && (rep.representation(using: .png, properties: [:])?.count ?? Int.max) <= Self.maxNormalizedImageBytes
        let outExt = usePNG ? "png" : "jpg"
        let outData = usePNG
            ? rep.representation(using: .png, properties: [:])
            : rep.representation(using: .jpeg, properties: [.compressionFactor: 0.82])
        guard let outData else {
            return (width, height, directlySupported ? canonicalPreviewFallback : nil)
        }

        let dest = previewsDir.appendingPathComponent("\(shortRandomHex()).\(outExt)")
        do {
            try outData.write(to: dest, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: dest.path)
            let canonicalDest = WorkspacePathPolicy.canonicalPath(forExisting: dest) ?? dest.path
            return (width ?? cgThumb.width, height ?? cgThumb.height, canonicalDest)
        } catch {
            return (width, height, directlySupported ? canonicalPreviewFallback : nil)
        }
    }

    private func inspectVideoAndSampleKeyframes(
        url: URL,
        scopeID: String
    ) async -> (duration: Double?, width: Int?, height: Int?, keyframePaths: [String]) {
        let asset = AVURLAsset(url: url)
        var durationSeconds: Double?
        var width: Int?
        var height: Int?

        if let cmDuration = try? await asset.load(.duration) {
            let secs = CMTimeGetSeconds(cmDuration)
            if secs.isFinite && secs >= 0 {
                durationSeconds = secs
            }
        }
        if let tracks = try? await asset.loadTracks(withMediaType: .video),
           let track = tracks.first,
           let natSize = try? await track.load(.naturalSize),
           let transform = try? await track.load(.preferredTransform) {
            let rect = CGRect(origin: .zero, size: natSize).applying(transform)
            width = Int(abs(rect.width).rounded())
            height = Int(abs(rect.height).rounded())
        }

        var keyframePaths: [String] = []
        if let secs = durationSeconds, secs > 0.2, let previewsDir = try? ensurePreviewsDirectory(for: scopeID) {
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 1024, height: 1024)
            generator.requestedTimeToleranceBefore = CMTime(seconds: 1, preferredTimescale: 600)
            generator.requestedTimeToleranceAfter = CMTime(seconds: 1, preferredTimescale: 600)

            for frac in [0.1, 0.35, 0.65, 0.9] {
                let target = CMTime(seconds: secs * frac, preferredTimescale: 600)
                if let cgImage = try? await generator.image(at: target).image {
                    let rep = NSBitmapImageRep(cgImage: cgImage)
                    if let jpg = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.78]) {
                        let dest = previewsDir.appendingPathComponent("kf-\(shortRandomHex()).jpg")
                        if (try? jpg.write(to: dest, options: .atomic)) != nil {
                            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: dest.path)
                            keyframePaths.append(WorkspacePathPolicy.canonicalPath(forExisting: dest) ?? dest.path)
                        }
                    }
                }
            }
        }
        return (durationSeconds, width, height, keyframePaths)
    }

    private func inspectAudioDuration(url: URL) async -> Double? {
        let asset = AVURLAsset(url: url)
        guard let cmDuration = try? await asset.load(.duration) else { return nil }
        let secs = CMTimeGetSeconds(cmDuration)
        return (secs.isFinite && secs >= 0) ? secs : nil
    }

    private func extractUTF8Preview(url: URL) -> (lineCount: Int, preview: String, truncated: Bool)? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let probe = try? handle.read(upToCount: 4096), !probe.contains(0) else { return nil }
        try? handle.seek(toOffset: 0)
        guard let data = try? handle.read(upToCount: Int(Self.maxTextPreviewFileBytes)),
              let text = String(data: data, encoding: .utf8) else { return nil }
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).count
        let truncated = text.count > Self.maxTextPreviewChars
        let preview = truncated ? String(text.prefix(Self.maxTextPreviewChars)) : text
        return (lines, preview, truncated)
    }

    private func classifyKind(utType: UTType?, ext: String) -> LocalAttachmentKind {
        let lower = ext.lowercased()
        if utType?.conforms(to: .image) == true || ["png", "jpg", "jpeg", "webp", "gif", "heic", "tiff", "bmp"].contains(lower) {
            return .image
        }
        if utType?.conforms(to: .movie) == true || utType?.conforms(to: .video) == true || ["mp4", "mov", "m4v", "webm", "mkv", "avi"].contains(lower) {
            return .video
        }
        if utType?.conforms(to: .audio) == true || ["mp3", "m4a", "wav", "aac", "flac", "ogg"].contains(lower) {
            return .audio
        }
        if utType?.conforms(to: .pdf) == true || lower == "pdf" {
            return .pdf
        }
        if utType?.conforms(to: .text) == true
            || utType?.conforms(to: .sourceCode) == true
            || ["md", "txt", "json", "yaml", "yml", "toml", "csv", "ts", "tsx", "js", "mjs", "swift", "py", "rs", "go", "html", "css", "sh"].contains(lower) {
            return .document
        }
        return .file
    }

    private func fallbackMimeType(forExtension ext: String) -> String {
        switch ext.lowercased() {
        case "png": return "image/png"
        case "jpg", "jpeg": return "image/jpeg"
        case "webp": return "image/webp"
        case "gif": return "image/gif"
        case "heic": return "image/heic"
        case "mp4": return "video/mp4"
        case "mov": return "video/quicktime"
        case "webm": return "video/webm"
        case "mp3": return "audio/mpeg"
        case "m4a": return "audio/mp4"
        case "wav": return "audio/wav"
        case "pdf": return "application/pdf"
        case "md": return "text/markdown"
        case "json": return "application/json"
        default: return "application/octet-stream"
        }
    }

    private static func detectedImageMimeType(path: String, fallback: String) -> String {
        let ext = (path as NSString).pathExtension.lowercased()
        switch ext {
        case "jpg", "jpeg": return "image/jpeg"
        case "png": return "image/png"
        case "webp": return "image/webp"
        case "gif": return "image/gif"
        default: return fallback
        }
    }

    private func sanitizedFileName(_ raw: String) -> String {
        let cleaned = raw
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return "attachment" }
        return String(cleaned.prefix(100))
    }

    private func shortRandomHex() -> String {
        String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8).lowercased())
    }

    private func stableDigest(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }
}
