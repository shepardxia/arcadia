import Foundation

/// The clock behind every decision Cra makes from time: auto-archive, tab sleep, live folder
/// expiry, the command file poll. The app runs on `LiveScheduler`; a test host passes a manual
/// one and advances it, so a 30-minute timer runs in a millisecond (Tests/Support/ManualScheduler).
/// Animation and hover delays stay on Timer: they perform, they don't decide.
@MainActor
protocol Scheduler: AnyObject {
    var now: Date { get }
    @discardableResult func after(_ delay: TimeInterval, _ work: @escaping @MainActor () -> Void) -> ScheduledWork
    @discardableResult func every(_ interval: TimeInterval, _ work: @escaping @MainActor () -> Void) -> ScheduledWork
    /// `after` that also runs while AppKit waits in a modal loop, as it does for Cra's answer to a logout (#2902).
    @discardableResult func afterEvenInModalLoop(_ delay: TimeInterval, _ work: @escaping @MainActor () -> Void) -> ScheduledWork
}

extension Scheduler {
    func afterEvenInModalLoop(_ delay: TimeInterval, _ work: @escaping @MainActor () -> Void) -> ScheduledWork { after(delay, work) }
}

/// Cancels the work it came from; letting it go does not.
@MainActor
final class ScheduledWork {
    private var onCancel: (() -> Void)?
    private(set) var isCancelled = false
    init(onCancel: @escaping () -> Void) { self.onCancel = onCancel }
    func cancel() {
        guard !isCancelled else { return }
        isCancelled = true
        onCancel?()
        onCancel = nil
    }
}

@MainActor
final class LiveScheduler: Scheduler {
    static let shared = LiveScheduler()

    var now: Date { Date() }

    func after(_ delay: TimeInterval, _ work: @escaping @MainActor () -> Void) -> ScheduledWork {
        timer(delay, repeats: false, work)
    }

    func every(_ interval: TimeInterval, _ work: @escaping @MainActor () -> Void) -> ScheduledWork {
        timer(interval, repeats: true, work)
    }

    func afterEvenInModalLoop(_ delay: TimeInterval, _ work: @escaping @MainActor () -> Void) -> ScheduledWork {
        timer(delay, repeats: false, mode: .common, work)
    }

    private func timer(_ interval: TimeInterval, repeats: Bool, mode: RunLoop.Mode = .default, _ work: @escaping @MainActor () -> Void) -> ScheduledWork {
        var timer: Timer?
        let handle = ScheduledWork { timer?.invalidate() }
        // A fire already queued on the main actor when the work is cancelled does not run. The
        // handle is weak so it isn't kept alive by its own timer, and a handle nobody kept still
        // runs: only cancel() stops the work (a dropped `after` used to never fire).
        let made = Timer(timeInterval: interval, repeats: repeats) { [weak handle] _ in
            MainActor.assumeIsolated { if handle?.isCancelled != true { work() } }
        }
        made.tolerance = repeats ? min(interval * 0.2, 10) : min(interval * 0.1, 1)
        RunLoop.main.add(made, forMode: mode)
        timer = made
        return handle
    }
}
