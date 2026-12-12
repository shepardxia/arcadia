import AppKit

extension NSMenuItem {
    /// Space identifiers and layout previews are part of the choice itself, even with decorative menu icons hidden.
    func setVisibleImage(_ image: NSImage?) {
        self.image = image
        #if compiler(>=6.4)
        if #available(macOS 27, *) {
            preferredImageVisibility = image == nil ? .automatic : .visible
        }
        #endif
    }

    var requestsVisibleImage: Bool {
        guard image != nil else { return false }
        #if compiler(>=6.4)
        if #available(macOS 27, *) { return preferredImageVisibility == .visible }
        #endif
        return true
    }
}
