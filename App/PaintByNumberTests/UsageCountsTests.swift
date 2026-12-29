import Foundation
import Testing
@testable import PaintByNumber

/// Anonymous usage counts (painting-company row 400): once a device, but each print bought, and
/// nothing but the event's name sent.
@MainActor
struct UsageCountsTests {
    private final class Sent: @unchecked Sendable {
        private let lock = NSLock()
        private var events: [UsageCounts.Event] = []
        func add(_ event: UsageCounts.Event) { lock.withLock { events.append(event) } }
        var all: [UsageCounts.Event] { lock.withLock { events } }
    }

    private func freshDefaults() throws -> UserDefaults {
        let suite = "UsageCountsTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    private func counts(_ sent: Sent, defaults: UserDefaults) -> UsageCounts {
        UsageCounts(defaults: defaults) { sent.add($0) }
    }

    @Test func aStepCountsOnceOnADevice() throws {
        let sent = Sent()
        let defaults = try freshDefaults()
        let usage = counts(sent, defaults: defaults)
        #expect(usage.count(.firstPaintingStarted))
        #expect(!usage.count(.firstPaintingStarted))
        #expect(usage.count(.paywallSeen))
        // Another launch on the same device remembers.
        let again = counts(sent, defaults: defaults)
        #expect(!again.count(.paywallSeen))
        #expect(sent.all == [.firstPaintingStarted, .paywallSeen])
    }

    @Test func everyPrintBoughtCounts() throws {
        let sent = Sent()
        let usage = counts(sent, defaults: try freshDefaults())
        usage.count(.printBought)
        usage.count(.printBought)
        #expect(sent.all == [.printBought, .printBought])
    }

    @Test func theRequestCarriesTheEventAlone() throws {
        let request = UsageCounts.request(for: .printPageOpened)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.absoluteString == "https://moonlight-feedback.paul-bordjadze.workers.dev/v1/counts")
        #expect(request.url?.host == FeedbackUploader.endpoint.host)
        let body = try JSONSerialization.jsonObject(with: try #require(request.httpBody)) as? [String: String]
        #expect(body == ["event": "print-page-opened"])
        #expect(request.allHTTPHeaderFields == ["Content-Type": "application/json"])
    }

    /// The relay counts only the events it knows (`feedback-relay/counts.js`'s EVENTS).
    @Test func theRelayKnowsEveryEvent() throws {
        let source = try String(contentsOf: Fixtures.repositoryRoot.appending(path: "feedback-relay/counts.js"), encoding: .utf8)
        for event in UsageCounts.Event.allCases {
            #expect(source.contains("\"\(event.rawValue)\""), "\(event.rawValue) is missing from counts.js")
        }
    }
}
