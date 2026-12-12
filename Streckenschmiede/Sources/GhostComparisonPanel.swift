import SwiftUI

struct GhostComparisonPanel: View {
    @ObservedObject var controller: GhostReplayController
    var compact = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Label("Ghostrider", systemImage: "figure.outdoor.cycle")
                    .font(.caption.bold())
                Spacer(minLength: 4)
                Menu {
                    Picker("Referenzen", selection: Binding(get: { controller.displayMode }, set: controller.setDisplayMode)) {
                        ForEach(GhostReplayController.DisplayMode.allCases, id: \.self) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                } label: {
                    Image(systemName: "arrow.left.arrow.right").frame(width: 24, height: 24)
                }.accessibilityLabel("Ghost-Referenz wechseln")
                Button { controller.setEnabled(!controller.enabled) } label: {
                    Image(systemName: controller.enabled ? "eye" : "eye.slash")
                        .frame(width: compact ? 24 : 32, height: compact ? 24 : 32)
                }.buttonStyle(.plain)
                    .accessibilityLabel(controller.enabled ? "Ghost ausblenden" : "Ghost anzeigen")
            }
            if controller.isLoading {
                HStack { ProgressView(); Text("Referenzen werden geprüft …") }.font(.caption)
            } else if !controller.enabled {
                Text("Ausgeblendet").font(.caption)
            } else {
                if let references = controller.references {
                    Text(references.basis.title).font(.system(size: 10)).foregroundStyle(.secondary)
                }
                if let frame = controller.frame {
                    ForEach(controller.visibleComparisons) { comparison in
                        comparisonRow(comparison)
                    }
                    if !frame.comparisons.isEmpty, controller.visibleComparisons.isEmpty {
                        Text("Diese Referenz ist nicht verfügbar.").font(.caption2)
                    }
                    if let state = stateText(frame.state, basis: frame.basis) {
                        Text(state).font(.caption2).foregroundStyle(.secondary)
                    }
                } else if let references = controller.references, !references.entries.isEmpty {
                    ForEach(references.entries.filter { controller.displayMode.includes($0.role) }) { entry in
                        HStack {
                            Text(entry.role.rawValue).foregroundStyle(color(entry.role))
                            Spacer(minLength: 4)
                            Text(duration(entry.reference.duration)).monospacedDigit()
                        }.font(.caption)
                    }
                    Text("Start am Streckenanfang").font(.caption2).foregroundStyle(.secondary)
                }
                if let message = controller.message { Text(message).font(.caption2) }
                if !compact, let references = controller.references {
                    ForEach(Array(references.notices.enumerated()), id: \.offset) { _, notice in
                        Text(notice).font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .padding(compact ? 8 : 10)
        .frame(maxWidth: compact ? 188 : .infinity, alignment: .leading)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
        .accessibilityElement(children: .contain)
    }

    private func comparisonRow(_ comparison: GhostLiveFrame.Comparison) -> some View {
        let time = abs(comparison.timeDifference) < 0.05 ? 0 : comparison.timeDifference
        let distance = abs(comparison.distanceDifference) < 0.5 ? 0 : comparison.distanceDifference
        let direction = time == 0 ? "Gleich" : (time > 0 ? "Zurück" : "Vorn")
        return VStack(alignment: .leading, spacing: 2) {
            Text(comparison.role.rawValue).font(.caption.bold()).foregroundStyle(color(comparison.role))
            Text(String(format: "%@ %+.1f s · %+.3f km", direction, time, distance / 1000))
                .font(.caption.monospacedDigit())
                .foregroundStyle(abs(comparison.timeDifference) < 0.05 ? Color.primary :
                    (comparison.timeDifference > 0 ? Color.red : Color.green))
            if !compact {
                Text(abs(comparison.timeDifference) < 0.05 ? "Gleichauf" :
                    (comparison.timeDifference > 0 ? "Du liegst zurück" : "Du liegst vorn"))
                    .font(.system(size: 10)).foregroundStyle(.secondary)
                if comparison.referenceFinished { Text("Ghost im Ziel").font(.system(size: 10)).foregroundStyle(.secondary) }
            }
        }
    }

    private func color(_ role: GhostReferenceSet.Role) -> Color { role == .best ? .purple : .cyan }
    private func duration(_ seconds: Double) -> String {
        let s = max(0, Int(seconds.rounded()))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
            : String(format: "%d:%02d", s / 60, s % 60)
    }
    private func stateText(_ state: GhostLiveFrame.State, basis: GhostTimeBasis) -> String? {
        switch state {
        case .waitingStart: return "Zum Streckenanfang fahren; dort beginnt der Vergleich."
        case .running: return nil
        case .paused: return basis == .active ? "Pause – Ghost-Zeit angehalten" : "Pause – Gesamtzeit läuft weiter"
        case .finished: return "Ziel erreicht · Ergebnis eingefroren"
        case .unavailable(let reason): return reason
        }
    }
}
