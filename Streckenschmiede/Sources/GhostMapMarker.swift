import MapKit
import UIKit

struct GhostMapMarker: Identifiable {
    let id: String
    let role: GhostReferenceSet.Role
    let coordinate: GhostCoordinate
    let heading: Double
}

final class GhostMapAnnotation: NSObject, MKAnnotation {
    let id: String
    @objc dynamic var coordinate: CLLocationCoordinate2D
    var marker: GhostMapMarker
    init(_ marker: GhostMapMarker) {
        id = marker.id
        self.marker = marker
        coordinate = .init(latitude: marker.coordinate.latitude, longitude: marker.coordinate.longitude)
        super.init()
    }
}

/// Native geographical annotations shared by both existing map renderers.
/// No independent screen projection or camera/route mutation is performed.
@MainActor
final class GhostMapRenderer {
    private var annotations: [String: GhostMapAnnotation] = [:]

    nonisolated init() {}

    func update(_ markers: [GhostMapMarker], on map: MKMapView) {
        let wanted = Set(markers.map(\.id))
        for id in Array(annotations.keys) where !wanted.contains(id) {
            if let removed = annotations.removeValue(forKey: id) { map.removeAnnotation(removed) }
        }
        for marker in markers where marker.coordinate.valid && marker.heading.isFinite {
            let annotation: GhostMapAnnotation
            if let existing = annotations[marker.id] {
                annotation = existing
                annotation.marker = marker
                let coordinate = CLLocationCoordinate2D(latitude: marker.coordinate.latitude, longitude: marker.coordinate.longitude)
                if annotation.coordinate.latitude != coordinate.latitude || annotation.coordinate.longitude != coordinate.longitude {
                    annotation.coordinate = coordinate
                }
            } else {
                annotation = GhostMapAnnotation(marker)
                annotations[marker.id] = annotation
                map.addAnnotation(annotation)
            }
            if let view = map.view(for: annotation) as? GhostMapAnnotationView {
                view.apply(marker, cameraHeading: map.camera.heading)
            }
        }
    }

    func view(for annotation: MKAnnotation, on map: MKMapView) -> MKAnnotationView? {
        guard let annotation = annotation as? GhostMapAnnotation else { return nil }
        let id = "bike-ghost-arrow"
        let view = map.dequeueReusableAnnotationView(withIdentifier: id) as? GhostMapAnnotationView
            ?? GhostMapAnnotationView(annotation: annotation, reuseIdentifier: id)
        view.annotation = annotation
        view.apply(annotation.marker, cameraHeading: map.camera.heading)
        return view
    }

    func rotate(on map: MKMapView) {
        for annotation in annotations.values {
            (map.view(for: annotation) as? GhostMapAnnotationView)?.apply(annotation.marker, cameraHeading: map.camera.heading)
        }
    }
}

private final class GhostMapAnnotationView: MKAnnotationView {
    private let arrow = UIImageView(image: UIImage(systemName: "location.north.fill"))
    private let label = UILabel()

    override init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        frame = CGRect(x: 0, y: 0, width: 100, height: 48)
        centerOffset = CGPoint(x: 0, y: 10)
        arrow.frame = CGRect(x: 37, y: 0, width: 26, height: 28)
        arrow.contentMode = .scaleAspectFit
        arrow.alpha = 0.55
        label.frame = CGRect(x: 0, y: 30, width: 100, height: 16)
        label.textAlignment = .center
        label.font = .systemFont(ofSize: 9, weight: .semibold)
        label.backgroundColor = UIColor.black.withAlphaComponent(0.65)
        label.layer.cornerRadius = 5
        label.clipsToBounds = true
        addSubview(arrow)
        addSubview(label)
        canShowCallout = false
        isEnabled = false
        displayPriority = .required
        collisionMode = .none
        zPriority = .min
        isAccessibilityElement = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func apply(_ marker: GhostMapMarker, cameraHeading: Double) {
        let color: UIColor = marker.role == .best ? .systemPurple : .systemCyan
        arrow.tintColor = color
        label.textColor = color
        label.text = marker.role.rawValue
        accessibilityLabel = marker.role.rawValue + " Ghost"
        let transform = CGAffineTransform(rotationAngle: (marker.heading - cameraHeading) * .pi / 180)
        if arrow.transform != transform { arrow.transform = transform }
    }
}
