import AppKit

/// Shared display-sleep state for browser windows, Little Windows, and video Spaces.
/// Uses `CGGetOnlineDisplayList` rather than `CGGetActiveDisplayList` because CoreGraphics omits sleeping displays from
/// the active list, which would misread "all displays asleep" as awake.
@MainActor
final class DisplaySleepMonitor {
    static let shared = DisplaySleepMonitor()
    static let didChangeNotification = Notification.Name("CraDisplaySleepDidChange")
    /// macOS 27.0.1 delivers `screensDidSleepNotification` before CoreGraphics flips `CGDisplayIsAsleep` from 0 to 1.
    /// Latch asleep immediately, ignore premature wake rechecks during this window, then confirm once settled so a
    /// spurious sleep notification with another online display still awake self-heals.
    static let sleepSettleDelay: TimeInterval = 5

    private let notificationCenter: NotificationCenter
    private let clock: Scheduler
    private let observers = ObserverBag(ofWindow: false)
    private(set) var isAsleep = false
    private var testOverride: AppHiddenPages.DisplaySleepState?
    private var sleptAt: Date?
    private var sleepConfirm: ScheduledWork?
    var readHardwareState: () -> AppHiddenPages.DisplaySleepState

    static func onlineDisplaysSleepState() -> AppHiddenPages.DisplaySleepState {
        guard NSApp != nil else { return .unknown }
        let snapshot = onlineDisplaysSnapshot()
        return AppHiddenPages.displaySleepState(snapshot.flags)
    }

    static func onlineDisplaysSnapshot() -> (ids: [CGDirectDisplayID], flags: [Bool], error: CGError?) {
        var count: UInt32 = 0
        let countErr = CGGetOnlineDisplayList(0, nil, &count)
        guard countErr == .success, count > 0 else { return ([], [], countErr == .success ? nil : countErr) }
        var displays = [CGDirectDisplayID](repeating: 0, count: Int(count))
        let listErr = CGGetOnlineDisplayList(count, &displays, &count)
        guard listErr == .success else { return ([], [], listErr) }
        let ids = Array(displays.prefix(Int(count)))
        return (ids, ids.map { CGDisplayIsAsleep($0) != 0 }, nil)
    }

    init(workspaceCenter: NotificationCenter = NSWorkspace.shared.notificationCenter,
         appCenter: NotificationCenter = .default,
         notificationCenter: NotificationCenter = .default,
         clock: Scheduler? = nil,
         readHardwareState: (() -> AppHiddenPages.DisplaySleepState)? = nil) {
        self.notificationCenter = notificationCenter
        self.clock = clock ?? LiveScheduler.shared
        self.readHardwareState = readHardwareState ?? DisplaySleepMonitor.onlineDisplaysSleepState
        // Register observers before the initial read so a transition during startup cannot be missed.
        observers.observe(NSWorkspace.screensDidSleepNotification, center: workspaceCenter, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.handleScreensDidSleep() }
        }
        observers.observe(NSWorkspace.screensDidWakeNotification, center: workspaceCenter, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.handleScreensDidWake() }
        }
        observers.observe(NSApplication.didBecomeActiveNotification, object: NSApp, center: appCenter, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.recheckWakeIfAsleep() }
        }
        observers.observe(NSApplication.didChangeScreenParametersNotification, object: NSApp, center: appCenter, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.recheckWakeIfAsleep() }
        }
        let initial = effectiveState()
        isAsleep = AppHiddenPages.nextDisplaySleep(current: false, event: .initial(initial))
    }

    func recheckWakeIfAsleep() {
        guard isAsleep else { return }
        let settled = sleptAt.map { clock.now.timeIntervalSince($0) >= Self.sleepSettleDelay } ?? true
        apply(.recheck(effectiveState(), settled: settled), why: "recheck")
        if !isAsleep {
            cancelSleepConfirm()
        }
    }

    /// Deterministic test override (`cra://debug?displaysAsleep=0|1` and lifecycle harness).
    /// Pass `nil` to clear the override and re-read online displays.
    func setForTests(_ asleep: Bool?) {
        cancelSleepConfirm()
        testOverride = asleep.map { $0 ? .asleep : .awake }
        if let asleep {
            apply(asleep ? .didSleep : .didWake, why: "test")
        } else {
            let next = AppHiddenPages.nextDisplaySleep(current: false, event: .initial(readHardwareState()))
            if next != isAsleep {
                isAsleep = next
                notificationCenter.post(name: Self.didChangeNotification, object: self)
            }
        }
    }

    private func handleScreensDidSleep() {
        let state = effectiveState()
        if testOverride == nil, NSApp != nil {
            let snap = Self.onlineDisplaysSnapshot()
            let desc = snap.ids.indices.map { "\(snap.ids[$0])=\(snap.flags[$0] ? 1 : 0)" }.joined(separator: ",")
            CraLog.note("displays sleep event: state=\(state) online=[\(desc)] err=\(snap.error?.rawValue ?? 0)")
        }
        sleptAt = clock.now
        apply(.didSleep, why: "screensDidSleep")
        sleepConfirm?.cancel()
        sleepConfirm = clock.after(Self.sleepSettleDelay) { [weak self] in
            guard let self else { return }
            self.sleepConfirm = nil
            self.recheckWakeIfAsleep()
        }
    }

    private func handleScreensDidWake() {
        cancelSleepConfirm()
        apply(.didWake, why: "screensDidWake")
    }

    private func cancelSleepConfirm() {
        sleepConfirm?.cancel()
        sleepConfirm = nil
        sleptAt = nil
    }

    private func effectiveState() -> AppHiddenPages.DisplaySleepState {
        testOverride ?? readHardwareState()
    }

    private func apply(_ event: AppHiddenPages.DisplaySleepEvent, why: String) {
        let next = AppHiddenPages.nextDisplaySleep(current: isAsleep, event: event)
        guard next != isAsleep else { return }
        isAsleep = next
        CraLog.note("display sleep state: \(next ? "asleep" : "awake") (\(why))")
        notificationCenter.post(name: Self.didChangeNotification, object: self)
    }
}
