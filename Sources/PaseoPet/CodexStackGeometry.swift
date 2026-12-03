import Foundation

// hhTi.jN keeps the same items while their rectangles morph between stack and list.
enum CodexStackGeometry {
    static func contentHeight(_ heights: [CGFloat]) -> CGFloat {
        max(0, heights.reduce(0, +) + CGFloat(heights.count - 1) * 8)
    }
    static func frames(heights: [CGFloat], width: CGFloat, expanded: Bool,
                       viewportHeight: CGFloat, scrollOffset: CGFloat = 0) -> [CGRect] {
        let content = contentHeight(heights)
        if !expanded {
            let front = CGRect(x: 0, y: 0, width: width, height: heights.first ?? 0)
            return heights.indices.map { CodexPetStyle.backplate(front: front, depth: $0) }
        }
        var top = -max(0, min(scrollOffset, max(0, content - min(viewportHeight, content))))
        return heights.map { height in
            defer { top += height + 8 }
            return CGRect(x: 0, y: top, width: width, height: height)
        }
    }
}
