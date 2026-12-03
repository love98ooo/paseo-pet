import AppKit

struct SpriteFrame {
    let col: Int
    let row: Int
    let durationMs: Int
}

struct AnimationSequence {
    let frames: [SpriteFrame]
    let loopStartIndex: Int?
}

enum PetState: String, CaseIterable {
    case idle, running, waiting, failed, waving, jumping, review
    case runningRight = "running-right"
    case runningLeft = "running-left"
}

@MainActor
final class SpriteEngine: NSObject {
    private static let idleDurations = [280, 110, 110, 140, 140, 320]
    private static let lookEnabledStates: Set<PetState> = [.idle, .running, .waving]

    private static let rowDefs: [PetState: (row: Int, frames: Int, dur: Int, lastDur: Int)] = [
        .runningRight: (1, 8, 120, 220),
        .runningLeft:  (2, 8, 120, 220),
        .waving:       (3, 4, 140, 280),
        .jumping:      (4, 5, 140, 280),
        .failed:       (5, 8, 140, 240),
        .waiting:      (6, 6, 150, 260),
        .running:      (7, 6, 120, 220),
        .review:       (8, 6, 150, 280),
    ]

    let rows: Int
    private(set) var currentState: PetState = .idle
    private(set) var isHovered = false
    private var transientState: PetState?
    private var requestedLookAngleIndex: Int?
    private var effectiveState: PetState {
        transientState ?? (isHovered ? .jumping : currentState)
    }
    var lookAngleIndex: Int? {
        Self.lookEnabledStates.contains(effectiveState) ? requestedLookAngleIndex : nil
    }

    private let shouldReduceMotion: () -> Bool
    private var isRunning = false
    private var presentation: (state: PetState, look: Int?, reducedMotion: Bool)?
    private(set) var sequence: AnimationSequence
    private var frameIndex = 0
    private var timer: Timer?
    var onFrame: ((Int, Int, Int) -> Void)? // (col, row, totalRows)

    convenience init(rows: Int) {
        self.init(rows: rows, shouldReduceMotion: { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion })
#if DEBUG
        _ = Self.selfCheck
#endif
    }

    init(rows: Int, shouldReduceMotion: @escaping () -> Bool) {
        self.rows = rows
        self.shouldReduceMotion = shouldReduceMotion
        self.sequence = Self.idleSequence()
        super.init()
    }

    func start() {
        guard !isRunning else { return }
        isRunning = true
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(motionSettingsDidChange),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: nil
        )
        updatePresentation()
    }

    func stop() {
        isRunning = false
        presentation = nil
        timer?.invalidate()
        timer = nil
        NSWorkspace.shared.notificationCenter.removeObserver(
            self, name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil
        )
    }

    func setState(_ state: PetState) {
        currentState = state
        updatePresentation()
    }

    func setLookDirection(_ angleIndex: Int?) {
        guard rows >= 11 else { return }
        if let angleIndex, !(0..<16).contains(angleIndex) { return }
        requestedLookAngleIndex = angleIndex
        updatePresentation()
    }

    func setHovered(_ hovered: Bool) {
        isHovered = hovered
        updatePresentation()
    }

    func setDragDirection(_ dx: CGFloat) {
        if dx >= 4 {
            setTransientState(.runningRight)
        } else if dx <= -4 {
            setTransientState(.runningLeft)
        }
    }

    func clearDragState() {
        setTransientState(nil)
    }

    private func setTransientState(_ state: PetState?) {
        transientState = state
        updatePresentation()
    }

    // MARK: - Private

    @objc nonisolated private func motionSettingsDidChange() {
        Task { @MainActor [weak self] in self?.updatePresentation() }
    }

    private func updatePresentation() {
        guard isRunning else { return }
        let look = lookAngleIndex
        let next = (state: effectiveState, look: look, reducedMotion: look == nil && shouldReduceMotion())
        if let presentation, presentation == next { return }
        presentation = next

        timer?.invalidate()
        timer = nil
        if let look {
            onFrame?(look % 8, 9 + look / 8, rows)
        } else {
            frameIndex = 0
            sequence = Self.sequenceFor(state: next.state, reducedMotion: next.reducedMotion)
            emitCurrentFrame()
            scheduleNext()
        }
    }

    private func emitCurrentFrame() {
        let frame = sequence.frames[frameIndex]
        onFrame?(frame.col, frame.row, rows)
    }

    private func scheduleNext() {
        timer?.invalidate()
        timer = nil
        guard isRunning, lookAngleIndex == nil, sequence.frames.count > 1 else { return }
        let frame = sequence.frames[frameIndex]
        let next = Timer(timeInterval: Double(frame.durationMs) / 1_000, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.advance()
            }
        }
        timer = next
        RunLoop.main.add(next, forMode: .common)
    }

    func advance() {
        frameIndex += 1
        if frameIndex >= sequence.frames.count {
            if let loopStart = sequence.loopStartIndex {
                frameIndex = loopStart
            } else {
                frameIndex = sequence.frames.count - 1
                return
            }
        }
        emitCurrentFrame()
        scheduleNext()
    }

    // MARK: - Sequence builders

    private static func idleSequence() -> AnimationSequence {
        let frames = idleDurations.enumerated().map { (i, dur) in
            SpriteFrame(col: i, row: 0, durationMs: dur * 6)
        }
        return AnimationSequence(frames: frames, loopStartIndex: 0)
    }

    private static func sequenceFor(state: PetState, reducedMotion: Bool) -> AnimationSequence {
        if reducedMotion {
            let row = rowDefs[state]?.row ?? 0
            return AnimationSequence(frames: [SpriteFrame(col: 0, row: row, durationMs: 0)], loopStartIndex: nil)
        }
        let idle = idleSequence()
        guard let def = rowDefs[state] else { return idle }

        let stateFrames = (0..<def.frames).map { i in
            SpriteFrame(col: i, row: def.row, durationMs: i == def.frames - 1 ? def.lastDur : def.dur)
        }
        let repeated = stateFrames + stateFrames + stateFrames
        return AnimationSequence(frames: repeated + idle.frames, loopStartIndex: repeated.count)
    }

#if DEBUG
    private static let selfCheck: Void = {
        var reducedMotion = false
        let engine = SpriteEngine(rows: 11, shouldReduceMotion: { reducedMotion })
        var frames: [(col: Int, row: Int)] = []
        engine.onFrame = { col, row, _ in frames.append((col, row)) }
        engine.start()
        assert(engine.sequence.frames.map(\.durationMs) == [1680, 660, 660, 840, 840, 1920])

        frames.removeAll()
        engine.setState(.waving)
        for _ in 0..<12 { engine.advance() }
        assert(frames.map { $0.row } == Array(repeating: 3, count: 12) + [0])
        for _ in 0..<6 { engine.advance() }
        assert(frames.last?.row == 0 && frames.last?.col == 0)

        engine.setLookDirection(8)
        assert(frames.last?.row == 10 && engine.timer == nil)
        engine.setHovered(true)
        assert(frames.last?.row == 4)
        engine.setLookDirection(9)
        assert(frames.last?.row == 4)
        engine.setDragDirection(4)
        assert(frames.last?.row == 1 && engine.timer?.isValid == true)
        let frameCount = frames.count
        engine.setState(.running)
        engine.setHovered(false)
        engine.setLookDirection(10)
        engine.setHovered(true)
        assert(frames.count == frameCount)
        engine.clearDragState()
        assert(frames.last?.row == 4)
        engine.setHovered(false)
        assert(frames.last?.row == 10 && frames.last?.col == 2)
        engine.setLookDirection(nil)
        assert(frames.last?.row == 7 && engine.timer?.isValid == true)

        let animationTimer = engine.timer
        reducedMotion = true
        engine.updatePresentation()
        assert(frames.last?.row == 7 && frames.last?.col == 0)
        assert(engine.sequence.frames.count == 1 && engine.timer == nil && animationTimer?.isValid == false)
        engine.stop()
    }()
#endif
}
