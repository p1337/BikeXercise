import Foundation

struct LibraryRouteMembershipSnapshot: Equatable, Sendable {
    let revision: Int64
    var memberships: [String: String]
    var manualRideIDs: Set<String>

    static let empty = Self(revision: 0, memberships: [:], manualRideIDs: [])

    func groupID(for rideID: String) -> String { memberships[rideID] ?? rideID }

    func members(containing rideID: String) -> [String] {
        let group = groupID(for: rideID)
        return Set(memberships.compactMap { $0.value == group ? $0.key : nil } + [rideID]).sorted()
    }

    var manuallyManagedGroups: Set<String> {
        Set(manualRideIDs.map { groupID(for: $0) })
    }
}

enum LibraryRouteMembershipError: LocalizedError {
    case invalidChange
    case changed
    case storage(String)

    var errorDescription: String? {
        switch self {
        case .invalidChange: return "Diese Streckenzuordnung ist nicht mehr verfügbar. Bitte die Liste neu laden."
        case .changed: return "Die Streckenzuordnung wurde inzwischen geändert. Bitte die aktuelle Auswahl erneut prüfen."
        case .storage(let message): return "Streckenzuordnung konnte nicht gespeichert werden: " + message
        }
    }
}

enum LibraryRouteMembershipPolicy {
    static func merging(sourceGroup: String, targetGroup: String,
                        knownRideIDs: Set<String>, snapshot: LibraryRouteMembershipSnapshot) throws -> LibraryRouteMembershipSnapshot {
        guard validID(sourceGroup), validID(targetGroup), sourceGroup != targetGroup else {
            throw LibraryRouteMembershipError.invalidChange
        }
        let allIDs = Set(snapshot.memberships.keys).union(knownRideIDs)
        let source = allIDs.filter { snapshot.groupID(for: $0) == sourceGroup }
        let target = allIDs.filter { snapshot.groupID(for: $0) == targetGroup }
        guard !source.isEmpty, !target.isEmpty,
              source.allSatisfy(validID), target.allSatisfy(validID) else {
            throw LibraryRouteMembershipError.invalidChange
        }
        var result = snapshot
        for id in source.union(target) {
            result.memberships[id] = targetGroup
            result.manualRideIDs.insert(id)
        }
        return result
    }

    static func separating(rideID: String, newGroupID: String,
                           knownRideIDs: Set<String>, snapshot: LibraryRouteMembershipSnapshot) throws -> LibraryRouteMembershipSnapshot {
        guard validID(rideID), validID(newGroupID),
              !knownRideIDs.contains(newGroupID), !snapshot.memberships.values.contains(newGroupID),
              !snapshot.memberships.keys.contains(newGroupID) else { throw LibraryRouteMembershipError.invalidChange }
        let allIDs = Set(snapshot.memberships.keys).union(knownRideIDs)
        let originalGroup = snapshot.groupID(for: rideID)
        let members = allIDs.filter { snapshot.groupID(for: $0) == originalGroup }
        guard members.contains(rideID), members.count > 1 else { throw LibraryRouteMembershipError.invalidChange }
        var result = snapshot
        // Record both sides of the explicit separation. Later automatic
        // consolidation may not silently join either group to another one.
        for id in members {
            result.memberships[id] = originalGroup
            result.manualRideIDs.insert(id)
        }
        result.memberships[rideID] = newGroupID
        return result
    }

    static func automaticallyAssigning(_ assignments: [String: String],
                                      snapshot: LibraryRouteMembershipSnapshot) throws -> LibraryRouteMembershipSnapshot {
        let lockedGroups = snapshot.manuallyManagedGroups
        var result = snapshot
        for (id, group) in assignments {
            guard validID(id), validID(group) else { throw LibraryRouteMembershipError.invalidChange }
            if let old = snapshot.memberships[id], old != group,
               snapshot.manualRideIDs.contains(id) || lockedGroups.contains(old) {
                throw LibraryRouteMembershipError.invalidChange
            }
            result.memberships[id] = group
        }
        return result
    }

    static func validID(_ value: String) -> Bool {
        !value.isEmpty && value.utf8.count <= 256 &&
            value.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
    }
}
