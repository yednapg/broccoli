import Combine

/// Transient access state, separate from the stored preference to retain clipboard history.
@MainActor
final class ClipboardHistoryAccess: ObservableObject {
    enum State: Equatable {
        case idle, unlocking, ready, requiresAuthorization, unavailable
    }
    @Published private(set) var state: State = .idle

    func update(_ state: State) {
        guard self.state != state else { return }
        self.state = state
    }
}
