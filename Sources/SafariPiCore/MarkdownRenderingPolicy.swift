import Foundation

public enum MarkdownRenderingPolicy {
    /// Native text stays cheap. Structured content uses the shared local web renderer.
    public static func requiresRichRenderer(_ source: String) -> Bool {
        if source.contains("$") || source.contains("\\(") || source.contains("\\[") || source.contains("|") || source.contains("**") || source.contains("~~") { return true }
        return source.range(of: #"(?m)^(?:\s{2,}(?:[-+*]|\d+[.)])\s|\s*>|\s*[-+*]\s+\[[ xX]\])"#, options: .regularExpression) != nil
    }
}
