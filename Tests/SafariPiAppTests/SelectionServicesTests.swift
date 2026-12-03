import AppKit
import Foundation
import Testing
@testable import SafariPiApp
import SafariPiCore

@MainActor struct SelectionServicesTests {
    @Test func servicesProviderDeliversBoundedSelectionAndRejectsEmptyPasteboard() async throws {
        var received: [String] = []
        let provider = SafaPiServicesProvider { text in
            received.append(text)
        }
        let emptyBoard = NSPasteboard.withUniqueName()
        defer { emptyBoard.releaseGlobally() }
        var emptyError: NSString?
        provider.addSelectionToChat(emptyBoard, userData: nil, error: &emptyError)
        #expect(emptyError != nil && received.isEmpty)

        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let huge = "  " + String(repeating: "选", count: 9_000) + "  "
        board.setString(huge, forType: .string)
        var validError: NSString?
        provider.addSelectionToChat(board, userData: nil, error: &validError)
        #expect(validError == nil)
        for _ in 0..<20 {
            if !received.isEmpty { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(received.count == 1)
        #expect(received[0].count == 8_000)
    }

    @Test func presentationStagesAndDeduplicatesWebSelection() throws {
        let presentation = CompanionPresentation()
        let first = try #require(SafariContextAttachment.normalizedWebSelection(text: "Airfoil lift explanation", title: "NASA", url: "https://grc.nasa.gov/lift"))
        let same = try #require(SafariContextAttachment.normalizedWebSelection(text: "Airfoil lift explanation", title: "NASA", url: "https://grc.nasa.gov/lift"))
        let other = try #require(SafariContextAttachment.normalizedWebSelection(text: "Another quote", title: "NASA", url: "https://grc.nasa.gov/lift"))
        presentation.stage(first)
        presentation.stage(same)
        presentation.stage(other)
        #expect(presentation.stagedAttachments.count == 2)
    }
}
