import AppKit
import CraEngine

@MainActor
protocol NativePage: AnyObject {
    func owns(_ url: String) -> Bool
}

@MainActor
enum PageEngines {
    static var nativePage: ((NSRect, String, CraBrowserDelegate?, Bool, String?) -> CraBrowser?)?
    static var isNativePage: ((String) -> Bool)?
}

enum SettingsSync {
    static let easelsName = "Easels"
}

enum AppPaths {
    static let supportDir = URL(fileURLWithPath: ProcessInfo.processInfo.environment["CRA_DATA_DIR"]!)
}

final class JSONStore<T: Codable> {
    let url: URL
    let decoder: JSONDecoder
    init(_ name: String, decoder: JSONDecoder = JSONDecoder()) {
        url = AppPaths.supportDir.appendingPathComponent(name)
        self.decoder = decoder
    }
    func load(or fallback: () -> T) -> T {
        guard let data = try? Data(contentsOf: url), let value = try? decoder.decode(T.self, from: data) else { return fallback() }
        return value
    }
    func remove() { try? FileManager.default.removeItem(at: url) }
    func save(_ value: T) { saveNow(value) }
    @discardableResult
    func saveNow(_ value: T) -> Bool {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return (try? encoder.encode(value).write(to: url, options: .atomic)) != nil
    }
}

enum EaselFolder {
    static func remove(_ id: UUID, in folder: URL) {
        for name in [id.uuidString + ".json", id.uuidString] { try? FileManager.default.removeItem(at: folder.appendingPathComponent(name)) }
    }
}

struct TabData { var url: String }
struct SidebarItem { var id = UUID(); var tab: TabData? }

@MainActor
final class SidebarStore {
    var tabs: [SidebarItem] = []
    func allTabs() -> [SidebarItem] { tabs }
}

// The standalone browser fixture snapshots open pages without launching the export service.
enum EaselWebExport {
    struct Source {
        let directory: URL
        let open: [UUID: Easel]
        let deleted: Set<UUID>
        let selected: UUID?
    }
}
