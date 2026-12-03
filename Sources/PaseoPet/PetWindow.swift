import AppKit

final class PetWindow: NSPanel {
    let spriteView: SpriteView
    var onDragStart: (() -> Void)?
    var onDragDelta: ((CGFloat) -> Void)?
    var onDragEnd: (() -> Void)?
    var onClick: (() -> Void)?
    var onRightClick: ((NSPoint) -> Void)?
    private var dragState = PetDragState()
    private var mouseUpMonitors: [Any] = []
    private var snapTimer: Timer?
    private var snapMotion: PetSnapMotion?
    private var lastSnapTime: TimeInterval = 0

    init(petSize: CGSize = CGSize(width: 112, height: 121)) {
        let frame = NSRect(origin: .zero, size: petSize)
        spriteView = SpriteView(frame: frame)
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isMovableByWindowBackground = false
        hasShadow = false
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        contentView = spriteView
        BoundsStore.restore(window: self)
        if self.frame.origin == .zero, let area = NSScreen.main?.visibleFrame {
            setFrameOrigin(NSPoint(x: area.maxX - frame.width - 24, y: area.minY + 24))
        }
    }
    func loadPet(_ pet: PetEntry) {
        spriteView.loadSpritesheet(path: pet.spritesheetPath, rows: pet.rows)
        spriteView.setAccessibilityElement(true)
        spriteView.setAccessibilityRole(.image)
        spriteView.setAccessibilityLabel("\(pet.displayName) desktop companion")
    }
    // BoundsStore owns the pet's edge rules; AppKit's proposed-frame constraint would pin it at the seam.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    override func mouseDown(with event: NSEvent) {
        cancelSnap()
        cancelDrag()
        let point = screenPoint(for: event)
        if event.modifierFlags.contains(.control) { onRightClick?(point); return }
        dragState.begin(at: point, windowOrigin: frame.origin)
        spriteView.beginPointerCapture()
        // A mouse-up delivered elsewhere means this panel no longer tracks the drag.
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseUp, handler: { [weak self] event in
            if let self, event.window !== self { self.cancelDrag() }
            return event
        }) {
            mouseUpMonitors.append(monitor)
        }
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp, handler: { [weak self] _ in
            self?.cancelDrag()
        }) {
            mouseUpMonitors.append(monitor)
        }
        onDragStart?()
    }

    override func mouseDragged(with event: NSEvent) {
        spriteView.moveCapturedPointer()
        guard let movement = dragState.move(to: screenPoint(for: event)) else { return }
        BoundsStore.place(window: self, at: movement.origin, isDragging: true)
        onDragDelta?(movement.horizontalDelta)
    }

    override func mouseUp(with event: NSEvent) {
        let point = screenPoint(for: event)
        guard let release = dragState.release(at: point) else { return }
        let shouldSnap = event.modifierFlags.contains(.option)
        if case .drag(let origin) = release {
            let display = BoundsStore.place(window: self, at: origin, isDragging: shouldSnap)
            if !shouldSnap { BoundsStore.save(window: self, on: display) }
        }
        endPointerCapture(at: point)
        if release == .click { onClick?() }
        else if shouldSnap { startSnap(at: point) }
    }

    override func cancelOperation(_ sender: Any?) { cancelDrag() }

    override func orderOut(_ sender: Any?) {
        cancelSnap()
        cancelDrag()
        super.orderOut(sender)
    }

    override func rightMouseDown(with event: NSEvent) { onRightClick?(screenPoint(for: event)) }

    private func cancelDrag() {
        guard dragState.cancel() else { return }
        endPointerCapture(at: NSEvent.mouseLocation)
    }

    private func endPointerCapture(at point: NSPoint) {
        for monitor in mouseUpMonitors { NSEvent.removeMonitor(monitor) }
        mouseUpMonitors.removeAll()
        spriteView.endPointerCapture(at: point)
        onDragEnd?()
    }

    private func startSnap(at pointer: CGPoint) {
        let screens = NSScreen.screens
        let displays = screens.map { PetDragGeometry.Display(bounds: $0.frame, workArea: $0.visibleFrame) }
        guard let index = PetDragGeometry.placement(for: CGRect(origin: pointer, size: .zero), on: displays, isDragging: true)?.displayIndex else { return }
        let screen = screens[index]
        snapMotion = PetSnapMotion(origin: frame.origin, target: PetSnapMotion.target(pointer: pointer, petSize: frame.size, display: displays[index]))
        lastSnapTime = ProcessInfo.processInfo.systemUptime
        let displayID = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
        let refreshRate = displayID.flatMap { CGDisplayCopyDisplayMode($0)?.refreshRate } ?? 0
        let timer = Timer(timeInterval: 1 / (refreshRate > 0 ? refreshRate : 60), repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.advanceSnap() }
        }
        snapTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func advanceSnap() {
        guard var motion = snapMotion else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let origin = motion.step(milliseconds: (now - lastSnapTime) * 1000)
        lastSnapTime = now
        snapMotion = motion
        // Codex constrains the rendered frame here, then restores the unrounded spring anchor.
        let display = BoundsStore.place(window: self, at: origin, isDragging: false)
        onDragDelta?(0)
        if motion.isFinished {
            cancelSnap()
            BoundsStore.save(window: self, on: display)
        }
    }

    private func cancelSnap() {
        snapTimer?.invalidate()
        snapTimer = nil
        snapMotion = nil
    }

    private func screenPoint(for event: NSEvent) -> NSPoint {
        event.window === self ? convertPoint(toScreen: event.locationInWindow) : NSEvent.mouseLocation
    }
}
