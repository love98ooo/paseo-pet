import Foundation

struct PetDragState {
    struct Movement: Equatable {
        let origin: CGPoint
        // Zero leaves the current horizontal sprite state unchanged.
        let horizontalDelta: CGFloat
    }

    enum Release: Equatable {
        case click
        case drag(CGPoint)
    }

    private struct Gesture {
        let grabOffset: CGPoint
        var directionAnchor: CGPoint
        var hasMoved = false

        func origin(at pointer: CGPoint) -> CGPoint {
            CGPoint(x: pointer.x - grabOffset.x, y: pointer.y - grabOffset.y)
        }

        func crossedThreshold(at pointer: CGPoint) -> Bool {
            abs(pointer.x - directionAnchor.x) >= 4 || abs(pointer.y - directionAnchor.y) >= 4
        }
    }

    private var gesture: Gesture?

    mutating func begin(at pointer: CGPoint, windowOrigin: CGPoint) {
        gesture = Gesture(grabOffset: CGPoint(x: pointer.x - windowOrigin.x, y: pointer.y - windowOrigin.y),
                          directionAnchor: pointer)
    }

    mutating func move(to pointer: CGPoint) -> Movement? {
        guard var active = gesture else { return nil }
        let dx = pointer.x - active.directionAnchor.x
        if active.crossedThreshold(at: pointer) {
            active.hasMoved = true
            active.directionAnchor = pointer
            gesture = active
        }
        guard active.hasMoved else { return nil }
        return Movement(origin: active.origin(at: pointer), horizontalDelta: abs(dx) >= 4 ? dx : 0)
    }

    mutating func release(at pointer: CGPoint) -> Release? {
        guard let active = gesture else { return nil }
        gesture = nil
        return active.hasMoved || active.crossedThreshold(at: pointer) ? .drag(active.origin(at: pointer)) : .click
    }

    @discardableResult
    mutating func cancel() -> Bool {
        guard gesture != nil else { return false }
        gesture = nil
        return true
    }
}

struct PetDragGeometry {
    struct Display {
        let bounds: CGRect
        let workArea: CGRect
    }

    struct Placement: Equatable {
        let displayIndex: Int
        let origin: CGPoint
    }

    static func placement(for requested: CGRect, on displays: [Display], isDragging: Bool) -> Placement? {
        let center = CGPoint(x: requested.midX, y: requested.midY)
        guard let index = displays.firstIndex(where: { $0.bounds.contains(center) }) ??
                displays.indices.min(by: {
                    distanceSquared(from: center, to: displays[$0].bounds) <
                    distanceSquared(from: center, to: displays[$1].bounds)
                }) else { return nil }
        // Codex allows the sprite frame to cross a display edge until release on macOS multi-display.
        let origin = isDragging && displays.count > 1 ? requested.origin : boundedOrigin(for: requested, on: displays[index])
        return Placement(displayIndex: index, origin: origin)
    }

    static func boundedOrigin(for requested: CGRect, on display: Display) -> CGPoint {
        let x = CodexOverlayGeometry.pixelClamp(requested.minX, lower: display.workArea.minX, upper: display.workArea.maxX - requested.width)
        // AppKit is y-up: keep the work area's top, but use the full display bottom minus the 8 pt reserve.
        let y = CodexOverlayGeometry.verticalPixelClamp(requested.minY, height: requested.height,
                                                       lower: display.bounds.minY + 8, upper: display.workArea.maxY - requested.height)
        return CGPoint(x: x, y: y)
    }

    private static func distanceSquared(from point: CGPoint, to rect: CGRect) -> CGFloat {
        let dx = max(rect.minX - point.x, 0, point.x - rect.maxX)
        let dy = max(rect.minY - point.y, 0, point.y - rect.maxY)
        return dx * dx + dy * dy
    }
}
