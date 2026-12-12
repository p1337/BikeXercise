import Foundation

private func bikeExpect(_ condition: @autoclosure () -> Bool, _ message: String) {
    guard condition() else {
        FileHandle.standardError.write(Data("Bike profile test failed: \(message)\n".utf8))
        exit(1)
    }
}

@main
enum BikeProfileSelfTest {
    static func main() throws {
        for previous in 8...100 {
            for next in 8...100 {
                let a = [String(previous), "50", String(next)]
                let range = CassetteEditingCore.bounds(a, at: 1)
                bikeExpect((range != nil) == (previous - next >= 2), "strict neighbour bounds")
                for delta in [-1, 1] {
                    let result = CassetteEditingCore.step(a, at: 1, by: delta)
                    let n = 50 + delta
                    bikeExpect((result != nil) == (n > next && n < previous), "strict neighbour step")
                    if let result { bikeExpect(result == String(n), "exact single tooth step") }
                }
            }
        }
        bikeExpect(CassetteEditingCore.step(["12", "11", "10"], at: 1, by: 1) == nil, "no room upward")
        bikeExpect(CassetteEditingCore.step(["12", "11", "10"], at: 1, by: -1) == nil, "no room downward")
        bikeExpect(CassetteEditingCore.step(["100", "8"], at: 0, by: 1) == nil, "largest limit")
        bikeExpect(CassetteEditingCore.step(["100", "8"], at: 1, by: -1) == nil, "smallest limit")
        bikeExpect(CassetteEditingCore.bounds(["", "11"], at: 1) == nil, "invalid neighbour")
        bikeExpect(BikeKind.allCases.count >= 25, "common bike categories must be represented")
        bikeExpect(
            Set(BikeKind.allCases.map(\.title)).count == BikeKind.allCases.count,
            "bike type titles must be unique"
        )
        bikeExpect(
            BikeKind.allCases.allSatisfy {
                (BikeProfile.minimumWheelDiameterMillimeters...BikeProfile.maximumWheelDiameterMillimeters)
                    .contains($0.suggestedWheelDiameterMillimeters)
            },
            "every bike type needs a plausible diameter suggestion"
        )

        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("bike-profile-\(UUID().uuidString)", isDirectory: true)
        let storeURL = root.appendingPathComponent("profiles.json")
        defer { try? FileManager.default.removeItem(at: root) }

        let firstID = UUID()
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let gravel = BikeProfile(
            id: firstID,
            name: "Gravel",
            kind: .gravel,
            wheelDiameterMillimeters: 700,
            createdAt: now,
            updatedAt: now
        )
        bikeExpect(gravel.isValid, "normal gravel profile must be valid")
        bikeExpect(abs(gravel.wheelCircumferenceMillimeters - 2_199.11) < 0.1,
                   "diameter must derive sensor circumference")

        var library = BikeProfileLibrary()
        try library.upsert(gravel)
        bikeExpect(library.activeProfileID == firstID, "first profile becomes active")

        let roadID = UUID()
        let road = BikeProfile(
            id: roadID,
            name: "Rennrad",
            kind: .road,
            wheelDiameterMillimeters: 690,
            createdAt: now,
            updatedAt: now.addingTimeInterval(10)
        )
        try library.upsert(road)
        try library.activate(roadID)
        try BikeProfileStore.save(library, to: storeURL)

        let restored = try BikeProfileStore.load(from: storeURL)
        bikeExpect(restored == library, "atomic roundtrip must preserve profiles and active bike")
        bikeExpect(restored.activeProfile?.name == "Rennrad", "active profile must survive relaunch")
        bikeExpect(restored.profiles.allSatisfy { $0.photoJPEG == nil },
                   "existing profiles without photos must continue to load")

        var photographedGravel = gravel
        photographedGravel.photoJPEG = Data(repeating: 0x11, count: BikeProfile.maximumPhotoBytes)
        var photographedRoad = road
        photographedRoad.photoJPEG = Data(repeating: 0x22, count: BikeProfile.maximumPhotoBytes)
        var photoLibrary = restored
        try photoLibrary.upsert(photographedGravel)
        try photoLibrary.upsert(photographedRoad)
        try BikeProfileStore.save(photoLibrary, to: storeURL)
        let restoredPhotos = try BikeProfileStore.load(from: storeURL)
        bikeExpect(restoredPhotos == photoLibrary, "both separate photos survive atomic roundtrip")
        bikeExpect(restoredPhotos.activeProfile?.photoJPEG == photographedRoad.photoJPEG,
                   "the active bike must retain its own photograph")
        var removal = restoredPhotos
        photographedRoad.photoJPEG = nil
        try removal.upsert(photographedRoad)
        try BikeProfileStore.save(removal, to: storeURL)
        let afterRemoval = try BikeProfileStore.load(from: storeURL)
        bikeExpect(afterRemoval.activeProfile?.photoJPEG == nil &&
                   afterRemoval.profiles.first(where: { $0.id == firstID })?.photoJPEG == photographedGravel.photoJPEG,
                   "removing one photo must not remove another bike's photo")
        photographedRoad.photoJPEG = Data(repeating: 1, count: BikeProfile.maximumPhotoBytes + 1)
        bikeExpect(!photographedRoad.isValid, "oversized photos must be rejected before persistence")

        var edited = road
        edited.name = "Aero-Rennrad"
        edited.updatedAt = now.addingTimeInterval(20)
        var editedLibrary = restored
        try editedLibrary.upsert(edited)
        bikeExpect(editedLibrary.profiles.count == 2, "editing must not duplicate a profile")
        bikeExpect(editedLibrary.activeProfile?.name == "Aero-Rennrad", "active profile edit must apply")

        editedLibrary.delete(roadID)
        bikeExpect(editedLibrary.activeProfileID == firstID, "deleting active bike selects a remaining bike")

        let invalid = BikeProfile(
            name: " ",
            kind: .custom,
            wheelDiameterMillimeters: 2_000,
            createdAt: now,
            updatedAt: now
        )
        bikeExpect(!invalid.isValid, "empty name and impossible wheel diameter must be rejected")

        try Data("not-json".utf8).write(to: storeURL, options: .atomic)
        do {
            _ = try BikeProfileStore.load(from: storeURL)
            bikeExpect(false, "corrupt profile data must be rejected")
        } catch {
            bikeExpect(true, "corrupt profile data rejected")
        }

        let heart = UUID(), gravelCadence = UUID(), roadPower = UUID()
        let strap = BikeSensorBinding(id: heart, name: "Brustgurt", services: ["Puls"])
        let cadence = BikeSensorBinding(id: gravelCadence, name: "Gravel-Kadenz", services: ["Tempo/Kadenz"])
        let power = BikeSensorBinding(id: roadPower, name: "Rennrad-Powermeter", services: ["Leistung"])
        let oldGlobal = BikeSensorConfiguration(devices: [strap, cadence],
            preferredSources: ["heartRate": heart, "cadence": gravelCadence]).normalized()
        var migrated = restored
        migrated.initializeSensorConfigurations(legacy: oldGlobal)
        bikeExpect(migrated.activeProfile?.sensorConfiguration == oldGlobal,
                   "only the active legacy profile inherits existing sensor associations")
        bikeExpect(migrated.profiles.first(where: { $0.id == firstID })?.sensorConfiguration?.devices.isEmpty == true,
                   "other existing bikes must not inherit unrelated sensors")
        var newGravel = migrated.profiles.first(where: { $0.id == firstID })!
        newGravel.sensorConfiguration = BikeSensorConfiguration(devices: [strap, cadence],
            preferredSources: ["cadence": gravelCadence]).normalized()
        var newRoad = migrated.profiles.first(where: { $0.id == roadID })!
        newRoad.sensorConfiguration = BikeSensorConfiguration(devices: [strap, power],
            preferredSources: ["power": roadPower]).normalized()
        try migrated.upsert(newGravel)
        try migrated.upsert(newRoad)
        try migrated.activate(firstID)
        try BikeProfileStore.save(migrated, to: storeURL)
        let sensorRoundtrip = try BikeProfileStore.load(from: storeURL)
        bikeExpect(sensorRoundtrip.activeProfile?.sensorConfiguration == newGravel.sensorConfiguration,
                   "saved sensor associations must survive restart")
        let gravelIDs = newGravel.sensorConfiguration!.deviceIDs
        let roadConfig = newRoad.sensorConfiguration!
        bikeExpect(roadConfig.connectionsToRemove(from: gravelIDs) == [gravelCadence],
                   "switching keeps the shared chest strap and disconnects only the old bike's sensor")
        var removed = roadConfig
        removed.remove(roadPower)
        bikeExpect(removed.deviceIDs == [heart] && removed.preferredSources["power"] == nil,
                   "removing a sensor clears its measurement-source preference")
        var revised = newGravel
        revised.name = "Gravel – neues Setup"
        revised.setupNotes = "40 mm Reifen · 1x12"
        revised.bikeWeightKilograms = 10.4
        revised.photoJPEG = Data([1, 2, 3])
        revised.wheelDiameterMillimeters = BikeProfile.diameter(fromCircumferenceMillimeters: 2100)
        var revisedLibrary = sensorRoundtrip
        try revisedLibrary.upsert(revised)
        try BikeProfileStore.save(revisedLibrary, to: storeURL)
        let reloaded = try BikeProfileStore.load(from: storeURL)
        bikeExpect(reloaded.activeProfileID == firstID && reloaded.profiles.count == 2, "editing preserves identity")
        bikeExpect(reloaded.activeProfile == revised, "name, setup, weight, new photo and wheel edit survive restart")
        bikeExpect(reloaded.activeProfile?.sensorConfiguration == newGravel.sensorConfiguration, "editing preserves sensor configuration")
        bikeExpect(abs(revised.wheelCircumferenceMillimeters - 2100) < 0.00001, "measured circumference roundtrip")
        var legacyJSON = try JSONSerialization.jsonObject(with: JSONEncoder().encode(gravel)) as! [String: Any]
        legacyJSON.removeValue(forKey: "setupNotes")
        legacyJSON.removeValue(forKey: "bikeWeightKilograms")
        legacyJSON.removeValue(forKey: "gearing")
        let legacyProfile = try JSONDecoder().decode(BikeProfile.self, from: JSONSerialization.data(withJSONObject: legacyJSON))
        bikeExpect(legacyProfile == gravel, "legacy profiles without setup or weight decode")
        bikeExpect(legacyProfile.gearing == nil && legacyProfile.effectiveGearing == .standard,
                   "v1 profiles without gearing use a model without writing assumed personal data")
        try testGearing(profiles: reloaded, storeURL: root.appendingPathComponent("gearing.json"))
        revised.bikeWeightKilograms = -1
        bikeExpect(!revised.isValid, "invalid weight rejected")
        revised.bikeWeightKilograms = nil
        revised.setupNotes = String(repeating: "x", count: 2001)
        bikeExpect(!revised.isValid, "oversized setup rejected")
        let riderURL = storeURL.deletingLastPathComponent().appendingPathComponent("rider-test.json")
        var rider = RiderProfile()
        bikeExpect(rider.totalMass(bikeWeight: 10) == nil, "missing rider mass is not invented")
        rider.name = "Test"
        rider.weightKg = 80
        rider.heightCm = 180
        rider.equipmentKg = 2
        rider.ftpWatts = 250
        try RiderProfileStore.save(rider, to: riderURL)
        let loadedRider = try RiderProfileStore.load(from: riderURL)
        bikeExpect(loadedRider == rider, "independent rider profile roundtrip")
        bikeExpect(rider.totalMass(bikeWeight: 10) == 92, "rider plus bike and equipment")
        bikeExpect(rider.totalMass(bikeWeight: nil) == nil, "missing bike mass")
        bikeExpect(rider.resolvedMass(bikeWeight: nil) == RiderMassResolution(kilograms: 92, usesAssumedBikeWeight: true), "unknown bicycle uses labeled 10 kg assumption")
        bikeExpect(rider.resolvedMass(bikeWeight: 18) == RiderMassResolution(kilograms: 100, usesAssumedBikeWeight: false), "known bicycle overrides assumption")
        bikeExpect(rider.resolvedMass(bikeWeight: .nan) == nil, "invalid known bike mass is not invented")
        bikeExpect(loadedRider == rider, "mass resolution does not mutate saved profile")
        var highMass = rider
        highMass.weightKg = 240; highMass.equipmentKg = 10
        bikeExpect(highMass.isValid && highMass.totalMass(bikeWeight: 15) == 265,
                   "valid 265 kg system mass must not fall back to 90 kg")
        bikeExpect(highMass.resolvedMass(bikeWeight: 15) ==
                   RiderMassResolution(kilograms: 265, usesAssumedBikeWeight: false),
                   "known rider bicycle and luggage preserve their exact sum")
        bikeExpect(highMass.resolvedMass(bikeWeight: nil) ==
                   RiderMassResolution(kilograms: 260, usesAssumedBikeWeight: true),
                   "unknown bicycle still uses only the labeled ten-kilogram assumption")
        highMass.weightKg = 250; highMass.equipmentKg = 60
        bikeExpect(highMass.totalMass(bikeWeight: 100) == 410,
                   "valid component maxima remain usable as system mass")
        var lightMass = rider
        lightMass.weightKg = 20; lightMass.equipmentKg = nil
        bikeExpect(lightMass.totalMass(bikeWeight: 2) == 22,
                   "valid small component sum is not replaced by a model value")
        for invalidBike in [Double.nan, .infinity, -1, 0, 101] {
            bikeExpect(highMass.resolvedMass(bikeWeight: invalidBike) == nil,
                       "invalid known bicycle never becomes an assumed value")
        }
        for invalidWeight in [Double.nan, .infinity, 19, 251] {
            var invalid = rider; invalid.weightKg = invalidWeight
            bikeExpect(invalid.resolvedMass(bikeWeight: 10) == nil,
                       "invalid rider component remains rejected")
        }
        for invalidEquipment in [Double.nan, .infinity, -1, 61] {
            var invalid = rider; invalid.equipmentKg = invalidEquipment
            bikeExpect(invalid.resolvedMass(bikeWeight: 10) == nil,
                       "invalid luggage component remains rejected")
        }
        rider.weightKg = -1
        bikeExpect(!rider.isValid, "invalid rider weight")
        bikeExpect(rider.resolvedMass(bikeWeight: nil) == nil, "invalid rider mass does not resolve")
        print("Bike profile and complete edit self-test passed")
    }

    private static func testGearing(profiles: BikeProfileLibrary, storeURL: URL) throws {
        let reference = BikeGearing.standard
        bikeExpect(reference.isValid && reference.gearCount == 10 && !reference.usesCustomToothCounts,
                   "default is an explicitly standard ten-gear model")
        let expected = [48, 40, 34, 28, 24, 21, 18, 15, 13, 11].map { 40.0 / Double($0) }
        bikeExpect(reference.resolvedRatios == expected, "reference uses actual uneven tooth jumps")
        bikeExpect(abs(reference.resolvedRatios[0] - 40.0 / 48.0) < 1e-12 &&
                   abs(reference.resolvedRatios[9] - 40.0 / 11.0) < 1e-12,
                   "gear one is lightest and gear ten is heaviest")

        for count in BikeGearing.gearCountRange {
            let standard = BikeGearing(gearCount: count)
            let ratios = standard.resolvedRatios
            bikeExpect(standard.isValid && ratios.count == count, "standard count \(count)")
            bikeExpect(ratios.allSatisfy { $0.isFinite && $0 > 0 } &&
                       zip(ratios, ratios.dropFirst()).allSatisfy { $0.0 < $0.1 },
                       "every standard progression strictly increases")
            bikeExpect(abs(ratios[0] - expected[0]) < 1e-12 &&
                       abs(ratios[ratios.count - 1] - expected[9]) < 1e-12,
                       "standard count preserves the reference ratio range")
            bikeExpect(standard.sprocketTeeth == reference.sprocketTeeth,
                       "a new count never invents or rounds a physical tooth list")
        }

        let custom = BikeGearing(gearCount: 3, usesCustomToothCounts: true,
                                chainringTeeth: 42, sprocketTeeth: [42, 21, 14])
        bikeExpect(custom.isValid && custom.resolvedRatios == [1, 2, 3],
                   "custom chainring and every sprocket determine the ratios")
        var changed = custom
        bikeExpect(changed.selectGearCount(12) && changed.gearCount == 12 && !changed.usesCustomToothCounts,
                   "simple count change explicitly selects the standard progression")
        bikeExpect(changed.sprocketTeeth == custom.sprocketTeeth && changed.chainringTeeth == 42,
                   "simple count change retains all custom teeth")
        let beforeInvalid = changed
        bikeExpect(!changed.selectGearCount(65) && changed == beforeInvalid,
                   "invalid simple count leaves the complete configuration untouched")
        bikeExpect(changed.selectGearCount(3), "return to saved custom count")
        changed.usesCustomToothCounts = true
        bikeExpect(changed == custom && changed.resolvedRatios == [1, 2, 3],
                   "saved own cassette can be reactivated after changing the simple count")
        bikeExpect(changed.selectGearCount(3) && changed == custom,
                   "selecting the same count does not disable custom teeth")

        let invalid: [BikeGearing] = [
            BikeGearing(gearCount: 1), BikeGearing(gearCount: 65),
            BikeGearing(chainringTeeth: 0), BikeGearing(chainringTeeth: 101),
            BikeGearing(sprocketTeeth: []), BikeGearing(sprocketTeeth: [48]),
            BikeGearing(sprocketTeeth: [48, 0]), BikeGearing(sprocketTeeth: [48, -1]),
            BikeGearing(sprocketTeeth: [101, 11]), BikeGearing(sprocketTeeth: [48, 48, 11]),
            BikeGearing(sprocketTeeth: [11, 48]),
            BikeGearing(gearCount: 4, usesCustomToothCounts: true,
                        chainringTeeth: 42, sprocketTeeth: [42, 21, 14])
        ]
        for configuration in invalid {
            bikeExpect(!configuration.isValid && configuration.validationMessage != nil,
                       "invalid teeth/count/order have an explicit validation message")
            bikeExpect(configuration.resolvedRatios == expected,
                       "invalid transient gearing cannot divide by zero or produce unordered ratios")
        }

        var library = profiles
        var first = library.profiles[0]
        let original = first
        first.gearing = custom
        try library.upsert(first)
        try BikeProfileStore.save(library, to: storeURL)
        let encoded = try Data(contentsOf: storeURL)
        let restored = try BikeProfileStore.load(from: storeURL)
        bikeExpect(restored == library, "custom tooth configuration survives atomic profile persistence")
        bikeExpect(restored.profiles.first(where: { $0.id == first.id })?.effectiveGearing == custom,
                   "reopening the profile preserves the exact own cassette")
        let otherID = library.profiles[1].id
        try library.activate(otherID)
        bikeExpect(library.activeProfile?.gearing == original.gearing,
                   "switching bicycles does not copy another bicycle's tooth configuration")
        try library.activate(first.id)
        bikeExpect(library.activeProfile?.effectiveGearing == custom,
                   "switching back restores the original bicycle's custom ratios")
        first.gearing = beforeInvalid
        try library.upsert(first)
        try BikeProfileStore.save(library, to: storeURL)
        let inactiveCustom = try BikeProfileStore.load(from: storeURL)
        bikeExpect(inactiveCustom.activeProfile?.gearing == beforeInvalid,
                   "inactive custom teeth survive saving a different standard gear count")
        bikeExpect(inactiveCustom.activeProfile?.photoJPEG == original.photoJPEG &&
                   inactiveCustom.activeProfile?.sensorConfiguration == original.sensorConfiguration &&
                   inactiveCustom.activeProfile?.setupNotes == original.setupNotes &&
                   inactiveCustom.activeProfile?.wheelDiameterMillimeters == original.wheelDiameterMillimeters,
                   "transmission edits preserve photo, sensors, setup and measured wheel size")
        let preserved = try Data(contentsOf: storeURL)
        first.gearing = invalid[0]
        do {
            try library.upsert(first)
            bikeExpect(false, "invalid gearing must not enter the profile library")
        } catch { }
        let afterRejected = try Data(contentsOf: storeURL)
        bikeExpect(afterRejected == preserved,
                   "rejected gearing cannot replace valid persisted profiles")
        let envelope = try JSONSerialization.jsonObject(with: encoded) as! [String: Any]
        bikeExpect(envelope["schemaVersion"] as? Int == 1, "optional gearing does not change the v1 envelope")
    }
}
