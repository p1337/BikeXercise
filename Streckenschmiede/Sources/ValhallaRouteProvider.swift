import Foundation

struct ValhallaRouteProvider {
    private let endpoint: URL
    private let session: URLSession

    init(endpointString: String, session: URLSession = .shared) throws {
        endpoint = try ValhallaEndpointPolicy.routeURL(from: endpointString)
        self.session = session
    }

    func routes(
        stops: [RoutePoint],
        destinationName: String,
        profile: BicycleRoutingProfile,
        bikeKind: BikeKind?,
        alternateCount: Int,
        departureHeading: Double? = nil
    ) async throws -> [RideRoutePlan] {
        let body = try ValhallaRouteCodec.requestData(
            stops: stops,
            profile: profile,
            bikeKind: bikeKind,
            alternateCount: alternateCount,
            departureHeading: departureHeading
        )
        let cacheKey = endpoint.absoluteString + "\n" + (String(data: body, encoding: .utf8) ?? "")
        if let cached = await ValhallaRequestGate.shared.cachedData(for: cacheKey) {
            return try ValhallaRouteCodec.decodeRoutes(
                cached,
                destinationName: destinationName,
                profile: profile,
                stops: stops
            )
        }

        try await ValhallaRequestGate.shared.waitForRequestSlot()
        try Task.checkCancellation()
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 25
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("streckenschmiede-ios", forHTTPHeaderField: "X-Client-Id")
        request.setValue("Streckenschmiede-iOS/2", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw ValhallaEndpointPolicy.routingError("Der Routingserver lieferte keine HTTP-Antwort.", code: 20)
        }
        guard data.count <= ValhallaRouteCodec.maximumResponseBytes else {
            throw ValhallaEndpointPolicy.routingError("Die Routingantwort ist zu groß.", code: 21)
        }
        guard (200...299).contains(http.statusCode) else {
            if let message = serviceErrorMessage(data) {
                throw ValhallaEndpointPolicy.routingError(message, code: http.statusCode)
            }
            throw ValhallaEndpointPolicy.routingError(
                "Der Routingserver antwortete mit HTTP \(http.statusCode).",
                code: http.statusCode
            )
        }
        let plans = try ValhallaRouteCodec.decodeRoutes(
            data,
            destinationName: destinationName,
            profile: profile,
            stops: stops
        )
        await ValhallaRequestGate.shared.store(data, for: cacheKey)
        return plans
    }

    /// Reuse the configured routing service and global request gate.
    /// Do not follow redirects or transmit identity/location history.
    func elevationData(for window: RoadElevationWindow) async throws -> Data {
        guard let url = RoadElevationEndpoint.url(from: endpoint) else {
            throw ValhallaEndpointPolicy.routingError("Höhenserver nicht verfügbar.")
        }
        let body = try window.requestData()
        try await ValhallaRequestGate.shared.waitForRequestSlot()
        try Task.checkCancellation()
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.httpMethod = "POST"
        request.httpBody = body
        request.httpShouldHandleCookies = false
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("streckenschmiede-ios", forHTTPHeaderField: "X-Client-Id")
        request.setValue("Streckenschmiede-iOS/2", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request, delegate: RoadElevationNoRedirect())
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        guard (200...299).contains(http.statusCode) else {
            var info: [String: Any] = [:]
            if let seconds = RoadElevationRetryAfter.delay(
                http.value(forHTTPHeaderField: "Retry-After"),
                responseDate: http.value(forHTTPHeaderField: "Date"),
                now: Date()
            ) {
                info["retryAfter"] = seconds
            }
            throw NSError(domain: "BikeXercise.ElevationHTTP", code: http.statusCode, userInfo: info)
        }
        guard data.count <= 256 * 1024 else { throw URLError(.dataLengthExceedsMaximum) }
        return data
    }

    private func serviceErrorMessage(_ data: Data) -> String? {
        guard data.count <= 64 * 1_024,
              let decoded = try? JSONSerialization.jsonObject(with: data),
              let object = decoded as? [String: Any] else {
            return nil
        }
        return (object["error"] as? String)
            ?? (object["status_message"] as? String)
    }
}


private final class RoadElevationNoRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
