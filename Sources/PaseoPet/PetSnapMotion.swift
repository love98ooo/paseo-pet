import Foundation

// early-bootstrap hG/hJ and animatePresentationTo(..., true), for the ordinary pet surface.
struct PetSnapMotion {
    let target: CGPoint
    private(set) var origin: CGPoint
    private(set) var velocity = CGPoint.zero
    private(set) var isFinished = false
    private var elapsedMs: Double = 0

    init(origin: CGPoint, target: CGPoint) { self.origin = origin; self.target = target }

    mutating func step(milliseconds: Double) -> CGPoint {
        guard !isFinished else { return origin }
        elapsedMs += max(0, milliseconds)
        let dt = CGFloat(min(max(0, milliseconds), 32) / 1000)
        velocity.x += (220 * (target.x - origin.x) - 26 * velocity.x) * dt
        velocity.y += (220 * (target.y - origin.y) - 26 * velocity.y) * dt
        origin.x += velocity.x * dt
        origin.y += velocity.y * dt
        if elapsedMs >= 1000 || (hypot(target.x - origin.x, target.y - origin.y) <= 0.5 && hypot(velocity.x, velocity.y) < 10) {
            origin = target
            isFinished = true
        }
        return origin
    }

    static func target(pointer: CGPoint, petSize: CGSize, display: PetDragGeometry.Display) -> CGPoint {
        let work = display.workArea
        let fraction = (pointer.x - work.minX) / work.width
        let occupiedWidth = min(petSize.width, work.width - 32)
        let centerX = fraction < 1.0 / 3 ? work.minX + 16 + occupiedWidth / 2
            : fraction >= 2.0 / 3 ? work.maxX - 16 - occupiedWidth / 2 : display.bounds.midX
        return CGPoint(x: centerX - petSize.width / 2,
                       y: pointer.y > work.midY ? work.maxY - 16 - petSize.height : work.minY + 16)
    }
}
