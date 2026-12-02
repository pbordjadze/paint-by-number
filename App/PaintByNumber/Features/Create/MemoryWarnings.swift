import Foundation
import UIKit

/// Calls `relieve` on the main actor at each of the system's memory warnings, for as long as it
/// is kept: the create flow lowers its edit trail's kept templates then (`CreateModel.relieveMemory`).
/// Formed here, off the main actor, so the observer's closure is not MainActor-isolated.
nonisolated final class MemoryWarnings: @unchecked Sendable {
    // Set once, in `init`; removed in `deinit`.
    private let token: any NSObjectProtocol

    init(_ relieve: @escaping @MainActor @Sendable () -> Void) {
        token = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated { relieve() }
        }
    }

    deinit { NotificationCenter.default.removeObserver(token) }
}
