import Foundation

/// Stable route-card identity is independent of the currently visible ride.
/// All original members remain available and no stored membership is modified.
struct LibraryRouteDisplayGroup<Member>: Identifiable {
    let id: String
    let members: [Member]
    let representative: Member
}

enum LibraryRouteDisplayPolicy {
    static func groups<Member>(_ members: [Member], memberships: [String: String],
                               id: (Member) -> String, date: (Member) -> Date,
                               hasRoute: (Member) -> Bool) -> [LibraryRouteDisplayGroup<Member>] {
        let grouped = Dictionary(grouping: members) { member in
            memberships[id(member)] ?? id(member)
        }
        return grouped.compactMap { key, values -> LibraryRouteDisplayGroup<Member>? in
            let ordered = values.sorted {
                date($0) == date($1) ? id($0) < id($1) : date($0) > date($1)
            }
            guard let representative = ordered.first(where: { id($0) == key && hasRoute($0) })
                    ?? ordered.first(where: hasRoute) ?? ordered.first else { return nil }
            return LibraryRouteDisplayGroup(id: key, members: ordered, representative: representative)
        }.sorted { a, b in
            let latestA = date(a.members[0]), latestB = date(b.members[0])
            return latestA == latestB ? a.id < b.id : latestA > latestB
        }
    }
}
