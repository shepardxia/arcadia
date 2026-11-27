import Foundation

public enum FavoriteTrayArtwork: String, CaseIterable, Sendable {
    case gmail = "GmailAppTrayIcon"
    case whatsapp = "WhatsAppAppTrayIcon"
    case youtube = "YouTubeAppTrayIcon"

    public init?(tab: TabData) {
        guard tab.customIconKey == nil,
              let url = URL(string: tab.savedURL.isEmpty ? tab.url : tab.savedURL),
              ["http", "https"].contains(url.scheme?.lowercased()),
              let host = url.host?.lowercased() else { return nil }
        switch host {
        case "gmail.com", "www.gmail.com", "mail.google.com":
            guard url.pathComponents.dropFirst().first != "chat" else { return nil }
            self = .gmail
        case "web.whatsapp.com", "whatsapp.com", "www.whatsapp.com":
            self = .whatsapp
        case "youtube.com", "www.youtube.com", "m.youtube.com":
            self = .youtube
        default:
            return nil
        }
    }
}
