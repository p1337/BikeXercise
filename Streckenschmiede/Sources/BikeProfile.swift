import Foundation

enum BikeKind: String, Codable, CaseIterable, Identifiable {
    case road
    case gravel
    case cyclocross
    case triathlon
    case trackFixed
    case mountainHardtail
    case mountainFullSuspension
    case enduroDownhill
    case dirtJump
    case fatBike
    case trekking
    case city
    case touring
    case hybrid
    case cargo
    case folding
    case bmx
    case recumbent
    case tandem
    case handcycle
    case cruiser
    case kids
    case electricRoad
    case electricGravel
    case electricMountain
    case electricCityTrekking
    case electricCargo
    case custom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .road: "Rennrad"
        case .gravel: "Gravelbike"
        case .cyclocross: "Cyclocross"
        case .triathlon: "Triathlon / Zeitfahren"
        case .trackFixed: "Bahnrad / Fixie"
        case .mountainHardtail: "MTB Hardtail"
        case .mountainFullSuspension: "MTB Fully"
        case .enduroDownhill: "Enduro / Downhill"
        case .dirtJump: "Dirt Jump"
        case .fatBike: "Fatbike"
        case .trekking: "Trekkingrad"
        case .city: "Citybike"
        case .touring: "Reiserad"
        case .hybrid: "Cross- / Hybridrad"
        case .cargo: "Lastenrad"
        case .folding: "Faltrad"
        case .bmx: "BMX"
        case .recumbent: "Liegerad"
        case .tandem: "Tandem"
        case .handcycle: "Handbike"
        case .cruiser: "Cruiser"
        case .kids: "Kinderfahrrad"
        case .electricRoad: "E-Rennrad"
        case .electricGravel: "E-Gravelbike"
        case .electricMountain: "E-Mountainbike"
        case .electricCityTrekking: "E-City / E-Trekking"
        case .electricCargo: "E-Lastenrad"
        case .custom: "Andere / Benutzerdefiniert"
        }
    }

    var suggestedWheelDiameterMillimeters: Double {
        switch self {
        case .folding, .bmx, .handcycle, .kids:
            508
        case .dirtJump, .cargo, .electricCargo:
            660
        case .mountainHardtail, .mountainFullSuspension, .enduroDownhill,
             .fatBike, .electricMountain:
            737
        default:
            700
        }
    }

    var isElectric: Bool {
        switch self {
        case .electricRoad, .electricGravel, .electricMountain,
             .electricCityTrekking, .electricCargo:
            true
        default:
            false
        }
    }
}

struct BikeSensorBinding: Codable, Equatable, Identifiable {
    let id: UUID
    var name: String
    var services: [String]
}

struct BikeSensorConfiguration: Codable, Equatable {
    var devices: [BikeSensorBinding] = []
    var preferredSources: [String: UUID] = [:]
    var preferredTrainerID: UUID?
    var clickLeftID: UUID?
    var clickRightID: UUID?

    var deviceIDs: Set<UUID> { Set(devices.map(\.id)) }

    func normalized() -> Self {
        var result = self
        var unique: [UUID: BikeSensorBinding] = [:]
        for device in devices {
            let name = String(device.name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(160))
            unique[device.id] = BikeSensorBinding(
                id: device.id, name: name.isEmpty ? "Sensor" : name,
                services: Array(Set(device.services.map { String($0.prefix(80)) })).sorted())
        }
        result.devices = unique.values.sorted { $0.id.uuidString < $1.id.uuidString }
        let ids = result.deviceIDs
        result.preferredSources = preferredSources.filter { ids.contains($0.value) }
        result.preferredTrainerID = preferredTrainerID.flatMap { ids.contains($0) ? $0 : nil }
        result.clickLeftID = clickLeftID.flatMap { ids.contains($0) ? $0 : nil }
        result.clickRightID = clickRightID.flatMap { ids.contains($0) ? $0 : nil }
        if result.clickLeftID == result.clickRightID { result.clickRightID = nil }
        return result
    }

    var isValid: Bool {
        devices.count <= 64 && deviceIDs.count == devices.count &&
            devices.allSatisfy { !$0.name.isEmpty && $0.name.count <= 160 &&
                $0.services.count <= 32 && $0.services.allSatisfy { $0.count <= 80 } } &&
            preferredSources.count <= 16 &&
            preferredSources.values.allSatisfy { deviceIDs.contains($0) } &&
            (preferredTrainerID.map { deviceIDs.contains($0) } ?? true) &&
            (clickLeftID.map { deviceIDs.contains($0) } ?? true) &&
            (clickRightID.map { deviceIDs.contains($0) } ?? true) &&
            (clickLeftID == nil || clickLeftID != clickRightID)
    }

    mutating func remove(_ id: UUID) {
        devices.removeAll { $0.id == id }
        self = normalized()
    }

    /// Keep a shared chest strap or trainer connected when switching bicycles.
    func connectionsToRemove(from previous: Set<UUID>) -> Set<UUID> {
        previous.subtracting(deviceIDs)
    }
}

/// One virtual chainring and a cassette ordered from the lightest to the
/// heaviest gear. The reference cassette is a model, never a measurement of
/// an existing bicycle. Stored custom teeth survive changes to the simple
/// gear count even while the standard progression is selected.
struct BikeGearing: Codable, Equatable {
    static let gearCountRange = 2...64
    static let chainringTeethRange = 10...100
    static let sprocketTeethRange = 8...100
    static let referenceChainringTeeth = 40
    static let referenceSprocketTeeth = [48, 40, 34, 28, 24, 21, 18, 15, 13, 11]
    static let standard = BikeGearing()

    var gearCount: Int
    var usesCustomToothCounts: Bool
    var chainringTeeth: Int
    var sprocketTeeth: [Int]

    init(gearCount: Int = 10, usesCustomToothCounts: Bool = false,
         chainringTeeth: Int = BikeGearing.referenceChainringTeeth,
         sprocketTeeth: [Int] = BikeGearing.referenceSprocketTeeth) {
        self.gearCount = gearCount
        self.usesCustomToothCounts = usesCustomToothCounts
        self.chainringTeeth = chainringTeeth
        self.sprocketTeeth = sprocketTeeth
    }

    var validationMessage: String? {
        guard Self.gearCountRange.contains(gearCount) else {
            return "Bitte zwischen 2 und 64 Gängen wählen."
        }
        guard Self.chainringTeethRange.contains(chainringTeeth) else {
            return "Kettenblatt: Bitte eine ganze Zähnezahl zwischen 10 und 100 eingeben."
        }
        guard Self.gearCountRange.contains(sprocketTeeth.count) else {
            return "Die eigene Kassette benötigt 2 bis 64 Ritzel."
        }
        for (index, teeth) in sprocketTeeth.enumerated() {
            guard Self.sprocketTeethRange.contains(teeth) else {
                return "Ritzel \(index + 1): Bitte eine ganze Zähnezahl zwischen 8 und 100 eingeben."
            }
            if index > 0, sprocketTeeth[index - 1] <= teeth {
                return "Ritzel \(index + 1) muss weniger Zähne als Ritzel \(index) haben. Gang 1 beginnt mit dem größten Ritzel."
            }
        }
        guard !usesCustomToothCounts || sprocketTeeth.count == gearCount else {
            return "Die eigene Kassette hat \(sprocketTeeth.count) Ritzel, gewählt sind \(gearCount) Gänge. Bitte die Anzahl abgleichen."
        }
        return nil
    }

    var isValid: Bool { validationMessage == nil }

    /// Simple count changes deliberately select the standard progression;
    /// they never resize, overwrite or invent the saved custom tooth list.
    @discardableResult
    mutating func selectGearCount(_ count: Int) -> Bool {
        guard Self.gearCountRange.contains(count) else { return false }
        if count != gearCount {
            gearCount = count
            usesCustomToothCounts = false
        }
        return true
    }

    var resolvedRatios: [Double] {
        guard isValid else { return Self.standard.resolvedRatios }
        if usesCustomToothCounts {
            return sprocketTeeth.map { Double(chainringTeeth) / Double($0) }
        }
        let reference = Self.referenceSprocketTeeth.map {
            Double(Self.referenceChainringTeeth) / Double($0)
        }
        if gearCount == reference.count { return reference }
        let low = reference[0], high = reference[reference.count - 1]
        // Other counts are an explicit mathematical standard progression,
        // not an invented physical cassette with rounded tooth counts.
        return (0..<gearCount).map {
            low * pow(high / low, Double($0) / Double(gearCount - 1))
        }
    }
}

struct BikeProfile: Codable, Equatable, Identifiable {
    static let minimumWheelDiameterMillimeters = 250.0
    static let maximumWheelDiameterMillimeters = 900.0
    // Photos are resized and re-encoded before they enter the local profile.
    static let maximumPhotoBytes = 384 * 1024

    let id: UUID
    var name: String
    var kind: BikeKind
    var wheelDiameterMillimeters: Double
    // Optional for backwards-compatible decoding of existing v1 profiles.
    var photoJPEG: Data?
    // nil means a pre-profile-sensor installation that still needs migration.
    var sensorConfiguration: BikeSensorConfiguration?
    // Optional values keep all existing v1 profiles decodable.
    var setupNotes: String?
    var bikeWeightKilograms: Double?
    var gearing: BikeGearing?
    let createdAt: Date
    var updatedAt: Date

    init(
        id: UUID = UUID(),
        name: String,
        kind: BikeKind,
        wheelDiameterMillimeters: Double,
        photoJPEG: Data? = nil,
        sensorConfiguration: BikeSensorConfiguration? = nil,
        setupNotes: String? = nil,
        bikeWeightKilograms: Double? = nil,
        gearing: BikeGearing? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.wheelDiameterMillimeters = wheelDiameterMillimeters
        self.photoJPEG = photoJPEG
        self.sensorConfiguration = sensorConfiguration
        self.setupNotes = setupNotes
        self.bikeWeightKilograms = bikeWeightKilograms
        self.gearing = gearing
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    static func diameter(fromCircumferenceMillimeters circumference: Double) -> Double {
        circumference / .pi
    }

    var wheelCircumferenceMillimeters: Double {
        wheelDiameterMillimeters * .pi
    }

    var wheelCircumferenceMeters: Double {
        wheelCircumferenceMillimeters / 1_000
    }

    var wheelDiameterInches: Double {
        wheelDiameterMillimeters / 25.4
    }

    var effectiveGearing: BikeGearing {
        guard let gearing, gearing.isValid else { return .standard }
        return gearing
    }

    var isValid: Bool {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return !cleanName.isEmpty
            && cleanName.count <= 80
            && wheelDiameterMillimeters.isFinite
            && (Self.minimumWheelDiameterMillimeters...Self.maximumWheelDiameterMillimeters)
                .contains(wheelDiameterMillimeters)
            && (photoJPEG.map { !$0.isEmpty && $0.count <= Self.maximumPhotoBytes } ?? true)
            && (sensorConfiguration?.isValid ?? true)
            && (setupNotes.map { $0.count <= 2000 } ?? true)
            && (bikeWeightKilograms.map { $0.isFinite && (2...100).contains($0) } ?? true)
            && (gearing?.isValid ?? true)
            && createdAt.timeIntervalSince1970.isFinite
            && updatedAt.timeIntervalSince1970.isFinite
    }
}

struct BikeProfileLibrary: Codable, Equatable {
    private(set) var profiles: [BikeProfile]
    private(set) var activeProfileID: UUID?

    init(profiles: [BikeProfile] = [], activeProfileID: UUID? = nil) {
        self.profiles = profiles
        self.activeProfileID = activeProfileID
    }

    var activeProfile: BikeProfile? {
        guard let activeProfileID else { return nil }
        return profiles.first { $0.id == activeProfileID }
    }

    var isValid: Bool {
        profiles.count <= BikeProfileStore.maximumProfiles
            && profiles.allSatisfy(\.isValid)
            && Set(profiles.map(\.id)).count == profiles.count
            && ((profiles.isEmpty && activeProfileID == nil)
                || (!profiles.isEmpty && activeProfile != nil))
    }

    mutating func upsert(_ profile: BikeProfile, makeActive: Bool = false) throws {
        guard profile.isValid else { throw BikeProfileStore.profileError("Ungültiges Fahrradprofil") }
        if let index = profiles.firstIndex(where: { $0.id == profile.id }) {
            profiles[index] = profile
        } else {
            guard profiles.count < BikeProfileStore.maximumProfiles else {
                throw BikeProfileStore.profileError("Maximal \(BikeProfileStore.maximumProfiles) Fahrradprofile")
            }
            profiles.append(profile)
        }
        profiles.sort { $0.updatedAt > $1.updatedAt }
        if activeProfileID == nil || makeActive {
            activeProfileID = profile.id
        }
    }

    mutating func initializeSensorConfigurations(legacy: BikeSensorConfiguration) {
        let migrateLegacy = !profiles.contains { $0.sensorConfiguration != nil }
        for i in profiles.indices where profiles[i].sensorConfiguration == nil {
            profiles[i].sensorConfiguration = migrateLegacy && profiles[i].id == activeProfileID
                ? legacy.normalized() : BikeSensorConfiguration()
        }
    }

    mutating func activate(_ id: UUID) throws {
        guard profiles.contains(where: { $0.id == id }) else {
            throw BikeProfileStore.profileError("Fahrradprofil nicht gefunden")
        }
        activeProfileID = id
    }

    mutating func delete(_ id: UUID) {
        profiles.removeAll { $0.id == id }
        if activeProfileID == id {
            activeProfileID = profiles.first?.id
        }
    }
}

private struct StoredBikeProfileEnvelope: Codable {
    let schemaVersion: Int
    let library: BikeProfileLibrary
}

enum BikeProfileStore {
    static let maximumProfiles = 50
    private static let schemaVersion = 1
    // Account for bounded JPEG payloads and base64/JSON encoding. Keep
    // the profile and its photo in the same atomic transaction.
    private static let maximumFileBytes = 1_024 * 1_024 + maximumProfiles * BikeProfile.maximumPhotoBytes * 2

    static func load(from url: URL = defaultURL()) throws -> BikeProfileLibrary {
        guard FileManager.default.fileExists(atPath: url.path) else {
            return BikeProfileLibrary()
        }
        let values = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard values.isRegularFile == true,
              let size = values.fileSize,
              size > 0,
              size <= maximumFileBytes else {
            throw profileError("Ungültige oder zu große Fahrradprofildatei")
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        let envelope = try decoder.decode(
            StoredBikeProfileEnvelope.self,
            from: Data(contentsOf: url, options: [.mappedIfSafe])
        )
        guard envelope.schemaVersion == schemaVersion,
              envelope.library.isValid else {
            throw profileError("Ungültige Fahrradprofile")
        }
        return envelope.library
    }

    static func save(
        _ library: BikeProfileLibrary,
        to url: URL = defaultURL()
    ) throws {
        guard library.isValid else { throw profileError("Ungültige Fahrradprofile") }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(
            StoredBikeProfileEnvelope(schemaVersion: schemaVersion, library: library)
        )
        guard data.count <= maximumFileBytes else {
            throw profileError("Fahrradprofile sind zu groß zum sicheren Speichern")
        }
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try data.write(to: url, options: .atomic)
    }

    static func defaultURL() -> URL {
        let root = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? FileManager.default.temporaryDirectory
        return root
            .appendingPathComponent("Streckenschmiede", isDirectory: true)
            .appendingPathComponent("bike-profiles-v1.json", isDirectory: false)
    }

    static func profileError(_ message: String) -> NSError {
        NSError(
            domain: "Streckenschmiede.BikeProfileStore",
            code: 1,
            userInfo: [NSLocalizedDescriptionKey: message]
        )
    }
}


/// Personal data is independent of the selected bicycle.
struct RiderProfile: Codable, Equatable {
    var name = ""
    var weightKg: Double?
    var heightCm: Double?
    var birthYear: Int? // Legacy year-only value; never invent month or day.
    var birthDate: RiderBirthDate?
    var ftpWatts: Int?
    var restingHeartRate: Int?
    var maximumHeartRate: Int?
    var equipmentKg: Double?
    var healthPrefill: RiderHealthPrefillState?

    var isValid: Bool {
        name.count <= 80 &&
        (weightKg.map { $0.isFinite && (20...250).contains($0) } ?? true) &&
        (heightCm.map { $0.isFinite && (80...250).contains($0) } ?? true) &&
        birthDateIsValid &&
        (ftpWatts.map { (1...1500).contains($0) } ?? true) &&
        (restingHeartRate.map { (20...220).contains($0) } ?? true) &&
        (maximumHeartRate.map { (40...250).contains($0) } ?? true) &&
        (restingHeartRate.flatMap { resting in maximumHeartRate.map { resting < $0 } } ?? true) &&
        (equipmentKg.map { $0.isFinite && (0...60).contains($0) } ?? true)
    }

    private var birthDateIsValid: Bool {
        do {
            try RiderProfileInputCore.validateBirth(date: birthDate, legacyYear: birthYear,
                                                   today: RiderBirthDate.localDay())
            return true
        } catch { return false }
    }

    /// Only call after a user explicitly confirms a complete date, or an
    /// authorized HealthKit source supplies all three valid components.
    mutating func setBirthDate(_ date: RiderBirthDate?) throws {
        try RiderProfileInputCore.validateBirth(date: date, legacyYear: date?.year,
                                               today: RiderBirthDate.localDay())
        birthDate = date
        birthYear = date?.year
    }

    func totalMass(bikeWeight: Double?) -> Double? {
        guard isValid, let weightKg, let bikeWeight, bikeWeight.isFinite,
              (2...100).contains(bikeWeight) else { return nil }
        let total = weightKg + bikeWeight + (equipmentKg ?? 0)
        // The individual fields already carry their own validated ranges.
        // A second, narrower sum limit must not discard known personal values
        // and make the ride silently use its unrelated model-mass fallback.
        return total.isFinite && total > 0 ? total : nil
    }
}

/// A model assumption is never persisted as a measured bicycle weight.
struct RiderMassResolution: Equatable {
    let kilograms: Double
    let usesAssumedBikeWeight: Bool
}

extension RiderProfile {
    func resolvedMass(bikeWeight: Double?) -> RiderMassResolution? {
        let assumed = bikeWeight == nil
        guard let mass = totalMass(bikeWeight: bikeWeight ?? 10) else { return nil }
        return RiderMassResolution(kilograms: mass, usesAssumedBikeWeight: assumed)
    }
}

enum RiderProfileStore {
    static func load(from url: URL = defaultURL()) throws -> RiderProfile {
        guard FileManager.default.fileExists(atPath: url.path) else { return RiderProfile() }
        let data = try Data(contentsOf: url)
        guard data.count <= 16384 else { throw BikeProfileStore.profileError("Fahrerprofil zu groß") }
        let profile = try JSONDecoder().decode(RiderProfile.self, from: data)
        guard profile.isValid else { throw BikeProfileStore.profileError("Ungültiges Fahrerprofil") }
        // The profile can contain HealthKit-derived values and provenance.
        // Upgrade the existing file in place without rewriting personal data.
        try protectPersonalProfile(at: url)
        return profile
    }

    static func save(_ profile: RiderProfile, to url: URL = defaultURL()) throws {
        guard profile.isValid else { throw BikeProfileStore.profileError("Ungültiges Fahrerprofil") }
        let data = try JSONEncoder().encode(profile)
        // Never replace a readable profile with a file the existing loader rejects.
        guard data.count <= 16384 else { throw BikeProfileStore.profileError("Fahrerprofil zu groß") }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        #if os(iOS) || os(tvOS) || os(watchOS)
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try data.write(to: url, options: .atomic)
        #endif
        // Atomic replacement creates a new file, so reapply resource values on
        // every save rather than relying on a flag on the old file/inode.
        try protectPersonalProfile(at: url)
    }

    private static func protectPersonalProfile(at url: URL) throws {
        #if os(iOS) || os(macOS) || os(tvOS) || os(watchOS)
        var target = url
        var resources = URLResourceValues()
        resources.isExcludedFromBackup = true
        try target.setResourceValues(resources)
        #endif
        #if os(iOS) || os(tvOS) || os(watchOS)
        try FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: url.path)
        #endif
    }

    static func defaultURL() -> URL {
        BikeProfileStore.defaultURL().deletingLastPathComponent().appendingPathComponent("rider-profile-v1.json")
    }
}
