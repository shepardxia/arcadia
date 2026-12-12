import AppKit

@MainActor
enum AppDelegate {
    static let pasteboard = NSPasteboard.withUniqueName()
}
