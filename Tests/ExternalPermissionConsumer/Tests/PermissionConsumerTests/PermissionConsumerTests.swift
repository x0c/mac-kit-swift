import MacKitPermissions
import Testing

@Suite("Independent MacKit permission consumer")
@MainActor
struct PermissionConsumerTests {
    @Test("Existing coordinator trailing closure still dismisses")
    func existingTrailingClosure() {
        var events: [String] = []
        let coordinator = PermissionGuideCoordinator(
            permissions: [.localNetwork],
            statusProvider: { _ in .unknown },
            onAllGranted: {}
        ) {
            events.append("dismissed")
        }

        coordinator.requestDismiss()
        #expect(events == ["dismissed"])
    }

    @Test("Unknown network status can retry without reporting a grant")
    func unknownNetworkRetry() {
        var events: [String] = []
        let coordinator = PermissionGuideCoordinator(
            permissions: [.localNetwork],
            localNetworkRecovery: LocalNetworkRecovery(retry: { events.append("retry") }),
            onAllGranted: { events.append("granted") },
            onRequestDismiss: { events.append("dismissed") }
        )

        #expect(coordinator.isLocalNetworkUnverifiable)
        #expect(!coordinator.allGranted)
        #expect(coordinator.retryUnverifiablePermission())
        #expect(events == ["dismissed", "retry"])
        #expect(!coordinator.retryUnverifiablePermission())
    }

    @Test("Verified host status preserves the ensure completion callback")
    func verifiedStatusCompletion() {
        let guide = MacPermissionGuide()
        var completions = 0
        guide.ensure(
            .localNetwork,
            openSettings: false,
            localNetworkRecovery: LocalNetworkRecovery(status: { .granted })
        ) {
            completions += 1
        }
        #expect(completions == 1)
        guide.dismiss()
    }

    @Test("First microphone refusal waits and does not open Settings")
    func microphoneFirstRefusal() async throws {
        var response: CheckedContinuation<Bool, Never>?
        var openedSettings = 0
        var promptStates: [Bool] = []
        let coordinator = PermissionGuideCoordinator(
            permissions: [.microphone],
            statusProvider: { _ in .notDetermined },
            openSettingsHandler: { _ in openedSettings += 1; return true },
            requestMicrophoneAuthorization: {
                guard !Task.isCancelled else { return false }
                return await withCheckedContinuation { response = $0 }
            },
            onSystemPromptStateChange: { promptStates.append($0) }
        )
        defer {
            response?.resume(returning: false)
            coordinator.requestDismiss()
        }
        coordinator.openCurrentSettings()
        #expect(coordinator.isAwaitingSystemPrompt)
        #expect(promptStates == [true])
        for _ in 0..<100 where response == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        guard let pendingResponse = response else {
            Issue.record("The simulated system request did not begin")
            return
        }
        #expect(openedSettings == 0)
        response = nil
        pendingResponse.resume(returning: false)
        for _ in 0..<100 where coordinator.isAwaitingSystemPrompt {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(!coordinator.isAwaitingSystemPrompt)
        #expect(promptStates == [true, false])
        #expect(openedSettings == 0)
        #expect(!coordinator.allGranted)
    }
}
