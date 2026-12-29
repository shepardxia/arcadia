import Foundation

/// What an automatic update's restart waits for beyond the running downloads Cra lists (#2909). Nobody is at the Mac
/// when it comes, so anything a restart would lose has to be found first. Arc's log names both: "Auto update was
/// cancelled because in progress download was detected" and "… one of the web contents reported unsaved work".
///
/// A site that downloads inside its own page (MEGA) is no download to the browser until its file is saved at the end.
/// The page says so the way it would to a person closing it: its beforeunload asks to stay. Quitting asked it as well,
/// but by then the restart was under way, with "Leave site?" on screen for whoever came back.
public enum UpdateRestartHold {
    /// A download that ended this recently may be one of many: a page or an extension starts the next one when it ends,
    /// and the restart came between two.
    public static let downloadsSettle: TimeInterval = 10 * 60

    /// How long a page that wants to stay is left alone before it is asked again. Its handlers run each time.
    public static let askAgain: TimeInterval = 10 * 60

    /// A page that doesn't answer (hung, frozen) is transferring nothing, and must not hold the update for good.
    public static let answerTimeout: TimeInterval = 3

    public static func downloadsSettling(lastEnded: Date?, now: Date) -> Bool {
        lastEnded.map { now.timeIntervalSince($0) < downloadsSettle } ?? false
    }

    /// Whether the pages are asked now. `heldAt`: when one of them last wanted to stay.
    public static func asksPages(heldAt: Date?, now: Date) -> Bool {
        heldAt.map { now.timeIntervalSince($0) >= askAgain } ?? true
    }

    /// Run in the page's own world: its beforeunload handlers, without leaving. As in Chrome, only a page the person
    /// did something on may ask to stay, so one that always would, opened and never touched, holds nothing.
    public static let question = """
    (() => {
      if (!navigator.userActivation?.hasBeenActive) return '';
      const e = document.createEvent('BeforeUnloadEvent');
      e.initEvent('beforeunload', false, true);
      window.dispatchEvent(e);
      return e.defaultPrevented || e.returnValue ? 'stay' : '';
    })()
    """

    /// The page's answer to `question`; nil when it gave none.
    public static func wantsToStay(_ answer: String?) -> Bool { answer == "stay" }
}
