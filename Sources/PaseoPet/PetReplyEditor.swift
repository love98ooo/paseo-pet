import AppKit
import SwiftUI

struct PetReplyEditor: NSViewRepresentable {
    let title: String
    let draft: String
    let isCurrent: () -> Bool
    let onDraft: (String) -> Void
    let onHeight: (CGFloat) -> Void
    let onCaret: (CGPoint?) -> Void
    let onSubmit: () -> Void
    let onClose: () -> Void

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        let editor = PetReplyTextView(frame: CGRect(x: 0, y: 0, width: 1, height: 20))
        editor.string = draft
        editor.isRichText = false
        editor.importsGraphics = false
        editor.allowsUndo = true
        editor.isHorizontallyResizable = false
        editor.isVerticallyResizable = true
        editor.maxSize = CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        editor.autoresizingMask = [.width]
        editor.textContainer?.containerSize = CGSize(width: 1, height: CGFloat.greatestFiniteMagnitude)
        editor.textContainer?.widthTracksTextView = true
        editor.textContainer?.heightTracksTextView = false
        editor.textContainer?.lineFragmentPadding = 0
        editor.textContainerInset = .zero
        editor.font = .systemFont(ofSize: 13)
        editor.textColor = .labelColor
        editor.insertionPointColor = .labelColor
        editor.drawsBackground = false
        editor.delegate = editor
        scroll.documentView = editor
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(editor, selector: #selector(PetReplyTextView.viewportChanged(_:)),
            name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        updateNSView(scroll, context: context)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let editor = scroll.documentView as? PetReplyTextView else { return }
        editor.setAccessibilityLabel("Follow up on \(title)")
        editor.isCurrent = isCurrent
        editor.onDraft = onDraft
        editor.onHeight = onHeight
        editor.onCaret = onCaret
        editor.onSubmit = onSubmit
        editor.onClose = onClose
    }
}

@MainActor
final class PetReplyTextView: NSTextView, NSTextViewDelegate {
    var isCurrent: () -> Bool = { false }
    var onDraft: ((String) -> Void)?
    var onHeight: ((CGFloat) -> Void)?
    var onCaret: ((CGPoint?) -> Void)?
    var onSubmit: (() -> Void)?
    var onClose: (() -> Void)?
    private var updateScheduled = false
    private var reportedHeight: CGFloat = 0

    override var needsPanelToBecomeKey: Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window else { return }
        DispatchQueue.main.async { [weak self, weak window] in
            guard let self, let window, self.window === window, isCurrent() else { return }
            if let scroll = enclosingScrollView { scroll.scrollToVisible(scroll.bounds) }
            window.makeFirstResponder(self)
            scheduleUpdate()
        }
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        scheduleUpdate()
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if string.isEmpty && !hasMarkedText() {
            ("Follow up" as NSString).draw(at: textContainerOrigin, withAttributes: [
                .font: font ?? .systemFont(ofSize: 13), .foregroundColor: NSColor.secondaryLabelColor
            ])
        }
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            onClose?()
        } else if (event.keyCode == 36 || event.keyCode == 76), !hasMarkedText() {
            if event.modifierFlags.contains(.shift) {
                insertText("\n", replacementRange: selectedRange())
            } else {
                onDraft?(string)
                onSubmit?()
            }
        } else {
            super.keyDown(with: event)
        }
    }

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { scheduleUpdate() }
        return accepted
    }

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned { onCaret?(nil) }
        return resigned
    }

    func textDidChange(_ notification: Notification) {
        needsDisplay = true
        onDraft?(string)
        scheduleUpdate()
    }

    func textViewDidChangeSelection(_ notification: Notification) { scheduleUpdate() }
    @objc func viewportChanged(_ notification: Notification) { scheduleUpdate() }

    func reportCaret() {
        guard window?.isKeyWindow == true, window?.firstResponder === self, isCurrent() else { return }
        let range = selectedRange()
        guard range.location != NSNotFound else { return }
        let rect = firstRect(forCharacterRange: NSRange(location: NSMaxRange(range), length: 0), actualRange: nil)
        onCaret?(rect.isEmpty && rect.origin == .zero ? nil : CGPoint(x: rect.midX, y: rect.midY))
    }

    private func scheduleUpdate() {
        guard !updateScheduled else { return }
        updateScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            updateScheduled = false
            guard isCurrent(), bounds.width > 1, let layoutManager, let textContainer else { return }
            layoutManager.ensureLayout(for: textContainer)
            let contentHeight = max(layoutManager.usedRect(for: textContainer).maxY,
                                    layoutManager.extraLineFragmentRect.maxY)
            let height = max(20, min(80, ceil(contentHeight)))
            if height != reportedHeight {
                reportedHeight = height
                onHeight?(height)
            }
            reportCaret()
        }
    }
}
