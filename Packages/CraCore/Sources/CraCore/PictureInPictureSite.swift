import Foundation

/// Video PiP rules from Arc's bundled web_content_behavior.json.
/// The source patterns match a service prefix after an optional www, across regional domains.
public enum PictureInPictureSite: Equatable, Sendable {
    case other, twitch, spotify, netflix, meet, slack, teams, youTube

    public init(url: String) {
        guard let url = URL(string: url), ["http", "https"].contains(url.scheme?.lowercased()),
              var host = url.host?.lowercased() else { self = .other; return }
        if host.hasPrefix("www.") { host.removeFirst(4) }
        let services: [(String, Self)] = [("twitch.", .twitch), ("open.spotify.", .spotify),
            ("netflix.", .netflix), ("meet.google.", .meet), ("app.slack.", .slack),
            ("teams.microsoft.", .teams), ("youtube.", .youTube)]
        self = services.first { host.hasPrefix($0.0) && host.count > $0.0.count }?.1 ?? .other
    }

    public var showsPlay: Bool { self != .twitch }
    public var showsSeekControls: Bool { self != .twitch && self != .spotify && self != .netflix }
    public var showsClose: Bool { self != .meet }
    public var startsWhenInaudible: Bool { self == .youTube }
    public var allowsAutomaticVideo: Bool { self != .meet && self != .slack && self != .teams }
}
