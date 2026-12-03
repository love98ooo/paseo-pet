import Foundation
import XCTest
@testable import PaseoPet

final class PetAnimationTests: XCTestCase {
    private struct Cell: Equatable {
        let col: Int
        let row: Int

        init(_ col: Int, _ row: Int) {
            self.col = col
            self.row = row
        }
    }

    @MainActor
    func testDragPlaysThreeTimedCyclesThenLoopsIdleWithoutReleasing() async {
        let directions: [(dx: CGFloat, row: Int)] = [(4, 1), (-4, 2)]
        for (dx, row) in directions {
            let engine = SpriteEngine(rows: 11, shouldReduceMotion: { false })
            var emitted: [Cell] = []
            engine.onFrame = { col, row, _ in emitted.append(Cell(col, row)) }
            engine.start()
            defer { engine.stop() }

            emitted.removeAll()
            engine.setDragDirection(dx)
            // FPUb:_s repeats each directional row three times, then loops the slowed idle row.
            let durations = engine.sequence.frames.map(\.durationMs)
            let cycle = [120, 120, 120, 120, 120, 120, 120, 220]
            XCTAssertEqual(Array(durations.prefix(24)), cycle + cycle + cycle)
            XCTAssertEqual(durations.prefix(24).reduce(0, +), 3 * 1060)
            XCTAssertEqual(Array(durations.dropFirst(24)), [1680, 660, 660, 840, 840, 1920])
            XCTAssertEqual(engine.sequence.loopStartIndex, 24)

            // The first frame is emitted immediately. Each advance stands in for its timer firing.
            for _ in 0..<30 { engine.advance() }
            let run = (0..<8).map { Cell($0, row) }
            let idle = (0..<6).map { Cell($0, 0) }
            XCTAssertEqual(emitted, run + run + run + idle + [Cell(0, 0)])

            let count = emitted.count
            engine.setDragDirection(dx)
            engine.setState(.running)
            engine.setHovered(true)
            engine.setLookDirection(10)
            XCTAssertEqual(emitted.count, count, "Visually idle does not release the drag override")
            XCTAssertNil(engine.lookAngleIndex)
            engine.advance()
            XCTAssertEqual(emitted.last, Cell(1, 0))

            engine.clearDragState()
            XCTAssertEqual(emitted.last, Cell(0, 4), "Release restores hover")
            engine.setHovered(false)
            XCTAssertEqual(emitted.last, Cell(2, 10), "Unhover restores the queued gaze")
            engine.setLookDirection(nil)
            XCTAssertEqual(emitted.last, Cell(0, 7), "Clearing gaze restores the latest base state")
        }
    }

    @MainActor
    func testOnlyAReversalRestartsDirectionDuringDrag() async {
        let engine = SpriteEngine(rows: 11, shouldReduceMotion: { false })
        var emitted: [Cell] = []
        engine.onFrame = { col, row, _ in emitted.append(Cell(col, row)) }
        engine.setState(.waiting)
        engine.start()
        defer { engine.stop() }

        engine.setDragDirection(0)
        XCTAssertEqual(emitted, [Cell(0, 6)], "A vertical drag does not start a directional animation")
        engine.setDragDirection(4)
        engine.advance()
        engine.setDragDirection(20)
        engine.setDragDirection(0)
        engine.advance()
        XCTAssertEqual(emitted, [Cell(0, 6), Cell(0, 1), Cell(1, 1), Cell(2, 1)])

        engine.setDragDirection(-4)
        XCTAssertEqual(emitted.last, Cell(0, 2))
        engine.advance()
        XCTAssertEqual(emitted.last, Cell(1, 2))
        engine.setDragDirection(4)
        XCTAssertEqual(emitted.last, Cell(0, 1))
        engine.clearDragState()
        XCTAssertEqual(emitted.last, Cell(0, 6), "Release without hover restores the base state")
    }

    @MainActor
    func testGazeOnlyAppliesToIdleRunningAndWaving() async {
        let engine = SpriteEngine(rows: 11, shouldReduceMotion: { false })
        var cell: Cell?
        engine.onFrame = { col, row, _ in cell = Cell(col, row) }
        engine.start()
        defer { engine.stop() }

        engine.setLookDirection(7)
        XCTAssertEqual(cell, Cell(7, 9))
        engine.setLookDirection(8)
        XCTAssertEqual(cell, Cell(0, 10))

        // xJjI:x gives gaze precedence only in idle, running, and waving.
        let gazeStates: [PetState] = [.idle, .running, .waving]
        let ordinaryRows: [PetState: Int] = [
            .runningRight: 1, .runningLeft: 2, .jumping: 4, .failed: 5, .waiting: 6, .review: 8,
        ]
        for state in PetState.allCases {
            engine.setState(state)
            if gazeStates.contains(state) {
                XCTAssertEqual(engine.lookAngleIndex, 8, "\(state)")
                XCTAssertEqual(cell, Cell(0, 10), "\(state)")
            } else {
                XCTAssertNil(engine.lookAngleIndex, "\(state)")
                XCTAssertEqual(cell, ordinaryRows[state].map { Cell(0, $0) }, "\(state)")
            }
        }
    }

    @MainActor
    func testReducedMotionHoldsFirstFrameButDoesNotOverrideGaze() async {
        let engine = SpriteEngine(rows: 11, shouldReduceMotion: { true })
        var emitted: [Cell] = []
        engine.onFrame = { col, row, _ in emitted.append(Cell(col, row)) }
        engine.setState(.waving)
        engine.start()
        defer { engine.stop() }

        // FPUb:_s returns one frame with no loop. xJjI:x keeps an eligible gaze frame.
        XCTAssertEqual(engine.sequence.frames.count, 1)
        XCTAssertNil(engine.sequence.loopStartIndex)
        engine.advance()
        XCTAssertEqual(emitted, [Cell(0, 3)])

        engine.setLookDirection(15)
        engine.setHovered(true)
        engine.setHovered(false)
        engine.setLookDirection(nil)
        XCTAssertEqual(emitted, [Cell(0, 3), Cell(7, 10), Cell(0, 4), Cell(7, 10), Cell(0, 3)])
        XCTAssertEqual(engine.sequence.frames.count, 1)
        XCTAssertNil(engine.sequence.loopStartIndex)
    }
}
