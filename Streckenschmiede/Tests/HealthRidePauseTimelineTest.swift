import Foundation
@main struct Test {
    static func main() throws {
        var count = 0
        func check(_ condition: Bool, _ why: String = "") { precondition(condition, why); count += 1 }
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        func d(_ s: Double) -> Date { start.addingTimeInterval(s) }
        let encoder = JSONEncoder(), decoder = JSONDecoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        decoder.dateDecodingStrategy = .millisecondsSince1970
        for gap in [0.0, 0.25, 1, 10, 30, 100] {
            for ride in [1.0, 10, 100] {
                for n in 0...40 {
                    var t = HealthRidePauseTimeline(startedAt: start)
                    var cursor = 0.0
                    for _ in 0..<n {
                        cursor += ride; t.pause(at: d(cursor)); cursor += gap; t.resume(at: d(cursor))
                    }
                    cursor += ride; t.finish(at: d(cursor))
                    let p = t.exactPauses(start: start, end: d(cursor))
                    check(p != nil, "exact timeline")
                    check(p!.count == (gap > 0 ? n : 0))
                    check(abs(p!.reduce(0) { $0 + $1.end.timeIntervalSince($1.start) } - Double(n)*gap) < 1e-8)
                    check(p!.allSatisfy{ !$0.endedByFinish })
                    let loaded = try decoder.decode(HealthRidePauseTimeline.self, from: encoder.encode(t))
                    check(loaded == t)
                    check(loaded.exactPauses(start: start, end: d(cursor)) == p)
                    check(t.exactPauses(start: start, end: d(cursor+1)) == nil)
                }
            }
        }
        var t = HealthRidePauseTimeline(startedAt: start)
        t.pause(at: d(10)); t.finish(at: d(30))
        let p = t.exactPauses(start: start, end: d(30))!
        check(p.count == 1 && p[0].start == d(10) && p[0].end == d(30) && p[0].endedByFinish)
        var recovered = HealthRidePauseTimeline(startedAt: start)
        recovered.pause(at: d(10)); recovered.markUnknownInterruption(); recovered.resume(at: d(100)); recovered.finish(at: d(200))
        check(recovered.exactPauses(start: start, end: d(200)) == nil)
        var invalid = HealthRidePauseTimeline(startedAt: start)
        invalid.pause(at: d(10)); invalid.resume(at: d(9)); invalid.finish(at: d(20)); check(!invalid.reliable)
        var dup = HealthRidePauseTimeline(startedAt: start)
        dup.pause(at: d(10)); dup.pause(at: d(11)); dup.finish(at: d(20)); check(!dup.reliable)
        var noPause = HealthRidePauseTimeline(startedAt: start)
        noPause.resume(at: d(10)); check(!noPause.reliable)
        var future = HealthRidePauseTimeline(startedAt: start)
        future.finish(at: d(20)); future.pause(at: d(21)); check(!future.reliable)
        var zero = HealthRidePauseTimeline(startedAt: start)
        zero.finish(at: start); check(zero.exactPauses(start: start,end: start) == nil)
        var many = HealthRidePauseTimeline(startedAt: start)
        for i in 0...HealthRidePauseTimeline.maximumPauses { many.pause(at:d(Double(2*i+1))); many.resume(at:d(Double(2*i+2))) }
        check(!many.reliable)
        // Decode deliberately corrupted, but syntactically valid, evidence.
        var json = try JSONSerialization.jsonObject(with: encoder.encode(t)) as! [String:Any]
        var pauses = json["pauses"] as! [[String:Any]]
        pauses[0]["end"] = start.timeIntervalSince1970*1000 - 1000
        json["pauses"] = pauses
        let corrupt = try decoder.decode(HealthRidePauseTimeline.self, from: JSONSerialization.data(withJSONObject: json))
        check(corrupt.exactPauses(start: start,end: d(30)) == nil)
        print("\(count)/\(count) exact pause timeline assertions passed")
    }
}
