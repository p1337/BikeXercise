import SwiftUI

@MainActor
struct ProFeatureBadge: View {
    let feature: ProFeature
    @ObservedObject private var access = ProAccessStore.shared
    @State private var showsHint = false

    var body: some View {
        Button { showsHint = true } label: {
            Text("PRO")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(Color.green.opacity(access.hasPro ? 1 : 0.6))
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(Color.green.opacity(access.hasPro ? 0.14 : 0.06), in: Capsule())
                .overlay(Capsule().stroke(Color.green.opacity(access.hasPro ? 0.35 : 0.18), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Pro: \(feature.title)")
        .accessibilityHint(access.hasPro ? "Für dich freigeschaltet" : feature.lockedHint)
        .popover(isPresented: $showsHint) {
            Text(access.hasPro ? "Diese Pro-Funktion ist für dich freigeschaltet." : feature.lockedHint)
                .font(.callout)
                .padding()
                .frame(maxWidth: 270)
                .presentationCompactAdaptation(.popover)
        }
    }
}
