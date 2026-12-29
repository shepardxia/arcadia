import Foundation

enum AppPaths {
    static var supportDir: URL = {
        guard let path = ProcessInfo.processInfo.environment["CRA_DATA_DIR"] else {
            fatalError("Extension store tests require CRA_DATA_DIR")
        }
        return URL(fileURLWithPath: path, isDirectory: true)
    }()

    static var chromiumCache: URL { supportDir.appendingPathComponent("Chromium", isDirectory: true) }
    static func file(_ name: String) -> URL { supportDir.appendingPathComponent(name) }
}

struct ImportSource {
    let id: String
    var dataDir: URL { AppPaths.supportDir.appendingPathComponent("source-\(id)", isDirectory: true) }
    static let arc = ImportSource(id: "arc")
    static let dia = ImportSource(id: "dia")
    static let allCases: [ImportSource] = []
}

/// The app's NativeMessagingHosts reads the same file; the store only asks which browsers were imported from.
enum NativeMessagingHosts {
    static func importedBrowsers() -> ImportedBrowsers {
        guard let data = try? Data(contentsOf: AppPaths.file("imported-browsers.json")) else { return ImportedBrowsers() }
        return (try? JSONDecoder().decode(ImportedBrowsers.self, from: data)) ?? ImportedBrowsers()
    }
}

/// The app's spare pages: the store only drops a resting container's (#3000).
@MainActor
final class SparePages {
    static let shared = SparePages()
    var dropped: [String?] = []
    func drop(profilePath: String?) { dropped.append(profilePath) }
}

enum CraLog {
    static func note(_ message: String) {}
}

@MainActor
enum InstantLinksPage {
    static var reply: ((String, String, String?) -> String?)?

    static func evaluate(_ script: String, at url: String, profilePath: String?, timeout: TimeInterval) async -> String? {
        reply?(script, url, profilePath)
    }
}
