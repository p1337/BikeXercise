import Foundation
#if HEALTHKIT_ENABLED
import HealthKit
#endif

struct RiderHealthReadSnapshot {
    var readings: [RiderHealthReading] = []
    var birth: RiderHealthBirthReading?
    var failed: Set<RiderProfileInputField> = []
}

/// A read-only adapter for explicitly authorized local profile fields.
/// Querying on first display does not present an authorization prompt. Only
/// requestReadAccess, called by an explicit UI action, can ask for new access.
@MainActor final class RiderHealthReadAdapter {
    #if HEALTHKIT_ENABLED
    private let store = HKHealthStore()
    private struct Spec {
        let kind: RiderHealthReading.Kind
        let type: HKQuantityTypeIdentifier
        let unit: HKUnit
        let range: ClosedRange<Double>
    }
    private func spec(_ field: RiderProfileInputField) -> Spec? {
        switch field {
        case .weight: return Spec(kind: .weightKg, type: .bodyMass, unit: .gramUnit(with: .kilo), range: 20...250)
        case .height: return Spec(kind: .heightCm, type: .height, unit: .meterUnit(with: .centi), range: 80...250)
        case .restingHeartRate: return Spec(kind: .restingBPM, type: .restingHeartRate, unit: HKUnit.count().unitDivided(by: .minute()), range: 20...220)
        case .ftp: return Spec(kind: .cyclingFTPWatts, type: .cyclingFunctionalThresholdPower, unit: .watt(), range: 1...1500)
        default: return nil
        }
    }
    private func types(_ fields: Set<RiderProfileInputField>) -> Set<HKObjectType> {
        var result = Set<HKObjectType>()
        for field in fields {
            if field == .birthDate, let birth = HKObjectType.characteristicType(forIdentifier: .dateOfBirth) { result.insert(birth) }
            else if let s = spec(field), let type = HKObjectType.quantityType(forIdentifier: s.type) { result.insert(type) }
        }
        return result
    }
    #endif

    enum ReadError: Error { case unavailable, incomplete }

    var isAvailable: Bool {
        #if HEALTHKIT_ENABLED
        return HKHealthStore.isHealthDataAvailable()
        #else
        return false
        #endif
    }

    func requestReadAccess(fields: Set<RiderProfileInputField>) async throws {
        #if HEALTHKIT_ENABLED
        guard isAvailable else { throw ReadError.unavailable }
        let requested = types(fields)
        guard !requested.isEmpty else { return }
        try await store.requestAuthorization(toShare: [], read: requested)
        // Request success does NOT establish any per-type read authorization.
        #else
        throw ReadError.unavailable
        #endif
    }

    func read(fields: Set<RiderProfileInputField>, now: Date) async -> RiderHealthReadSnapshot {
        var result = RiderHealthReadSnapshot()
        #if HEALTHKIT_ENABLED
        guard isAvailable else { result.failed = fields; return result }
        for field in fields.sorted(by: { $0.rawValue < $1.rawValue }) {
            if Task.isCancelled { return RiderHealthReadSnapshot() }
            do {
                if field == .birthDate {
                    let parts = try store.dateOfBirthComponents()
                    if let y = parts.year, let m = parts.month, let d = parts.day {
                        let date = RiderBirthDate(year: y, month: m, day: d)
                        let retrievedAt = Date()
                        if date.isValid(on: RiderBirthDate.localDay(retrievedAt)) {
                            result.birth = RiderHealthBirthReading(date: date, retrievedAt: retrievedAt)
                        }
                    }
                } else if let s = spec(field), let type = HKObjectType.quantityType(forIdentifier: s.type) {
                    result.readings += try await latestGroup(type: type, spec: s, now: now)
                }
            } catch { result.failed.insert(field) }
        }
        #else
        result.failed = fields
        #endif
        return result
    }

    #if HEALTHKIT_ENABLED
    private func sampleQuery(type: HKQuantityType, predicate: NSPredicate, limit: Int) async throws -> [HKQuantitySample] {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<[HKQuantitySample], Error>) in
            let query = HKSampleQuery(sampleType: type, predicate: predicate, limit: limit,
                                      sortDescriptors: [NSSortDescriptor(key: HKSampleSortIdentifierEndDate, ascending: false)]) { _, samples, error in
                if let error { continuation.resume(throwing: error); return }
                guard let samples, let typed = samples as? [HKQuantitySample] else {
                    continuation.resume(throwing: ReadError.incomplete); return
                }
                continuation.resume(returning: typed)
            }
            store.execute(query)
        }
    }

    /// Retrieve a bounded latest timestamp group, not the whole health history.
    /// A one-sample query alone would silently hide conflicting same-time data.
    /// Fail closed on truncated tie groups or repeatedly malformed timestamps.
    private func latestGroup(type: HKQuantityType, spec s: Spec, now: Date) async throws -> [RiderHealthReading] {
        let min = HKQuery.predicateForQuantitySamples(with: .greaterThanOrEqualTo, quantity: HKQuantity(unit: s.unit, doubleValue: s.range.lowerBound))
        let max = HKQuery.predicateForQuantitySamples(with: .lessThanOrEqualTo, quantity: HKQuantity(unit: s.unit, doubleValue: s.range.upperBound))
        let beforeNow = NSPredicate(format: "%K <= %@", HKPredicateKeyPathEndDate, now as NSDate)
        let base = [min, max, beforeNow]
        return try await RiderHealthLatestGroupPolicy.read(kind: s.kind, now: now, head: { olderThan in
            var predicates = base
            if let olderThan { predicates.append(NSPredicate(format: "%K < %@", HKPredicateKeyPathEndDate, olderThan as NSDate)) }
            return try await self.sampleQuery(type: type, predicate: NSCompoundPredicate(andPredicateWithSubpredicates: predicates), limit: 1).first?.endDate
        }, ties: { timestamp in
            let equalTime = NSPredicate(format: "%K == %@", HKPredicateKeyPathEndDate, timestamp as NSDate)
            let group = try await self.sampleQuery(type: type, predicate: NSCompoundPredicate(andPredicateWithSubpredicates: base + [equalTime]), limit: RiderHealthLatestGroupPolicy.maximumTies + 1)
            let readings = group.map { sample -> RiderHealthReading in
                let source = sample.sourceRevision.source
                return RiderHealthReading(kind: s.kind, value: sample.quantity.doubleValue(for: s.unit), measuredAt: sample.endDate,
                                          sourceBundleID: source.bundleIdentifier, sourceName: source.name)
            }
            return RiderHealthLatestGroupPolicy.Group(timestamp: timestamp, receivedCount: group.count,
                allTimestampsMatch: group.allSatisfy({ $0.endDate == timestamp }), readings: readings)
        })
    }
    #endif
}
