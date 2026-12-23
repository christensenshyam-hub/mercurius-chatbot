import Foundation

/// What became of a batch of usage events.
public enum UsageEventDelivery: Equatable, Sendable {
    /// The server took it (or won't ever: a 400). It is not sent again.
    case done
    /// The server certainly kept nothing: it may go again later.
    case notStored
}

public protocol UsageEventSending: Sendable {
    func sendEvents(_ batch: UsageEventBatch) async -> UsageEventDelivery
}

extension APIClient: UsageEventSending {
    /// `POST /api/events` (docs/r2-fixes/EVENTS.md). It carries no session
    /// id, trace id or cookie: nothing in it says whose it is. Like every
    /// request, it isn't sent without a current agreement.
    public func sendEvents(_ batch: UsageEventBatch) async -> UsageEventDelivery {
        guard (try? requirePermission()) != nil, let body = try? batch.body(),
              let url = URL(string: "/api/events", relativeTo: environment.baseURL)?.absoluteURL else { return .done }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = environment.requestTimeout
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpShouldHandleCookies = false
        request.httpBody = body
        do {
            let (_, response) = try await urlSession.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode
            return status == 429 || status == 503 ? .notStored : .done
        } catch let error as URLError {
            // It never reached the server. After a timeout or a dropped
            // connection it may have, and a missing event is better than one
            // counted twice.
            let unsent: Set<URLError.Code> = [.notConnectedToInternet, .cannotFindHost, .cannotConnectToHost,
                                              .dnsLookupFailed, .dataNotAllowed, .internationalRoamingOff]
            return unsent.contains(error.code) ? .notStored : .done
        } catch {
            return .done
        }
    }
}
