import Testing
@testable import SafariPiCore

struct MarkdownParserTests {
    @Test func parsesHeadingsParagraphsListsQuotesAndCodeFences() {
        let md = """
        # Main Title

        Intro paragraph line 1
        line 2

        > Quoted insight

        - First bullet
        2. Second numbered

        ```swift
        let a = 1
        print(a)
        ```
        """

        let blocks = MarkdownParser.parse(md)
        #expect(blocks.count == 6)
        #expect(blocks[0].kind == .heading(level: 1, text: "Main Title"))
        #expect(blocks[1].kind == .paragraph(text: "Intro paragraph line 1\nline 2"))
        #expect(blocks[2].kind == .blockquote(text: "Quoted insight"))
        #expect(blocks[3].kind == .listItem(marker: "—", text: "First bullet"))
        #expect(blocks[4].kind == .listItem(marker: "2.", text: "Second numbered"))
        #expect(blocks[5].kind == .codeBlock(language: "swift", code: "let a = 1\nprint(a)"))
    }

    @Test func handlesStreamingUnclosedCodeFenceGracefully() {
        let partial = """
        Here is code:

        ```python
        def hello():
            return 42
        """
        let blocks = MarkdownParser.parse(partial)
        #expect(blocks.count == 2)
        #expect(blocks[0].kind == .paragraph(text: "Here is code:"))
        #expect(blocks[1].kind == .codeBlock(language: "python", code: "def hello():\n    return 42"))
    }
}
