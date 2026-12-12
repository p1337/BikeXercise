import SwiftUI

struct IndoorElevationProfileView: View {
    let snapshot: IndoorElevationProfile.Snapshot?
    let source: String

    var body: some View {
        VStack(spacing: 3) {
            HStack(spacing: 4) {
                Text("Höhenprofil · " + source)
                Spacer(minLength: 0)
                Text(snapshot?.currentElevation.map { String(format: "%.0f m", $0) } ?? "– m")
            }
            .font(.system(size: 10, weight: .semibold).monospacedDigit())
            .lineLimit(1).minimumScaleFactor(0.75)
            Canvas { context, size in
                guard let snapshot, size.width > 0, size.height > 0 else { return }
                let width = max(1, size.width - 6), height = max(1, size.height - 6)
                func x(_ meters: Double) -> CGFloat {
                    3 + CGFloat((meters - snapshot.range.lowerBound) /
                        (snapshot.range.upperBound - snapshot.range.lowerBound)) * width
                }
                func y(_ elevation: Double, range: ClosedRange<Double>) -> CGFloat {
                    3 + (1 - CGFloat((elevation - range.lowerBound) /
                        (range.upperBound - range.lowerBound))) * height
                }
                if let range = snapshot.elevationRange {
                    for segment in snapshot.segments {
                        var line = Path()
                        for (index, point) in segment.enumerated() {
                            let p = CGPoint(x: x(point.meters), y: y(point.elevation, range: range))
                            if index == 0 { line.move(to: p) } else { line.addLine(to: p) }
                            if segment.count == 1 {
                                context.fill(Path(ellipseIn: CGRect(x: p.x - 1.5, y: p.y - 1.5,
                                                                    width: 3, height: 3)), with: .color(.orange))
                            }
                        }
                        context.stroke(line, with: .color(.orange), lineWidth: 2)
                    }
                }
                var cursor = Path()
                cursor.move(to: CGPoint(x: x(snapshot.position), y: 0))
                cursor.addLine(to: CGPoint(x: x(snapshot.position), y: size.height))
                context.stroke(cursor, with: .color(.white.opacity(0.75)),
                               style: StrokeStyle(lineWidth: 1, dash: [2, 2]))
                if let elevation = snapshot.currentElevation, let range = snapshot.elevationRange {
                    let p = CGPoint(x: x(snapshot.position), y: y(elevation, range: range))
                    context.fill(Path(ellipseIn: CGRect(x: p.x - 3, y: p.y - 3, width: 6, height: 6)),
                                 with: .color(.white))
                }
            }
            .frame(height: 34)
            .clipped()
            HStack(spacing: 4) {
                if let snapshot {
                    Text(offset(snapshot.range.lowerBound - snapshot.position))
                    Spacer(minLength: 0)
                    Text(snapshot.elevationRange == nil ? "Höhe fehlt" : (snapshot.hasGaps ? "Lücken" : ""))
                        .foregroundStyle(snapshot.hasGaps ? Color.orange : Color.secondary)
                    Spacer(minLength: 0)
                    Text(offset(snapshot.range.upperBound - snapshot.position))
                } else {
                    Text("Höhenprofil nicht verfügbar")
                }
            }
            .font(.system(size: 9).monospacedDigit())
            .lineLimit(1).minimumScaleFactor(0.75)
        }
        .padding(6)
        .foregroundStyle(.white)
        .background(.black.opacity(0.30), in: RoundedRectangle(cornerRadius: 10))
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Höhenprofil aus " + source)
        .accessibilityValue(accessibilitySummary)
    }

    private func offset(_ meters: Double) -> String {
        String(format: "%+.0f m", meters)
    }

    private var accessibilitySummary: String {
        guard let snapshot else { return "Nicht verfügbar" }
        let height = snapshot.currentElevation.map { String(format: "Aktuell %.0f Meter", $0) }
            ?? "Aktuelle Höhe fehlt"
        let extent = String(format: "%.0f Meter zurück und %.0f Meter voraus",
            snapshot.position - snapshot.range.lowerBound, snapshot.range.upperBound - snapshot.position)
        return height + ". " + extent + (snapshot.hasGaps ? ". Fehlende Höhen bleiben als Lücken offen." : ".")
    }
}
