import Foundation

/// One immutable, decoded history revision for the route and future Ghost consumers.
/// The digest is computed from exactly the same bytes as the decoded document.
struct SelectedRideReplaySnapshot {
    let source: SelectedRideReplaySource
    let document: GPXDocument
    let revisionSHA256: String

    init(source: SelectedRideReplaySource, data: Data,
         decode: (Data) throws -> GPXDocument = GPXCodec.parse(data:),
         fingerprint: (Data) -> String) throws {
        try Task.checkCancellation()
        guard data.count <= GPXCodec.maximumByteCount else { throw GPXCodecError.fileTooLarge }
        let document = try decode(data)
        guard document.primaryRoutePoints.count >= 2 else { throw SelectedRideReplaySource.Failure.unavailable }
        let digest = fingerprint(data)
        guard digest.utf8.count == 64, digest.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else {
            throw SelectedRideReplaySource.Failure.unavailable
        }
        try Task.checkCancellation()
        self.source = source
        self.document = document
        self.revisionSHA256 = digest
    }

    static func load(source: SelectedRideReplaySource, url: URL,
                     decode: (Data) throws -> GPXDocument = GPXCodec.parse(data:),
                     fingerprint: (Data) -> String) throws -> Self {
        let granted = url.startAccessingSecurityScopedResource()
        defer { if granted { url.stopAccessingSecurityScopedResource() } }
        let values = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard values.isRegularFile == true else { throw SelectedRideReplaySource.Failure.unavailable }
        if let size = values.fileSize, size > GPXCodec.maximumByteCount { throw GPXCodecError.fileTooLarge }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var data = Data()
        // Bound the actual read, including a file that grows after the size preflight.
        while true {
            try Task.checkCancellation()
            let remaining = GPXCodec.maximumByteCount - data.count
            guard let block = try handle.read(upToCount: min(64 * 1024, remaining + 1)), !block.isEmpty else { break }
            guard block.count <= remaining else { throw GPXCodecError.fileTooLarge }
            data.append(block)
        }
        return try Self(source: source, data: data, decode: decode, fingerprint: fingerprint)
    }
}
