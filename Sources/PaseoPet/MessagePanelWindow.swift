import AppKit
import SwiftUI

@MainActor
final class MessagePanelWindow: NSPanel {
    typealias Placement = CodexOverlayGeometry.Placement
    enum BadgeCorner: String { case topStart, topEnd, bottomStart, bottomEnd }
    private weak var anchorWindow: PetWindow?
    let panelView: PetMessagePanelView
    private let badgePanel: NSPanel
    private var badgeHostingView: NSHostingView<PetBadgeView>!
    private var expiryItems: [String: DispatchWorkItem] = [:]
    private var permissionThreadsByAgent: [String: Set<String>] = [:]
    private var isPetHidden = false
    private var isDraggingPet = false
    private var badgeDragOrigin: NSPoint?
    private var badgeDragPointerOrigin: NSPoint?
    private var pointerTimer: Timer?
    private var scrollMonitor: Any?
    private var placement: Placement = .above
    private var badgeCorner = BadgeCorner(rawValue: UserDefaults.standard.string(forKey: "notificationBadgeCorner") ?? "") ?? .topEnd
    var onDismissMessage: ((String) -> Void)?
    var onReplyCaretPointChange: ((CGPoint?) -> Void)?
    var onReplyDidOpen: (() -> Void)?
    override var canBecomeKey: Bool { panelView.isReplyVisible }

    init(anchorWindow: PetWindow, petSize: CGSize) {
        self.anchorWindow = anchorWindow
        panelView = PetMessagePanelView(petSize: petSize)
        badgePanel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        Self.configure(self)
        Self.configure(badgePanel)
        contentView = panelView
        badgeHostingView = NSHostingView(rootView: makeBadgeView())
        badgeHostingView.frame = NSRect(x: 0, y: 0, width: 40, height: 40)
        badgePanel.contentView = badgeHostingView
        panelView.onLayoutChanged = { [weak self] in self?.renderLayout() }
        panelView.onReplyEditorChanged = { [weak self] isOpen in self?.updateReplyKeyboard(isOpen: isOpen) }
        panelView.onReplyCaretPointChange = { [weak self] in self?.onReplyCaretPointChange?($0) }
        panelView.onDismissMessage = { [weak self] id in
            guard let self else { return }
            if let onDismissMessage { onDismissMessage(id) } else { clearBubble(threadId: id) }
        }
        let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.updatePointerInteractivity() }
        }
        RunLoop.main.add(timer, forMode: .common)
        pointerTimer = timer
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            let handled = MainActor.assumeIsolated {
                guard let self, event.window === self else { return false }
                return self.panelView.handleScroll(event)
            }
            return handled ? nil : event
        }
    }

    func setBubble(_ bubble: PetBubble, threadId: String, agentId: String? = nil, ttl: TimeInterval? = nil) {
        expiryItems[threadId]?.cancel()
        expiryItems[threadId] = nil
        if threadId.hasPrefix("perm-"), let agentId { permissionThreadsByAgent[agentId, default: []].insert(threadId) }
        panelView.setBubble(bubble, threadId: threadId)
        if let ttl {
            let item = DispatchWorkItem { [weak self] in self?.clearBubble(threadId: threadId) }
            expiryItems[threadId] = item
            DispatchQueue.main.asyncAfter(deadline: .now() + ttl, execute: item)
        }
    }
    func clearBubble(threadId: String) {
        expiryItems.removeValue(forKey: threadId)?.cancel()
        for agentId in Array(permissionThreadsByAgent.keys) {
            permissionThreadsByAgent[agentId]?.remove(threadId)
            if permissionThreadsByAgent[agentId]?.isEmpty == true { permissionThreadsByAgent[agentId] = nil }
        }
        panelView.clearBubble(threadId: threadId)
    }
    func clearAgent(_ agentId: String) {
        clearBubble(threadId: agentId)
        for id in permissionThreadsByAgent.removeValue(forKey: agentId) ?? [] { clearBubble(threadId: id) }
    }
    func clearPermissions(for agentId: String) {
        for id in permissionThreadsByAgent.removeValue(forKey: agentId) ?? [] { clearBubble(threadId: id) }
    }
    func updatePetSize(_ size: CGSize) { renderLayout() }
    func beginPetDrag() { isDraggingPet = true; updatePointerInteractivity() }
    func endPetDrag() { isDraggingPet = false; reposition() }
    func showWithPet() { isPetHidden = false; renderLayout() }
    func hideWithPet() { isPetHidden = true; closeReply(); orderOut(nil); badgePanel.orderOut(nil) }
    func reposition() { renderLayout() }
    func closeReply() { panelView.closeReply() }

    override func becomeKey() {
        super.becomeKey()
        (firstResponder as? PetReplyTextView)?.reportCaret()
    }

    override func resignKey() {
        super.resignKey()
        onReplyCaretPointChange?(nil)
    }

    private func updateReplyKeyboard(isOpen: Bool) {
        if isOpen {
            onReplyDidOpen?()
            guard panelView.isReplyVisible, !isPetHidden else { return }
            becomesKeyOnlyIfNeeded = false
            makeKeyAndOrderFront(nil)
        } else {
            makeFirstResponder(nil)
            becomesKeyOnlyIfNeeded = true
            if isKeyWindow {
                // Ordering out releases a nonactivating panel's key focus without activating Paseo.
                orderOut(nil)
                if panelView.showsMessageCards && !isPetHidden { orderFront(nil) }
            }
        }
    }

    private func renderLayout() {
        guard !isPetHidden, let anchorWindow else { return }
        let pet = anchorWindow.frame
        guard let screen = anchorWindow.screen ?? NSScreen.main else { return }
        let area = CodexOverlayGeometry.visibleArea(bounds: screen.frame, workArea: screen.visibleFrame)
        panelView.setAvailableSize(CGSize(width: CodexOverlayGeometry.trayWidth(area: area),
            height: CodexOverlayGeometry.maximumTrayHeight(pet: pet.size, area: area)))
        if panelView.showsMessageCards {
            let layout = CodexOverlayGeometry.layout(pet: pet, requestedHeight: panelView.contentHeight, area: area, previous: placement)
            placement = layout.placement
            panelView.setIsBelowPet(placement == .below)
            setFrame(layout.tray.insetBy(dx: -CodexPetStyle.shadowOutset, dy: -CodexPetStyle.shadowOutset), display: false)
            orderFront(nil)
            (firstResponder as? PetReplyTextView)?.reportCaret()
        } else { orderOut(nil) }
        if panelView.hasMessages {
            badgeHostingView.rootView = makeBadgeView()
            if badgeDragOrigin == nil { badgePanel.setFrame(Self.badgeFrame(pet: pet, corner: badgeCorner), display: false) }
            badgePanel.orderFront(nil)
        } else { badgePanel.orderOut(nil) }
        updatePointerInteractivity()
    }

    private func updatePointerInteractivity() {
        let point = NSEvent.mouseLocation
        ignoresMouseEvents = isDraggingPet || !panelView.containsInteractivePoint(NSPoint(x: point.x - frame.minX, y: point.y - frame.minY))
        let badgeCenter = NSPoint(x: badgePanel.frame.midX, y: badgePanel.frame.midY)
        badgePanel.ignoresMouseEvents = isDraggingPet || (badgeDragOrigin == nil && hypot(point.x - badgeCenter.x, point.y - badgeCenter.y) > 12)
    }

    private func makeBadgeView() -> PetBadgeView {
        PetBadgeView(mode: panelView.mode, count: panelView.activeMessageCount,
                     indicator: panelView.highestIndicator, pointsUp: placement == .below,
                     onToggle: { [weak self] in self?.panelView.advanceStackModeFromInteractionButton() },
                     onDrag: { [weak self] translation in
                         guard let self else { return }
                         let pointer = NSEvent.mouseLocation
                         if badgeDragOrigin == nil {
                             badgeDragOrigin = badgePanel.frame.origin
                             badgeDragPointerOrigin = NSPoint(x: pointer.x - translation.width, y: pointer.y + translation.height)
                         }
                         if let origin = badgeDragOrigin, let start = badgeDragPointerOrigin {
                             badgePanel.setFrameOrigin(NSPoint(x: origin.x + pointer.x - start.x, y: origin.y + pointer.y - start.y))
                         }
                     }, onDrop: { [weak self] in
                         guard let self, let pet = anchorWindow?.frame else { return }
                         let point = NSEvent.mouseLocation
                         let top = point.y > pet.midY
                         let end = point.x >= pet.midX
                         badgeCorner = top ? (end ? .topEnd : .topStart) : (end ? .bottomEnd : .bottomStart)
                         UserDefaults.standard.set(badgeCorner.rawValue, forKey: "notificationBadgeCorner")
                         badgeDragOrigin = nil
                         badgeDragPointerOrigin = nil
                         renderLayout()
                     })
    }

    static func badgeFrame(pet: NSRect, corner: BadgeCorner) -> NSRect {
        let right = corner == .topEnd || corner == .bottomEnd
        let top = corner == .topEnd || corner == .topStart
        // The visible badge is 24 pt; 8 pt on each edge is reserved for its glass shadow.
        return NSRect(x: (right ? pet.maxX - 24 - (corner == .bottomEnd ? 28 : 0) : pet.minX) - 8,
                      y: (top ? pet.maxY - 24 : pet.minY) - 8, width: 40, height: 40)
    }
    private static func configure(_ panel: NSPanel) {
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
    }
}

private struct BadgePressStyle: ButtonStyle {
    let overlay: Color
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.overlay { Circle().fill(configuration.isPressed ? overlay : .clear) }
    }
}

private struct PetBadgeView: View {
    let mode: MessageStackMode
    let count: Int
    let indicator: PetBubbleIndicator
    let pointsUp: Bool
    let onToggle: () -> Void
    let onDrag: (CGSize) -> Void
    let onDrop: () -> Void
    @Environment(\.colorScheme) private var colorScheme
    @State private var dragging = false
    private var palette: CodexPalette { CodexPalette(isDark: colorScheme == .dark) }
    private var foreground: Color {
        mode != .collapsed || indicator == .working || indicator == .none ? palette.foreground : palette.surfaceSecondary
    }
    var body: some View {
        Button { if !dragging { onToggle() } } label: {
            Group {
                if mode == .collapsed {
                    Text("\(count)").font(.system(size: 12, weight: .medium)).monospacedDigit()
                } else {
                    CodexIcon(glyph: .badgeChevron, size: 18).rotationEffect(.degrees(pointsUp ? 180 : 0))
                }
            }
            .frame(width: 24, height: 24)
            .contentShape(Circle())
        }
        .buttonStyle(BadgePressStyle(overlay: palette.foreground.opacity(colorScheme == .dark ? 0.15 : 0.12)))
        .foregroundStyle(foreground)
        .codexGlass(in: Circle(), isDark: colorScheme == .dark,
                    fill: mode == .collapsed ? palette.badgeBackground(for: indicator) : nil)
        .padding(8)
        .highPriorityGesture(DragGesture(minimumDistance: 4, coordinateSpace: .global)
            .onChanged {
                guard dragging || abs($0.translation.width) >= 4 || abs($0.translation.height) >= 4 else { return }
                dragging = true
                onDrag($0.translation)
            }
            .onEnded { _ in
                if dragging { onDrop() } else { onToggle() }
                DispatchQueue.main.async { dragging = false }
            })
        .accessibilityLabel(mode == .collapsed ? "Show activity, \(count) items" : mode == .expanded ? "Stack activity" : "Hide activity")
    }
}
