import Foundation
@main struct OutdoorRecordingPolicySelfTest {
    static func main() {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(secondsFromGMT: 3600)!
        let now = cal.date(from: DateComponents(year: 2026,month:12,day:8,hour:12))!
        let yesterday = now.addingTimeInterval(-86400), earlier = now.addingTimeInterval(-60), future = now.addingTimeInterval(60)
        var count = 0
        func check(_ name: String,_ mode: OutdoorRecordingMode,_ phase: OutdoorRecordingPhase,_ event: OutdoorRecordingEvent,_ expected: OutdoorRecordingAction,auth: Bool = true,started: Date? = nil,stop: Date? = nil) {
            let c = OutdoorRecordingContext(mode: mode,phase: phase,authorized: auth,startedAt: started,manuallyStoppedAt: stop,now: now)
            let actual = OutdoorRecordingPolicy.decide(event,c,calendar:cal)
            precondition(actual == expected,"\(name): \(actual) != \(expected)"); count += 1; print("PASS \(name)")
        }
        check("automatic idle",.automatic,.idle,.automaticTick,.start)
        check("manual idle",.manual,.idle,.automaticTick,.none)
        check("manual day rollover idle",.manual,.idle,.automaticTick,.none,stop:yesterday)
        check("manual day rollover active",.manual,.active,.automaticTick,.none,started:yesterday)
        check("manual day rollover paused",.manual,.paused,.automaticTick,.none,started:yesterday)
        check("manual explicit start",.manual,.idle,.explicitStart,.start)
        check("manual explicit start clears prior stop on success",.manual,.idle,.explicitStart,.start,stop:earlier)
        check("manual explicit start requires authorization",.manual,.idle,.explicitStart,.requireAuthorization,auth:false)
        check("auto tick without authorization",.automatic,.idle,.automaticTick,.none,auth:false)
        check("automatic stop same day",.automatic,.idle,.automaticTick,.none,stop:earlier)
        check("automatic stop future clock",.automatic,.idle,.automaticTick,.none,stop:future)
        check("automatic next day",.automatic,.idle,.automaticTick,.start,stop:yesterday)
        check("automatic active no duplicate",.automatic,.active,.automaticTick,.none,started:earlier)
        check("automatic active rollover archive first",.automatic,.active,.automaticTick,.archive,started:yesterday)
        check("automatic paused rollover archive first",.automatic,.paused,.automaticTick,.archive,started:yesterday)
        check("auto manual pause preserved",.automatic,.paused,.automaticTick,.none,started:earlier)
        check("manual active explicit start no overwrite",.manual,.active,.explicitStart,.none)
        check("manual pause explicit start no overwrite",.manual,.paused,.explicitStart,.none)
        check("manual recovery waits",.manual,.recovery,.automaticTick,.none)
        check("manual start with recovery",.manual,.recovery,.explicitStart,.requireRecoveryDecision)
        check("manual explicit recovery",.manual,.recovery,.explicitResumeRecovery,.resumeRecovery)
        check("manual recovery requires authorization",.manual,.recovery,.explicitResumeRecovery,.requireAuthorization,auth:false)
        check("auto recover same day",.automatic,.recovery,.automaticTick,.resumeRecovery,started:earlier)
        check("auto archive old recovery",.automatic,.recovery,.automaticTick,.archive,started:yesterday)
        check("explicit stop active",.manual,.active,.explicitStop,.archive)
        check("explicit stop paused",.automatic,.paused,.explicitStop,.archive)
        check("explicit stop recovery",.manual,.recovery,.explicitStop,.archive)
        check("stop idle",.manual,.idle,.explicitStop,.none)
        for mode in [OutdoorRecordingMode.automatic,.manual] {
            for event in [OutdoorRecordingEvent.automaticTick,.explicitStart,.explicitResumeRecovery,.explicitStop] {
                check("failed archive barrier \(mode) \(event)",mode,.pendingArchive,event,.requireArchiveRetry)
            }
            for phase in [OutdoorRecordingPhase.idle,.active,.paused,.recovery,.pendingArchive] {
                check("mode change preserves \(mode) \(phase)",mode,phase,.modeChanged,.none)
            }
        }
        print("\(count) checks passed")
    }
}
