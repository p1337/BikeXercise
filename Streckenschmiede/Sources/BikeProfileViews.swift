import SwiftUI
import PhotosUI
import UIKit
import ImageIO
import AVFoundation

@MainActor
final class BikeProfileManager: ObservableObject {
    @Published private(set) var library: BikeProfileLibrary
    @Published private(set) var lastError: String?

    private let storeURL: URL

    init(storeURL: URL? = nil) {
        self.storeURL = storeURL ?? BikeProfileStore.defaultURL()
        do {
            library = try BikeProfileStore.load(from: self.storeURL)
        } catch {
            library = BikeProfileLibrary()
            lastError = "Fahrradprofile konnten nicht geladen werden: \(error.localizedDescription)"
        }
    }

    var activeProfile: BikeProfile? { library.activeProfile }

    func initializeSensorConfigurations(legacy: BikeSensorConfiguration) {
        var candidate = library
        candidate.initializeSensorConfigurations(legacy: legacy)
        guard candidate != library else { return }
        do {
            try BikeProfileStore.save(candidate, to: storeURL)
            library = candidate
            lastError = nil
        } catch { lastError = "Sensorzuordnung konnte nicht gespeichert werden: \(error.localizedDescription)" }
    }

    func updateSensorConfiguration(for id: UUID, configuration: BikeSensorConfiguration) {
        guard var profile = library.profiles.first(where: { $0.id == id }),
              profile.sensorConfiguration != configuration else { return }
        profile.sensorConfiguration = configuration
        upsert(profile)
    }

    @discardableResult
    func upsert(_ profile: BikeProfile, makeActive: Bool = false) -> Bool {
        var candidate = library
        do {
            try candidate.upsert(profile, makeActive: makeActive)
            try BikeProfileStore.save(candidate, to: storeURL)
            library = candidate
            lastError = nil
            return true
        } catch {
            lastError = "Fahrradprofil konnte nicht gespeichert werden: \(error.localizedDescription)"
            return false
        }
    }

    func activate(_ id: UUID) {
        var candidate = library
        do {
            try candidate.activate(id)
            try BikeProfileStore.save(candidate, to: storeURL)
            library = candidate
            lastError = nil
        } catch {
            lastError = "Fahrrad konnte nicht aktiviert werden: \(error.localizedDescription)"
        }
    }

    func delete(_ id: UUID) {
        var candidate = library
        candidate.delete(id)
        do {
            try BikeProfileStore.save(candidate, to: storeURL)
            library = candidate
            lastError = nil
        } catch {
            lastError = "Fahrradprofil konnte nicht gelöscht werden: \(error.localizedDescription)"
        }
    }
}

struct BikeProfilesView: View {
    @ObservedObject var manager: BikeProfileManager
    @ObservedObject var sensors: SensorHub
    @State private var pendingDeletion: BikeProfile?
    @State private var selectionError: String?

    var body: some View {
        List {
            if manager.library.profiles.isEmpty {
                Section {
                    ContentUnavailableView(
                        "Noch kein Fahrrad",
                        systemImage: "bicycle",
                        description: Text("Lege dein erstes Fahrrad an.")
                    )
                }
            }

            Section {
                ForEach(manager.library.profiles) { profile in
                    let active = manager.library.activeProfileID == profile.id
                    VStack(alignment: .leading, spacing: 12) {
                        Button {
                            activate(profile.id)
                        } label: {
                            BikeProfileCard(profile: profile)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(RideHapticPlainButtonStyle())
                        .accessibilityValue(active ? "Aktives Fahrrad" : "Nicht aktiv")

                        HStack(spacing: 10) {
                            NavigationLink {
                                BikeProfileEditorView(manager: manager, sensors: sensors, profile: profile)
                            } label: {
                                Label("Bearbeiten", systemImage: "square.and.pencil")
                            }
                            .buttonStyle(RideHapticPlainButtonStyle())
                            Spacer(minLength: 0)
                            NavigationLink {
                                BikeProfileEditorView(manager: manager, sensors: sensors, profile: profile, photoFirst: true)
                            } label: {
                                Label(profile.photoJPEG == nil ? "Foto hinzufügen" : "Foto ändern", systemImage: "camera")
                            }
                            .buttonStyle(RideHapticPlainButtonStyle())
                            Spacer(minLength: 0)
                            Button(role: .destructive) {
                                pendingDeletion = profile
                            } label: {
                                Image(systemName: "trash")
                                    .frame(width: 34, height: 34)
                            }
                            .buttonStyle(RideHapticPlainButtonStyle())
                            .accessibilityLabel("\(profile.name) löschen")
                        }
                        .font(.subheadline)
                    }
                    .padding(12)
                    .background(Color(uiColor: .secondarySystemGroupedBackground),
                                in: RoundedRectangle(cornerRadius: 16))
                    .overlay {
                        RoundedRectangle(cornerRadius: 16)
                            .strokeBorder(active ? Color.green : Color.white.opacity(0.10),
                                          lineWidth: active ? 2 : 1)
                            .allowsHitTesting(false)
                    }
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 5, leading: 0, bottom: 5, trailing: 0))
                }

                NavigationLink {
                    BikeProfileEditorView(manager: manager, sensors: sensors, profile: nil)
                } label: {
                    Label("Fahrrad hinzufügen", systemImage: "plus.circle.fill")
                        .foregroundStyle(.orange)
                }
            }

            if let error = manager.lastError {
                Section("Speicherstatus") {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
            }
        }
        .navigationTitle("Fahrradprofile")
        .confirmationDialog(
            "Fahrradprofil löschen?",
            isPresented: Binding(
                get: { pendingDeletion != nil },
                set: { if !$0 { pendingDeletion = nil } }
            ),
            presenting: pendingDeletion
        ) { profile in
            Button("\(profile.name) löschen", role: .destructive) {
                if manager.activeProfile?.id == profile.id && !sensors.canSwitchBikeProfile {
                    selectionError = "Bitte den Trainer zuerst anhalten."
                } else {
                    manager.delete(profile.id)
                }
                pendingDeletion = nil
            }
            Button("Abbrechen", role: .cancel) { pendingDeletion = nil }
        } message: { profile in
            Text("Das Profil \(profile.name) wird lokal gelöscht. Bereits gespeicherte Fahrten bleiben erhalten.")
        }
        .alert("Fahrradwechsel", isPresented: Binding(
            get: { selectionError != nil },
            set: { if !$0 { selectionError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: { Text(selectionError ?? "") }
    }

    private func activate(_ id: UUID) {
        guard manager.activeProfile?.id != id else { return }
        guard sensors.canSwitchBikeProfile else {
            selectionError = "Bitte den Trainer zuerst anhalten."
            return
        }
        manager.activate(id)
        sensors.applyBikeProfile(manager.activeProfile)
    }
}

private struct BikeProfileCard: View {
    let profile: BikeProfile

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            BikeProfilePhoto(data: profile.photoJPEG, maxHeight: 160)
                .accessibilityHidden(true)
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(profile.name)
                        .font(.headline)
                    Text(profile.kind.title)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            HStack(spacing: 12) {
                Label(
                    String(format: "%.0f mm · %.1f″", profile.wheelDiameterMillimeters, profile.wheelDiameterInches),
                    systemImage: "circle.dashed"
                )
                Label(
                    String(format: "%.0f mm Umfang", profile.wheelCircumferenceMillimeters),
                    systemImage: "arrow.triangle.2.circlepath"
                )
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
            if let configuration = profile.sensorConfiguration, !configuration.devices.isEmpty {
                Text(configuration.devices.map(\.name).joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct BikeProfileSensorsView: View {
    @ObservedObject var manager: BikeProfileManager
    @ObservedObject var sensors: SensorHub
    let profileID: UUID

    private var profile: BikeProfile? { manager.library.profiles.first { $0.id == profileID } }
    private var assigned: [BikeSensorBinding] { profile?.sensorConfiguration?.devices ?? [] }
    private var active: Bool { manager.activeProfile?.id == profileID }

    var body: some View {
        List {
            if !active {
                Section {
                    Button("Fahrrad aktivieren") {
                        guard sensors.canSwitchBikeProfile else { return }
                        manager.activate(profileID)
                        sensors.applyBikeProfile(manager.activeProfile)
                    }
                    .disabled(!sensors.canSwitchBikeProfile)
                }
            }
            Section("Zugeordnete Sensoren") {
                if assigned.isEmpty { Text("Keine Sensoren zugeordnet").foregroundStyle(.secondary) }
                ForEach(assigned) { binding in
                    if active, let device = sensors.devices.first(where: { $0.id == binding.id }) {
                        deviceRow(device)
                    } else {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(binding.name)
                                    Text(active ? "Wartet auf Verbindung" : binding.services.joined(separator: " · "))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button(role: .destructive) { remove(binding.id) } label: {
                                    Image(systemName: "trash")
                                }
                                .buttonStyle(RideHapticPlainButtonStyle())
                                .accessibilityLabel("\(binding.name) aus diesem Fahrrad entfernen")
                            }
                            Button(role: .destructive) { forget(binding) } label: {
                                Label("Gerät vergessen", systemImage: "xmark.circle")
                            }
                            .disabled(sensors.isDeviceForgotten(binding.id) || sensors.isForgettingDevice(binding.id))
                            .buttonStyle(RideHapticPlainButtonStyle())
                            .accessibilityLabel("\(binding.name) vergessen")
                            if sensors.isForgettingDevice(binding.id) {
                                Text("Trainer wird vor dem Vergessen angehalten")
                                    .font(.caption).foregroundStyle(.secondary)
                            } else if sensors.isDeviceForgotten(binding.id) {
                                Text("Automatisches Verbinden deaktiviert")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            if active {
                Section("Verfügbare Sensoren") {
                    Button {
                        sensors.scan()
                    } label: {
                        Label("Sensoren suchen", systemImage: "dot.radiowaves.left.and.right")
                    }
                    Text(sensors.status).font(.caption).foregroundStyle(.secondary)
                    ForEach(sensors.devices.filter { device in
                        !assigned.contains(where: { $0.id == device.id })
                    }) { device in
                        deviceRow(device)
                    }
                }
                Section {
                    NavigationLink {
                        SensorSourceSelectionView(sensors: sensors)
                    } label: { Label("Messquellen", systemImage: "switch.2") }
                }
            }
        }
        .navigationTitle(profile?.name ?? "Sensoren")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func deviceRow(_ device: SensorDeviceSnapshot) -> some View {
        SensorDeviceRow(device: device, isSelectedTrainer: sensors.trainerDeviceID == device.id,
            toggleConnection: { sensors.toggleConnection(device.id) },
            selectTrainer: { sensors.selectTrainer(device.id) },
            assignClick: { sensors.assignClick(device.id, to: $0) },
            forgetDevice: { sensors.forgetDevice(device.id) },
            isConnectionRequested: sensors.isConnectionRequested(device.id),
            isForgotten: sensors.isDeviceForgotten(device.id),
            isForgetting: sensors.isForgettingDevice(device.id))
    }

    private func remove(_ id: UUID) {
        if active {
            sensors.removeSensorAssignment(id)
        } else if var config = profile?.sensorConfiguration {
            config.remove(id)
            manager.updateSensorConfiguration(for: profileID, configuration: config)
        }
    }

    private func forget(_ binding: BikeSensorBinding) {
        let knownTrainer = binding.services.contains("FTMS") ||
            profile?.sensorConfiguration?.preferredTrainerID == binding.id
        sensors.forgetDevice(binding.id, knownTrainer: knownTrainer)
        if var configuration = profile?.sensorConfiguration {
            configuration.remove(binding.id)
            manager.updateSensorConfiguration(for: profileID, configuration: configuration)
        }
    }
}

private struct BikeProfileEditorView: View {
    @ObservedObject var manager: BikeProfileManager
    @ObservedObject var sensors: SensorHub
    let existingProfile: BikeProfile?
    let photoFirst: Bool

    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var kind: BikeKind
    @State private var wheelDiameterMillimeters: Double
    @State private var setupNotes: String
    @State private var bikeWeightText: String
    @AppStorage("bikeConfigurationProSettings") private var proSettings = false
    @State private var gearCount: Int
    @State private var usesCustomToothCounts: Bool
    @State private var chainringTeethText: String
    @State private var sprocketTeethTexts: [String]
    @State private var gearingEdited = false
    @State private var gearingNotice: String?
    @State private var confirmCassetteReset = false
    @State private var confirmSprocketRemoval = false
    @State private var removalIndex: Int?
    @State private var removalSnapshot: [String] = []
    @State private var photoJPEG: Data?
    @State private var photoSelection: PhotosPickerItem?
    @State private var showingCamera = false
    @State private var isLoadingPhoto = false
    @State private var photoMessage: String?
    @State private var validationMessage: String?

    init(manager: BikeProfileManager, sensors: SensorHub, profile: BikeProfile?, photoFirst: Bool = false) {
        self.manager = manager
        self.sensors = sensors
        self.photoFirst = photoFirst
        existingProfile = profile
        _setupNotes = State(initialValue: profile?.setupNotes ?? "")
        _bikeWeightText = State(initialValue: profile?.bikeWeightKilograms.map { String(format: "%.1f", $0) } ?? "")
        let gearing = profile?.effectiveGearing ?? .standard
        _gearCount = State(initialValue: gearing.gearCount)
        _usesCustomToothCounts = State(initialValue: gearing.usesCustomToothCounts)
        _chainringTeethText = State(initialValue: String(gearing.chainringTeeth))
        _sprocketTeethTexts = State(initialValue: gearing.sprocketTeeth.map { String($0) })
        let initialKind = profile?.kind ?? .gravel
        _name = State(initialValue: profile?.name ?? "")
        _kind = State(initialValue: initialKind)
        _photoJPEG = State(initialValue: profile?.photoJPEG)
        _wheelDiameterMillimeters = State(
            initialValue: profile?.wheelDiameterMillimeters
                ?? initialKind.suggestedWheelDiameterMillimeters
        )
    }

    var body: some View {
        Form {
            if photoFirst {
            Section(photoJPEG == nil ? "Foto hinzufügen" : "Foto ändern") {
                if photoJPEG != nil {
                    BikeProfilePhoto(data: photoJPEG, maxHeight: 220)
                        .accessibilityLabel("Foto des Fahrrads")
                }
                HStack(spacing: 12) {
                    if UIImagePickerController.isSourceTypeAvailable(.camera) {
                        Button {
                            openCamera()
                        } label: {
                            Label("Foto aufnehmen", systemImage: "camera")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(RideGlassButtonStyle())
                    }
                    PhotosPicker(selection: $photoSelection, matching: .images) {
                        Label("Aus Mediathek", systemImage: "photo.on.rectangle")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(RideGlassButtonStyle())
                }
                .font(.subheadline)
                if isLoadingPhoto {
                    ProgressView("Foto wird geladen")
                }
                if photoJPEG != nil {
                    Button(role: .destructive) {
                        photoSelection = nil
                        photoJPEG = nil
                        photoMessage = nil
                    } label: {
                        Label("Foto entfernen", systemImage: "trash")
                    }
                    .buttonStyle(RideGlassButtonStyle())
                }
                if let photoMessage {
                    Text(photoMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            }
            Section("Fahrrad") {
                TextField("Name, zum Beispiel Mein Gravelbike", text: $name)
                    .textInputAutocapitalization(.words)
                Picker("Fahrradtyp", selection: $kind) {
                    ForEach(BikeKind.allCases) { bikeKind in
                        Text(bikeKind.title).tag(bikeKind)
                    }
                }
            }

            Section("Setup") {
                Text("Hier kannst du deine Ausstattung, etwa Reifen, Schaltung oder Übersetzung, hinterlegen und jederzeit ändern.")
                    .font(.caption).foregroundStyle(.secondary)
                TextField("Komponenten und Setup (optional)", text: $setupNotes, axis: .vertical)
                    .lineLimit(2...5)
                Text("Das Fahrradgewicht ist optional. Für eine realistische virtuelle Fahrt zählt später das Gesamtgewicht aus Fahrer und Fahrrad. Wiege das fahrbereite Rad inklusive Zubehör, oder lass den Wert leer.")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    Text("Fahrradgewicht")
                    Spacer()
                    TextField("Optional", text: $bikeWeightText)
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: 105)
                    Text("kg").foregroundStyle(.secondary)
                }
                if let profile = existingProfile {
                    let config = manager.library.profiles.first(where: { $0.id == profile.id })?.sensorConfiguration
                    NavigationLink {
                        BikeProfileSensorsView(manager: manager, sensors: sensors, profileID: profile.id)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Label("Sensoren, Trainer und Controller", systemImage: "dot.radiowaves.left.and.right")
                            Text(config.flatMap { $0.devices.isEmpty ? nil : $0.devices.map(\.name).joined(separator: " · ") } ?? "Keine Sensoren zugeordnet")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .disabled(!sensors.canSwitchBikeProfile)
                    Text("Sensoränderungen werden in dieser Unteransicht direkt gespeichert. Für neue Bluetooth-Verbindungen muss das Fahrrad aktiv sein. Bei laufendem Trainer zuerst stoppen.")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("Sensoren kannst du nach dem Speichern diesem Fahrrad zuordnen.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }

            gearingSection

            Section("Radgröße – warum und wie messen?") {
                Text("Für einen Rad-Geschwindigkeitssensor benötigt BikeXercise die Strecke pro Radumdrehung. Daraus berechnet die App Tempo und Distanz. Die Zollangabe oder das ETRTO-Maß auf dem Reifen allein ist nicht der tatsächliche Abrollumfang.")
                    .font(.subheadline)
                VStack(alignment: .leading, spacing: 8) {
                    Label("Reifen auf normalen Fahrdruck bringen.", systemImage: "1.circle")
                    Label("Ventil nach unten stellen und Startpunkt am Boden markieren.", systemImage: "2.circle")
                    Label("Mit normaler Fahrerlast eine volle Umdrehung geradeaus rollen. Ventil wieder unten: Endpunkt markieren.", systemImage: "3.circle")
                    Label("Abstand zwischen beiden Markierungen in Millimetern messen. Bei mehreren Umdrehungen durch deren Anzahl teilen.", systemImage: "4.circle")
                }.font(.subheadline).foregroundStyle(.secondary)
                HStack {
                    Text("Gemessener Radumfang")
                    Spacer()
                    TextField("mm", value: Binding(
                        get: { wheelDiameterMillimeters * Double.pi },
                        set: { wheelDiameterMillimeters = BikeProfile.diameter(fromCircumferenceMillimeters: $0) }
                    ), format: .number.precision(.fractionLength(0)))
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 92)
                    Text("mm").foregroundStyle(.secondary)
                }
                Text("Beispiel: 2100 mm Umfang entsprechen etwa 668 mm effektivem Abrolldurchmesser.")
                    .font(.caption).foregroundStyle(.secondary)
                LabeledContent("Effektiver Abrolldurchmesser",
                    value: String(format: "%.1f mm", wheelDiameterMillimeters))
                DisclosureGroup("Falls noch nicht gemessen: Richtwert wählen") {
                    Button("Richtwert für \(kind.title) übernehmen") {
                        wheelDiameterMillimeters = kind.suggestedWheelDiameterMillimeters
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            diameterPreset("20″", 508)
                            diameterPreset("24″", 610)
                            diameterPreset("26″", 660)
                            diameterPreset("27,5″", 699)
                            diameterPreset("28″ / 700C", 700)
                            diameterPreset("29″", 737)
                        }
                    }
                    Text("Diese Werte sind nur Näherungen. Nach einer Reifenänderung den Umfang erneut messen.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }

            if !photoFirst {
            Section(photoJPEG == nil ? "Foto hinzufügen" : "Foto ändern") {
                if photoJPEG != nil {
                    BikeProfilePhoto(data: photoJPEG, maxHeight: 220)
                        .accessibilityLabel("Foto des Fahrrads")
                }
                HStack(spacing: 12) {
                    if UIImagePickerController.isSourceTypeAvailable(.camera) {
                        Button {
                            openCamera()
                        } label: {
                            Label("Foto aufnehmen", systemImage: "camera")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(RideGlassButtonStyle())
                    }
                    PhotosPicker(selection: $photoSelection, matching: .images) {
                        Label("Aus Mediathek", systemImage: "photo.on.rectangle")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(RideGlassButtonStyle())
                }
                .font(.subheadline)
                if isLoadingPhoto {
                    ProgressView("Foto wird geladen")
                }
                if photoJPEG != nil {
                    Button(role: .destructive) {
                        photoSelection = nil
                        photoJPEG = nil
                        photoMessage = nil
                    } label: {
                        Label("Foto entfernen", systemImage: "trash")
                    }
                    .buttonStyle(RideGlassButtonStyle())
                }
                if let photoMessage {
                    Text(photoMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            }

            if let validationMessage {
                Section {
                    Label(validationMessage, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
            }

            Section {
                Button(existingProfile == nil ? "Fahrrad anlegen" : "Änderungen speichern") {
                    save()
                }
                .frame(maxWidth: .infinity)
                .buttonStyle(RideGlassButtonStyle())
                .tint(.orange)
                .disabled(isLoadingPhoto)
            }
        }
        .navigationTitle(existingProfile == nil ? "Neues Fahrrad" : "Fahrrad bearbeiten")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: photoSelection) {
            guard let item = photoSelection else {
                isLoadingPhoto = false
                return
            }
            isLoadingPhoto = true
            photoMessage = nil
            defer {
                if photoSelection == item {
                    isLoadingPhoto = false
                    photoSelection = nil
                }
            }
            do {
                let data = try await item.loadTransferable(type: Data.self)
                guard !Task.isCancelled, photoSelection == item else { return }
                if let data, let jpeg = BikePhotoEncoder.jpeg(from: data) {
                    photoJPEG = jpeg
                } else {
                    photoMessage = "Das Foto konnte nicht gelesen werden."
                }
            } catch {
                if !Task.isCancelled, photoSelection == item {
                    photoMessage = "Das Foto konnte nicht geladen werden."
                }
            }
        }
        .fullScreenCover(isPresented: $showingCamera) {
            BikeCameraCapture { image in
                showingCamera = false
                guard let image else { return }
                if let jpeg = BikePhotoEncoder.jpeg(from: image) {
                    photoJPEG = jpeg
                    photoMessage = nil
                } else {
                    photoMessage = "Das Foto konnte nicht gespeichert werden."
                }
            }
            .ignoresSafeArea()
        }
    }

    private func openCamera() {
        guard UIImagePickerController.isSourceTypeAvailable(.camera) else {
            photoMessage = "Auf diesem Gerät ist keine Kamera verfügbar."
            return
        }
        photoSelection = nil
        photoMessage = nil
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            showingCamera = true
        case .notDetermined:
            Task { @MainActor in
                if await AVCaptureDevice.requestAccess(for: .video) {
                    showingCamera = true
                } else {
                    photoMessage = "Bitte erlaube den Kamerazugriff in den iPhone-Einstellungen."
                }
            }
        case .denied, .restricted:
            photoMessage = "Bitte erlaube den Kamerazugriff in den iPhone-Einstellungen."
        @unknown default:
            photoMessage = "Kamerazugriff nicht verfügbar."
        }
    }

    private func diameterPreset(_ title: String, _ value: Double) -> some View {
        Button(title) { wheelDiameterMillimeters = value }
            .buttonStyle(RideGlassButtonStyle())
            .tint(abs(wheelDiameterMillimeters - value) < 0.5 ? .orange : .secondary)
    }

    private var gearingSection: some View {
        Section("Virtuelle Schaltung") {
            Stepper("\(gearCount) Gänge", value: Binding(
                get: { gearCount },
                set: { count in
                    guard count != gearCount else { return }
                    gearCount = count
                    usesCustomToothCounts = false
                    gearingEdited = true
                    gearingNotice = "Standardabstufung für \(count) Gänge aktiv. Deine eigene Kassette mit \(sprocketTeethTexts.count) Ritzeln bleibt in den Pro Einstellungen erhalten."
                }
            ), in: BikeGearing.gearCountRange)
            .accessibilityLabel("Anzahl virtueller Gänge")

            LabeledContent("Abstufung", value: usesCustomToothCounts
                ? "Eigene Kassette"
                : (gearCount == 10 ? "10-Gang-Referenz" : "Standardabstufung"))
            if !usesCustomToothCounts {
                Text(gearCount == 10
                    ? "Vorbelegte Referenzabstufung. Deine tatsächlichen Zähnezahlen kannst du in den Pro Einstellungen eintragen."
                    : "Gleichmäßig abgestufte virtuelle Übersetzungen. Dafür werden keine tatsächlichen Ritzelzähne angenommen.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let gearingNotice {
                Text(gearingNotice).font(.caption).foregroundStyle(.orange)
            }

            Toggle("Pro Einstellungen", isOn: $proSettings)
            if proSettings {
                proGearingRows
            }
        }
    }

    private var proGearingRows: some View {
        Group {
            Toggle("Eigene Ritzelzähne verwenden", isOn: Binding(
                get: { usesCustomToothCounts },
                set: { enabled in
                    usesCustomToothCounts = enabled
                    if enabled { gearCount = sprocketTeethTexts.count }
                    gearingEdited = true
                    gearingNotice = enabled
                        ? "Eigene Kassette mit \(gearCount) Gängen aktiv."
                        : "Standardabstufung aktiv. Deine eigenen Zähnezahlen bleiben gespeichert."
                }
            ))
            Text("Ritzel-Konfigurator")
                .font(.subheadline.bold())
            Text("Gang 1 ist der leichteste Gang mit dem größten Ritzel. Mit jeder höheren Gangnummer wird das Ritzel kleiner. Vorbelegt ist die 40-Zähne-/10-Gang-Referenz; passe sie an dein Fahrrad an. Pro Einstellungen auszublenden verändert deine Werte und die gewählte Abstufung nicht.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Text("Kettenblatt vorne")
                Spacer()
                TextField("Zähne", text: Binding(
                    get: { chainringTeethText },
                    set: { chainringTeethText = $0; gearingEdited = true }
                ))
                .keyboardType(.numberPad)
                .multilineTextAlignment(.trailing)
                .frame(width: 72)
                .accessibilityLabel("Zähne am vorderen Kettenblatt")
                Text("Zähne").foregroundStyle(.secondary)
            }
            LabeledContent("Eigene Kassette", value: "\(sprocketTeethTexts.count) Ritzel" +
                (usesCustomToothCounts ? "" : " · inaktiv"))
            ForEach(sprocketTeethTexts.indices, id: \.self) { index in
                sprocketRow(index)
            }
            Menu {
                ForEach(0...sprocketTeethTexts.count, id: \.self) { position in
                    if let bounds = CassetteEditingCore.insertionRange(sprocketTeethTexts, at: position,
                                                                      countRange: BikeGearing.gearCountRange) {
                        Button("Gang \(position + 1) · \(bounds.lowerBound)–\(bounds.upperBound) Z") {
                            guard let updated = CassetteEditingCore.inserting(sprocketTeethTexts, at: position,
                                                                            countRange: BikeGearing.gearCountRange) else { return }
                            sprocketTeethTexts = updated
                            if usesCustomToothCounts { gearCount = updated.count }
                            gearingEdited = true
                            gearingNotice = "Ritzel eingefügt. Vorhandene Zähnezahlen unverändert. Zum Übernehmen Profil speichern."
                        }
                    }
                }
            } label: {
                Label("Ritzel hinzufügen", systemImage: "plus.circle")
            }
            .disabled(!(0...sprocketTeethTexts.count).contains { position in
                CassetteEditingCore.insertionRange(sprocketTeethTexts, at: position,
                                                   countRange: BikeGearing.gearCountRange) != nil
            })
            if !(0...sprocketTeethTexts.count).contains(where: { position in
                CassetteEditingCore.insertionRange(sprocketTeethTexts, at: position,
                                                   countRange: BikeGearing.gearCountRange) != nil
            }) {
                Text("Keine freie gültige Ritzelposition. Bitte Zahnfolge prüfen oder Gangzahlgrenze beachten.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Menu {
                ForEach(sprocketTeethTexts.indices, id: \.self) { index in
                    Button("Gang \(index + 1) · \(sprocketTeethTexts[index]) Z", role: .destructive) {
                        requestSprocketRemoval(index)
                    }
                }
            } label: {
                Label("Ritzel entfernen", systemImage: "minus.circle")
            }
            .disabled(sprocketTeethTexts.count <= BikeGearing.gearCountRange.lowerBound)
            .confirmationDialog("Ausgewähltes Ritzel entfernen?", isPresented: $confirmSprocketRemoval,
                                titleVisibility: .visible) {
                Button("Ritzel entfernen", role: .destructive) {
                    if let index = removalIndex, removalSnapshot == sprocketTeethTexts,
                       let updated = CassetteEditingCore.removing(sprocketTeethTexts, at: index,
                                                                  countRange: BikeGearing.gearCountRange) {
                        sprocketTeethTexts = updated
                        if usesCustomToothCounts { gearCount = updated.count }
                        gearingEdited = true
                        gearingNotice = "Ritzel entfernt. Übrige Zähnezahlen unverändert. Zum Übernehmen Profil speichern."
                    }
                    removalIndex = nil
                    removalSnapshot = []
                }
                Button("Abbrechen", role: .cancel) {
                    removalIndex = nil
                    removalSnapshot = []
                }
            } message: {
                if let index = removalIndex, removalSnapshot.indices.contains(index) {
                    Text("Gang \(index + 1), \(removalSnapshot[index]) Zähne. Die übrigen Ritzel bleiben erhalten.")
                }
            }
            Button("Auf Standard zurücksetzen", role: .destructive) {
                confirmCassetteReset = true
            }
            .disabled(gearCount != BikeGearing.referenceSprocketTeeth.count)
            .confirmationDialog("Eigene Ritzel durch die dokumentierte 10-Gang-Referenz ersetzen?",
                                isPresented: $confirmCassetteReset, titleVisibility: .visible) {
                Button("Ritzel zurücksetzen", role: .destructive) {
                    guard gearCount == BikeGearing.referenceSprocketTeeth.count else { return }
                    sprocketTeethTexts = BikeGearing.referenceSprocketTeeth.map { String($0) }
                    usesCustomToothCounts = true
                    gearingEdited = true
                    gearingNotice = "10-Gang-Referenz übernommen. Kettenblatt unverändert. Zum Übernehmen Profil speichern."
                }
                Button("Abbrechen", role: .cancel) { }
            }
            if gearCount != BikeGearing.referenceSprocketTeeth.count {
                Text("Für diese Ganganzahl ist keine Standard-Kassette mit dokumentierten Zähnezahlen hinterlegt.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let error = gearingDraftError {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(.orange)
            }
            Text("Kettenblatt: 10–100 Zähne. Ritzel: 8–100 Zähne, ohne doppelte Werte und vom größten zum kleinsten. Die Übersetzung je Gang ist Kettenblatt ÷ Ritzel.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func sprocketRow(_ index: Int) -> some View {
        let bounds = CassetteEditingCore.bounds(sprocketTeethTexts, at: index)
        let current = sprocketTeethTexts.indices.contains(index)
            ? CassetteEditingCore.teeth(sprocketTeethTexts[index]) : nil
        let valid = current.map { bounds?.contains($0) == true } ?? false
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Gang \(index + 1)" + (index == 0 ? " · leicht" :
                    (index == sprocketTeethTexts.count - 1 ? " · schwer" : "")))
                    .font(.subheadline.bold())
                Spacer()
                if let current, let chainring = Int(chainringTeethText.trimmingCharacters(in: .whitespacesAndNewlines)),
                   BikeGearing.chainringTeethRange.contains(chainring), valid {
                    Text(String(format: "%.2f : 1", Double(chainring) / Double(current)))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 8) {
                sprocketStep(index, delta: -1)
                TextField("Zähne", text: Binding(
                    get: { sprocketTeethTexts.indices.contains(index) ? sprocketTeethTexts[index] : "" },
                    set: { value in
                        guard sprocketTeethTexts.indices.contains(index) else { return }
                        sprocketTeethTexts[index] = value
                        gearingEdited = true
                    }
                ))
                .keyboardType(.numberPad)
                .multilineTextAlignment(.center)
                .frame(minWidth: 42, maxWidth: 70)
                .foregroundStyle(valid ? Color.primary : Color.red)
                .accessibilityLabel("Ritzel für Gang \(index + 1), Zähne")
                sprocketStep(index, delta: 1)
                Text("Zähne").font(.caption).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                if sprocketTeethTexts.count > BikeGearing.gearCountRange.lowerBound {
                    Button(role: .destructive) {
                        requestSprocketRemoval(index)
                    } label: {
                        Image(systemName: "trash").frame(width: 44, height: 44)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Ritzel für Gang \(index + 1) entfernen")
                }
            }
            if let bounds {
                if bounds.lowerBound == bounds.upperBound {
                    Text("Nur \(bounds.lowerBound) Zähne möglich. Für mehr Spielraum zuerst ein Nachbarritzel anpassen.")
                        .font(.caption).foregroundStyle(.secondary)
                } else if !valid {
                    Text("Zulässig: \(bounds.lowerBound)–\(bounds.upperBound) Zähne.")
                        .font(.caption).foregroundStyle(.red)
                }
            } else {
                Text("Kein gültiger Bereich. Bitte zuerst die Nachbarritzel korrigieren.")
                    .font(.caption).foregroundStyle(.orange)
            }
        }
    }

    private func requestSprocketRemoval(_ index: Int) {
        guard CassetteEditingCore.removing(sprocketTeethTexts, at: index,
                                         countRange: BikeGearing.gearCountRange) != nil else { return }
        removalIndex = index
        removalSnapshot = sprocketTeethTexts
        confirmSprocketRemoval = true
    }

    private func sprocketStep(_ index: Int, delta: Int) -> some View {
        Button {
            guard let updated = CassetteEditingCore.step(sprocketTeethTexts, at: index, by: delta) else { return }
            sprocketTeethTexts[index] = updated
            gearingEdited = true
        } label: {
            Image(systemName: delta < 0 ? "minus.circle" : "plus.circle")
                .frame(width: 44, height: 44)
        }
        .buttonStyle(.borderless)
        .disabled(CassetteEditingCore.step(sprocketTeethTexts, at: index, by: delta) == nil)
        .accessibilityLabel("Gang \(index + 1): \(delta < 0 ? "ein Zahn weniger" : "ein Zahn mehr")")
    }

    private var gearingDraftError: String? {
        do { _ = try makeGearingDraft(); return nil }
        catch { return error.localizedDescription }
    }

    private func makeGearingDraft() throws -> BikeGearing {
        guard let chainring = Int(chainringTeethText.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            throw BikeProfileStore.profileError("Kettenblatt: Bitte eine ganze Zähnezahl zwischen 10 und 100 eingeben.")
        }
        let sprockets = try sprocketTeethTexts.enumerated().map { index, text -> Int in
            guard let teeth = Int(text.trimmingCharacters(in: .whitespacesAndNewlines)) else {
                throw BikeProfileStore.profileError("Ritzel \(index + 1): Bitte eine ganze Zähnezahl zwischen 8 und 100 eingeben.")
            }
            return teeth
        }
        let gearing = BikeGearing(gearCount: gearCount, usesCustomToothCounts: usesCustomToothCounts,
            chainringTeeth: chainring, sprocketTeeth: sprockets)
        if let message = gearing.validationMessage {
            throw BikeProfileStore.profileError(message)
        }
        return gearing
    }

    private func save() {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let now = Date()
        let weightText = bikeWeightText.trimmingCharacters(in: .whitespacesAndNewlines)
        let weight = Double(weightText.replacingOccurrences(of: ",", with: "."))
        if !weightText.isEmpty && (weight == nil || !(2...100).contains(weight!)) {
            validationMessage = "Bitte das Fahrradgewicht zwischen 2 und 100 kg eingeben oder leer lassen."
            return
        }
        let notes = setupNotes.trimmingCharacters(in: .whitespacesAndNewlines)
        guard notes.count <= 2000 else {
            validationMessage = "Das Setup darf maximal 2000 Zeichen enthalten."
            return
        }
        if manager.activeProfile?.id == existingProfile?.id, existingProfile != nil, !sensors.canSwitchBikeProfile {
            validationMessage = "Bitte den Trainer vor dem Speichern anhalten."
            return
        }
        // Merge with the current saved profile so sensor edits performed in
        // its linked setup view cannot be overwritten by this editor draft.
        let latest = existingProfile.flatMap { original in
            manager.library.profiles.first { $0.id == original.id }
        }
        if existingProfile != nil && latest == nil {
            validationMessage = "Das Fahrradprofil existiert nicht mehr."
            return
        }
        var profile = latest ?? BikeProfile(
            name: cleanName, kind: kind, wheelDiameterMillimeters: wheelDiameterMillimeters,
            sensorConfiguration: manager.library.profiles.isEmpty ? nil : BikeSensorConfiguration(),
            createdAt: now, updatedAt: now
        )
        profile.name = cleanName
        profile.kind = kind
        profile.wheelDiameterMillimeters = wheelDiameterMillimeters
        profile.photoJPEG = photoJPEG
        profile.setupNotes = notes.isEmpty ? nil : notes
        profile.bikeWeightKilograms = weight
        // Merely opening the editor or hiding Pro Settings must not persist
        // assumed gearing or replace a concurrently saved configuration.
        if gearingEdited {
            do { profile.gearing = try makeGearingDraft() }
            catch {
                proSettings = true
                validationMessage = error.localizedDescription
                return
            }
        }
        profile.updatedAt = now
        guard profile.isValid else {
            validationMessage = "Bitte einen Namen und einen Radumfang zwischen 785 und 2827 mm eingeben."
            return
        }
        let shouldActivate = existingProfile == nil && manager.library.profiles.isEmpty
        if manager.upsert(profile, makeActive: shouldActivate) {
            dismiss()
        } else {
            validationMessage = manager.lastError ?? "Fahrradprofil konnte nicht gespeichert werden."
        }
    }
}


/// No decorative substitute when a profile has no photograph.
struct BikeProfilePhoto: View {
    let data: Data?
    let maxHeight: CGFloat

    var body: some View {
        if let data, let image = UIImage(data: data) {
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: .infinity, maxHeight: maxHeight)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }
}

/// Generate a small upright JPEG with a fresh pixel buffer. This also strips
/// EXIF location and other metadata from the stored copy. No network upload.
private enum BikePhotoEncoder {
    static func jpeg(from data: Data) -> Data? {
        let options: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithData(data as CFData, options as CFDictionary),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 1280,
                kCGImageSourceShouldCacheImmediately: true
              ] as CFDictionary) else { return nil }
        return jpeg(from: UIImage(cgImage: image))
    }

    static func jpeg(from image: UIImage) -> Data? {
        guard image.size.width.isFinite, image.size.height.isFinite,
              image.size.width > 0, image.size.height > 0 else { return nil }
        let longest = max(image.size.width, image.size.height)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        for maximum in [1280.0, 960.0, 720.0, 480.0, 320.0] {
            let ratio = min(1, CGFloat(maximum) / longest)
            let size = CGSize(width: max(1, floor(image.size.width * ratio)),
                              height: max(1, floor(image.size.height * ratio)))
            let rendered = UIGraphicsImageRenderer(size: size, format: format).image { context in
                let rect = CGRect(origin: .zero, size: size)
                context.cgContext.setFillColor(UIColor.white.cgColor)
                context.cgContext.fill(rect)
                image.draw(in: rect)
            }
            for quality in [0.85, 0.72, 0.58, 0.45, 0.30] {
                if let jpeg = rendered.jpegData(compressionQuality: CGFloat(quality)),
                   !jpeg.isEmpty, jpeg.count <= BikeProfile.maximumPhotoBytes {
                    return jpeg
                }
            }
        }
        return nil
    }
}

private struct BikeCameraCapture: UIViewControllerRepresentable {
    let onFinish: (UIImage?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.cameraCaptureMode = .photo
        picker.allowsEditing = false
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {
        context.coordinator.onFinish = onFinish
    }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        var onFinish: (UIImage?) -> Void
        init(onFinish: @escaping (UIImage?) -> Void) { self.onFinish = onFinish }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            onFinish(nil)
        }

        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            onFinish(info[.originalImage] as? UIImage)
        }
    }
}


struct RiderProfileView: View {
    @State private var draft = RiderProfile()
    @State private var baseline = RiderProfile()
    @State private var manuallyTouched = Set<RiderProfileInputField>()
    @State private var healthBusy = false
    @State private var healthMessage = ""
    @State private var healthRequestID = UUID()
    @State private var loaded = false
    @State private var visible = false
    @State private var healthReview: RiderHealthImportReview?
    @State private var message = ""
    @State private var loadFailed = false
    @State private var validationError: RiderProfileInputError?
    @State private var weight = ""
    @State private var height = ""
    @State private var ftp = ""
    @State private var rest = ""
    @State private var maximum = ""
    @State private var equipment = ""
    @State private var showBirthPicker = false
    @Environment(\.scenePhase) private var scenePhase
    @FocusState private var focus: RiderProfileInputField?

    var body: some View {
        ScrollViewReader { reader in
            Form {
                Section("Fahrer") {
                    inputRow("Name", value: $draft.name, field: .name, keyboard: .default)
                    inputRow("Gewicht (kg)", value: $weight, field: .weight, keyboard: .decimalPad)
                    inputRow("Größe (cm)", value: $height, field: .height, keyboard: .decimalPad)
                    birthDateRow
                }
                Section("Apple Health – optional") {
                    Text("Freie Felder können automatisch aus Apple Health vorausgefüllt werden. Mit der ausdrücklichen Übernahme kannst du auch bereits gespeicherte Werte ersetzen. Du siehst die verfügbaren Werte vor dem Speichern; fehlende Werte bleiben erhalten. Automatische Aktualisierung ist separat je Health-Messwert wählbar.")
                        .font(.caption).foregroundStyle(.secondary)
                    Button("Werte aus Apple Health übernehmen") {
                        focus = nil
                        Task { await requestExplicitHealthImport() }
                    }
                    .disabled(!loaded || loadFailed || healthBusy || !manuallyTouched.isEmpty || healthReview != nil)
                    if !manuallyTouched.isEmpty {
                        Text("Bitte offene Eingaben zuerst speichern oder verwerfen.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if healthBusy { ProgressView("Apple Health wird gelesen …") }
                    if !healthMessage.isEmpty { Text(healthMessage).font(.caption) }
                }
                Section("Training – optional") {
                    inputRow("FTP (Watt)", value: $ftp, field: .ftp, keyboard: .numberPad)
                    inputRow("Ruhepuls (bpm)", value: $rest, field: .restingHeartRate, keyboard: .numberPad)
                    inputRow("Maximalpuls (bpm)", value: $maximum, field: .maximumHeartRate, keyboard: .numberPad)
                    inputRow("Ausrüstung / Gepäck (kg)", value: $equipment, field: .equipment, keyboard: .decimalPad)
                    Text("Fahrergewicht und aktives Fahrradgewicht bestimmen zusammen mit der Ausrüstung die virtuelle Fahrphysik. Fehlende Gewichte werden nicht als persönliche Messwerte erfunden.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section {
                    Button("Fahrerprofil speichern") { save(reader: reader) }
                        .disabled(!loaded || loadFailed)
                    if !message.isEmpty { Text(message).font(.caption) }
                }
            }
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Weiter") { focus = nextFocus(after: focus) }
                        .disabled(nextFocus(after: focus) == nil)
                    Button("Fertig") { focus = nil }
                }
            }
        }
        .navigationTitle("Fahrerprofil")
        .onAppear { visible = true }
        .task {
            guard !Task.isCancelled else { return }
            visible = true
            load()
            await refreshProfileHealth(request: false)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active && visible { Task { await refreshProfileHealth(request: false) } }
        }
        .onDisappear {
            visible = false
            // Late HealthKit callbacks must not save after leaving the editor.
            healthRequestID = UUID()
            healthBusy = false
        }
        .sheet(item: $healthReview) { review in
            RiderHealthImportReviewSheet(review: review) { selected in
                confirmExplicitHealthImport(review, selected: selected)
            }
        }
        .sheet(isPresented: $showBirthPicker) {
            RiderBirthDatePicker(initial: draft.birthDate, legacyYear: draft.birthYear) { value in
                commitBirthDate(value)
            }
        }
    }

    private func inputRow(_ label: String, value: Binding<String>, field: RiderProfileInputField,
                          keyboard: UIKeyboardType) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label).font(.subheadline)
            TextField("Optional", text: Binding(get: { value.wrappedValue }, set: { updated in
                manuallyTouched.insert(field)
                value.wrappedValue = updated
                if validationError?.field == field { validationError = nil }
                message = ""
            }))
                .accessibilityLabel(label)
                .keyboardType(keyboard)
                .focused($focus, equals: field)
                .submitLabel(.next)
                .onSubmit { focus = nextFocus(after: field) }
            sourceLabel(field)
            fieldError(field)
        }
        .id(field)
    }

    @ViewBuilder private func fieldError(_ field: RiderProfileInputField) -> some View {
        if let error = validationError, error.field == field {
            Text(error.message).font(.caption).foregroundStyle(.red)
                .accessibilityLabel("Fehler: " + error.message)
        }
    }

    private var birthDateRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Geburtsdatum (optional)").font(.subheadline)
            Button {
                focus = nil
                showBirthPicker = true
            } label: {
                HStack {
                    Text(draft.birthDate?.germanLabel ?? draft.birthYear.map { "Nur Geburtsjahr: \($0)" } ?? "Datum auswählen")
                    Spacer()
                    Image(systemName: "calendar")
                }
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Geburtsdatum auswählen")
            .accessibilityValue(draft.birthDate?.germanLabel ?? draft.birthYear.map { "Nur Jahr \($0)" } ?? "Nicht gesetzt")
            .disabled(!loaded || loadFailed)
            Text("Die ausdrückliche Bestätigung speichert nur das Geburtsdatum sofort. Andere Eingaben bleiben bis zum Speichern des Fahrerprofils unverändert im Entwurf.")
                .font(.caption).foregroundStyle(.secondary)
            if draft.birthDate == nil, draft.birthYear != nil {
                Text("Altes Profil: Tag und Monat sind nicht bekannt.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if draft.birthDate != nil || draft.birthYear != nil {
                Button("Geburtsdatum löschen und speichern", role: .destructive) {
                    _ = commitBirthDate(nil)
                }
                .buttonStyle(.borderless)
                .disabled(!loaded || loadFailed)
            }
            sourceLabel(.birthDate)
            fieldError(.birthDate)
        }
        .id(RiderProfileInputField.birthDate)
    }

    @ViewBuilder private func sourceLabel(_ field: RiderProfileInputField) -> some View {
        let now = Date()
        let today = RiderBirthDate.localDay(now)
        if !manuallyTouched.contains(field) {
            if field == .birthDate, let birth = RiderHealthPrefillPersistence.sourceBirth(current: draft, now: now, today: today) {
                Text("Apple Health · abgerufen am \(birth.retrievedAt.formatted(date: .abbreviated, time: .shortened))")
                    .font(.caption).foregroundStyle(.secondary)
            } else if let reading = RiderHealthPrefillPersistence.sourceReading(current: draft, field: field, now: now, today: today) {
                Text("Apple Health · \(reading.sourceName) · \(reading.measuredAt.formatted(date: .abbreviated, time: .shortened))")
                    .font(.caption).foregroundStyle(.secondary)
                let selected = RiderHealthPrefillPersistence.automaticRefreshEnabled(current: draft, field: field, now: now, today: today)
                Button {
                    setHealthRefresh(field, enabled: !selected)
                } label: {
                    Label(selected ? "Auto-Aktualisierung aktiv – ausschalten" : "Automatisch aktualisieren", systemImage: selected ? "checkmark.circle" : "arrow.triangle.2.circlepath")
                        .font(.caption)
                }
                .buttonStyle(.borderless)
                .disabled(!manuallyTouched.isEmpty || healthBusy || !loaded || loadFailed)
                .accessibilityValue(selected ? "Aktiv" : "Aus")
            }
        }
    }

    @MainActor private func setHealthRefresh(_ field: RiderProfileInputField, enabled: Bool) {
        guard loaded, !loadFailed, !healthBusy, healthReview == nil, manuallyTouched.isEmpty else { return }
        do {
            let disk = try RiderProfileStore.load()
            let now = Date()
            let updated = try RiderHealthPrefillPersistence.setAutomaticRefresh(expected: baseline, current: disk,
                field: field, enabled: enabled, now: now, today: RiderBirthDate.localDay(now))
            try RiderProfileStore.save(updated)
            baseline = updated
            draft.healthPrefill = updated.healthPrefill
            healthMessage = enabled ? "Automatische Aktualisierung aktiviert." : "Automatische Aktualisierung deaktiviert. Der letzte Wert bleibt erhalten."
            if enabled { Task { await refreshProfileHealth(request: false) } }
        } catch { healthMessage = error.localizedDescription }
    }

    @MainActor private func requestExplicitHealthImport() async {
        guard visible, loaded, !loadFailed, !healthBusy, healthReview == nil,
              manuallyTouched.isEmpty, !Task.isCancelled else { return }
        let adapter = RiderHealthReadAdapter()
        guard adapter.isAvailable else { healthMessage = "Apple Health ist nicht verfügbar."; return }
        let requestID = UUID()
        healthRequestID = requestID
        healthBusy = true
        defer { if healthRequestID == requestID { healthBusy = false } }
        do {
            let expected = try RiderProfileStore.load()
            guard expected == baseline else { throw RiderHealthPrefillPersistenceError.staleSnapshot }
            // Exactly the five relevant profile fields, not unrelated data.
            let fields = RiderHealthPrefillPersistence.healthFields
            try await adapter.requestReadAccess(fields: fields)
            guard healthRequestID == requestID, visible, !Task.isCancelled else { return }
            let snapshot = await adapter.read(fields: fields, now: Date())
            guard healthRequestID == requestID, visible, !Task.isCancelled else { return }
            let current = try RiderProfileStore.load()
            let now = Date()
            guard baseline == expected else { throw RiderHealthPrefillPersistenceError.staleSnapshot }
            let preview = try RiderHealthPrefillPersistence.explicitImport(expected: expected, current: current,
                transient: manuallyTouched, selected: fields, readings: snapshot.readings, birth: snapshot.birth,
                now: now, today: RiderBirthDate.localDay(now))
            guard !preview.applied.isEmpty else {
                healthMessage = "Keine verwendbaren Health-Profilwerte verfügbar. Fehlende, nicht freigegebene oder widersprüchliche Werte bleiben unverändert."
                return
            }
            // This preview has no persistence side effects.
            healthReview = RiderHealthImportReview(expected: expected, snapshot: snapshot, preview: preview)
        } catch {
            guard healthRequestID == requestID, !Task.isCancelled else { return }
            if let known = error as? RiderHealthPrefillPersistenceError { healthMessage = known.localizedDescription }
            else { healthMessage = "Apple Health konnte nicht gelesen werden. Gespeicherte Werte bleiben unverändert." }
        }
    }

    @MainActor private func confirmExplicitHealthImport(_ review: RiderHealthImportReview, selected: Set<RiderProfileInputField>) {
        guard loaded, !loadFailed, !healthBusy, healthReview?.id == review.id, !selected.isEmpty else { return }
        defer { healthReview = nil }
        do {
            guard selected.isSubset(of: review.preview.applied), baseline == review.expected else {
                throw RiderHealthPrefillPersistenceError.staleSnapshot
            }
            let disk = try RiderProfileStore.load()
            let now = Date()
            let merged = try RiderHealthPrefillPersistence.explicitImport(expected: review.expected, current: disk,
                transient: manuallyTouched, selected: selected, readings: review.snapshot.readings,
                birth: review.snapshot.birth, now: now, today: RiderBirthDate.localDay(now))
            // No partial/unpreviewed write if confirmation conditions changed.
            guard merged.applied == selected else { throw RiderHealthPrefillPersistenceError.staleSnapshot }
            try RiderProfileStore.save(merged.profile)
            let p = merged.profile
            baseline = p
            draft = p
            weight = p.weightKg.map { String($0) } ?? ""
            height = p.heightCm.map { String($0) } ?? ""
            ftp = p.ftpWatts.map { String($0) } ?? ""
            rest = p.restingHeartRate.map { String($0) } ?? ""
            maximum = p.maximumHeartRate.map { String($0) } ?? ""
            equipment = p.equipmentKg.map { String($0) } ?? ""
            manuallyTouched.removeAll()
            validationError = nil
            healthMessage = "\(merged.applied.count) bestätigte Profilwerte aus Apple Health übernommen und gespeichert."
        } catch {
            if let known = error as? RiderHealthPrefillPersistenceError { healthMessage = known.localizedDescription }
            else { healthMessage = "Fahrerprofil konnte nicht gespeichert werden. Die bisherigen Werte bleiben erhalten." }
        }
    }

    @MainActor private func refreshProfileHealth(request: Bool) async {
        guard visible, loaded, !loadFailed, !healthBusy, healthReview == nil, !Task.isCancelled else { return }
        let adapter = RiderHealthReadAdapter()
        guard adapter.isAvailable else { healthMessage = "Apple Health ist nicht verfügbar."; return }
        let requestID = UUID()
        healthRequestID = requestID
        healthBusy = true
        defer { if healthRequestID == requestID { healthBusy = false } }
        do {
            let initial = Date()
            let disk = try RiderProfileStore.load()
            guard disk == baseline else { throw RiderHealthPrefillPersistenceError.staleSnapshot }
            let fields = try RiderHealthPrefillPersistence.fieldsToRead(current: disk, transient: manuallyTouched,
                now: initial, today: RiderBirthDate.localDay(initial))
            guard !fields.isEmpty else { healthMessage = "Keine freien oder zur Aktualisierung ausgewählten Profilfelder."; return }
            if request { try await adapter.requestReadAccess(fields: fields) }
            guard healthRequestID == requestID, !Task.isCancelled else { return }
            let snapshot = await adapter.read(fields: fields, now: Date())
            guard healthRequestID == requestID, !Task.isCancelled else { return }
            let current = try RiderProfileStore.load()
            let now = Date()
            let merged = try RiderHealthPrefillPersistence.merge(expected: baseline, current: current,
                transient: manuallyTouched, readings: snapshot.readings, birth: snapshot.birth,
                now: now, today: RiderBirthDate.localDay(now))
            guard !merged.applied.isEmpty else {
                healthMessage = "Keine neuen verfügbaren Health-Werte für freie oder zur Aktualisierung ausgewählte Profilfelder. Fehlende oder nicht freigegebene Werte bleiben unverändert."
                return
            }
            // Synchronous save and baseline update on the same actor. Preserve
            // all unsaved unrelated edits and never claim success before save.
            try RiderProfileStore.save(merged.profile)
            baseline = merged.profile
            let p = merged.profile
            if merged.applied.contains(.weight) { draft.weightKg = p.weightKg; weight = p.weightKg.map { String($0) } ?? "" }
            if merged.applied.contains(.height) { draft.heightCm = p.heightCm; height = p.heightCm.map { String($0) } ?? "" }
            if merged.applied.contains(.ftp) { draft.ftpWatts = p.ftpWatts; ftp = p.ftpWatts.map { String($0) } ?? "" }
            if merged.applied.contains(.restingHeartRate) { draft.restingHeartRate = p.restingHeartRate; rest = p.restingHeartRate.map { String($0) } ?? "" }
            if merged.applied.contains(.birthDate) { draft.birthDate = p.birthDate; draft.birthYear = p.birthYear }
            draft.healthPrefill = p.healthPrefill
            healthMessage = "\(merged.applied.count) Profilfeld(er) automatisch aus Apple Health übernommen oder aktualisiert und gespeichert."
            if !snapshot.failed.isEmpty { healthMessage += " Weitere Werte waren nicht verfügbar." }
        } catch {
            guard healthRequestID == requestID, !Task.isCancelled else { return }
            if let known = error as? RiderHealthPrefillPersistenceError {
                healthMessage = known.localizedDescription
            } else {
                healthMessage = "Apple Health konnte nicht gelesen oder das Fahrerprofil nicht gespeichert werden. Manuelle Werte bleiben erhalten."
            }
        }
    }

    @discardableResult
    private func commitBirthDate(_ date: RiderBirthDate?) -> Bool {
        guard loaded, !loadFailed else { return false }
        do {
            let disk = try RiderProfileStore.load()
            let now = Date()
            let updated = try RiderHealthPrefillPersistence.confirmedBirthDate(expected: baseline, current: disk,
                date: date, now: now, today: RiderBirthDate.localDay(now))
            try RiderProfileStore.save(updated)
            // Invalidate a previously issued read before it can apply a stale result.
            healthRequestID = UUID()
            healthBusy = false
            baseline = updated
            draft.birthDate = updated.birthDate
            draft.birthYear = updated.birthYear
            draft.healthPrefill = updated.healthPrefill
            manuallyTouched.remove(.birthDate)
            if validationError?.field == .birthDate { validationError = nil }
            message = date == nil ? "Geburtsdatum gelöscht und gespeichert." : "Geburtsdatum gespeichert."
            return true
        } catch {
            message = error.localizedDescription
            return false
        }
    }

    private func nextFocus(after field: RiderProfileInputField?) -> RiderProfileInputField? {
        let fields: [RiderProfileInputField] = [.name, .weight, .height, .ftp, .restingHeartRate, .maximumHeartRate, .equipment]
        guard let field, let index = fields.firstIndex(of: field), index + 1 < fields.count else { return nil }
        return fields[index + 1]
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        do {
            draft = try RiderProfileStore.load()
            baseline = draft
            weight = draft.weightKg.map { String($0) } ?? ""
            height = draft.heightCm.map { String($0) } ?? ""
            ftp = draft.ftpWatts.map { String($0) } ?? ""
            rest = draft.restingHeartRate.map { String($0) } ?? ""
            maximum = draft.maximumHeartRate.map { String($0) } ?? ""
            equipment = draft.equipmentKg.map { String($0) } ?? ""
        } catch {
            loadFailed = true
            message = "Fahrerprofil konnte nicht geladen werden: " + error.localizedDescription
        }
    }

    private func save(reader: ScrollViewProxy) {
        do {
            var profile = draft
            profile.name = try RiderProfileInputCore.validateName(draft.name)
            profile.weightKg = try RiderProfileInputCore.decimal(weight, field: .weight, label: "Gewicht", unit: "kg", range: 20...250)
            profile.heightCm = try RiderProfileInputCore.decimal(height, field: .height, label: "Größe", unit: "cm", range: 80...250)
            try RiderProfileInputCore.validateBirth(date: profile.birthDate, legacyYear: profile.birthYear, today: RiderBirthDate.localDay())
            profile.ftpWatts = try RiderProfileInputCore.integer(ftp, field: .ftp, label: "FTP", unit: "W", range: 1...1500)
            profile.restingHeartRate = try RiderProfileInputCore.integer(rest, field: .restingHeartRate, label: "Ruhepuls", unit: "bpm", range: 20...220)
            profile.maximumHeartRate = try RiderProfileInputCore.integer(maximum, field: .maximumHeartRate, label: "Maximalpuls", unit: "bpm", range: 40...250)
            try RiderProfileInputCore.validateHeartRates(resting: profile.restingHeartRate, maximum: profile.maximumHeartRate)
            profile.equipmentKg = try RiderProfileInputCore.decimal(equipment, field: .equipment, label: "Ausrüstung / Gepäck", unit: "kg", range: 0...60)
            let disk = try RiderProfileStore.load()
            let now = Date()
            profile = try RiderHealthPrefillPersistence.manualSave(expected: baseline, current: disk,
                edited: profile, touched: manuallyTouched, now: now, today: RiderBirthDate.localDay(now))
            try RiderProfileStore.save(profile)
            baseline = profile
            draft = profile
            manuallyTouched.removeAll()
            validationError = nil
            focus = nil
            message = "Fahrerprofil gespeichert."
        } catch let error as RiderProfileInputError {
            validationError = error
            message = error.message
            focus = error.field == .birthDate ? nil : error.field
            withAnimation { reader.scrollTo(error.field, anchor: .center) }
        } catch { message = error.localizedDescription }
    }
}

private struct RiderHealthImportReview: Identifiable {
    let id = UUID()
    let expected: RiderProfile
    let snapshot: RiderHealthReadSnapshot
    let preview: RiderHealthPersistedMerge
}

private struct RiderHealthImportReviewSheet: View {
    let review: RiderHealthImportReview
    let onConfirm: (Set<RiderProfileInputField>) -> Void
    @State private var selection: Set<RiderProfileInputField>
    @Environment(\.dismiss) private var dismiss

    init(review: RiderHealthImportReview, onConfirm: @escaping (Set<RiderProfileInputField>) -> Void) {
        self.review = review
        self.onConfirm = onConfirm
        _selection = State(initialValue: review.preview.applied)
    }

    private func title(_ field: RiderProfileInputField) -> String {
        switch field {
        case .weight: return "Gewicht"
        case .height: return "Größe"
        case .ftp: return "Cycling-FTP"
        case .restingHeartRate: return "Ruhepuls"
        case .birthDate: return "Geburtsdatum"
        default: return field.rawValue
        }
    }

    private func display(_ p: RiderProfile, _ f: RiderProfileInputField) -> String {
        switch f {
        case .weight: return p.weightKg.map { "\($0) kg" } ?? "Nicht hinterlegt"
        case .height: return p.heightCm.map { "\($0) cm" } ?? "Nicht hinterlegt"
        case .ftp: return p.ftpWatts.map { "\($0) W" } ?? "Nicht hinterlegt"
        case .restingHeartRate: return p.restingHeartRate.map { "\($0) bpm" } ?? "Nicht hinterlegt"
        case .birthDate: return p.birthDate?.germanLabel ?? p.birthYear.map { "Nur Jahr \($0)" } ?? "Nicht hinterlegt"
        default: return "—"
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("Wähle die tatsächlich verfügbaren Werte aus. Nur ausgewählte Felder werden beim Bestätigen ersetzt. Es werden keine Gesundheitsdaten geschrieben oder übertragen.")
                        .font(.caption)
                    ForEach(review.preview.applied.sorted(by: { $0.rawValue < $1.rawValue }), id: \.self) { field in
                        Toggle(isOn: Binding(get: { selection.contains(field) }, set: { enabled in
                            if enabled { selection.insert(field) } else { selection.remove(field) }
                        })) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(title(field)).font(.headline)
                                Text("Bisher: " + display(review.expected, field)).font(.caption)
                                Text("Apple Health: " + display(review.preview.profile, field)).font(.subheadline)
                                if let reading = review.preview.profile.healthPrefill?.readings[field.rawValue] {
                                    Text(reading.sourceName + " · " + reading.measuredAt.formatted(date: .abbreviated, time: .shortened))
                                        .font(.caption).foregroundStyle(.secondary)
                                } else if field == .birthDate, let birth = review.preview.profile.healthPrefill?.birth {
                                    Text("Abgerufen am " + birth.retrievedAt.formatted(date: .abbreviated, time: .shortened))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
                Section {
                    Button("Ausgewählte Werte übernehmen und speichern") { onConfirm(selection) }
                        .disabled(selection.isEmpty)
                    Text("Eine einmalige Übernahme aktiviert keine laufenden Aktualisierungen. Diese kannst du später pro Health-Messwert einstellen.").font(.caption)
                }
            }
            .navigationTitle("Apple Health übernehmen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } } }
        }
    }
}

/// The date displayed when opened is a suggestion, not a stored birth date.
/// Only the explicit confirmation mutates the parent draft.
private struct RiderBirthDatePicker: View {
    let calendar: Calendar
    let minimum: Date
    let maximum: Date
    let isSuggestion: Bool
    let onConfirm: (RiderBirthDate) -> Bool
    @State private var selection: Date
    @State private var saveFailed = false
    @Environment(\.dismiss) private var dismiss

    init(initial: RiderBirthDate?, legacyYear: Int?, onConfirm: @escaping (RiderBirthDate) -> Bool) {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = .current
        let now = Date()
        let lower = c.date(from: DateComponents(year: 1900, month: 1, day: 1)) ?? now
        let upper = max(lower, now)
        let initialValue: Date?
        if let initial, initial.dateUTC != nil {
            initialValue = c.date(from: DateComponents(year: initial.year, month: initial.month, day: initial.day))
        } else if let legacyYear, legacyYear >= 1900, legacyYear <= RiderBirthDate.localDay(now, timeZone: c.timeZone).year {
            initialValue = c.date(from: DateComponents(year: legacyYear, month: 1, day: 1))
        } else { initialValue = nil }
        calendar = c
        minimum = lower
        maximum = upper
        isSuggestion = initial == nil
        self.onConfirm = onConfirm
        _selection = State(initialValue: min(upper, max(lower, initialValue ?? upper)))
    }

    var body: some View {
        NavigationStack {
            Form {
                DatePicker("Geburtsdatum", selection: $selection, in: minimum...maximum, displayedComponents: .date)
                    .datePickerStyle(.wheel)
                    .environment(\.locale, Locale(identifier: "de_DE"))
                    .environment(\.calendar, calendar)
                    .environment(\.timeZone, calendar.timeZone)
                if isSuggestion {
                    Text("Das angezeigte Datum ist nur ein Auswahlvorschlag. Tag, Monat und Jahr bitte bewusst auswählen und übernehmen.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Button("Geburtsdatum übernehmen und speichern") {
                    let date = RiderBirthDate.localDay(selection, timeZone: calendar.timeZone)
                    if onConfirm(date) { dismiss() } else { saveFailed = true }
                }
                .disabled(!RiderBirthDate.localDay(selection, timeZone: calendar.timeZone).isValid(on: RiderBirthDate.localDay()))
                if saveFailed {
                    Text("Das Geburtsdatum konnte nicht gespeichert werden. Das bisherige Profil bleibt unverändert. Bitte erneut versuchen oder das Profil neu öffnen.")
                        .font(.caption).foregroundStyle(.red)
                }
            }
            .navigationTitle("Geburtsdatum")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } } }
        }
    }
}
