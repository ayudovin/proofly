import AppKit
import ProoflyCore
import Sparkle

/// Looks for new versions with Sparkle, and only as far as the user allowed it.
/// Sparkle asks before its first automatic check, at the second launch. `UpdateConsent` keeps the answer.
@MainActor
final class Updates: NSObject {
    private let feed: String
    private let consent: UpdateConsent
    private var updater: SPUUpdater!
    /// The version Sparkle found by itself, until the user opens it or the update ends.
    private var available: String?

    /// Nothing at all without a public update key, as in ordinary builds.
    init?(bundle: Bundle = .main) {
        guard let info = bundle.infoDictionary, UpdateRules.allowUpdates(info), let feed = info["SUFeedURL"] as? String,
              let id = bundle.bundleIdentifier else { return nil }
        self.feed = feed
        consent = UpdateConsent(defaults: .standard, domain: id)
        super.init()
        let driver = UserDriver(hostBundle: bundle, delegate: self)
        driver.answered = { [consent] in consent.save($0) }
        updater = SPUUpdater(hostBundle: bundle, applicationBundle: bundle, userDriver: driver, delegate: self)
    }

    func start() {
        // Sparkle would store cookies from the server and send them with the next check.
        HTTPCookieStorage.shared.cookieAcceptPolicy = .never
        // Without an answer, a setting of Sparkle is not one either. Removing it lets Sparkle ask.
        if let answer = consent.answer { updater.automaticallyChecksForUpdates = answer } else { consent.forgetSparkleSetting() }
        do { try updater.start() } catch { NSLog("Updates are off: %@", error.localizedDescription) }
    }

    // MARK: Menu

    var menuItems: [UpdateMenu.Item] {
        UpdateMenu.items(available: available, canCheck: updater.canCheckForUpdates, automatic: consent.answer == true)
    }

    func selector(for item: UpdateMenu.Item) -> Selector? {
        guard item.isEnabled else { return nil }
        // Sparkle shows an update it already found instead of looking again.
        return item.action == .toggleAutomatic ? #selector(toggleAutomatic) : #selector(check)
    }

    @objc private func check() { updater.checkForUpdates() }

    @objc private func toggleAutomatic() {
        let allowed = consent.answer != true
        consent.save(allowed)
        updater.automaticallyChecksForUpdates = allowed
    }
}

// MARK: What Sparkle may do. It also reads settings and launch arguments, which must not change any of this.

extension Updates: SPUUpdaterDelegate {
    func feedURLString(for updater: SPUUpdater) -> String? { feed }

    func allowedSystemProfileKeys(for updater: SPUUpdater) -> [String]? { [] }

    func updater(_ updater: SPUUpdater, mayPerform updateCheck: SPUUpdateCheck) throws {
        guard consent.allows(byUser: updateCheck == .updates) else {
            throw NSError(domain: "Proofly", code: 1, userInfo: [NSLocalizedDescriptionKey: "Automatic update checks are not allowed."])
        }
    }
}

// MARK: An update that Sparkle found by itself. Proofly only adds a menu item, so it never takes the focus while the user types.

extension Updates: @preconcurrency SPUStandardUserDriverDelegate {
    var supportsGentleScheduledUpdateReminders: Bool { true }

    func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool) -> Bool { false }

    func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState) {
        if !handleShowingUpdate { available = update.displayVersionString }
    }

    func standardUserDriverDidReceiveUserAttention(forUpdate update: SUAppcastItem) { available = nil }
    func standardUserDriverWillFinishUpdateSession() { available = nil }
}

/// Sparkle's own windows. Tells what the user answered to the question about automatic checks.
private final class UserDriver: SPUStandardUserDriver {
    var answered: (Bool) -> Void = { _ in }

    override func show(_ request: SPUUpdatePermissionRequest, reply: @escaping (SUUpdatePermissionResponse) -> Void) {
        super.show(request) { [answered] response in
            answered(response.automaticUpdateChecks)
            reply(SUUpdatePermissionResponse(automaticUpdateChecks: response.automaticUpdateChecks, sendSystemProfile: false))
        }
    }
}
