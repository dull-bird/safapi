import AppKit
import SafariPiCore
import SwiftUI

enum ComposerSubmitMode {
    case `default`
    case steer
}

final class ComposerNSTextView: NSTextView {
    var onSubmit: ((ComposerSubmitMode) -> Void)?

    override func keyDown(with event: NSEvent) {
        // Never intercept Return while a Chinese/Japanese/Korean IME has an active marked-text session.
        if hasMarkedText() {
            super.keyDown(with: event)
            return
        }

        if event.keyCode == 36 || event.keyCode == 76 {
            let flags = event.modifierFlags.intersection([.shift, .option, .command, .control])
            if flags.contains(.shift) {
                insertNewline(nil)
                return
            }
            if flags.contains(.option) {
                onSubmit?(.steer)
                return
            }
            if flags.isEmpty || flags == .command {
                onSubmit?(.default)
                return
            }
        }

        super.keyDown(with: event)
    }
}

struct ChatComposerTextView: NSViewRepresentable {
    @Environment(\.chatFontSize) private var fontSize
    @Environment(\.interfaceFontFamily) private var fontFamily
    @Binding var text: String
    @Binding var measuredHeight: CGFloat
    var focusNonce: UUID = UUID()
    let placeholder: String
    let onSubmit: (ComposerSubmitMode) -> Void

    private let minHeight: CGFloat = 32
    private let maxHeight: CGFloat = 112

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = false

        let textView = ComposerNSTextView()
        textView.delegate = context.coordinator
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.drawsBackground = false
        textView.font = SafaPiFont.nsFont(size: fontSize, family: fontFamily)
        textView.textColor = NSColor.labelColor
        textView.insertionPointColor = NSColor.labelColor
        textView.textContainerInset = NSSize(width: 4, height: 6)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(width: 240, height: CGFloat.greatestFiniteMagnitude)
        textView.onSubmit = { mode in
            context.coordinator.parent.onSubmit(mode)
        }

        scrollView.documentView = textView
        context.coordinator.textView = textView

        DispatchQueue.main.async {
            context.coordinator.recalculateHeight()
        }
        return scrollView
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = context.coordinator.textView else { return }
        textView.onSubmit = { mode in
            context.coordinator.parent.onSubmit(mode)
        }

        let wantedFont = SafaPiFont.nsFont(size: fontSize, family: fontFamily)
        if textView.font != wantedFont {
            textView.font = wantedFont
            context.coordinator.recalculateHeight()
        }
        if textView.string != text && !textView.hasMarkedText() {
            textView.string = text
            context.coordinator.recalculateHeight()
        }
        if context.coordinator.lastFocusNonce != focusNonce {
            context.coordinator.lastFocusNonce = focusNonce
            DispatchQueue.main.async {
                textView.window?.makeFirstResponder(textView)
            }
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: ChatComposerTextView
        weak var textView: ComposerNSTextView?
        var lastFocusNonce: UUID

        init(_ parent: ChatComposerTextView) {
            self.parent = parent
            self.lastFocusNonce = parent.focusNonce
        }

        func textDidChange(_ notification: Notification) {
            guard let textView else { return }
            if !textView.hasMarkedText() {
                parent.text = textView.string
            }
            recalculateHeight()
        }

        func recalculateHeight() {
            guard let textView,
                  let layoutManager = textView.layoutManager,
                  let container = textView.textContainer else {
                return
            }
            layoutManager.ensureLayout(for: container)
            let usedRect = layoutManager.usedRect(for: container)
            let rawHeight = usedRect.height + textView.textContainerInset.height * 2 + 2
            let clamped = min(max(ceil(rawHeight), parent.minHeight), parent.maxHeight)
            if abs(parent.measuredHeight - clamped) > 0.5 {
                parent.measuredHeight = clamped
            }
        }
    }
}

struct ChatComposerField: View {
    @Environment(\.chatFontSize) private var fontSize
    @Environment(\.interfaceFontFamily) private var fontFamily
    @Binding var text: String
    var focusNonce: UUID = UUID()
    let placeholder: String
    let onSubmit: (ComposerSubmitMode) -> Void

    @State private var measuredHeight: CGFloat = 32

    var body: some View {
        ZStack(alignment: .topLeading) {
            if text.isEmpty {
                Text(placeholder)
                    .font(SafaPiFont.body(size: fontSize, family: fontFamily))
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .allowsHitTesting(false)
            }
            ChatComposerTextView(
                text: $text,
                measuredHeight: $measuredHeight,
                focusNonce: focusNonce,
                placeholder: placeholder,
                onSubmit: onSubmit
            )
            .frame(height: measuredHeight)
        }
        .padding(.horizontal, 3)
    }
}
