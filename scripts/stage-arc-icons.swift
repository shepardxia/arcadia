import AppKit
import Foundation

// Local builds can use the installed reference's artwork. Only the selected images enter
// the staged app. The resulting bundle no longer needs access to the reference application.
let arcURL = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let output = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
let files = FileManager.default

enum AssetError: Error { case missing(String) }
func writePNG(_ rep: NSImageRep, to file: URL) throws {
    guard let cg = rep.cgImage(forProposedRect: nil, context: nil, hints: nil),
          let data = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]) else {
        throw AssetError.missing(file.lastPathComponent)
    }
    try data.write(to: file)
}

guard let app = Bundle(url: arcURL),
      let artURL = app.url(forResource: "ARCClients_BaseAssets", withExtension: "bundle"),
      let catalog = Bundle(url: artURL) else { throw AssetError.missing("Arc asset catalog") }

let favorites = output.appendingPathComponent("brand/favorites", isDirectory: true)
try files.createDirectory(at: favorites, withIntermediateDirectories: true)
for name in ["GmailAppTrayIcon", "YouTubeAppTrayIcon", "WhatsAppAppTrayIcon"] {
    guard let data = catalog.image(forResource: name)?.tiffRepresentation(using: .lzw, factor: 1) else { continue }
    try data.write(to: favorites.appendingPathComponent(name + ".tiff"))
}

let setupApps = output.appendingPathComponent("brand/setup-apps", isDirectory: true)
try files.createDirectory(at: setupApps, withIntermediateDirectories: true)
// The picker depicts a white sidebar in both system appearances. Google Calendar’s site
// artwork is already in resources/brand/setup-apps.
for (host, name) in [("x.com", "twitter"), ("mail.google.com", "gmail"),
                         ("open.spotify.com", "spotify"), ("youtube.com", "youtube"), ("notion.so", "NotionIcon"),
                         ("app.slack.com", "slack"), ("figma.com", "figma"), ("outlook.live.com", "outlook")] {
    var rep: NSImageRep?
    NSAppearance(named: .aqua)?.performAsCurrentDrawingAppearance {
        rep = catalog.image(forResource: name)?.representations.max(by: { $0.pixelsWide < $1.pixelsWide })
    }
    if let rep { try writePNG(rep, to: setupApps.appendingPathComponent(host + ".png")) }
}

// These images accompany working controls in the Settings window. Keep all native scales.
let settings = output.appendingPathComponent("brand/settings", isDirectory: true)
try files.createDirectory(at: settings, withIntermediateDirectories: true)
let settingsImages = [
    ("ARCClients_BaseAssets", ["ArcASettings", "MaxFlower", "MaxFlowerIcon"]),
    ("ARCUI_ARCUI", ["TidyTabsPreview", "InstantLinksPreview", "HoverCardPreview",
                     "RenameTabTitlesPreview", "DownloadRenamePreview", "ChatGPTSiteSearchPreview"]),
    ("ARC_PreferencesFeature", ["grain"]),
]
for (bundleName, names) in settingsImages {
    guard let url = app.url(forResource: bundleName, withExtension: "bundle"),
          let bundle = Bundle(url: url) else { continue }
    for name in names {
        guard let data = bundle.image(forResource: name)?.tiffRepresentation(using: .lzw, factor: 1) else { continue }
        try data.write(to: settings.appendingPathComponent(name + ".tiff"))
    }
}

if let url = app.url(forResource: "ARC_CommandBar", withExtension: "bundle"),
   let icon = Bundle(url: url)?.image(forResource: "OpenAIIconTemplate"),
   let data = icon.tiffRepresentation(using: .lzw, factor: 1) {
    try data.write(to: output.appendingPathComponent("brand/OpenAIIconTemplate.tiff"))
}
