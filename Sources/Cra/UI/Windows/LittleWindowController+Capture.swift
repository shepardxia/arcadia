import AppKit
import CraCEF

extension LittleWindowController {
    var canCapturePage: Bool { hasPage && !isCard && !isParked && !closingPeek && window?.isVisible == true }

    func handleCapture(action id: String) -> Bool {
        guard id == "capturePage" else { return false }
        captureDestination?.capturePage(in: self)
        return true
    }

    func browser(_ browser: CraBrowser, requestsCaptureOfImageAt point: NSPoint) {
        guard browser === self.browser else { return }
        captureDestination?.capturePage(liftImageAt: point, in: self)
    }
}
