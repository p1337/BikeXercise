import Foundation

enum LibraryRouteConsolidation {
    struct Candidate: Sendable {
        let id: String
        let shape: LibraryRouteVariantMatcher.Shape
    }

    private struct Pair: Hashable {
        let first: String
        let second: String
        init(_ a: String, _ b: String) { first = min(a, b); second = max(a, b) }
    }

    /// Only automatic groups with complete readable geometry can consolidate.
    /// Compare their stable representative plus shortest/longest variants;
    /// repeated rides do not multiply every polyline comparison quadratically.
    /// A chain A~B~C with A!~C is ambiguous and remains separate. Manual groups
    /// remain fixed; missing/unreadable geometry never supplies a match.
    static func assignments(candidates: [Candidate], snapshot: LibraryRouteMembershipSnapshot) throws -> [String: String] {
        var shapes: [String: LibraryRouteVariantMatcher.Shape] = [:]
        for candidate in candidates where shapes[candidate.id] == nil { shapes[candidate.id] = candidate.shape }
        var links = snapshot.memberships
        var cache: [Pair: Bool] = [:]
        func matches(_ a: String, _ b: String) -> Bool {
            if a == b { return shapes[a] != nil }
            let key = Pair(a, b)
            if let result = cache[key] { return result }
            guard let first = shapes[a], let second = shapes[b] else { return false }
            let result = LibraryRouteVariantMatcher.matches(first, second)
            cache[key] = result
            return result
        }
        func groups(_ links: [String: String]) -> [String: [String]] {
            Dictionary(grouping: links.keys.sorted()) { links[$0]! }
        }
        func witnesses(_ members: [String], group: String) -> [String]? {
            guard !members.isEmpty, members.allSatisfy({ shapes[$0] != nil }) else { return nil }
            let ordered = members.sorted {
                let a = shapes[$0]!.length, b = shapes[$1]!.length
                return a == b ? $0 < $1 : a < b
            }
            let selected = Set([members.contains(group) ? group : members[0], ordered[0], ordered[ordered.count - 1]]).sorted()
            // A readable middle-length member may still contradict all
            // representatives. Do not silently hide that evidence when
            // adding a ride or consolidating two pre-existing groups.
            guard members.allSatisfy({ member in selected.allSatisfy { matches(member, $0) } }) else { return nil }
            return selected
        }

        // Existing stable group IDs win over an arriving ride's own ID.
        for candidate in candidates where links[candidate.id] == nil {
            try Task.checkCancellation()
            let compatible = groups(links).filter { group, members in
                guard let representatives = witnesses(members, group: group) else { return false }
                return representatives.allSatisfy { matches(candidate.id, $0) }
            }.map(\.key)
            links[candidate.id] = compatible.count == 1 ? compatible[0] : candidate.id
        }

        let grouped = groups(links)
        let locked = snapshot.manuallyManagedGroups
        let representatives = grouped.reduce(into: [String: [String]]()) { result, group in
            result[group.key] = witnesses(group.value, group: group.key)
        }
        let manualMembers = grouped.filter { locked.contains($0.key) }.flatMap { group in
            representatives[group.key] ?? group.value.filter { shapes[$0] != nil }
        }
        var automaticGroups: [String] = []
        for group in grouped.keys.sorted() where !locked.contains(group) {
            try Task.checkCancellation()
            guard let members = representatives[group] else { continue }
            // Do not resolve an ambiguity against a deliberate manual choice
            // by later silently choosing a nearby automatic group instead.
            guard !members.contains(where: { id in manualMembers.contains { matches(id, $0) } }) else { continue }
            var consistent = true
            for i in members.indices {
                for j in 0..<i where !matches(members[i], members[j]) { consistent = false }
            }
            if consistent { automaticGroups.append(group) }
        }
        var neighbours: [String: Set<String>] = [:]
        for i in automaticGroups.indices {
            try Task.checkCancellation()
            let a = automaticGroups[i]
            for j in 0..<i {
                let b = automaticGroups[j]
                let compatible = representatives[a]!.allSatisfy { first in representatives[b]!.allSatisfy { matches(first, $0) } }
                if compatible {
                    neighbours[a, default: []].insert(b)
                    neighbours[b, default: []].insert(a)
                }
            }
        }
        let existingGroups = Set(snapshot.memberships.values)
        var visited: Set<String> = []
        for first in automaticGroups where !visited.contains(first) {
            try Task.checkCancellation()
            var component: Set<String> = []
            var queue = [first]
            while let next = queue.popLast() {
                guard component.insert(next).inserted else { continue }
                queue.append(contentsOf: neighbours[next] ?? [])
            }
            visited.formUnion(component)
            guard component.count > 1,
                  component.allSatisfy({ (neighbours[$0] ?? []).isSuperset(of: component.subtracting([$0])) }) else { continue }
            let target = component.filter { existingGroups.contains($0) }.sorted().first ?? component.sorted()[0]
            for group in component {
                for ride in grouped[group] ?? [] { links[ride] = target }
            }
        }
        return links.filter { snapshot.memberships[$0.key] != $0.value }
    }
}
