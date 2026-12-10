import Foundation

/// Identity of the selected history row, not its route-group representative.
enum SelectedRideReplaySource: Equatable, Sendable {
    case local(UUID)
    case stored(String)

    init?(recordID: String, localRideID: UUID?) {
        if let localRideID {
            guard recordID == "local-" + localRideID.uuidString else { return nil }
            self = .local(localRideID)
        } else {
            guard !recordID.isEmpty, !recordID.hasPrefix("local-"),
                  recordID.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }) else { return nil }
            self = .stored(recordID)
        }
    }

    var recordID: String {
        switch self {
        case .local(let id): return "local-" + id.uuidString
        case .stored(let id): return id
        }
    }

    var localRideID: UUID? {
        if case .local(let id) = self { return id }
        return nil
    }

    enum Failure: Error { case unavailable }

    func resolve(local: (UUID) -> URL?, stored: (String) throws -> URL) throws -> URL {
        switch self {
        case .local(let id):
            guard let url = local(id) else { throw Failure.unavailable }
            return url
        case .stored(let id): return try stored(id)
        }
    }
}
