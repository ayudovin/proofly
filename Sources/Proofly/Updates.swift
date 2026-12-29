import AppKit
import ProoflyCore
import Sparkle

/// Looks for new versions with Sparkle, and only as far as the user allowed it.
/// Sparkle asks before its first automatic check, at the second launch, and saves the answer in the settings.
@MainActor
final class Updates: NSObject, @preconcurrency SPUStandardUserDriverDelegate {
    private var controller: SPUStandardUpdaterController!
    /// The version Sparkle found by itself, until the user opens it or the update ends.
    private var available: String?

    /// Nothing at all without a public update key, as in contributors' builds.
    init?(info: [String: Any] = Bundle.main.infoDictionary ?? [:]) {
        guard UpdateRules.allowUpdates(info) else { return nil }
        super.init()
        controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: nil, userDriverDelegate: self)
    }

    func start() { controller.startUpdater() }

    // MARK: Menu

    var menuItems: [UpdateMenu.Item] {
        UpdateMenu.items(available: available, canCheck: controller.updater.canCheckForUpdates, automatic: controller.updater.automaticallyChecksForUpdates)
    }

    func selector(for item: UpdateMenu.Item) -> Selector? {
        guard item.isEnabled else { return nil }
        // Sparkle shows an update it already found instead of looking again.
        return item.action == .toggleAutomatic ? #selector(toggleAutomatic) : #selector(check)
    }

    @objc private func check() { controller.checkForUpdates(nil) }
    @objc private func toggleAutomatic() { controller.updater.automaticallyChecksForUpdates.toggle() }

    // MARK: An update that Sparkle found by itself. Proofly only adds a menu item, so it never takes the focus while the user types.

    var supportsGentleScheduledUpdateReminders: Bool { true }

    func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool) -> Bool { false }

    func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState) {
        if !handleShowingUpdate { available = update.displayVersionString }
    }

    func standardUserDriverDidReceiveUserAttention(forUpdate update: SUAppcastItem) { available = nil }
    func standardUserDriverWillFinishUpdateSession() { available = nil }
}
