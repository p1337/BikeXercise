import Foundation

@main enum LiveLocationDisplaySelfTest {
    static func main() {
        var checks = 0
        func check(_ condition: @autoclosure () -> Bool, _ why: String) {
            precondition(condition(), why); checks += 1
        }
        let now = Date(timeIntervalSince1970: 1_000)
        func observation(age: Double, accuracy: Double = 5, latitude: Double = 50,
                         longitude: Double = 10) -> LiveLocationDisplayPolicy.Observation {
            .init(latitude: latitude, longitude: longitude, horizontalAccuracy: accuracy,
                  timestamp: now.addingTimeInterval(-age))
        }
        func select(_ values: [LiveLocationDisplayPolicy.Observation], after previous: Date? = nil) -> Int? {
            LiveLocationDisplayPolicy.newestIndex(in: values, after: previous, receivedAt: now)
        }
        let latest = observation(age: 1), older = observation(age: 10)
        check(select([]) == nil, "empty batch leaves display untouched")
        check(select([latest, older]) == 0, "last array element cannot rewind the newest live fix")
        check(select([older, latest]) == 1, "selection does not depend on batch order")
        check(select([older], after: latest.timestamp) == nil, "late older callback cannot move the map backward")
        check(select([latest], after: latest.timestamp) == nil, "same timestamp cannot repeat or replace the live fix")
        check(select([observation(age: 1, latitude: 51)], after: latest.timestamp) == nil,
              "different coordinate with reused timestamp cannot replace the live fix")
        check(select([older, latest], after: now.addingTimeInterval(-5)) == 1,
              "new eligible fix survives an older batch member")
        check(select([observation(age: 0)], after: latest.timestamp) == 0, "new forward fix resumes normally")
        check(select([observation(age: 0, accuracy: 100), latest]) == 1,
              "newer inaccurate fix cannot hide a valid newer-than-display candidate")
        check(select([observation(age: 1, accuracy: 9), latest]) == 1,
              "initial equal-time batch selects the better accuracy")
        check(select([latest, observation(age: 1, accuracy: 9)]) == 0,
              "worse equal-time batch member cannot replace the chosen fix")
        for age in [-31.0, -30, 30, 31] {
            check(select([observation(age: age)]) == nil, "original strict thirty-second live freshness retained")
        }
        for accuracy in [-1.0, 100, Double.nan, .infinity] {
            check(select([observation(age: 0, accuracy: accuracy)]) == nil,
                  "invalid live accuracy is rejected")
        }
        check(select([observation(age: 0, accuracy: 0)]) == 0, "zero uncertainty remains a valid reported accuracy")
        for (lat, lon) in [(Double.nan, 10.0), (50, .infinity), (91, 10), (50, 181)] {
            check(select([observation(age: 0, latitude: lat, longitude: lon)]) == nil,
                  "invalid map coordinate cannot become the live position")
        }
        var displayed: Date? = nil
        for batch in [[older], [latest], [older], [latest], [observation(age: 0)]] {
            if let index = select(batch, after: displayed) {
                let next = batch[index].timestamp
                check(displayed.map { next > $0 } ?? true, "actual published timestamps advance monotonically")
                displayed = next
            }
        }
        check(displayed == now, "a delayed callback cannot stall subsequent fresh updates")
        print("\(checks)/\(checks) live location-display assertions passed")
    }
}
