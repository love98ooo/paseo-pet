import Foundation

struct PetReplyTarget: Equatable {
    let threadId: String
    let turnKey: String
}

@MainActor
final class PetReplyState {
    struct Editor: Identifiable {
        enum Status { case idle, submitting, error }
        let id = UUID()
        let target: PetReplyTarget
        var draft = ""
        var status: Status = .idle
    }

    private(set) var editor: Editor?
    private var submission: Task<Void, Never>?
    var onChange: (() -> Void)?

    func toggle(_ target: PetReplyTarget) {
        if editor?.target == target {
            close()
        } else {
            submission?.cancel()
            submission = nil
            editor = Editor(target: target)
            onChange?()
        }
    }

    func close(id: UUID? = nil) {
        guard let editor, id == nil || editor.id == id else { return }
        submission?.cancel()
        submission = nil
        self.editor = nil
        onChange?()
    }

    func updateDraft(_ draft: String, id: UUID) {
        guard editor?.id == id else { return }
        editor?.draft = draft
    }

    @discardableResult
    func submit(id: UUID, send: @escaping @MainActor (String) async throws -> Void) -> Task<Void, Never>? {
        guard let editor, editor.id == id, editor.status != .submitting else { return nil }
        let prompt = editor.draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty else { return nil }
        self.editor?.status = .submitting
        let task = Task { [weak self] in
            guard !Task.isCancelled else { return }
            do {
                try await send(prompt)
                guard let self, self.editor?.id == id else { return }
                self.submission = nil
                self.close(id: id)
            } catch {
                guard let self, self.editor?.id == id else { return }
                self.submission = nil
                self.editor?.status = .error
                self.onChange?()
            }
        }
        submission = task
        onChange?()
        return task
    }
}
