import Foundation

public enum LocalAttachmentKind: String, Codable, Equatable, Sendable {
    case image
    case video
    case audio
    case pdf
    case document
    case file
}

public struct PromptImageBlock: Codable, Equatable, Sendable {
    public let type: String
    public let data: String
    public let mimeType: String

    public init(data: String, mimeType: String) {
        self.type = "image"
        self.data = data
        self.mimeType = mimeType
    }

    public var dictionary: [String: Any] {
        [
            "type": type,
            "data": data,
            "mimeType": mimeType
        ]
    }
}

public struct PromptAudioBlock: Codable, Equatable, Sendable {
    public let type: String
    public let data: String
    public let mimeType: String

    public init(data: String, mimeType: String) {
        self.type = "audio"
        self.data = data
        self.mimeType = mimeType
    }

    public var dictionary: [String: Any] {
        [
            "type": type,
            "data": data,
            "mimeType": mimeType
        ]
    }
}

public struct LocalFileAttachment: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let fileName: String
    public let stagedPath: String
    public let isInWorkspace: Bool
    public let mimeType: String
    public let byteSize: Int64
    public let kind: LocalAttachmentKind
    public let imageWidth: Int?
    public let imageHeight: Int?
    public let durationSeconds: Double?
    public let pageCount: Int?
    public let lineCount: Int?
    public let extractedTextPreview: String?
    public let textTruncated: Bool
    public let previewImagePaths: [String]

    public init(
        id: String,
        fileName: String,
        stagedPath: String,
        isInWorkspace: Bool,
        mimeType: String,
        byteSize: Int64,
        kind: LocalAttachmentKind,
        imageWidth: Int? = nil,
        imageHeight: Int? = nil,
        durationSeconds: Double? = nil,
        pageCount: Int? = nil,
        lineCount: Int? = nil,
        extractedTextPreview: String? = nil,
        textTruncated: Bool = false,
        previewImagePaths: [String] = []
    ) {
        self.id = id
        self.fileName = fileName
        self.stagedPath = stagedPath
        self.isInWorkspace = isInWorkspace
        self.mimeType = mimeType
        self.byteSize = byteSize
        self.kind = kind
        self.imageWidth = imageWidth
        self.imageHeight = imageHeight
        self.durationSeconds = durationSeconds
        self.pageCount = pageCount
        self.lineCount = lineCount
        self.extractedTextPreview = extractedTextPreview
        self.textTruncated = textTruncated
        self.previewImagePaths = previewImagePaths
    }

    public func formattedByteSize() -> String {
        let b = max(0, byteSize)
        if b < 1024 { return "\(b) B" }
        if b < 1024 * 1024 { return String(format: "%.1f KB", Double(b) / 1024.0) }
        if b < 1024 * 1024 * 1024 { return String(format: "%.1f MB", Double(b) / (1024.0 * 1024.0)) }
        return String(format: "%.2f GB", Double(b) / (1024.0 * 1024.0 * 1024.0))
    }

    public func formattedDuration() -> String? {
        guard let durationSeconds, durationSeconds.isFinite, durationSeconds >= 0 else { return nil }
        let total = Int(durationSeconds.rounded())
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%d:%02d", m, s)
    }

    public func summaryDetail(for language: ResolvedAppLanguage) -> String {
        var parts: [String] = [formattedByteSize()]
        if let w = imageWidth, let h = imageHeight, w > 0, h > 0 {
            parts.append("\(w)x\(h)")
        }
        if let dur = formattedDuration() {
            parts.append(dur)
        }
        if let pages = pageCount, pages > 0 {
            parts.append(language == .en ? "\(pages)p" : "\(pages) 页")
        }
        if let lines = lineCount, lines > 0 {
            parts.append(language == .en ? "\(lines) lines" : "\(lines) 行")
        }
        if isInWorkspace {
            parts.append(language == .en ? "workspace" : "工作区内")
        }
        return parts.joined(separator: ", ")
    }
}
