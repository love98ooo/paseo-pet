import AppKit
import ImageIO
import QuartzCore

final class SpriteView: NSView {
    private static let columns = 8
    private static let cellWidth = 192
    private static let cellHeight = 208

    private let spriteLayer = CALayer()
    private var frames: [CGImage?] = []
    private var displayedFrame: Int?
    private var trackingArea: NSTrackingArea?
    private enum PointerCapture { case pending, moved }
    private var pointerCapture: PointerCapture?
    var onHover: ((Bool) -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.addSublayer(spriteLayer)
        spriteLayer.contentsGravity = .resizeAspect
        spriteLayer.magnificationFilter = .nearest
        spriteLayer.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull()]
        updateTrackingArea()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        spriteLayer.frame = bounds
        updateTrackingArea()
    }

    override func mouseEntered(with event: NSEvent) { updateTrackedHover() }

    override func mouseExited(with event: NSEvent) { updateTrackedHover() }

    func beginPointerCapture() {
        pointerCapture = .pending
    }

    func moveCapturedPointer() {
        guard pointerCapture == .pending else { return }
        pointerCapture = .moved
        onHover?(false)
    }

    func endPointerCapture(at screenPoint: NSPoint) {
        pointerCapture = nil
        updateHover(at: screenPoint)
    }

    private func updateTrackedHover() {
        guard pointerCapture == nil else { return }
        // Queued tracking events can still describe the frame from before release.
        updateHover(at: NSEvent.mouseLocation)
    }

    private func updateHover(at screenPoint: NSPoint) {
        guard let window else { return }
        let point = convert(window.convertPoint(fromScreen: screenPoint), from: nil)
        onHover?(bounds.contains(point))
    }

    private func updateTrackingArea() {
        if let existing = trackingArea { removeTrackingArea(existing) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    func loadSpritesheet(path: String, rows: Int) {
        let columns = Self.columns, width = Self.cellWidth, height = Self.cellHeight
        guard rows > 0,
              let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              image.width == columns * width, image.height == rows * height else { return }

        // CGImage crop coordinates start at the image's top-left.
        frames = (0..<(columns * rows)).map { index in
            image.cropping(to: CGRect(
                x: (index % columns) * width, y: (index / columns) * height,
                width: width, height: height
            ))
        }
        displayedFrame = nil
        showFrame(col: 0, row: 0, rows: rows)
    }

    func showFrame(col: Int, row: Int, rows: Int) {
        let columns = Self.columns
        guard rows == frames.count / columns,
              (0..<columns).contains(col), (0..<rows).contains(row) else { return }
        let index = row * columns + col
        guard displayedFrame != index, let frame = frames[index] else { return }
        displayedFrame = index
        spriteLayer.contents = frame
    }
}
