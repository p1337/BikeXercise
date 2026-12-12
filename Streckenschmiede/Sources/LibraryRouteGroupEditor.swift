import SwiftUI

struct LibraryRouteRideSummary: Identifiable, Sendable {
    let id: String
    let title: String
    let date: Date
    let hasRoute: Bool
}

struct LibraryRouteGroupEditor: View {
    let selectedRideID: String
    let rides: [LibraryRouteRideSummary]
    let onChanged: (LibraryRouteMembershipSnapshot) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var snapshot: LibraryRouteMembershipSnapshot
    @State private var targetGroup = ""
    @State private var pending: Edit?
    @State private var busy = false
    @State private var message = ""

    private enum Edit: Sendable {
        case merge(source: String, target: String)
        case separate(String)
    }

    init(selectedRideID: String, rides: [LibraryRouteRideSummary],
         snapshot: LibraryRouteMembershipSnapshot,
         onChanged: @escaping (LibraryRouteMembershipSnapshot) -> Void) {
        self.selectedRideID = selectedRideID
        self.rides = rides
        self.onChanged = onChanged
        _snapshot = State(initialValue: snapshot)
    }

    private var groups: [LibraryRouteDisplayGroup<LibraryRouteRideSummary>] {
        LibraryRouteDisplayPolicy.groups(rides, memberships: snapshot.memberships,
            id: { $0.id }, date: { $0.date }, hasRoute: { $0.hasRoute })
    }

    private var selectedGroup: LibraryRouteDisplayGroup<LibraryRouteRideSummary>? {
        groups.first { $0.id == snapshot.groupID(for: selectedRideID) }
    }

    var body: some View {
        NavigationStack {
            Form {
                if !message.isEmpty { Text(message).foregroundStyle(.orange) }
                if let group = selectedGroup {
                    Section("Fahrten dieser Strecke") {
                        ForEach(group.members) { ride in
                            VStack(alignment: .leading, spacing: 5) {
                                Text(ride.title).font(.subheadline)
                                Text(ride.date, format: .dateTime.day().month().year().hour().minute())
                                    .font(.caption).foregroundStyle(.secondary)
                                if snapshot.manualRideIDs.contains(ride.id) {
                                    Label("Manuell zugeordnet", systemImage: "hand.point.up.left")
                                        .font(.caption2).foregroundStyle(.secondary)
                                }
                                if group.members.count > 1 {
                                    Button("Als eigene Strecke führen") { pending = .separate(ride.id) }
                                        .font(.caption).disabled(busy)
                                }
                            }.padding(.vertical, 3)
                        }
                    }
                    if groups.count > 1 {
                        Section("Mit anderer Strecke zusammenführen") {
                            Picker("Zielstrecke", selection: $targetGroup) {
                                Text("Strecke auswählen").tag("")
                                ForEach(groups.filter { $0.id != group.id }) { candidate in
                                    Text(label(candidate)).tag(candidate.id)
                                }
                            }
                            Button("Streckengruppen zusammenführen") {
                                pending = .merge(source: group.id, target: targetGroup)
                            }.disabled(busy || targetGroup.isEmpty || targetGroup == group.id)
                        }
                    }
                    Section {
                        Text("Du änderst die Zuordnung in der Bibliothek. Einzelne Fahrten, Originaldateien, Videos und Trainings bleiben erhalten. Manuelle Zusammenführungen und Trennungen bleiben auch nach erneuter automatischer Zuordnung bestehen.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                } else {
                    Text("Die ausgewählte Fahrt ist nicht mehr in der Bibliothek verfügbar.")
                }
                if busy { ProgressView("Zuordnung wird gespeichert …") }
            }
            .navigationTitle("Strecke verwalten")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() }.disabled(busy) } }
            .interactiveDismissDisabled(busy)
            .confirmationDialog("Streckenzuordnung ändern?", isPresented: Binding(
                get: { pending != nil }, set: { if !$0 { pending = nil } }), presenting: pending) { edit in
                    Button(buttonTitle(edit)) { pending = nil; Task { await apply(edit) } }
                    Button("Abbrechen", role: .cancel) { pending = nil }
                } message: { edit in
                    Text(explanation(edit))
                }
        }
    }

    private func label(_ group: LibraryRouteDisplayGroup<LibraryRouteRideSummary>) -> String {
        group.representative.title + " · " + group.representative.date.formatted(date: .numeric, time: .omitted) +
            " · \(group.members.count) Fahrten"
    }

    private func buttonTitle(_ edit: Edit) -> String {
        switch edit {
        case .merge: return "Zusammenführen"
        case .separate: return "Als eigene Strecke führen"
        }
    }

    private func explanation(_ edit: Edit) -> String {
        switch edit {
        case .merge(let source, let target):
            let sourceCount = groups.first(where: { $0.id == source })?.members.count ?? 0
            let targetCount = groups.first(where: { $0.id == target })?.members.count ?? 0
            return "\(sourceCount) und \(targetCount) Fahrten gemeinsam unter der ausgewählten Zielstrecke anzeigen? Die Fahrtdaten bleiben einzeln erhalten."
        case .separate:
            return "Diese Fahrt bekommt eine eigene Streckengruppe. Eine spätere automatische Zuordnung hebt diese Trennung nicht auf."
        }
    }

    @MainActor private func apply(_ edit: Edit) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        let expected = snapshot
        let known = Set(rides.map(\.id))
        do {
            let updated = try await Task.detached(priority: .userInitiated) {
                switch edit {
                case .merge(let source, let target):
                    return try UnifiedRideStore.mergeRouteGroups(source: source, target: target,
                        knownRideIDs: known, expected: expected)
                case .separate(let id):
                    return try UnifiedRideStore.separateRouteRide(id, knownRideIDs: known, expected: expected)
                }
            }.value
            snapshot = updated
            targetGroup = ""
            message = "Streckenzuordnung gespeichert."
            onChanged(updated)
        } catch {
            message = error.localizedDescription
            if let current = try? UnifiedRideStore.routeMembershipSnapshot() {
                snapshot = current
                targetGroup = ""
                onChanged(current)
            }
        }
    }
}
