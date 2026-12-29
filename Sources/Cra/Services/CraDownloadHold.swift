import CraEngine

extension CraDownloadInfo {
    /// Why Chromium holds it (#3051); nil for one it doesn't hold, and always on an engine built before the state.
    var held: DownloadHold? {
        guard state == .held, responds(to: #selector(getter: CraDownloadInfo.hold)) else { return nil }
        return DownloadHold(reason: hold.rawValue)
    }
}
