import Foundation

private func archiveExpect(_ condition: @autoclosure () -> Bool, _ message: String) {
    guard condition() else {
        FileHandle.standardError.write(Data("Ride archive test failed: \(message)\n".utf8))
        exit(1)
    }
}

@main
enum RideArchiveSelfTest {
    static func main() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ride-archive-\(UUID().uuidString)", isDirectory: true)
        let storeURL = root.appendingPathComponent("archive.json")
        let documentsURL = root.appendingPathComponent("documents", isDirectory: true)
        try FileManager.default.createDirectory(at: documentsURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let firstRideID = UUID()
        let first = entry(
            day: "2026-11-04",
            offset: 0,
            distance: 20_000,
            rideID: firstRideID
        )
        let second = entry(day: "2026-11-05", offset: 86_400, distance: 42_000)
        try RideArchiveStore.upsert(first, storeURL: storeURL)
        let twoDays = try RideArchiveStore.upsert(second, storeURL: storeURL)
        archiveExpect(twoDays.map(\.dayIdentifier) == ["2026-11-05", "2026-11-04"], "newest day must sort first")

        let corrected = entry(
            day: "2026-11-04",
            offset: 0,
            distance: 25_000,
            rideID: firstRideID
        )
        let correctedDays = try RideArchiveStore.upsert(corrected, storeURL: storeURL)
        archiveExpect(correctedDays.count == 2, "upsert must not duplicate the same ride")
        archiveExpect(correctedDays.last?.distanceMeters == 25_000, "same ride must be replaced atomically")
        archiveExpect(corrected.averageSpeedKmh > 0, "derived average must use riding time")

        // Existing v1 rows without completion evidence stay unknown.
        archiveExpect(correctedDays.last?.finalizedAt == nil, "legacy row is not a completion receipt")
        var finalized = corrected
        finalized.finalizedAt = finalized.updatedAt
        let finalizedRows = try RideArchiveStore.upsert(finalized, storeURL: storeURL)
        archiveExpect(finalizedRows.last?.finalizedAt == finalized.finalizedAt, "persist finalization timestamp")
        let reopenedRows = try RideArchiveStore.load(storeURL: storeURL)
        archiveExpect(reopenedRows.last?.finalizedAt == finalized.finalizedAt, "finalization survives relaunch")
        do {
            _ = try RideArchiveStore.upsert(corrected, storeURL: storeURL)
            archiveExpect(false, "partial snapshot may not overwrite finalized ride")
        } catch {
            let afterRejected = try RideArchiveStore.load(storeURL: storeURL)
            archiveExpect(afterRejected == reopenedRows, "rejected snapshot leaves archive intact")
        }

        let secondRideSameDay = entry(
            day: "2026-11-04",
            offset: 3_700,
            distance: 8_000
        )
        let threeRides = try RideArchiveStore.upsert(secondRideSameDay, storeURL: storeURL)
        archiveExpect(threeRides.count == 3, "separate rides on one day must both remain")

        let gpxURL = RideArchiveStore.gpxURL(for: corrected, documentsURL: documentsURL)
        archiveExpect(
            gpxURL?.lastPathComponent == corrected.gpxFileName,
            "GPX URL must remain inside Documents"
        )

        let firstGPX = RideArchiveStore.gpxURL(for: corrected, documentsURL: documentsURL)!
        let secondGPX = RideArchiveStore.gpxURL(for: second, documentsURL: documentsURL)!
        try Data("first".utf8).write(to: firstGPX, options: .atomic)
        try Data("second".utf8).write(to: secondGPX, options: .atomic)
        // A stale caller with the selected UUID but another ride's path must
        // never be able to delete that other GPX.
        let mismatched = RideArchiveEntry(dayIdentifier: corrected.dayIdentifier,
            rideID: corrected.rideID, startedAt: corrected.startedAt, updatedAt: corrected.updatedAt,
            distanceMeters: corrected.distanceMeters, totalSeconds: corrected.totalSeconds,
            ridingSeconds: corrected.ridingSeconds, pausedSeconds: corrected.pausedSeconds,
            maximumSpeedKmh: corrected.maximumSpeedKmh, ascentMeters: corrected.ascentMeters,
            descentMeters: corrected.descentMeters, pointCount: corrected.pointCount,
            gpxFileName: second.gpxFileName)
        let beforeMismatch = try Data(contentsOf: storeURL)
        do {
            _ = try RideArchiveStore.delete(mismatched, storeURL: storeURL, documentsURL: documentsURL)
            archiveExpect(false, "stale GPX path must be rejected")
        } catch {
            let afterMismatch = try Data(contentsOf: storeURL)
            let firstBytes = try Data(contentsOf: firstGPX)
            let secondBytes = try Data(contentsOf: secondGPX)
            archiveExpect(afterMismatch == beforeMismatch, "archive unchanged after mismatched delete")
            archiveExpect(firstBytes == Data("first".utf8), "selected GPX unchanged")
            archiveExpect(secondBytes == Data("second".utf8), "other GPX unchanged")
        }
        let newID = UUID(), newStart = Date(timeIntervalSince1970: 1_800_000_000.123456)
        let bytes = Data("synthetic GPX".utf8)
        let destination = try RideArchiveGPXIdentity.resolve(rideID: newID, startedAt: newStart,
            finalizedAt: nil, archive: threeRides, documents: documentsURL, gpxData: bytes)
        archiveExpect(destination.fileName.contains(newID.uuidString.lowercased()), "full UUID in new name")
        try bytes.write(to: destination.url)
        let retry = try RideArchiveGPXIdentity.resolve(rideID: newID, startedAt: newStart,
            finalizedAt: nil, archive: threeRides, documents: documentsURL, gpxData: bytes)
        archiveExpect(!retry.needsWrite && retry.fileName == destination.fileName, "exact unindexed retry keeps file")
        do {
            _ = try RideArchiveGPXIdentity.resolve(rideID: newID, startedAt: newStart,
                finalizedAt: nil, archive: threeRides, documents: documentsURL, gpxData: Data("different".utf8))
            archiveExpect(false, "unindexed conflicting file must not be overwritten")
        } catch {
            let retained = try Data(contentsOf: destination.url)
            archiveExpect(retained == bytes, "conflicting retry preserves original bytes")
        }
        let sameFinal = try RideArchiveGPXIdentity.resolve(rideID: finalized.rideID, startedAt: finalized.startedAt,
            finalizedAt: finalized.finalizedAt, archive: threeRides, documents: documentsURL, gpxData: Data("first".utf8))
        archiveExpect(sameFinal.fileName == finalized.gpxFileName && !sameFinal.needsWrite, "old finalized path and bytes preserved")
        do {
            _ = try RideArchiveGPXIdentity.resolve(rideID: finalized.rideID, startedAt: finalized.startedAt,
                finalizedAt: nil, archive: threeRides, documents: documentsURL, gpxData: Data("first".utf8))
            archiveExpect(false, "partial snapshot may not overwrite finalized GPX")
        } catch {
            let retained = try Data(contentsOf: firstGPX)
            archiveExpect(retained == Data("first".utf8), "partial retry preserves finalized GPX")
        }
        let afterDelete = try RideArchiveStore.delete(
            corrected,
            storeURL: storeURL,
            documentsURL: documentsURL
        )
        archiveExpect(afterDelete.count == 2, "delete must remove only the selected ride")
        archiveExpect(afterDelete.contains(where: { $0.rideID == secondRideSameDay.rideID }),
                      "another ride from the same day must remain")
        archiveExpect(afterDelete.contains(where: { $0.rideID == second.rideID }),
                      "another day must remain")
        archiveExpect(!FileManager.default.fileExists(atPath: firstGPX.path), "selected GPX must be removed")
        archiveExpect(FileManager.default.fileExists(atPath: secondGPX.path), "other GPX must remain")
        let restoredAfterDelete = try RideArchiveStore.load(storeURL: storeURL)
        archiveExpect(restoredAfterDelete == afterDelete,
                      "deleted archive must persist atomically")

        try Data("not-json".utf8).write(to: storeURL, options: .atomic)
        do {
            _ = try RideArchiveStore.load(storeURL: storeURL)
            archiveExpect(false, "corrupt archive must be rejected")
        } catch {
            archiveExpect(true, "corrupt archive rejected")
        }
        try verifyDeletionFileTypes()
        try verifyRecoveryGuards()
        print("Ride archive self-test passed")
    }

    private static func verifyRecoveryGuards() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("archive-guard-\(UUID())", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let store = root.appendingPathComponent("archive.json"), id = UUID(), otherID = UUID()
        let t = Date(timeIntervalSince1970: 1_800_000_000), data = Data("synthetic original".utf8)
        let backup = root.appendingPathComponent(".bikexercise-delete-\(id.uuidString.lowercased()).gpx")
        let otherBackup = root.appendingPathComponent(".bikexercise-delete-\(otherID.uuidString.lowercased()).gpx")
        let path = root.appendingPathComponent("Fahrt-test.gpx")
        let entry = RideArchiveEntry(dayIdentifier:"synthetic", rideID:id, startedAt:t, updatedAt:t,
            distanceMeters:0,totalSeconds:0,ridingSeconds:0,pausedSeconds:0,maximumSpeedKmh:0,ascentMeters:0,descentMeters:0,pointCount:0,gpxFileName:path.lastPathComponent,finalizedAt:t)
        var n=0
        func check(_ condition: Bool, _ why: String) { guard condition else { fatalError(why) }; n+=1 }
        func fails(_ why:String,_ run:()throws->Void) {do{try run()}catch{n+=1;return};fatalError(why)}
        func resolve(_ archive:[RideArchiveEntry]) throws -> RideArchiveGPXIdentity.Destination {try RideArchiveGPXIdentity.resolve(rideID:id,startedAt:t,finalizedAt:t,archive:archive,documents:root,gpxData:data)}
        check(try RideArchiveStore.load(storeURL:store).isEmpty,"fresh archive allowed")
        try fm.createDirectory(at:store,withIntermediateDirectories:false)
        fails("directory archive must fail") {_ = try RideArchiveStore.load(storeURL:store)}
        try fm.removeItem(at:store)
        try fm.createSymbolicLink(at:store,withDestinationURL:root.appendingPathComponent("missing"))
        fails("dangling archive link is not empty") {_ = try RideArchiveStore.load(storeURL:store)}
        fails("upsert must not overwrite dangling link") {_ = try RideArchiveStore.upsert(entry,storeURL:store)}
        check(try fm.destinationOfSymbolicLink(atPath:store.path).hasSuffix("missing"),"link retained")
        try fm.removeItem(at:store)
        try RideArchiveStore.upsert(entry,storeURL:store)
        try data.write(to:path)
        try data.write(to:otherBackup)
        check(try !resolve([entry]).needsWrite,"unrelated backup does not block")
        try fm.moveItem(at:path,to:backup)
        fails("backup blocks missing GPX recreation") {_ = try resolve([entry])}
        check(!fm.fileExists(atPath:path.path),"original remains absent")
        check(try Data(contentsOf:backup)==data,"backup untouched")
        fails("backup also blocks unindexed retry") {_ = try resolve([])}
        try data.write(to:path)
        fails("both original and backup present is ambiguous") {_ = try resolve([entry])}
        check(try Data(contentsOf:path)==data,"original unchanged")
        try fm.removeItem(at:backup)
        try fm.createSymbolicLink(at:backup,withDestinationURL:root.appendingPathComponent("missing"))
        fails("dangling backup not absence") {_ = try resolve([entry])}
        try fm.removeItem(at:backup)
        try fm.createDirectory(at:backup,withIntermediateDirectories:false)
        fails("directory backup not absence") {_ = try resolve([entry])}
        try fm.removeItem(at:backup)
        check(try !resolve([entry]).needsWrite,"safe retry after reconciliation")
        try fm.removeItem(at:path)
        check(try resolve([entry]).needsWrite,"known missing regular GPX can be restored without backup")
        print("\(n)/\(n) archive recovery guards passed")
    }

    private static func verifyDeletionFileTypes() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("archive-deletion-\(UUID())", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let store = root.appendingPathComponent("archive.json")
        let id = UUID(), otherID = UUID(), now = Date(timeIntervalSince1970: 1_800_000_000)
        func entry(_ id: UUID) -> RideArchiveEntry {
            .init(dayIdentifier: "2027-01-15", rideID: id, startedAt: now, updatedAt: now,
                  distanceMeters: 0, totalSeconds: 0, ridingSeconds: 0, pausedSeconds: 0,
                  maximumSpeedKmh: 0, ascentMeters: 0, descentMeters: 0, pointCount: 0,
                  gpxFileName: "Fahrt-\(id.uuidString).gpx")
        }
        let selected = entry(id), other = entry(otherID)
        try RideArchiveStore.upsert(selected, storeURL: store)
        try RideArchiveStore.upsert(other, storeURL: store)
        let path = root.appendingPathComponent(selected.gpxFileName)
        let otherPath = root.appendingPathComponent(other.gpxFileName)
        let backup = root.appendingPathComponent(".bikexercise-delete-\(id.uuidString.lowercased()).gpx")
        let keep = Data("other".utf8), data = Data("selected".utf8), before = try Data(contentsOf: store)
        try keep.write(to: otherPath)
        var n = 0
        func check(_ condition: Bool, _ why: String) { guard condition else { fatalError(why) }; n += 1 }
        func rejected(_ why: String) throws {
            do { _ = try RideArchiveStore.delete(selected, storeURL: store, documentsURL: root); fatalError(why) } catch { n += 1 }
            check(try Data(contentsOf: store) == before, "archive changed")
            check(try Data(contentsOf: otherPath) == keep, "other ride changed")
        }
        try fm.createDirectory(at: path, withIntermediateDirectories: false)
        let child = path.appendingPathComponent("unrelated.txt")
        try keep.write(to: child)
        try rejected("directory must not be deleted")
        check(try Data(contentsOf: child) == keep, "directory contents lost")
        try fm.removeItem(at: path)
        try fm.createSymbolicLink(at: path, withDestinationURL: otherPath)
        try rejected("symlink must not be deleted")
        check(try fm.destinationOfSymbolicLink(atPath: path.path) == otherPath.path, "symlink changed")
        try fm.removeItem(at: path)
        try fm.createSymbolicLink(at: path, withDestinationURL: root.appendingPathComponent("missing-target"))
        try rejected("dangling symlink must not be deleted")
        check(try fm.destinationOfSymbolicLink(atPath: path.path).hasSuffix("missing-target"), "dangling symlink changed")
        try fm.removeItem(at: path)
        try data.write(to: path)
        try keep.write(to: backup)
        try rejected("existing backup must not be overwritten")
        check(try Data(contentsOf: backup) == keep, "backup changed")
        check(try Data(contentsOf: path) == data, "original changed")
        try fm.removeItem(at: backup)
        try fm.createSymbolicLink(at: backup, withDestinationURL: otherPath)
        try rejected("backup symlink must not be overwritten")
        check(try fm.destinationOfSymbolicLink(atPath: backup.path) == otherPath.path, "backup symlink changed")
        try fm.removeItem(at: backup)
        let remaining = try RideArchiveStore.delete(selected, storeURL: store, documentsURL: root)
        check(remaining.map(\.rideID) == [otherID], "wrong archive entries")
        check(!fm.fileExists(atPath: path.path) && !fm.fileExists(atPath: backup.path), "selected file not removed")
        check(try Data(contentsOf: otherPath) == keep, "other ride lost")
        try fm.removeItem(at: otherPath)
        check(try RideArchiveStore.delete(other, storeURL: store, documentsURL: root).isEmpty, "legacy missing GPX entry cannot be removed")
        print("\(n)/\(n) archive deletion safety assertions passed")
    }

    private static func entry(
        day: String,
        offset: TimeInterval,
        distance: Double,
        rideID: UUID = UUID()
    ) -> RideArchiveEntry {
        RideArchiveEntry(
            dayIdentifier: day,
            rideID: rideID,
            startedAt: Date(timeIntervalSince1970: 1_800_000_000 + offset),
            updatedAt: Date(timeIntervalSince1970: 1_800_003_600 + offset),
            distanceMeters: distance,
            totalSeconds: 3_600,
            ridingSeconds: 3_000,
            pausedSeconds: 600,
            maximumSpeedKmh: 45,
            ascentMeters: 300,
            descentMeters: 280,
            pointCount: 100,
            gpxFileName: "Fahrt-\(day)-\(rideID.uuidString.lowercased().prefix(8)).gpx"
        )
    }
}
