import Foundation

@main
struct IndoorTrainerStartIntentSelfTest {
    static func main() {
        var assertions = 0
        func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
            assertions += 1
            precondition(condition(), message)
        }
        let first = UUID()
        let other = UUID()

        // Connected sensors are not, by themselves, a user request.
        var intent = IndoorTrainerStartIntent()
        expect(intent.consume(selectedTrainer: first, rideIsActive: true,
                              prerequisitesReady: true) == nil, "no implicit request")
        expect(!intent.preserveOnTrainerChange(from: nil, to: first), "connection alone does not arm")

        // Reproduces Build 440's late selection/telemetry failure: 1,200
        // 30-Hz view ticks represent 40 seconds, beyond its old 10-s expiry.
        intent.request(selectedTrainer: nil)
        for _ in 0..<1200 {
            expect(intent.consume(selectedTrainer: nil, rideIsActive: true,
                                  prerequisitesReady: false) == nil, "wait for first trainer")
            expect(intent.isPending, "initial discovery does not expire")
        }
        expect(intent.preserveOnTrainerChange(from: nil, to: first), "first selection preserves request")
        expect(intent.trainerID == first, "request binds selected trainer")
        for _ in 0..<1200 {
            expect(intent.consume(selectedTrainer: first, rideIsActive: true,
                                  prerequisitesReady: false) == nil, "route/telemetry may arrive late")
        }
        expect(intent.consume(selectedTrainer: first, rideIsActive: true,
                              prerequisitesReady: true) == first, "ready selected trainer consumes once")
        expect(!intent.isPending && intent.trainerID == nil, "consumed before transport")
        expect(intent.consume(selectedTrainer: first, rideIsActive: true,
                              prerequisitesReady: true) == nil, "no repeated start on later tick")

        // SwiftUI can deliver the first selected ID to a polling tick before
        // its onChange callback. Even fully ready telemetry must wait for that
        // callback; otherwise its late delivery would stop the new session.
        intent.request(selectedTrainer: nil)
        expect(intent.consume(selectedTrainer: first, rideIsActive: true,
                              prerequisitesReady: true) == nil, "poll cannot start before initial onChange")
        expect(intent.trainerID == nil && intent.isPending, "poll leaves initial trainer unbound")
        expect(intent.preserveOnTrainerChange(from: nil, to: first), "late first onChange preserves request")
        expect(intent.preserveOnTrainerChange(from: first, to: first), "idempotent observation")
        expect(intent.consume(selectedTrainer: first, rideIsActive: true,
                              prerequisitesReady: true) == first, "start only after selection callback")
        expect(intent.consume(selectedTrainer: first, rideIsActive: true,
                              prerequisitesReady: true) == nil, "initial callback race still consumes once")

        intent.request(selectedTrainer: first)
        expect(!intent.preserveOnTrainerChange(from: first, to: nil), "disconnect cancels")
        expect(!intent.preserveOnTrainerChange(from: nil, to: first), "reconnect does not rearm")
        expect(intent.consume(selectedTrainer: first, rideIsActive: true,
                              prerequisitesReady: true) == nil, "no auto-resume after disconnect")

        intent.request(selectedTrainer: first)
        expect(!intent.preserveOnTrainerChange(from: first, to: other), "replacement cancels")
        expect(!intent.isPending, "replacement leaves no pending request")
        intent.request(selectedTrainer: first)
        expect(intent.consume(selectedTrainer: other, rideIsActive: true,
                              prerequisitesReady: true) == nil, "poll also rejects replacement")
        expect(!intent.isPending, "replacement before callback cancels")
        intent.request(selectedTrainer: first)
        expect(intent.consume(selectedTrainer: nil, rideIsActive: true,
                              prerequisitesReady: false) == nil, "poll sees lost bound trainer")
        expect(!intent.isPending, "loss before callback cancels")

        for label in ["pause", "background", "demo", "dismiss"] {
            intent.request(selectedTrainer: first)
            expect(intent.consume(selectedTrainer: first, rideIsActive: false,
                                  prerequisitesReady: true) == nil, "inactive ride cancels: " + label)
            expect(intent.consume(selectedTrainer: first, rideIsActive: true,
                                  prerequisitesReady: true) == nil, "return cannot restart: " + label)
        }
        intent.request(selectedTrainer: first)
        intent.cancel()
        expect(intent.consume(selectedTrainer: first, rideIsActive: true,
                              prerequisitesReady: true) == nil, "explicit stop/cancel remains terminal")
        intent.request(selectedTrainer: first)
        expect(intent.consume(selectedTrainer: first, rideIsActive: true,
                              prerequisitesReady: true) == first, "new explicit user action can start")
        expect(intent.consume(selectedTrainer: first, rideIsActive: true,
                              prerequisitesReady: true) == nil, "failed/rejected transport is not retried")
        print("IndoorTrainerStartIntentSelfTest: \(assertions) assertions passed")
    }
}
