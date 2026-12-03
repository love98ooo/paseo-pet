import AppKit

@MainActor
enum BoundsStore {
    private static let key = "petWindowBounds"

    struct SavedBounds: Codable {
        let x: CGFloat
        let y: CGFloat
        let displayId: UInt32
    }

    static func save(window: NSWindow, on screen: NSScreen?) {
        guard let screen else { return }
        let bounds = SavedBounds(x: window.frame.origin.x, y: window.frame.origin.y, displayId: id(of: screen))
        if let data = try? JSONEncoder().encode(bounds) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    static func clamp(window: NSWindow) {
        place(window: window, at: window.frame.origin, isDragging: false)
    }

    @discardableResult
    static func place(window: NSWindow, at origin: NSPoint, isDragging: Bool) -> NSScreen? {
        let screens = NSScreen.screens
        let requested = NSRect(origin: origin, size: window.frame.size)
        let placement = PetDragGeometry.placement(for: requested, on: screens.map(display), isDragging: isDragging)
        window.setFrameOrigin(placement?.origin ?? origin)
        return placement.map { screens[$0.displayIndex] }
    }

    static func restore(window: NSWindow) {
        guard let data = UserDefaults.standard.data(forKey: key),
              let bounds = try? JSONDecoder().decode(SavedBounds.self, from: data) else { return }

        guard let screen = NSScreen.screens.first(where: { id(of: $0) == bounds.displayId }) ?? NSScreen.main else { return }
        let requested = NSRect(origin: NSPoint(x: bounds.x, y: bounds.y), size: window.frame.size)
        window.setFrameOrigin(PetDragGeometry.boundedOrigin(for: requested, on: display(screen)))
    }

    private static func id(of screen: NSScreen) -> UInt32 {
        screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32 ?? 0
    }

    private static func display(_ screen: NSScreen) -> PetDragGeometry.Display {
        PetDragGeometry.Display(bounds: screen.frame, workArea: screen.visibleFrame)
    }
}
