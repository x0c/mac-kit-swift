// Isolated prototype; no application imports this file. One coordinator per app/channel.
// Inputs are compatible, eligible, full releases already authenticated by the adapter.
// A producer must supply a trusted build floor across restarts. Never infer freshness
// from a network error or an unverified HTTP header.
actor MirrorPolicy {
    enum Source: String, Sendable { case github, mirror }
    struct Release: Equatable, Sendable {
        let build: Int
        let bytes: Int
        let signature: String
    }
    enum Failure: Error, Equatable {
        case unavailable, notPublished, security, stale, bothDown, changedRelease
    }
    enum Result: Equatable {
        case disabled, busy, current, available(Source, Release), verified(Source, Release)
    }
    typealias Check = @Sendable (Source) async throws -> Release
    typealias Download = @Sendable (Source, Release) async throws -> Void

    private var busy = false
    private var floor: Int
    private var seen: Release?

    init(knownBuild: Int) { floor = knownBuild }

    private func accept(_ release: Release) throws {
        guard release.build >= floor else { throw Failure.stale }
        guard release.bytes > 0, !release.signature.isEmpty else { throw Failure.security }
        if let seen, seen.build == release.build, seen != release { throw Failure.security }
        floor = release.build
        seen = release
    }

    func check(installed: Int, manual: Bool, automaticChecks: Bool, fetch: Check) async throws -> Result {
        guard manual || automaticChecks else { return .disabled }
        guard !busy else { return .busy }
        busy = true
        defer { busy = false }
        floor = max(installed, floor)
        for source in [Source.github, .mirror] {
            do {
                let release = try await fetch(source)
                try accept(release)
                return release.build == installed ? .current : .available(source, release)
            } catch Failure.unavailable {
                if source == .mirror { throw Failure.bothDown }
            } catch Failure.stale where source == .github {
                continue
            }
        }
        throw Failure.unavailable
    }

    // Called only after explicit approval. Changing release requires a new prompt.
    func download(_ decision: Result, approved: Bool, fetch: Check, transfer: Download) async throws -> Result {
        guard approved, case let .available(source, selected) = decision else { return .disabled }
        guard !busy else { return .busy }
        busy = true
        defer { busy = false }
        guard selected == seen else { throw Failure.changedRelease }
        do {
            try await transfer(source, selected)
            return .verified(source, selected)
        } catch Failure.unavailable where source == .github {
            do {
                let other = try await fetch(.mirror)
                try accept(other)
                guard other == selected else { throw Failure.changedRelease }
                try await transfer(.mirror, other)
                return .verified(.mirror, other)
            } catch Failure.unavailable { throw Failure.bothDown }
        }
    }
}
