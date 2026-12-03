import AppKit

// Quid:iN chooses a semantic target; the ordinary desktop pointer is not a gaze source.
struct PetGazeTargets {
    var quickChatCaret: CGPoint?
    var replyCaret: CGPoint?
    var computerUseCursor: CGPoint?
    var activePoint: CGPoint? { quickChatCaret ?? replyCaret ?? computerUseCursor }

    static func angleIndex(petFrame: CGRect, point: CGPoint?, rows: Int) -> Int? {
        guard rows == 11, let point else { return nil }
        let dx = point.x - petFrame.midX
        let dy = point.y - petFrame.midY // AppKit screen coordinates point up.
        guard hypot(dx, dy) > 1 else { return nil }
        let angle = (atan2(dx, dy) * 180 / .pi + 360).truncatingRemainder(dividingBy: 360)
        return Int((angle / 22.5).rounded()) % 16
    }
}

@MainActor
final class LookTracker {
    private weak var petWindow: PetWindow?
    private let rows: Int
    private let onLook: (Int?) -> Void
    private var isActive = false
    var targets = PetGazeTargets() { didSet { refresh() } }

    init(petWindow: PetWindow, rows: Int, onLook: @escaping (Int?) -> Void) {
        self.petWindow = petWindow
        self.rows = rows
        self.onLook = onLook
    }
    func start() { isActive = true; refresh() }
    func stop() { isActive = false; onLook(nil) }
    func refresh() {
        guard isActive, let petWindow else { return }
        onLook(PetGazeTargets.angleIndex(petFrame: petWindow.frame, point: targets.activePoint, rows: rows))
    }
}
