import Foundation

@main
enum LibraryRouteVariantSelfTest {
    static var assertions = 0
    static func expect(_ result: Bool, _ message: String) {
        assertions += 1
        guard result else { fatalError("LibraryRouteVariantSelfTest: " + message) }
    }
    static func point(_ x: Double, _ y: Double) -> LibraryRouteCoordinate {
        LibraryRouteCoordinate(latitude: 48 + y / 6_371_000 * 180 / .pi,
            longitude: 9 + x / (6_371_000 * cos(48 * .pi / 180)) * 180 / .pi)
    }
    static func line(offset: Double = 0, step: Int = 20) -> [LibraryRouteCoordinate] {
        stride(from: 0, through: 2000, by: step).map { point(Double($0), offset) }
    }
    static func main() throws {
        let original = LibraryRouteVariantMatcher.shape(line())!
        let sparse = LibraryRouteVariantMatcher.shape(line(step: 200))!
        let detourPoints = stride(from: 0, through: 2000, by: 20).map { x -> LibraryRouteCoordinate in
            let y = max(0, 70 - abs(Double(x) - 1000) * 0.7)
            return point(Double(x), y)
        }
        let detour = LibraryRouteVariantMatcher.shape(detourPoints)!
        expect(LibraryRouteVariantMatcher.matches(original, sparse), "different real point densities preserve the same route")
        expect(LibraryRouteVariantMatcher.matches(original, detour), "a short local diversion with high bilateral coverage is a variant")
        expect(LibraryRouteVariantMatcher.matches(detour, original), "variant coverage is symmetric")
        let reverse = LibraryRouteVariantMatcher.shape(Array(line().reversed()))!
        expect(!LibraryRouteVariantMatcher.matches(original, reverse), "opposite direction is a different route")
        let parallel = LibraryRouteVariantMatcher.shape(line(offset: 20))!
        expect(!LibraryRouteVariantMatcher.matches(original, parallel), "nearby parallel road is not moved onto the same tangent origin")
        let wide = LibraryRouteVariantMatcher.shape(stride(from: 0, through: 2000, by: 20).map {
            point(Double($0), max(0, 100 - abs(Double($0) - 1000) * 0.2))
        })!
        expect(!LibraryRouteVariantMatcher.matches(original, wide), "similar endpoints alone cannot match a long different section")
        var square: [LibraryRouteCoordinate] = []
        square.reserveCapacity(201)
        for index in 0..<50 { square.append(point(Double(index * 20), 0)) }
        for index in 0..<50 { square.append(point(1000, Double(index * 20))) }
        for index in 0..<50 { square.append(point(Double(1000 - index * 20), 1000)) }
        for index in 0...50 { square.append(point(0, Double(1000 - index * 20))) }
        let clockwise = LibraryRouteVariantMatcher.shape(square)!
        let anticlockwise = LibraryRouteVariantMatcher.shape(Array(square.reversed()))!
        expect(!LibraryRouteVariantMatcher.matches(clockwise, anticlockwise), "closed loops retain direction despite identical endpoints")
        expect(LibraryRouteVariantMatcher.shape(segments: [Array(line().prefix(40)), Array(line().suffix(40))]) == nil,
               "a real gap between source segments is not bridged for automatic grouping")

        let candidates = [LibraryRouteConsolidation.Candidate(id: "ride-a", shape: original),
            .init(id: "ride-b", shape: sparse), .init(id: "ride-c", shape: detour), .init(id: "ride-reverse", shape: reverse)]
        let separate = LibraryRouteMembershipSnapshot(revision: 7,
            memberships: ["ride-a": "ride-a", "ride-b": "ride-b", "ride-c": "ride-c", "ride-reverse": "ride-reverse"], manualRideIDs: [])
        let assignments = try LibraryRouteConsolidation.assignments(candidates: candidates, snapshot: separate)
        expect(assignments["ride-b"] == "ride-a" && assignments["ride-c"] == "ride-a",
               "already persisted compatible automatic groups consolidate under an existing stable ID")
        expect(assignments["ride-reverse"] == nil && assignments["ride-a"] == nil,
               "opposite direction and existing target ID remain unchanged")
        var manual = separate
        manual.manualRideIDs.insert("ride-a")
        let protected = try LibraryRouteConsolidation.assignments(candidates: candidates, snapshot: manual)
        expect(protected.isEmpty, "manual separation prevents a later automatic choice through an ambiguous neighbouring group")

        let shifted7 = LibraryRouteVariantMatcher.shape(line(offset: 7))!
        let shifted14 = LibraryRouteVariantMatcher.shape(line(offset: 14))!
        let chain = [LibraryRouteConsolidation.Candidate(id: "a", shape: original),
            .init(id: "b", shape: shifted7), .init(id: "c", shape: shifted14)]
        let chainSnapshot = LibraryRouteMembershipSnapshot(revision: 0, memberships: ["a": "a", "b": "b", "c": "c"], manualRideIDs: [])
        expect(LibraryRouteVariantMatcher.matches(original, shifted7) && LibraryRouteVariantMatcher.matches(shifted7, shifted14),
               "synthetic ambiguous neighbours each pass their local comparison")
        expect(!LibraryRouteVariantMatcher.matches(original, shifted14), "the two endpoints of the ambiguous chain do not match")
        expect(try LibraryRouteConsolidation.assignments(candidates: chain, snapshot: chainSnapshot).isEmpty,
               "transitive chaining cannot silently collapse incompatible routes")
        var unreadable = separate
        unreadable.memberships["missing-original"] = "ride-a"
        let partial = try LibraryRouteConsolidation.assignments(candidates: candidates, snapshot: unreadable)
        expect(partial["ride-a"] == nil && partial["missing-original"] == nil,
               "a group with unreadable original geometry is never moved by inference")
        let short = LibraryRouteVariantMatcher.shape(stride(from: 0, through: 1980, by: 20).map { point(Double($0), 0) })!
        let long = LibraryRouteVariantMatcher.shape(stride(from: 0, through: 2020, by: 20).map { point(Double($0), 0) })!
        let inconsistent = LibraryRouteMembershipSnapshot(revision: 0,
            memberships: ["base": "base", "short": "base", "long": "base", "middle": "base"], manualRideIDs: [])
        let checked = try LibraryRouteConsolidation.assignments(candidates: [
            .init(id: "base", shape: original), .init(id: "short", shape: short), .init(id: "long", shape: long),
            .init(id: "middle", shape: parallel), .init(id: "arrival", shape: original)], snapshot: inconsistent)
        expect(checked["arrival"] == "arrival" && checked["middle"] == nil,
               "a conflicting middle-length member cannot be hidden behind representative/minimum/maximum witnesses")
        print("LibraryRouteVariantSelfTest: \(assertions) production matcher/consolidation assertions passed")
    }
}
