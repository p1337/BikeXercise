import Foundation

@main
struct RoadElevationProviderPolicySelfTest {
    static func main() {
        var checks = 0
        func check(_ condition: Bool, _ label: String) {
            precondition(condition, label)
            checks += 1
        }
        func key(_ value: String) -> RoadElevationProviderKey? {
            URL(string: value).flatMap(RoadElevationProviderKey.init(heightURL:))
        }
        let a = key("https://example.test/valhalla/height")!
        let b = key("https://other.test/valhalla/height")!
        let alias = key("HTTPS://EXAMPLE.TEST.:443/%76alhalla/height")!
        check(alias == a, "canonical host, port, and unreserved path")
        check(key("https://example.test/valhalla/./height") == a, "dot segment spelling")
        check(key("https://example.test:444/valhalla/height") != a, "different explicit port")
        check(key("https://example.test/other/height") != a, "different service path")
        check(key("https://example.test/VAlhalla/height") != a, "case sensitive path")
        check(key("https://example.test/a%2Fb/height") != key("https://example.test/a/b/height"), "reserved slash stays encoded")
        for invalid in ["http://example.test/height", "https://u:p@example.test/height", "https://example.test/height?q=1", "https://example.test/height#x", "https://example.test/route"] {
            check(key(invalid) == nil, "reject invalid endpoint")
        }
        func height(_ route: String) -> String? {
            URL(string: route).flatMap(RoadElevationEndpoint.url(from:))?.absoluteString
        }
        check(height("https://example.test/valhalla/route/") == "https://example.test/valhalla/height", "trailing route slash derives height endpoint")
        check(height("https://example.test/valhalla/%72oute") == "https://example.test/valhalla/height", "encoded final route segment")
        check(height("https://example.test/a%2Fb/route") == "https://example.test/a%2Fb/height", "preserve encoded service prefix")
        check(height("https://example.test/a%2Froute") == nil, "encoded slash does not invent a route segment")
        check(height("https://example.test/route/other") == nil, "route must be final segment")
        check(height("https://example.test/route?token=x") == nil, "query remains forbidden")
        var p = RoadElevationProviderPolicy()
        check(!p.canRequest(at: 100), "no endpoint")
        p.select(a, at: 100)
        let a1 = p.reserve(at: 100)!
        check(p.globalNextAllowed == 130, "global minimum interval")
        check(p.reserve(at: 110) == nil, "single pending")
        check(p.finish(a1, outcome: .failed(status: 503, retryAfter: 7200), at: 110), "A server response")
        check(!p.canRequest(at: 130), "A remains blocked")
        p.select(b, at: 111)
        check(!p.canRequest(at: 129.999), "B respects global minimum")
        let b1 = p.reserve(at: 130)!
        check(p.finish(b1, outcome: .installed, at: 131), "B can recover independently")
        p.select(a, at: 132)
        check(!p.canRequest(at: 7309.999), "return A retains long server wait")
        p.select(alias, at: 200, restart: true)
        check(!p.canRequest(at: 7309.999), "same canonical URL restart retains backoff")
        let a2 = p.reserve(at: 7310)!
        check(!p.finish(a1, outcome: .noCoverage, at: 7311), "late A response cannot modify new A")
        check(!p.finish(b1, outcome: .failed(status: 429, retryAfter: 90000), at: 7311), "late B response cannot modify A")
        check(p.finish(a2, outcome: .installed, at: 7312), "actual A response accepted")
        check(!p.finish(a2, outcome: .noCoverage, at: 7313), "duplicate A response rejected")
        p.select(b, at: 7341)
        check(p.retainedProviderCount == 1, "expired inactive provider pruned")
        let b2 = p.reserve(at: 7341)!
        check(p.isCurrent(b2), "current reservation identified")
        p.cancelPending()
        check(!p.isCurrent(b2), "cancelled reservation no longer current")
        check(!p.finish(b2, outcome: .failed(status: 429, retryAfter: 10000), at: 7342), "cancelled response rejected")
        check(!p.canRequest(at: 7370.999), "cancelled slot not refunded")
        let b3 = p.reserve(at: 7371)!
        p.select(b, at: 7372)
        check(p.finish(b3, outcome: .noCoverage, at: 7373), "refreshing same key does not invalidate current reservation")
        check(!p.canRequest(at: 7672.999) && p.canRequest(at: 7673), "no coverage retry")
        let b4 = p.reserve(at: 7673)!
        p.select(a, at: 7674)
        p.select(b, at: 7675)
        check(!p.finish(b4, outcome: .noCoverage, at: 7676), "switch away and back invalidates previous reservation")
        let b5 = p.reserve(at: 7703)!
        check(p.finish(b5, outcome: .failed(status: 404, retryAfter: nil), at: 7704), "unsupported endpoint failure")
        check(!p.canRequest(at: 100000), "disabled remains disabled while selected")
        p.select(b, at: 100000, restart: true)
        check(p.canRequest(at: 100000), "explicit restart re-enables after deadline as before")
        let b6 = p.reserve(at: 100000)!
        p.select(b, at: 100001, restart: true)
        check(!p.finish(b6, outcome: .installed, at: 100002), "same-provider restart rejects old response")
        check(!p.canRequest(at: 100029.999), "restart does not refund slot")
        p.select(nil, at: 100030)
        check(!p.canRequest(at: 100031), "invalid provider cannot request")
        p.select(a, at: .nan)
        check(!p.canRequest(at: 100031), "invalid time does not select")
        p.select(a, at: 100031)
        check(!p.canRequest(at: .infinity) && !p.canRequest(at: -1), "invalid uptime rejected")
        let a3 = p.reserve(at: 100031)!
        check(!p.finish(a3, outcome: .installed, at: .nan), "invalid completion ignored")
        check(p.finish(a3, outcome: .retryDeferred, at: 100032), "retry deferred accepted")
        check(p.canRequest(at: 100061), "retry-only null does not add provider cooldown")
        print("\(checks)/\(checks) provider-switch assertions passed")
    }
}
