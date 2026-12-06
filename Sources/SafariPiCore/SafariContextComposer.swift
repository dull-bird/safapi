import CryptoKit
import Foundation

public struct SafariPageContent: Equatable, Codable, Sendable {
    public let tabId: String
    public let windowId: Int
    public let tabIndex: Int
    public let title: String
    public let url: String
    public let selectionText: String
    public let excerptText: String
    public let originalCharCount: Int
    public let truncated: Bool
    public let capturedAt: Date

    public init(
        tabId: String,
        windowId: Int,
        tabIndex: Int,
        title: String,
        url: String,
        selectionText: String,
        excerptText: String,
        originalCharCount: Int,
        truncated: Bool,
        capturedAt: Date = Date()
    ) {
        self.tabId = tabId
        self.windowId = windowId
        self.tabIndex = tabIndex
        self.title = title
        self.url = url
        self.selectionText = selectionText
        self.excerptText = excerptText
        self.originalCharCount = originalCharCount
        self.truncated = truncated
        self.capturedAt = capturedAt
    }
}

public enum SafariContextAttachment: Identifiable, Equatable, Sendable {
    case tabMetadata(SafariTabMetadata)
    case pageContent(SafariPageContent)
    case workspaceTabs([SafariTabMetadata])
    case chatQuote(role: String, text: String)
    case webSelection(title: String, url: String, text: String)
    case localFile(LocalFileAttachment)

    public static func normalizedWebSelection(text: String, title: String = "", url: String = "") -> SafariContextAttachment? {
        let normalized = SafariPageContentParser.normalizeText(text)
        guard !normalized.isEmpty else { return nil }
        let boundedText = String(normalized.prefix(8_000))
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanURL = url.trimmingCharacters(in: .whitespacesAndNewlines)
        return .webSelection(title: String(cleanTitle.prefix(240)), url: String(cleanURL.prefix(2048)), text: boundedText)
    }

    public var id: String {
        switch self {
        case .tabMetadata(let tab):
            return "meta:\(tab.id)"
        case .pageContent(let page):
            return "body:\(page.tabId)"
        case .workspaceTabs(let tabs):
            return "tabs:\(tabs.count):\(tabs.first?.id ?? "empty")"
        case .chatQuote(let role, let text):
            return "quote:\(role):\(text.hashValue)"
        case .webSelection(_, let url, let text):
            let digest = SHA256.hash(data: Data((url + "\n" + text).utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
            return "sel:\(digest)"
        case .localFile(let file):
            return "file:\(file.id)"
        }
    }

    public var summary: ChatAttachmentSummary {
        summary(for: .zh)
    }

    public func summary(for language: ResolvedAppLanguage) -> ChatAttachmentSummary {
        switch self {
        case .tabMetadata(let tab):
            return ChatAttachmentSummary(
                id: id,
                label: language == .en ? "Link: \(Self.shortLabel(tab.title, language: .en))" : "链接：\(Self.shortLabel(tab.title, language: .zh))",
                detail: tab.url,
                kind: .tabLink
            )
        case .pageContent(let page):
            let selNote: String
            if language == .en {
                selNote = page.selectionText.isEmpty ? "" : "with selection, "
                return ChatAttachmentSummary(
                    id: id,
                    label: "Page: \(Self.shortLabel(page.title, language: .en))",
                    detail: "\(selNote)\(page.excerptText.count) chars",
                    kind: .pageBody
                )
            }
            selNote = page.selectionText.isEmpty ? "" : "含选中文本，"
            return ChatAttachmentSummary(
                id: id,
                label: "正文：\(Self.shortLabel(page.title, language: .zh))",
                detail: "\(selNote)\(page.excerptText.count) 字符",
                kind: .pageBody
            )
        case .workspaceTabs(let tabs):
            return ChatAttachmentSummary(
                id: id,
                label: language == .en ? "All Tabs (\(tabs.count))" : "全部标签（\(tabs.count)）",
                detail: tabs.first(where: { $0.isActive })?.title ?? "",
                kind: .workspaceTabs
            )
        case .chatQuote(let role, let text):
            return ChatAttachmentSummary(
                id: id,
                label: language == .en ? "Quote (\(role)): \(Self.shortLabel(text, language: .en))" : "引用(\(role))：\(Self.shortLabel(text, language: .zh))",
                detail: language == .en ? "\(text.count) chars" : "\(text.count) 字符",
                kind: .tabLink
            )
        case .webSelection(let title, _, let text):
            if language == .en {
                let source = title.isEmpty ? "Web selection" : Self.shortLabel(title, language: .en)
                return ChatAttachmentSummary(
                    id: id,
                    label: "Selection: \(Self.shortLabel(text, language: .en))",
                    detail: "\(source), \(text.count) chars",
                    kind: .pageBody
                )
            }
            let source = title.isEmpty ? "网页选区" : Self.shortLabel(title, language: .zh)
            return ChatAttachmentSummary(
                id: id,
                label: "选区：\(Self.shortLabel(text, language: .zh))",
                detail: "\(source)，\(text.count) 字符",
                kind: .pageBody
            )
        case .localFile(let file):
            let summaryKind: ChatAttachmentSummary.Kind
            let prefix: String
            switch file.kind {
            case .image:
                summaryKind = .image
                prefix = language == .en ? "Image: " : "图片："
            case .video:
                summaryKind = .video
                prefix = language == .en ? "Video: " : "视频："
            case .audio:
                summaryKind = .audio
                prefix = language == .en ? "Audio: " : "音频："
            case .pdf, .document, .file:
                summaryKind = .file
                prefix = language == .en ? "File: " : "文件："
            }
            return ChatAttachmentSummary(
                id: id,
                label: prefix + Self.shortLabel(file.fileName, language: language),
                detail: file.summaryDetail(for: language),
                kind: summaryKind
            )
        }
    }

    private static func shortLabel(_ title: String, language: ResolvedAppLanguage = .zh) -> String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return language == .en ? "(Untitled)" : "(无标题)" }
        if trimmed.count <= 26 { return trimmed }
        return "\(trimmed.prefix(25))…"
    }
}

public extension SafariPageContent {
    func sliced(offset: Int, length: Int) -> (excerpt: String, nextOffset: Int?, totalChars: Int, truncated: Bool) {
        let safeOffset = max(0, min(offset, excerptText.count))
        let safeLength = max(200, min(length, 12_000))
        let startIdx = excerptText.index(excerptText.startIndex, offsetBy: safeOffset)
        let endOffset = min(excerptText.count, safeOffset + safeLength)
        let endIdx = excerptText.index(excerptText.startIndex, offsetBy: endOffset)
        let slice = String(excerptText[startIdx..<endIdx])
        let next = endOffset < excerptText.count ? endOffset : nil
        return (slice, next, excerptText.count, truncated || next != nil)
    }
}

public enum SafariPageContentParser {
    private struct RawPageContent: Decodable {
        let windowId: Int
        let tabIndex: Int
        let title: String
        let url: String
        let selection: String?
        let bodyText: String?
    }

    public static func parseJSON(
        _ data: Data,
        maxChars: Int = 12_000,
        capturedAt: Date = Date()
    ) throws -> SafariPageContent {
        let raw: RawPageContent
        do {
            raw = try JSONDecoder().decode(RawPageContent.self, from: data)
        } catch {
            throw SafariContextError.parseFailed(error.localizedDescription)
        }

        let normalizedSelection = normalizeText(raw.selection ?? "")
        let normalizedBody = normalizeText(raw.bodyText ?? "")
        let safeMax = max(200, maxChars)
        let originalCount = normalizedBody.count
        let truncated = originalCount > safeMax
        let excerpt = truncated ? String(normalizedBody.prefix(safeMax)) : normalizedBody

        return SafariPageContent(
            tabId: "\(raw.windowId):\(raw.tabIndex)",
            windowId: raw.windowId,
            tabIndex: raw.tabIndex,
            title: raw.title.isEmpty ? "(无标题)" : raw.title,
            url: raw.url,
            selectionText: normalizedSelection,
            excerptText: excerpt,
            originalCharCount: originalCount,
            truncated: truncated,
            capturedAt: capturedAt
        )
    }

    public static func normalizeText(_ input: String) -> String {
        let lf = input
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        var lines = lf.split(separator: "\n", omittingEmptySubsequences: false).map {
            $0.trimmingCharacters(in: .whitespaces)
        }
        // Collapse consecutive blank lines to at most one blank line.
        var collapsed: [String] = []
        collapsed.reserveCapacity(lines.count)
        var previousBlank = false
        for line in lines {
            let isBlank = line.isEmpty
            if isBlank && previousBlank {
                continue
            }
            collapsed.append(line)
            previousBlank = isBlank
        }
        lines.removeAll()
        return collapsed.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

public enum SafariContextComposer {
    public static func composePrompt(
        userInput: String,
        attachments: [SafariContextAttachment],
        awarenessHeader: String? = nil
    ) -> String {
        var headerParts: [String] = []
        if let awarenessHeader = awarenessHeader?.trimmingCharacters(in: .whitespacesAndNewlines),
           !awarenessHeader.isEmpty {
            headerParts.append(awarenessHeader)
        }

        if !attachments.isEmpty {
            var safariSections: [String] = []
            var fileSections: [String] = []
            for attachment in attachments {
                switch attachment {
                case .tabMetadata(let tab):
                    safariSections.append("""
                    <tab_metadata>
                    id: \(tab.id)
                    title: \(tab.title)
                    url: \(tab.url)
                    </tab_metadata>
                    """)
                case .pageContent(let page):
                    var parts: [String] = [
                        "id: \(page.tabId)",
                        "title: \(page.title)",
                        "url: \(page.url)"
                    ]
                    if !page.selectionText.isEmpty {
                        parts.append("<selection>\n\(page.selectionText)\n</selection>")
                    }
                    if !page.excerptText.isEmpty {
                        parts.append(
                            "<page_excerpt truncated=\"\(page.truncated ? "true" : "false")\" original_chars=\"\(page.originalCharCount)\">\n\(page.excerptText)\n</page_excerpt>"
                        )
                    }
                    safariSections.append("<page_content>\n\(parts.joined(separator: "\n"))\n</page_content>")
                case .workspaceTabs(let tabs):
                    let lines = tabs.enumerated().map { idx, tab -> String in
                        let marker = tab.isActive ? " [active]" : ""
                        return "\(idx + 1). [\(tab.id)]\(marker) \(tab.title) — \(tab.url)"
                    }
                    safariSections.append("<open_tabs count=\"\(tabs.count)\">\n\(lines.joined(separator: "\n"))\n</open_tabs>")
                case .chatQuote(let role, let text):
                    safariSections.append("<chat_quote role=\"\(role)\">\n\(text)\n</chat_quote>")
                case .webSelection(let title, let url, let text):
                    var meta: [String] = []
                    if !title.isEmpty { meta.append("title: \(title)") }
                    if !url.isEmpty { meta.append("url: \(url)") }
                    meta.append("<text>\n\(text)\n</text>")
                    safariSections.append("<web_selection>\n\(meta.joined(separator: "\n"))\n</web_selection>")
                case .localFile(let file):
                    var lines: [String] = [
                        "name: \(xmlEscaped(file.fileName))",
                        "kind: \(file.kind.rawValue)",
                        "mime: \(xmlEscaped(file.mimeType))",
                        "size_bytes: \(file.byteSize)",
                        "path: \(xmlEscaped(file.stagedPath))",
                        "in_workspace: \(file.isInWorkspace ? "true" : "false")"
                    ]
                    if let w = file.imageWidth, let h = file.imageHeight, w > 0, h > 0 {
                        lines.append("dimensions: \(w)x\(h)")
                    }
                    if let dur = file.formattedDuration() {
                        lines.append("duration: \(dur)")
                    }
                    if let pages = file.pageCount {
                        lines.append("pages: \(pages)")
                    }
                    if let lineCount = file.lineCount {
                        lines.append("lines: \(lineCount)")
                    }
                    if file.kind == .video && !file.previewImagePaths.isEmpty {
                        lines.append("keyframes_attached: \(file.previewImagePaths.count)")
                    }
                    if let preview = file.extractedTextPreview, !preview.isEmpty {
                        lines.append("<text_preview truncated=\"\(file.textTruncated ? "true" : "false")\">\n\(xmlEscaped(preview))\n</text_preview>")
                    }
                    fileSections.append("<attached_file>\n\(lines.joined(separator: "\n"))\n</attached_file>")
                }
            }
            if !safariSections.isEmpty {
                headerParts.append("<safari_context>\n\(safariSections.joined(separator: "\n\n"))\n</safari_context>")
            }
            if !fileSections.isEmpty {
                headerParts.append("<attached_files>\n\(fileSections.joined(separator: "\n\n"))\n</attached_files>")
            }
        }

        guard !headerParts.isEmpty else {
            return userInput
        }

        let prefix = headerParts.joined(separator: "\n\n")
        let trimmedInput = userInput.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedInput.isEmpty {
            return prefix
        }
        return "\(prefix)\n\n\(userInput)"
    }

    private static func xmlEscaped(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }
}
