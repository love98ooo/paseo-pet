import Foundation
import XCTest
@testable import PaseoPet

// Expected values are produced by the original JS functions, not a second copy of the Swift formulas.
final class CodexSourceGeometryTests: XCTestCase {
    struct Rect: Decodable {
        let x, y, width, height: CGFloat
        var value: CGRect { CGRect(x: x, y: y, width: width, height: height) }
    }
    struct OverlayCase: Decodable {
        struct Expected: Decodable { let placement: String; let tray: Rect }
        let area, pet: Rect
        let height: CGFloat
        let previous: String
        let expected: Expected
    }
    struct StackCase: Decodable {
        let heights: [CGFloat]
        let expanded: Bool
        let viewportHeight, scrollOffset: CGFloat
        let expected: [Rect]
    }
    struct Fixtures: Decodable { let overlays: [OverlayCase]; let stacks: [StackCase] }
    private func fixtures() throws -> Fixtures {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "codex-layout", withExtension: "json", subdirectory: "Fixtures"))
        return try JSONDecoder().decode(Fixtures.self, from: Data(contentsOf: url))
    }
    private func compare(_ actual: CGRect, _ expected: CGRect, _ label: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(actual.minX, expected.minX, accuracy: 0.00001, label, file: file, line: line)
        XCTAssertEqual(actual.minY, expected.minY, accuracy: 0.00001, label, file: file, line: line)
        XCTAssertEqual(actual.width, expected.width, accuracy: 0.00001, label, file: file, line: line)
        XCTAssertEqual(actual.height, expected.height, accuracy: 0.00001, label, file: file, line: line)
    }
    func testNativeOverlayAgainstExtractedJavaScript() throws {
        let cases = try fixtures().overlays
        XCTAssertEqual(cases.count, 300)
        for (index, fixture) in cases.enumerated() {
            let result = CodexOverlayGeometry.layout(pet: fixture.pet.value, requestedHeight: fixture.height,
                area: fixture.area.value, previous: try XCTUnwrap(.init(rawValue: fixture.previous)))
            XCTAssertEqual(result.placement.rawValue, fixture.expected.placement, "overlay case \(index)")
            compare(result.tray, fixture.expected.tray.value, "overlay case \(index)")
        }
    }
    func testCardRectanglesAgainstExtractedJavaScript() throws {
        let cases = try fixtures().stacks
        XCTAssertEqual(cases.count, 72)
        for (index, fixture) in cases.enumerated() {
            let frames = CodexStackGeometry.frames(heights: fixture.heights, width: 330, expanded: fixture.expanded,
                viewportHeight: fixture.viewportHeight, scrollOffset: fixture.scrollOffset)
            XCTAssertEqual(frames.count, fixture.expected.count)
            for (actual, expected) in zip(frames, fixture.expected) {
                compare(actual, expected.value, "stack case \(index)")
            }
        }
    }
}
