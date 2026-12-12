import SwiftUI
import WatchKit

@main @MainActor
struct BikeXerciseWatchApp: App {
    @WKApplicationDelegateAdaptor(PulseApplicationDelegate.self) private var appDelegate
    var body: some Scene { WindowGroup { WatchPulseView() } }
}

@MainActor final class PulseApplicationDelegate: NSObject, WKApplicationDelegate {
    func handleActiveWorkoutRecovery() {
        Task { await WatchPulseWorkout.shared.discardRecoveredSession() }
    }
}

@MainActor private struct WatchPulseView: View {
    @ObservedObject private var workout = WatchPulseWorkout.shared
    @State private var activity = WatchPulseActivity.indoorCycling
    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                Label("BikeXercise", systemImage: "bicycle").font(.headline)
                Text(workout.status).font(.footnote).multilineTextAlignment(.center)
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    if let bpm = workout.liveHeartRate(at: context.date) {
                        Text("\(Int(bpm.rounded())) bpm").font(.title2.monospacedDigit()).foregroundStyle(.green)
                    } else { Text("– bpm").font(.title2.monospacedDigit()).foregroundStyle(.secondary) }
                }
                if workout.canStart {
                    Picker("Radfahrt", selection: $activity) {
                        ForEach(WatchPulseActivity.allCases) { Text($0.title).tag($0) }
                    }
                    Button("Puls übertragen") { Task { await workout.start(activity) } }
                        .tint(.green)
                    Text("Auf dem iPhone unter Puls und Blutsauerstoff den Watch-Empfang einschalten. Eine echte Radfahrt und dieser Start aktivieren die Watch-Messung.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if workout.canStop {
                    Button(workout.isStarting ? "Abbrechen" : "Beenden und verwerfen", role: .destructive) {
                        workout.stopAndDiscard()
                    }
                }
                Text("Dieser Pulsmodus speichert kein zusätzliches Workout. Die Watch kann eigene Messungen in Health behalten. Deine Fahrt startest und speicherst du in der iPhone-App.")
                    .font(.footnote).foregroundStyle(.secondary)
            }.padding(.horizontal, 8)
        }
    }
}
