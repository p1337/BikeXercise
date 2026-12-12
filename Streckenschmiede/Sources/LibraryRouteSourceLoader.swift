import Foundation
import CryptoKit

enum LibraryRouteSourceLoader {
    static func snapshot(source: SelectedRideReplaySource, localURL: URL?) throws -> SelectedRideReplaySnapshot {
        func fingerprint(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
        switch source {
        case .local:
            guard let localURL else { throw SelectedRideReplaySource.Failure.unavailable }
            return try SelectedRideReplaySnapshot.load(source: source, url: localURL, fingerprint: fingerprint)
        case .stored(let id):
            guard let data = try UnifiedRideStore.routeData(id: id) else { throw SelectedRideReplaySource.Failure.unavailable }
            return try SelectedRideReplaySnapshot(source: source, data: data, fingerprint: fingerprint)
        }
    }
}
