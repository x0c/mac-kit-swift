import Foundation

// Test-only loopback transport. No installation, extraction, Keychain or external URLs.
struct Fixture: Sendable {
    typealias Failure = MirrorPolicy.Failure
    typealias Source = MirrorPolicy.Source
    typealias Release = MirrorPolicy.Release
    let root: URL
    let signingTool: URL
    let dir: URL
    let session: URLSession

    func read(_ url: URL) async throws -> Data {
        do {
            let (data, response) = try await session.data(from: url)
            guard let http = response as? HTTPURLResponse, http.url == url else { throw Failure.security }
            switch http.statusCode {
            case 200: return data
            case 404, 429, 500...599: throw Failure.unavailable
            default: throw Failure.security
            }
        } catch let error as URLError where [.timedOut, .networkConnectionLost, .cannotConnectToHost].contains(error.code) {
            throw Failure.unavailable
        }
    }

    func verify(_ data: Data, signature: String? = nil) throws {
        let file = dir.appendingPathComponent(signature == nil ? "received.xml" : "received.zip")
        try data.write(to: file)
        let p = Process()
        p.executableURL = signingTool
        p.arguments = ["--verify", "-f", dir.appendingPathComponent("fixture.key").path, file.path] + (signature.map { [$0] } ?? [])
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try p.run()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { throw Failure.security }
    }

    func fetch(_ source: Source) async throws -> Release {
        let base = root.appendingPathComponent(source.rawValue)
        let data = try await read(base.appendingPathComponent("appcast.xml"))
        try verify(data)
        let doc = try XMLDocument(data: data, options: .nodeLoadExternalEntitiesNever)
        let items = try doc.nodes(forXPath: "/rss/channel/item")
        guard !items.isEmpty else { throw Failure.notPublished }
        guard items.count == 1, let item = items.first as? XMLElement,
              let build = item.elements(forName: "sparkle:version").first?.stringValue.flatMap(Int.init),
              let enc = item.elements(forName: "enclosure").first,
              enc.attribute(forName: "url")?.stringValue == base.appendingPathComponent("update.zip").absoluteString,
              let bytes = enc.attribute(forName: "length")?.stringValue.flatMap(Int.init),
              let sig = enc.attribute(forName: "sparkle:edSignature")?.stringValue else { throw Failure.security }
        return Release(build: build, bytes: bytes, signature: sig)
    }

    func transfer(_ source: Source, _ release: Release) async throws {
        let data = try await read(root.appendingPathComponent(source.rawValue).appendingPathComponent("update.zip"))
        guard data.count >= release.bytes else { throw Failure.unavailable }
        guard data.count == release.bytes else { throw Failure.security }
        try verify(data, signature: release.signature)
    }
}

@main struct Run {
    static func main() async throws {
        let args = CommandLine.arguments
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForResource = 0.6
        config.connectionProxyDictionary = [:]
        let session = URLSession(configuration: config)
        for test in args.dropFirst(4) {
            let fixture = Fixture(root: URL(string: "http://127.0.0.1:\(args[1])/\(test)")!,
                                  signingTool: URL(fileURLWithPath: args[2]), dir: URL(fileURLWithPath: args[3]), session: session)
            let policy = MirrorPolicy(knownBuild: test == "recovery" ? 12 : 10)
            let check: @Sendable () async throws -> MirrorPolicy.Result = {
                try await policy.check(installed: 10, manual: test == "manual", automaticChecks: !["disabled", "manual"].contains(test), fetch: fixture.fetch)
            }
            do {
                async let first = check()
                if test == "overlap" {
                    try await Task.sleep(for: .milliseconds(80))
                    let second = try await check()
                    precondition(second == .busy)
                }
                var result = try await first
                if case .available = result, test != "checkOnly" {
                    result = try await policy.download(result, approved: test != "declined", fetch: fixture.fetch, transfer: fixture.transfer)
                }
                switch result {
                case .verified(let source, _): print(test, source.rawValue)
                case .available: print(test, "available")
                default: print(test, result)
                }
            } catch { print(test, error) }
        }
    }
}
