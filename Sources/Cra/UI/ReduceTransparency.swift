import AppKit
import CraCore
import Observation

/// Whether Cra draws flat, without blur (`FlatLook`): System Settings ▸ Accessibility ▸ Display ▸ Reduce transparency, or
/// Power saving mode while it saves (#2955), in one place: the sidebar's backdrop (ShellView),
/// the floating sidebar and the now-playing player all follow it while Cra runs (the player only took it at the next
/// theme or space change). `changed` is posted after `isOn` is up to date, so its observers never read the old value,
/// which observing macOS's own notification beside this one couldn't promise. cra://debug?reduceTransparency=on|off
/// stands in for the switch in a scenario (system goes back to macOS's).
@Observable
final class ReduceTransparency: @unchecked Sendable {
    static let shared = ReduceTransparency()
    static let changed = Notification.Name("CraReduceTransparencyChanged")
    /// Written on the main thread only.
    private(set) var isOn = ReduceTransparency.testOff ? false : NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
    @ObservationIgnored private var forced: Bool? = ReduceTransparency.testOff ? false : nil
    /// CRA_TEST_REDUCE=off: off from the start in a test copy, as ReduceMotion (GitHub's virtual Mac has it on).
    private static var testOff: Bool { ProcessInfo.processInfo.environment["CRA_TEST_REDUCE"] == "off" }
    @ObservationIgnored private var observer: NSObjectProtocol?
    @ObservationIgnored private var savesPower = false

    @MainActor func start() {
        guard observer == nil else { return }
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.update() }
        }
        update()
    }

    /// Follows Power saving mode: `saving` is read at once, and again whenever what it read changes.
    @MainActor func follow(powerSaving saving: @escaping @MainActor () -> Bool) {
        observeChanges(of: saving) { [weak self] on in
            self?.savesPower = on
            self?.update()
        }
    }

    @MainActor func force(_ on: Bool?) {
        forced = on
        update()
    }

    @MainActor private func update() {
        let on = FlatLook.draws(reduceTransparency: forced ?? NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency,
                                powerSaving: savesPower)
        guard on != isOn else { return }
        isOn = on
        NotificationCenter.default.post(name: Self.changed, object: nil)
    }
}
