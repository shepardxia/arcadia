import CraCore
import JavaScriptCore
import Testing

/// The sidebar player's play/pause button (#1188): Pause pauses a page that plays outside the
/// document, as Spotify and SoundCloud do.
struct PlayerToggleTests {
    /// Spotify: no media session state, only a short paused clip in the document, and the card
    /// playing. Before, the press played it again.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1188")) func aPlayingCardWithNoPlayingElementPauses() {
        #expect(PlayerToggle.op(page: "none paused", cardPlaying: true) == .pause)
        #expect(PlayerToggle.op(page: "none none", cardPlaying: true) == .pause, "SoundCloud: no element at all")
        #expect(PlayerToggle.op(page: nil, cardPlaying: true) == .pause, "a page that couldn't be read: the card decides")
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/1188")) func aPausedCardPlays() {
        #expect(PlayerToggle.op(page: "none paused", cardPlaying: false) == .play)
        #expect(PlayerToggle.op(page: "none none", cardPlaying: false) == .play)
        #expect(PlayerToggle.op(page: nil, cardPlaying: false) == .play)
    }

    /// The page's media session says what it does, over the card: paused or played on the page
    /// while the engine still holds the tab's sound.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1188")) func theMediaSessionStateComesFirst() {
        #expect(PlayerToggle.op(page: "playing none", cardPlaying: false) == .pause)
        #expect(PlayerToggle.op(page: "paused none", cardPlaying: true) == .play)
        #expect(PlayerToggle.op(page: "paused playing", cardPlaying: true) == .play)
    }

    /// Without a session state, a playing element is paused whatever the card shows.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1188")) func aPlayingElementPauses() {
        #expect(PlayerToggle.op(page: "none playing", cardPlaying: false) == .pause)
        #expect(PlayerToggle.op(page: "none playing", cardPlaying: true) == .pause)
    }

    /// The island's time on a page that plays outside the document, as Spotify does in Safari's engine.
    /// The script reads the track (#1448), so the card shows its time and length, and keeps them once
    /// paused from the card. A playing card whose element is paused still shows no time (Spotify's 7 s
    /// clip stood at 0:04, #1188): that is a page whose track Cra can't read, as in Chromium.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1188"), .bug("https://github.com/crabrowser/cra/issues/1448"))
    func aPageThatPlaysOutsideTheDocumentShowsTheTracksTime() {
        let track = NowPlayingMedia(title: "Say So", artist: "Doja Cat", position: 61, duration: 166.5, paused: false)
        let playing = track.shown(cardPlaying: true, outside: false)
        #expect(!playing.outside && playing.media.position == 61 && playing.media.duration == 166.5)
        var stopped = track
        stopped.paused = true
        let paused = stopped.shown(cardPlaying: false, outside: playing.outside)
        #expect(!paused.outside && paused.media.position == 61 && paused.media.duration == 166.5,
                "paused from the card, the track's time stays")

        let clip = NowPlayingMedia(title: "Say So", artist: "Doja Cat", position: 4, duration: 7, paused: true)
        let unread = clip.shown(cardPlaying: true, outside: false)
        #expect(unread.outside && unread.media.position == nil && unread.media.duration == nil,
                "a track Cra can't read shows no time, never the clip's")
        #expect(unread.media.title == "Say So" && unread.media.artist == "Doja Cat")
        let unreadPaused = clip.shown(cardPlaying: false, outside: unread.outside)
        #expect(unreadPaused.outside && unreadPaused.media.position == nil, "paused from the card, the clip's time stays hidden")
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/1188")) func anElementThatPlaysIsTheCards() {
        let video = NowPlayingMedia(title: "Video", position: 30, duration: 600, paused: false)
        #expect(video.shown(cardPlaying: true, outside: false) == (video, false))
        #expect(video.shown(cardPlaying: true, outside: true) == (video, false), "an element that plays clears what the card knew")
        let stopped = NowPlayingMedia(title: "Video", position: 30, duration: 600, paused: true)
        #expect(stopped.shown(cardPlaying: false, outside: false) == (stopped, false), "a paused card shows where its element stopped")
        let live = NowPlayingMedia(title: "Live", position: 30, duration: .infinity, paused: true)
        #expect(live.shown(cardPlaying: true, outside: false) == (live, false), "a live stream keeps its live mark")
        let none = NowPlayingMedia(title: "SoundCloud", paused: true)
        #expect(none.shown(cardPlaying: true, outside: false) == (none, false), "no element: nothing to hide")
    }

    // MARK: Safari's engine

    /// What a press does on a page in Safari's engine with these media and this session state.
    private func press(session: String?, document: [String], outside: [String] = [], cardPlaying: Bool) throws -> PlayerToggle.Op {
        let context = try #require(JSContext())
        context.exceptionHandler = { _, error in Issue.record("script threw: \(error?.toString() ?? "?")") }
        context.evaluateScript("""
        var window = this;
        var media = (state, muted) => ({ paused: state !== 'playing', ended: state === 'ended', muted });
        var track = state => media(state, false), clip = state => media(state, true);
        var navigator = { mediaSession: \(session.map { "{ playbackState: '\($0)' }" } ?? "undefined") };
        var document = { querySelectorAll: () => [\(document.joined(separator: ","))] };
        window.__cra = { outside: () => [\(outside.joined(separator: ","))] };
        """)
        let answer = try #require(context.evaluateScript(PlayerToggle.webKitScript)?.toString())
        return PlayerToggle.op(page: answer, cardPlaying: cardPlaying)
    }

    /// Spotify left for another tab: WebKit stopped its silent clip and wrote "paused", with the track playing outside the
    /// document. Pause played it again.
    @Test(.bug("https://github.com/crabrowser/cra/issues/3037")) func pauseStopsATrackBehindASilentClipWebKitStopped() throws {
        #expect(try press(session: "paused", document: ["clip('paused')"], outside: ["track('playing')"], cardPlaying: true) == .pause)
        #expect(try press(session: "paused", document: ["clip('paused')", "track('playing')"], cardPlaying: true) == .pause, "a track in the page too")
        #expect(try press(session: "paused", document: ["clip('paused')"], cardPlaying: true) == .pause,
                "a sound Cra can't see (Web Audio, a frame): the card decides")
    }

    /// The track paused, and the clip loops on in sight, for which WebKit writes "playing": the press plays the track.
    @Test(.bug("https://github.com/crabrowser/cra/issues/3037")) func playPlaysATrackPausedBesideASilentClipThatPlays() throws {
        #expect(try press(session: "playing", document: ["clip('playing')"], outside: ["track('paused')"], cardPlaying: false) == .play)
        #expect(try press(session: "paused", document: ["clip('paused')"], outside: ["track('paused')"], cardPlaying: false) == .play)
    }

    /// Everything else is as it was: paused on the page while the card still shows it playing, a page with no media in
    /// sight that sets its own state, a silent video alone, no media session at all.
    @Test(.bug("https://github.com/crabrowser/cra/issues/3037"), .bug("https://github.com/crabrowser/cra/issues/1188"))
    func withoutASilentClipTheStateIsThePages() throws {
        #expect(try press(session: "paused", document: ["track('paused')"], cardPlaying: true) == .play)
        #expect(try press(session: "paused", document: ["clip('paused')"], outside: ["track('paused')"], cardPlaying: true) == .play)
        #expect(try press(session: "paused", document: [], cardPlaying: true) == .play)
        #expect(try press(session: "playing", document: [], cardPlaying: false) == .pause)
        #expect(try press(session: "playing", document: ["clip('playing')"], cardPlaying: false) == .pause)
        #expect(try press(session: "none", document: ["track('ended')"], cardPlaying: true) == .pause)
        #expect(try press(session: nil, document: ["track('playing')"], cardPlaying: false) == .pause)
    }
}
