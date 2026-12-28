import BijeKit
import Observation

/// Opens the store at launch, then builds `AppServices`. When the store does not open, the app shows
/// `StoreErrorView` with « Réessayer » instead of running on a database that would be lost (#287).
@MainActor
@Observable
final class AppLaunch {
    static let shared = AppLaunch()

    private(set) var services: AppServices?
    private(set) var failure: StoreOpeningFailure?
    /// Called once the services exist (at launch or after a retry): the Mac reads its foreground again.
    @ObservationIgnored var onReady: (() -> Void)?
    /// A notification tapped before the services existed: opened as soon as they do.
    @ObservationIgnored var pendingTarget: PushTarget?
    /// ... and what it carried (its account).
    @ObservationIgnored var pendingUserInfo: [AnyHashable: Any] = [:]

    private init() {}

    /// At launch (the app delegate), from « Réessayer », and while the store is still closed (a background launch by
    /// a push, the file still protected after a reboot): each time the app becomes active, at the first unlock and on
    /// each push (iPhone). Does nothing once the services exist. Synchronous on the main actor: two calls never overlap.
    func start() {
        guard services == nil else { return }
        switch AppServices.openStore() {
        case .success(let store):
            failure = nil
            let services = AppServices(store: store)
            self.services = services
            onReady?()
            if let target = pendingTarget {
                pendingTarget = nil
                NotificationRouting.route(target, userInfo: pendingUserInfo, in: services)
                pendingUserInfo = [:]
            }
        case .failure(let failure):
            self.failure = failure
        }
    }
}
