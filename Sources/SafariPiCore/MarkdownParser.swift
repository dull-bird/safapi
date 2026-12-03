import Foundation

public struct MarkdownBlock: Identifiable, Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case heading(level: Int, text: String)
        case codeBlock(language: String, code: String)
        case blockquote(text: String)
        case listItem(marker: String, text: String)
        case paragraph(text: String)
    }

    public let id: Int
    public let kind: Kind

    public init(id: Int, kind: Kind) {
        self.id = id
        self.kind = kind
    }
}

/// Lightweight native Markdown block parser for SwiftUI rendering (handles streaming unclosed code fences cleanly).
public enum MarkdownParser {
    public static func parse(_ input: String) -> [MarkdownBlock] {
        let normalized = input
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)

        var blocks: [MarkdownBlock] = []
        var nextId = 0

        func emit(_ kind: MarkdownBlock.Kind) {
            blocks.append(MarkdownBlock(id: nextId, kind: kind))
            nextId += 1
        }

        var paragraphBuffer: [String] = []
        var quoteBuffer: [String] = []
        var inCodeFence = false
        var codeFenceMarker = ""
        var codeLanguage = ""
        var codeLines: [String] = []

        func flushParagraph() {
            guard !paragraphBuffer.isEmpty else { return }
            let text = paragraphBuffer.joined(separator: "\n").trimmingCharacters(in: .newlines)
            paragraphBuffer.removeAll()
            if !text.isEmpty {
                emit(.paragraph(text: text))
            }
        }

        func flushQuote() {
            guard !quoteBuffer.isEmpty else { return }
            let text = quoteBuffer.joined(separator: "\n").trimmingCharacters(in: .newlines)
            quoteBuffer.removeAll()
            if !text.isEmpty {
                emit(.blockquote(text: text))
            }
        }

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if inCodeFence {
                if trimmed.hasPrefix(codeFenceMarker) && trimmed.dropFirst(codeFenceMarker.count).trimmingCharacters(in: .whitespaces).isEmpty {
                    emit(.codeBlock(language: codeLanguage, code: codeLines.joined(separator: "\n")))
                    inCodeFence = false
                    codeFenceMarker = ""
                    codeLanguage = ""
                    codeLines.removeAll()
                } else {
                    codeLines.append(line)
                }
                continue
            }

            if let (marker, lang) = parseCodeFenceOpener(trimmed) {
                flushParagraph()
                flushQuote()
                inCodeFence = true
                codeFenceMarker = marker
                codeLanguage = lang
                codeLines.removeAll()
                continue
            }

            if trimmed.isEmpty {
                flushParagraph()
                flushQuote()
                continue
            }

            if let (level, title) = parseHeading(trimmed) {
                flushParagraph()
                flushQuote()
                emit(.heading(level: level, text: title))
                continue
            }

            if trimmed.hasPrefix(">") {
                flushParagraph()
                let content = trimmed.dropFirst().trimmingCharacters(in: .whitespaces)
                quoteBuffer.append(content)
                continue
            } else {
                flushQuote()
            }

            if let (marker, itemText) = parseListItem(line) {
                flushParagraph()
                emit(.listItem(marker: marker, text: itemText))
                continue
            }

            paragraphBuffer.append(line)
        }

        if inCodeFence {
            emit(.codeBlock(language: codeLanguage, code: codeLines.joined(separator: "\n")))
        }
        flushParagraph()
        flushQuote()

        return blocks
    }

    private static func parseCodeFenceOpener(_ trimmed: String) -> (marker: String, language: String)? {
        for char: Character in ["`", "~"] {
            var count = 0
            for ch in trimmed {
                if ch == char { count += 1 } else { break }
            }
            if count >= 3 {
                let marker = String(repeating: char, count: count)
                let rest = String(trimmed.dropFirst(count)).trimmingCharacters(in: .whitespaces)
                return (marker, rest)
            }
        }
        return nil
    }

    private static func parseHeading(_ trimmed: String) -> (level: Int, text: String)? {
        var level = 0
        for ch in trimmed {
            if ch == "#" { level += 1 } else { break }
        }
        guard (1...6).contains(level), trimmed.count > level else { return nil }
        let idx = trimmed.index(trimmed.startIndex, offsetBy: level)
        guard trimmed[idx] == " " else { return nil }
        let text = String(trimmed[trimmed.index(after: idx)...]).trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return nil }
        return (level, text)
    }

    private static func parseListItem(_ line: String) -> (marker: String, text: String)? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        for prefix in ["- ", "* ", "+ "] {
            if trimmed.hasPrefix(prefix) {
                return ("—", String(trimmed.dropFirst(prefix.count)))
            }
        }
        if let dotIdx = trimmed.firstIndex(of: ".") {
            let numPart = trimmed[..<dotIdx]
            if !numPart.isEmpty && numPart.allSatisfy(\.isNumber) {
                let afterDot = trimmed.index(after: dotIdx)
                if afterDot < trimmed.endIndex && trimmed[afterDot] == " " {
                    let rest = String(trimmed[trimmed.index(after: afterDot)...])
                    return ("\(numPart).", rest)
                }
            }
        }
        return nil
    }
}
