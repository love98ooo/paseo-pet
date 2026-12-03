import Foundation

// early-bootstrap hR/hL/hO/hj and the measured pet overlay layout, in AppKit coordinates.
enum CodexOverlayGeometry {
    enum Placement: String { case above, below }
    struct Layout {
        let placement: Placement
        let tray: CGRect
    }

    static func pixelClamp(_ value: CGFloat, lower: CGFloat, upper: CGFloat) -> CGFloat {
        // JavaScript Math.round chooses +infinity at half pixels, including on left-hand displays.
        lower > upper ? floor((lower + upper) / 2 + 0.5) : min(max(floor(value + 0.5), lower), upper)
    }

    static func verticalPixelClamp(_ value: CGFloat, height: CGFloat, lower: CGFloat, upper: CGFloat) -> CGFloat {
        -pixelClamp(-value - height, lower: -upper - height, upper: -lower - height) - height
    }

    static func visibleArea(bounds: CGRect, workArea: CGRect) -> CGRect {
        CGRect(x: workArea.minX, y: bounds.minY, width: workArea.width, height: workArea.maxY - bounds.minY)
    }

    static func maximumTrayHeight(pet: CGSize, area: CGRect) -> CGFloat {
        max(0, min(400, area.height) - min(pet.height, area.height) - 44)
    }

    static func trayWidth(area: CGRect) -> CGFloat {
        max(0, min(330, area.width - 32, min(384, area.width) - 28))
    }

    static func layout(pet: CGRect, requestedHeight: CGFloat, area: CGRect, previous: Placement) -> Layout {
        let size = CGSize(width: min(pet.width, area.width), height: min(pet.height, area.height))
        let anchor = CGRect(x: pixelClamp(pet.minX, lower: area.minX, upper: area.maxX - size.width),
                            y: verticalPixelClamp(pet.minY, height: size.height, lower: area.minY + 8, upper: area.maxY - size.height),
                            width: size.width, height: size.height)
        let traySize = CGSize(width: trayWidth(area: area), height: min(requestedHeight, maximumTrayHeight(pet: size, area: area)))
        let above = CGRect(x: anchor.midX - traySize.width / 2, y: anchor.maxY + 12, width: traySize.width, height: traySize.height)
        let below = CGRect(x: above.minX, y: anchor.minY - 12 - traySize.height, width: traySize.width, height: traySize.height)
        let preferred: Placement = anchor.midY <= area.midY ? .above : .below
        func score(_ rect: CGRect, _ side: Placement) -> CGFloat {
            overflow(rect, area: area) + (side == preferred ? 0 : 32) - (side == previous ? 96 : 0)
        }
        let placement: Placement = score(below, .below) < score(above, .above) ? .below : .above
        var tray = placement == .above ? above : below
        tray.origin.x = pixelClamp(tray.minX, lower: area.minX + 16, upper: area.maxX - tray.width - 16)
        tray.origin.y = verticalPixelClamp(tray.minY, height: tray.height, lower: area.minY + 12, upper: area.maxY - tray.height - 12)
        return Layout(placement: placement, tray: tray)
    }

    private static func overflow(_ rect: CGRect, area: CGRect) -> CGFloat {
        let horizontal = max(0, area.minX - rect.minX) + max(0, rect.maxX - area.maxX)
        let vertical = max(0, area.minY - rect.minY) + max(0, rect.maxY - area.maxY)
        return horizontal + vertical + horizontal * rect.height + vertical * rect.width
    }
}
