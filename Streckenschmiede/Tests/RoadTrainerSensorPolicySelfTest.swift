import Foundation

@main
struct RoadTrainerSensorPolicySelfTest {
    static var assertions = 0

    static func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        assertions += 1
        guard condition() else { fatalError(message) }
    }

    static func main() {
        var coast = RoadTrainerCrankEvidence()
        coast.receive(count: 10, ticks: 1024, at: 1)
        expect(coast.stationaryCadence(at: 1) == nil, "one packet establishes no stationary evidence")
        coast.receive(count: 10, ticks: 1024, at: 2)
        expect(coast.stationaryCadence(at: 2.9) == nil, "short inter-revolution gap must not become zero cadence")
        coast.receive(count: 10, ticks: 1024, at: 3)
        expect(coast.stationaryCadence(at: 3) == 0, "fresh unchanged crank packets yield zero after two seconds")
        coast.receive(count: 10, ticks: 1024, at: 4)
        expect(coast.stationaryCadence(at: 4) == 0, "ongoing coasting remains valid without restamping positive RPM")
        coast.receive(count: 11, ticks: 4096, at: 4.5)
        expect(coast.stationaryCadence(at: 4.5) == nil, "new crank motion immediately invalidates stationary evidence")
        coast.receive(count: 11, ticks: 4096, at: 5)
        expect(coast.stationaryCadence(at: 5.9) == nil, "the stationary interval restarts after real motion")
        coast.receive(count: 11, ticks: 4096, at: 6.5)
        expect(coast.stationaryCadence(at: 6.5) == 0, "next independent coasting interval is recognized")
        expect(coast.stationaryCadence(at: 8.501) == nil, "missing packets must not keep an ERG session alive")

        // A reconnect/receive gap cannot inherit an old stationary baseline.
        coast.receive(count: 11, ticks: 4096, at: 9)
        expect(coast.stationaryCadence(at: 9) == nil, "receive gap clears stationary baseline")
        coast.receive(count: 11, ticks: 4096, at: 10)
        expect(coast.stationaryCadence(at: 10) == nil, "one repeat after a gap is still insufficient")
        coast.receive(count: 11, ticks: 4096, at: 11)
        expect(coast.stationaryCadence(at: 11) == 0, "fresh evidence can be established after a gap")

        var wrap = RoadTrainerCrankEvidence()
        wrap.receive(count: .max, ticks: 65000, at: 0)
        wrap.receive(count: .max, ticks: 65000, at: 1)
        wrap.receive(count: .max, ticks: 65000, at: 2)
        expect(wrap.stationaryCadence(at: 2) == 0, "stationary state established before wrap")
        wrap.receive(count: 0, ticks: 100, at: 2.1)
        expect(wrap.stationaryCadence(at: 2.1) == nil, "counter rollover is motion, not stationary state")
        wrap.receive(count: 0, ticks: 101, at: 3)
        expect(wrap.stationaryCadence(at: 3) == nil, "changed event time cannot count as identical crank evidence")

        var invalid = RoadTrainerCrankEvidence()
        invalid.receive(count: 1, ticks: 1, at: 10)
        invalid.receive(count: 1, ticks: 1, at: 11)
        invalid.receive(count: 1, ticks: 1, at: 12)
        expect(invalid.stationaryCadence(at: 12) == 0, "valid baseline before invalid input")
        expect(invalid.stationaryCadence(at: .nan) == nil, "NaN clock rejected")
        expect(invalid.stationaryCadence(at: .infinity) == nil, "infinite clock rejected")
        expect(invalid.stationaryCadence(at: 11.9) == nil, "clock earlier than newest packet rejected")
        invalid.receive(count: 1, ticks: 1, at: 9)
        expect(invalid.stationaryCadence(at: 9) == nil, "backward receive time clears evidence")
        invalid.receive(count: 1, ticks: 1, at: .nan)
        expect(invalid.stationaryCadence(at: 12) == nil, "invalid receive time clears evidence")
        invalid.receive(count: 1, ticks: 1, at: -1)
        expect(invalid.stationaryCadence(at: 1) == nil, "negative receive time cannot seed evidence")

        var reset = RoadTrainerCrankEvidence()
        reset.receive(count: 1, ticks: 1, at: 0)
        reset.receive(count: 1, ticks: 1, at: 1)
        reset.receive(count: 1, ticks: 1, at: 2)
        reset = RoadTrainerCrankEvidence()
        expect(reset.stationaryCadence(at: 2) == nil, "connection-scoped reset discards every previous packet")
        print("RoadTrainerSensorPolicySelfTest: \(assertions) assertions passed")
    }
}
