import Foundation

@main enum LibraryAndIndoorHUDPolicySelfTest {
    struct Ride { let id: String; let day: Int; let route: Bool }
    static func main() {
        var checks = 0
        func check(_ ok: @autoclosure () -> Bool, _ why: String) {
            guard ok() else { fatalError(why) }
            checks += 1
        }
        let original = Ride(id:"a",day:1,route:true)
        let latest = Ride(id:"b",day:4,route:true)
        let reverse = Ride(id:"reverse",day:3,route:true)
        let absent = Ride(id:"noGPS",day:2,route:false)
        let links = ["a":"a","b":"a","reverse":"reverse"]
        func grouped(_ rides: [Ride]) -> [LibraryRouteDisplayGroup<Ride>] {
            LibraryRouteDisplayPolicy.groups(rides, memberships: links, id: { $0.id },
                date: { Date(timeIntervalSince1970:Double($0.day)) }, hasRoute: { $0.route })
        }
        let all = grouped([original,latest,reverse,absent])
        check(all.map(\.id) == ["a","reverse","noGPS"],"newest group first, opposite route separate")
        check(all[0].members.map(\.id) == ["b","a"],"all original rides preserved newest first")
        check(all[0].representative.id == "a","canonical preview preserved")
        check(grouped([latest,reverse,absent]).first?.id == "a","stable group after canonical removal")
        check(grouped([latest,reverse,absent]).first?.representative.id == "b","remaining representative used")
        check(grouped([absent]).first?.representative.route == false,"no synthetic GPS")
        check(grouped([]).isEmpty,"empty library")
        check(grouped([reverse,latest,absent,original]).map(\.id) == all.map(\.id),"independent of enumeration")
        let tied = grouped([Ride(id:"z",day:4,route:true), latest, original])
        check(tied.map(\.id) == ["a","z"],"deterministic equal-date groups")
        check(IndoorHUDPolicy.measuredPower(nil) == "– W", "absent power not zero")
        check(IndoorHUDPolicy.measuredPower(0) == "0 W", "real zero is measured")
        check(IndoorHUDPolicy.measuredPower(251) == "251 W", "measured power")
        check(IndoorHUDPolicy.measuredPower(-1) == "– W" && IndoorHUDPolicy.measuredPower(5001) == "– W", "invalid power")
        check(IndoorHUDPolicy.demoPower(250) == "250 W", "demo target")
        check(IndoorHUDPolicy.demoPower(.nan) == "– W" && IndoorHUDPolicy.demoPower(.infinity) == "– W", "nonfinite demo input")
        check(IndoorHUDPolicy.grade(nil) == "– %" && IndoorHUDPolicy.grade(.nan) == "– %", "unknown terrain")
        check(IndoorHUDPolicy.grade(0.06) == "+6.0 %" && IndoorHUDPolicy.grade(-0.04) == "-4.0 %", "fraction conversion")
        check(IndoorHUDPolicy.confirmedTrainerGrade(6,activeControl:false) == "– %", "stale trainer grade suppressed")
        check(IndoorHUDPolicy.confirmedTrainerGrade(6,activeControl:true) == "+6.0 %", "trainer grade already percent")
        check(IndoorHUDPolicy.confirmedTrainerGrade(nil,activeControl:true) == "– %", "no acknowledged value")
        check(IndoorHUDPolicy.pulse(nil) == "– bpm" && IndoorHUDPolicy.pulse(150) == "150 bpm", "pulse provenance")
        check(IndoorHUDPolicy.cadence(nil) == "– rpm" && IndoorHUDPolicy.cadence(0) == "0 rpm", "cadence provenance")
        print("\(checks)/\(checks) library display grouping and indoor HUD assertions passed")
    }
}
