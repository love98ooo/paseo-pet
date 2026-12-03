import AppKit
import SwiftUI

final class QuickChatWindow: NSWindow, NSTextFieldDelegate {
    private struct Target: Equatable { let id: String; let title: String }
    private let input = NSTextField()
    private let targetPicker = NSPopUpButton()
    private let sendButton = NSButton(title: "Send", target: nil, action: nil)
    private let feedback = NSTextField(labelWithString: "")
    private let onSubmit: @MainActor (String, String) async throws -> Void
    private weak var anchorWindow: PetWindow?
    private var targets: [Target] = []
    private var connected = false
    private var connectionMessage = "Connecting to Paseo…"
    private var submissionError: String?
    private var isSubmitting = false
    private var submissionGeneration = 0
    var onCaretPointChange: ((CGPoint?) -> Void)?
    var onShow: (() -> Void)?

    init(anchorWindow: PetWindow, onSubmit: @escaping @MainActor (String, String) async throws -> Void) {
        self.anchorWindow = anchorWindow
        self.onSubmit = onSubmit
        let frame = NSRect(x: 0, y: 0, width: CodexPetStyle.cardWidth, height: 108)
        super.init(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        hasShadow = false

        let container = NSHostingView(rootView: QuickChatBackground())
        container.frame = frame
        targetPicker.frame = NSRect(x: 12, y: 76, width: 306, height: 22)
        targetPicker.font = .systemFont(ofSize: 12)
        targetPicker.target = self
        targetPicker.action = #selector(targetChanged)
        targetPicker.setAccessibilityLabel("Conversation")
        targetPicker.addItem(withTitle: "Choose a conversation")
        container.addSubview(targetPicker)

        input.frame = NSRect(x: 16, y: 44, width: 244, height: 24)
        input.placeholderString = "Message this conversation"
        input.font = .systemFont(ofSize: 13)
        input.textColor = .labelColor
        input.backgroundColor = .clear
        input.isBordered = false
        input.focusRingType = .default
        input.delegate = self
        input.setAccessibilityLabel("Message")
        container.addSubview(input)

        sendButton.frame = NSRect(x: 264, y: 42, width: 54, height: 28)
        sendButton.bezelStyle = .rounded
        sendButton.target = self
        sendButton.action = #selector(submit)
        container.addSubview(sendButton)
        feedback.frame = NSRect(x: 16, y: 12, width: 298, height: 24)
        feedback.font = .systemFont(ofSize: 11)
        feedback.lineBreakMode = .byTruncatingTail
        feedback.maximumNumberOfLines = 2
        container.addSubview(feedback)
        contentView = container
        updateControls()
        NotificationCenter.default.addObserver(self, selector: #selector(selectionChanged(_:)), name: NSTextView.didChangeSelectionNotification, object: nil)
    }

    func updateSessions(_ sessions: [SessionNotification]) {
        let next = sessions.map { Target(id: $0.agentId, title: $0.title) }
        guard next != targets else { return }
        let selected = targetPicker.selectedItem?.representedObject as? String
        targets = next
        targetPicker.removeAllItems()
        targetPicker.addItem(withTitle: "Choose a conversation")
        for target in targets {
            let item = NSMenuItem(title: target.title, action: nil, keyEquivalent: "")
            item.representedObject = target.id
            targetPicker.menu?.addItem(item)
        }
        if let selected, let index = targets.firstIndex(where: { $0.id == selected }) {
            targetPicker.selectItem(at: index + 1)
        } else if input.stringValue.isEmpty && !targets.isEmpty {
            targetPicker.selectItem(at: 1)
        } else {
            // A draft must not silently move to a different conversation when its target disappears.
            targetPicker.selectItem(at: 0)
        }
        updateControls()
    }

    func setConnectionState(_ state: DaemonConnectionState) {
        connected = state == .connected
        switch state {
        case .connected: connectionMessage = ""
        case .connecting: connectionMessage = "Connecting to Paseo…"
        case .disconnected: connectionMessage = "Not connected to Paseo"
        case .failed(let message): connectionMessage = message
        }
        updateControls()
    }

    func toggle() { isVisible ? hide() : show() }
    func show() {
        onShow?()
        reposition()
        NSApp.activate(ignoringOtherApps: true)
        makeKeyAndOrderFront(nil)
        makeFirstResponder(input)
        reportCaret()
    }
    func hide(clearDraft: Bool = true) {
        submissionGeneration += 1
        isSubmitting = false
        orderOut(nil)
        if clearDraft { input.stringValue = ""; submissionError = nil }
        updateControls()
        onCaretPointChange?(nil)
    }
    override var canBecomeKey: Bool { true }
    override func becomeKey() { super.becomeKey(); reportCaret() }
    override func resignKey() { super.resignKey(); onCaretPointChange?(nil) }
    func controlTextDidBeginEditing(_ notification: Notification) { reportCaret() }
    func controlTextDidChange(_ notification: Notification) { submissionError = nil; updateControls(); reportCaret() }
    func controlTextDidEndEditing(_ notification: Notification) { onCaretPointChange?(nil) }
    @objc private func targetChanged() { submissionError = nil; updateControls() }
    @objc private func selectionChanged(_ notification: Notification) {
        guard let editor = input.currentEditor(), notification.object as? NSTextView === editor else { return }
        reportCaret()
    }
    private func reportCaret() {
        guard isVisible, isKeyWindow, let editor = input.currentEditor() as? NSTextView else { onCaretPointChange?(nil); return }
        let rect = editor.firstRect(forCharacterRange: NSRange(location: editor.selectedRange().location, length: 0), actualRange: nil)
        onCaretPointChange?(CGPoint(x: rect.midX, y: rect.midY))
    }
    private func updateControls() {
        let hasTarget = targetPicker.selectedItem?.representedObject as? String != nil
        input.isEnabled = !isSubmitting
        targetPicker.isEnabled = !isSubmitting && !targets.isEmpty
        sendButton.isEnabled = connected && hasTarget && !isSubmitting && !input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        feedback.stringValue = submissionError ?? (isSubmitting ? "Sending…" : !connected ? connectionMessage : !hasTarget ? "Choose a conversation before sending" : "Return to send · Esc to close")
        feedback.textColor = submissionError == nil ? .secondaryLabelColor : .systemRed
        feedback.toolTip = feedback.stringValue
    }
    @objc private func submit() {
        guard !isSubmitting, connected, let agentId = targetPicker.selectedItem?.representedObject as? String else { updateControls(); return }
        let text = input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        isSubmitting = true
        submissionError = nil
        submissionGeneration += 1
        let generation = submissionGeneration
        updateControls()
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await onSubmit(agentId, text)
                guard generation == submissionGeneration else { return }
                hide()
            } catch {
                guard generation == submissionGeneration else { return }
                isSubmitting = false
                submissionError = error.localizedDescription
                updateControls()
                makeFirstResponder(input)
                reportCaret()
            }
        }
    }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(insertNewline(_:)) {
            guard !textView.hasMarkedText() else { return false }
            submit()
            return true
        }
        if selector == #selector(cancelOperation(_:)) { hide(); return true }
        return false
    }
    func reposition() {
        guard let anchor = anchorWindow else { return }
        var x = anchor.frame.midX - frame.width / 2
        var y = anchor.frame.minY - frame.height - 6
        if let screen = anchor.screen ?? NSScreen.main {
            let area = screen.visibleFrame.insetBy(dx: 8, dy: 8)
            if y < area.minY { y = anchor.frame.maxY + 6 }
            x = min(max(x, area.minX), area.maxX - frame.width)
            y = min(max(y, area.minY), area.maxY - frame.height)
        }
        setFrameOrigin(NSPoint(x: x, y: y))
        if isVisible { reportCaret() }
    }
}

private struct QuickChatBackground: View {
    @Environment(\.colorScheme) private var colorScheme
    var body: some View {
        Color.clear.codexGlass(in: RoundedRectangle(cornerRadius: 20, style: .circular), isDark: colorScheme == .dark)
    }
}
