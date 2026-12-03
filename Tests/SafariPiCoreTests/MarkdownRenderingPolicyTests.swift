import Foundation
import Testing
@testable import SafariPiCore

struct MarkdownRenderingPolicyTests {
    @Test func complexMarkdownUsesLocalRenderer() {
        for sample in ["| A | B |\n|---|---|\n|1|2|", "$x^2$", "\\(x\\)", "**中文。 **", "1. A\n   - B", "> 引用"] {
            #expect(MarkdownRenderingPolicy.requiresRichRenderer(sample))
        }
        #expect(!MarkdownRenderingPolicy.requiresRichRenderer("一段普通文字。"))
    }
    @Test func screenRelativeDefaultKeepsUsableMinimum() {
        #expect(SidebarSizing.recommendedWidth(screenWidth: 1440) == 420)
        #expect(SidebarSizing.recommendedWidth(screenWidth: 2560) == 474)
        #expect(SidebarSizing.recommendedWidth(screenWidth: 3840) == 710)
        #expect(SidebarSizing.recommendedWidth(screenWidth: .infinity) == 420)
    }
}
