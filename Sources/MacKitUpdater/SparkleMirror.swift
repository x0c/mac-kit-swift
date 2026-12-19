import Foundation
import Sparkle

/// The additional origin is dormant unless the application explicitly embeds its feed and
/// enforces feed and archive verification. Native Sparkle selects/verifies/installs all items.
struct SparkleMirrorConfiguration {
    let primary: URL
    let mirror: URL
    let bundleIdentifier: String

    init?(info: [String: Any], bundleIdentifier: String?) {
        guard let bundleIdentifier, !bundleIdentifier.isEmpty,
              let primary = Self.endpoint(info["SUFeedURL"] as? String),
              let mirror = Self.endpoint(info["MacKitFallbackFeedURL"] as? String),
              primary.host != mirror.host,
              let rawKey = info["SUPublicEDKey"] as? String,
              Data(base64Encoded: rawKey)?.count == 32,
              (info["SURequireSignedFeed"] as? Bool) == true,
              (info["SUVerifyUpdateBeforeExtraction"] as? Bool) == true,
              (info["SUSignedFeedFailureExpirationInterval"] as? NSNumber)?.doubleValue == 0 else { return nil }
        self.primary = primary
        self.mirror = mirror
        self.bundleIdentifier = bundleIdentifier
    }

    static func endpoint(_ string: String?) -> URL? {
        guard let string, let url = URL(string: string),
              url.scheme?.lowercased() == "https", let host = url.host, host.contains("."),
              host == host.lowercased(), !host.hasSuffix("."),
              !host.hasSuffix(".local"), !host.hasSuffix(".localhost"),
              !host.hasSuffix(".internal"), !host.hasSuffix(".test"),
              host.split(separator: ".").last?.first?.isLetter == true,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil else { return nil }
        return url
    }
}

struct SparkleMirrorIdentity: Codable, Equatable {
    let bundleIdentifier: String
    let build: String
    let length: UInt64
    let signature: String

    init?(bundleIdentifier: String, item: SUAppcastItem) {
        guard !item.isDeltaUpdate, item.contentLength > 0,
              let fileURL = item.fileURL,
              SparkleMirrorConfiguration.endpoint(fileURL.absoluteString) != nil,
              let enclosure = item.propertiesDictionary["enclosure"] as? [String: Any],
              let signature = enclosure["sparkle:edSignature"] as? String,
              Data(base64Encoded: signature)?.count == 64 else { return nil }
        self.bundleIdentifier = bundleIdentifier
        self.build = item.versionString
        self.length = item.contentLength
        self.signature = signature
    }
}

enum SparkleMirrorTransport {
    /// Only match transport outcomes from the pinned Sparkle downloader. Authentication,
    /// TLS, cancellation, parse/signature/validation failure are not availability signals.
    static func isUnavailable(_ error: Error, requestedURL: URL) -> Bool {
        var layers = [error as NSError]
        let transient: Set<Int> = [NSURLErrorTimedOut, NSURLErrorCannotFindHost,
                                   NSURLErrorCannotConnectToHost, NSURLErrorDNSLookupFailed,
                                   NSURLErrorNetworkConnectionLost]
        for _ in 0..<4 {
            guard let candidate = layers.popLast() else { break }
            if candidate.domain == NSURLErrorDomain { return transient.contains(candidate.code) }
            guard candidate.domain == SUSparkleErrorDomain, candidate.code == 2001 else { return false }
            if let underlying = candidate.userInfo[NSUnderlyingErrorKey] as? NSError, underlying !== candidate {
                layers.append(underlying)
                continue
            }
            // Sparkle 2.9.6 exposes an HTTP status only in this specific downloader error.
            let message = candidate.localizedDescription
            guard message.hasPrefix("A network error occurred while downloading \(requestedURL.absoluteString). "),
                  message.hasSuffix(")"),
                  let opening = message.lastIndex(of: "("),
                  let status = Int(message[message.index(after: opening)..<message.index(before: message.endIndex)]) else {
                return false
            }
            return status == 404 || status == 429 || (500...599).contains(status)
        }
        return false
    }
}

@MainActor
final class SparkleMirrorCycle {
    enum Retry {
        case check
        case download(SparkleMirrorIdentity)
    }

    let configuration: SparkleMirrorConfiguration
    private let defaults: UserDefaults
    private var activeRetry: Retry?
    private var loadedAppcast = false
    private var failedPackage: SparkleMirrorIdentity?

    init(configuration: SparkleMirrorConfiguration, defaults: UserDefaults = .standard) {
        self.configuration = configuration
        self.defaults = defaults
    }

    private var floorKey: String { "MacKitMirrorFloor.\(configuration.primary.absoluteString)" }

    var feed: String? { activeRetry == nil ? nil : configuration.mirror.absoluteString }

    func didLoadAppcast() { loadedAppcast = true }

    func validate(_ item: SUAppcastItem) throws {
        // Sparkle verifies this bundle identity and Developer ID after extraction as well.
        // Delta retries first fall through to Sparkle's own full package selection.
        if item.isDeltaUpdate {
            if activeRetry == nil { return }
            throw rejection("备用更新源必须提供完整安装包。")
        }
        guard let identity = SparkleMirrorIdentity(bundleIdentifier: configuration.bundleIdentifier, item: item) else {
            // A primary info-only entry has no archive; leave Sparkle's native handling intact.
            if activeRetry == nil, item.fileURL == nil { return }
            throw rejection("更新包缺少可验证的标识。")
        }
        if activeRetry != nil,
           item.fileURL?.host != configuration.mirror.host || item.fileURL?.port != configuration.mirror.port {
            throw rejection("备用源提供了非备用主机的更新包。")
        }
        if case let .download(expected) = activeRetry, identity != expected {
            throw rejection("备用源未提供同一个更新包，请重新检查。")
        }
        if let data = defaults.data(forKey: floorKey),
           let floor = try? JSONDecoder().decode(SparkleMirrorIdentity.self, from: data) {
            let order = SUStandardVersionComparator.default.compareVersion(identity.build, toVersion: floor.build)
            if order == .orderedAscending || (order == .orderedSame && identity != floor) {
                throw rejection("更新源提供了旧版或不同的同版本更新包。")
            }
        }
        if let data = try? JSONEncoder().encode(identity) { defaults.set(data, forKey: floorKey) }
    }

    func failedDownload(_ item: SUAppcastItem, error: Error) {
        guard activeRetry == nil, let file = item.fileURL,
              SparkleMirrorTransport.isUnavailable(error, requestedURL: file) else { return }
        failedPackage = SparkleMirrorIdentity(bundleIdentifier: configuration.bundleIdentifier, item: item)
    }

    func finish(error: Error?) -> Retry? {
        defer { activeRetry = nil; loadedAppcast = false; failedPackage = nil }
        guard let error, activeRetry == nil else { return nil }
        if let failedPackage,
           (error as NSError).domain == SUSparkleErrorDomain,
           (error as NSError).code == 2001 { return .download(failedPackage) }
        if !loadedAppcast, SparkleMirrorTransport.isUnavailable(error, requestedURL: configuration.primary) { return .check }
        return nil
    }

    func retry(_ retry: Retry) { activeRetry = retry }

    private func rejection(_ message: String) -> NSError {
        NSError(domain: "MacKitUpdater.UpdateMirror", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
}
