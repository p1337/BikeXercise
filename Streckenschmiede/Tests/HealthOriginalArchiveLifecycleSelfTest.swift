import Foundation

@main enum HealthOriginalArchiveLifecycleSelfTest {
    enum Fault: Error, Equatable { case begin, archive, verify, resolve }
    static func main() throws {
        var n = 0
        func check(_ actual: Bool, _ why: String) { precondition(actual, why); n += 1 }
        func fails<E: Error & Equatable>(_ expected: E, _ body: () throws -> Void) {
            do { try body(); fatalError("expected failure") }
            catch { check((error as? E) == expected, "wrong error: \(error)") }
        }
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let id = UUID()
        let sample = RideSample(latitude: 1, longitude: 2, altitude: 3, horizontalAccuracy: 4, verticalAccuracy: -1,
            speedMetersPerSecond: 5, courseDegrees: -1, timestamp: date)
        let record = HealthRideOriginalSamples(rideID: id, startedAt: date, finalizedAt: date.addingTimeInterval(60), samples: [sample])
        let other = HealthRideOriginalSamples(rideID: UUID(), startedAt: date, finalizedAt: date.addingTimeInterval(60), samples: [sample])
        let invalid = HealthRideOriginalSamples(rideID: id, startedAt: date, finalizedAt: date.addingTimeInterval(60), samples: [])
        typealias Gate = HealthOriginalArchiveWriteGate
        try Gate.requireWritable(.missing, finalizedOriginal: nil); n += 1
        try Gate.requireWritable(.missing, finalizedOriginal: record); n += 1
        try Gate.requireWritable(.available(record), finalizedOriginal: record); n += 1
        for candidate in [nil, other, invalid] as [HealthRideOriginalSamples?] {
            fails(Gate.Failure.conflictingOriginal) { try Gate.requireWritable(.available(record), finalizedOriginal: candidate) }
        }
        for candidate in [nil, record] as [HealthRideOriginalSamples?] {
            fails(Gate.Failure.removalPending) { try Gate.requireWritable(.removalPending, finalizedOriginal: candidate) }
            fails(Gate.Failure.removed) { try Gate.requireWritable(.removed, finalizedOriginal: candidate) }
        }
        typealias Life = HealthOriginalArchiveLifecycle
        for fault in [nil, .begin, .archive, .verify, .resolve] as [Fault?] {
            for evidence in [HealthOriginalArchiveDeletionEvidence.confirmedAbsentFromValidArchive, .archiveAndGPXPresent, .unknown] {
                var calls: [String] = []
                func verify() throws -> HealthOriginalArchiveDeletionEvidence {
                    if fault == .verify { throw Fault.verify }
                    return evidence
                }
                do {
                    let result = try Life.delete(
                        begin: { calls.append("begin"); if fault == .begin { throw Fault.begin } },
                        deleteArchive: { calls.append("archive"); if fault == .archive { throw Fault.archive }; return [7] },
                        verifyAfterSuccess: { remaining in calls.append("success"); check(remaining == [7], "archive result forwarded"); return try verify() },
                        verifyAfterFailure: { calls.append("failure"); return try verify() },
                        resolve: { value in calls.append("resolve"); check(value == evidence, "same evidence passed to resolver"); if fault == .resolve { throw Fault.resolve } })
                    check(fault != .begin && fault != .archive, "must propagate transaction failure")
                    check(result.remaining == [7], "keep successful archive result")
                    let expectedPending = fault != nil || evidence != .confirmedAbsentFromValidArchive
                    check(result.originalCleanupPending == expectedPending, "cleanup requires positive evidence and successful resolve")
                    let expectedCalls = ["begin", "archive", "success"] + ((fault != .verify && evidence == .confirmedAbsentFromValidArchive) ? ["resolve"] : [])
                    check(calls == expectedCalls, "successful transaction order")
                } catch {
                    check((error as? Fault) == fault, "original transaction error propagated")
                    check(fault == .begin || fault == .archive, "must not misreport successful archive transaction")
                    check(calls == (fault == .begin ? ["begin"] : ["begin", "archive", "failure", "resolve"]), "failed transaction order")
                }
            }
        }
        // Cleanup failure while handling an archive error must not mask that error.
        for verificationThrows in [true, false] {
            var calls: [String] = []
            fails(Fault.archive) {
                _ = try Life.delete(begin: { calls.append("begin") }, deleteArchive: { () throws -> Int in calls.append("archive"); throw Fault.archive },
                    verifyAfterSuccess: { _ in fatalError("unexpected success") }, verifyAfterFailure: { calls.append("failure"); if verificationThrows { throw Fault.verify }; return .unknown },
                    resolve: { _ in calls.append("resolve"); throw Fault.resolve })
            }
            check(calls == ["begin", "archive", "failure"] + (verificationThrows ? [] : ["resolve"]), "failed cleanup order")
        }
        for known in [false, true] { for protected in [false, true] { for present in [false, true] { for gpx in [false, true] { for absent in [false, true] {
            let result = Life.recoveryEvidence(rideID: id, verifiedArchiveIDs: known ? (present ? [id] : []) : nil,
                verifiedGPXIDs: gpx ? [id] : [], verifiedAbsentGPXAndBackupIDs: absent ? [id] : [],
                protectedSessionIDs: protected ? [id] : [], sessionStateVerified: true)
            let expected: HealthOriginalArchiveDeletionEvidence = !known || protected ? .unknown : present ? (gpx && !absent ? .archiveAndGPXPresent : .unknown) : (absent && !gpx ? .confirmedAbsentFromValidArchive : .unknown)
            check(result == expected, "recovery evidence truth table")
        } } } } }
        check(Life.recoveryEvidence(rideID: id, verifiedArchiveIDs: [], verifiedGPXIDs: [], verifiedAbsentGPXAndBackupIDs: [id], protectedSessionIDs: [], sessionStateVerified: false) == .unknown, "unknown session never authorizes recovery")
        print("\(n)/\(n) archive lifecycle and write gate assertions passed")
    }
}
