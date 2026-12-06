import AppKit
import SafariPiCore
import SwiftUI

private struct ChatFontSizeKey: EnvironmentKey { static let defaultValue: CGFloat = 14 }
extension EnvironmentValues {
    var chatFontSize: CGFloat { get { self[ChatFontSizeKey.self] } set { self[ChatFontSizeKey.self] = newValue } }
}

struct MarkdownContentView: View {
    @Environment(\.chatFontSize) private var fontSize
    let text: String

    var body: some View {
        if MarkdownRenderingPolicy.requiresRichRenderer(text) {
            RichMarkdownView(source: text, fontSize: fontSize)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            let blocks = MarkdownParser.parse(text)
            VStack(alignment: .leading, spacing: 6) {
                ForEach(blocks) { block in blockView(block) }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private func blockView(_ block: MarkdownBlock) -> some View {
        switch block.kind {
        case .heading(let level, let content):
            inlineMarkdownText(content)
                .font(headingFont(for: level))
                .fontWeight(.semibold)
                .textSelection(.enabled)
                .padding(.top, 2)

        case .codeBlock(let language, let code):
            CodeFenceBlockView(language: language, code: code)

        case .blockquote(let content):
            HStack(alignment: .top, spacing: 8) {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(Color.secondary.opacity(0.45))
                    .frame(width: 3)
                inlineMarkdownText(content)
                    .font(.system(size: fontSize))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            .padding(.vertical, 2)

        case .listItem(let marker, let content):
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(marker)
                    .font(.system(size: fontSize))
                    .foregroundStyle(.secondary)
                inlineMarkdownText(content)
                    .font(.system(size: fontSize))
                    .textSelection(.enabled)
            }

        case .paragraph(let content):
            inlineMarkdownText(content)
                .font(.system(size: fontSize))
                .textSelection(.enabled)
        }
    }

    private func headingFont(for level: Int) -> Font {
        switch level {
        case 1: return .system(size: fontSize + 6)
        case 2: return .system(size: fontSize + 3)
        default: return .system(size: fontSize + 1)
        }
    }

    @ViewBuilder
    private func inlineMarkdownText(_ raw: String) -> some View {
        if let attributed = try? AttributedString(
            markdown: raw,
            options: AttributedString.MarkdownParsingOptions(
                interpretedSyntax: .inlineOnlyPreservingWhitespace
            )
        ) {
            Text(attributed)
        } else {
            Text(verbatim: raw)
        }
    }
}

private struct CodeFenceBlockView: View {
    @Environment(\.chatFontSize) private var fontSize
    let language: String
    let code: String

    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(language.isEmpty ? "code" : language)
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(code, forType: .string)
                    copied = true
                    Task {
                        try? await Task.sleep(for: .seconds(1.4))
                        copied = false
                    }
                } label: {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc")
                        .font(.caption2)
                        .foregroundStyle(copied ? .green : .secondary)
                }
                .buttonStyle(.plain)
                .help(L10n.t("复制代码", "Copy code", L10n.resolved()))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(Color.secondary.opacity(0.1))

            ScrollView(.horizontal, showsIndicators: true) {
                Text(verbatim: code)
                    .font(.system(size: max(10, fontSize - 1), design: .monospaced))
                    .textSelection(.enabled)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(Color(nsColor: .textBackgroundColor).opacity(0.65))
        .clipShape(RoundedRectangle(cornerRadius: 7))
        .overlay(
            RoundedRectangle(cornerRadius: 7)
                .stroke(Color.secondary.opacity(0.18), lineWidth: 1)
        )
    }
}
