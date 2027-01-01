import Foundation
import os
import StoreKit

/// Anonymous usage counts (painting-company row 400): how many painters reach each step on the
/// way to painting and paying, so the developers can see where people stop. Each event is a bare
/// name posted to the feedback relay (`feedback-relay/counts.js`), which adds one to that day's
/// count and keeps nothing else: no identifier, no version, no device, no photo or painting, and
/// nothing about the painter. Every event but `printBought` is sent once on a device, so a day's
/// number counts painters, not taps; a device updated from an earlier version counts as new once.
/// A count lost on the way costs nothing but itself, and is not sent again.
///
/// Only the App Store's build sends: Debug (demos, tests, CI) and the SideStore build
/// (`UNRELEASED`) keep the record on the device and send nothing, and a Release build sends only
/// where StoreKit says the app came from the App Store itself (`AppTransaction`'s environment is
/// production: not TestFlight, not Xcode), so the counts are the store's painters alone. PRIVACY.md, the privacy manifest (other usage data, not linked) and `AboutTests`
/// say the same.
struct UsageCounts {
    nonisolated enum Event: String, CaseIterable, Sendable {
        case firstLaunch = "first-launch"
        case firstPaintingStarted = "first-painting-started"
        case firstPaintingFinished = "first-painting-finished"
        case paywallSeen = "paywall-seen"
        case printPageOpened = "print-page-opened"
        case printBought = "print-bought"

        /// Sent every time (each print bought is a sale), where the others are sent once.
        var repeats: Bool { self == .printBought }
    }

    static let sentKey = "usageCounts.sent"
    /// The relay's counts, beside `FeedbackUploader.endpoint` (the one place its address is written).
    nonisolated static let endpoint = FeedbackUploader.endpoint.deletingLastPathComponent().appending(path: "counts")

    let defaults: UserDefaults
    /// Posts one event; the launch's posts to the relay.
    let send: @Sendable (Event) -> Void

    /// The painter's own launch: the App Store's build sends, every other build only records.
    static let forLaunch: UsageCounts = {
        #if DEBUG || UNRELEASED
        return UsageCounts(defaults: .standard) { event in
            Log.library.debug("Usage count \(event.rawValue, privacy: .public) (not sent in this build)")
        }
        #else
        return UsageCounts(defaults: .standard) { event in UsageCounts.post(event) }
        #endif
    }()

    /// Counts `event`: sends it unless it is a once-only event this device has sent already.
    /// True when it was sent.
    @discardableResult
    func count(_ event: Event) -> Bool {
        var sent = Set(defaults.stringArray(forKey: Self.sentKey) ?? [])
        if !event.repeats {
            guard !sent.contains(event.rawValue) else { return false }
            sent.insert(event.rawValue)
            defaults.set(sent.sorted(), forKey: Self.sentKey)
        }
        send(event)
        return true
    }

    /// The request for one event: its name as the JSON body, and nothing else.
    nonisolated static func request(for event: Event) -> URLRequest {
        var request = URLRequest(url: endpoint, timeoutInterval: 30)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONEncoder().encode(["event": event.rawValue])
        return request
    }

    nonisolated private static func post(_ event: Event) {
        Task.detached(priority: .utility) {
            guard case .verified(let transaction)? = try? await AppTransaction.shared,
                  transaction.environment == .production
            else { return }
            do {
                let (_, response) = try await FeedbackUploader.session.data(for: request(for: event))
                Log.library.info("Usage count \(event.rawValue, privacy: .public): HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0)")
            } catch {
                Log.library.notice("A usage count didn't reach the relay: \(error.localizedDescription, privacy: .public)")
            }
        }
    }
}
