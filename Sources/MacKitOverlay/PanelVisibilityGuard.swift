#if os(macOS)
import AppKit

/// Verifies that an AppKit panel became visible after a presentation attempt.
///
/// The guard owns the delayed check and its cancellation, not the panel's content,
/// anchor, activation policy, or replacement construction. Call `verify` after
/// `show`; pass a retry only for the first attempt. A retry starts a new verify
/// operation, which invalidates the previous one. `cancel` also invalidates the
/// pending check when the user dismisses the panel or another surface opens.
@MainActor
public final class PanelVisibilityGuard {
    private let delay: Duration
    private var generation: UInt64 = 0
    private var checkTask: Task<Void, Never>?

    public init(delay: Duration = .milliseconds(100)) {
        self.delay = delay
    }

    /// Checks visibility after the configured delay.
    ///
    /// If the panel is missing, `dismiss` runs first. When `retry` is non-nil it
    /// is called once; otherwise `onFailure` reports the exhausted attempt.
    public func verify(
        isPresented: @escaping () -> Bool,
        dismiss: @escaping () -> Void,
        retry: (() -> Void)? = nil,
        onFailure: @escaping () -> Void = {}
    ) {
        cancel()
        generation &+= 1
        let expectedGeneration = generation
        let delay = self.delay
        checkTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self, self.generation == expectedGeneration else { return }
            self.checkTask = nil
            guard !isPresented() else { return }
            dismiss()
            if let retry {
                retry()
            } else {
                onFailure()
            }
        }
    }

    /// Invalidates the pending check without dismissing the current panel.
    public func cancel() {
        generation &+= 1
        checkTask?.cancel()
        checkTask = nil
    }
}
#endif
