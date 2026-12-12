import AppKit
import CraCEF

@MainActor
protocol NativePage: AnyObject {
    func owns(_ url: String) -> Bool
}

@MainActor
enum PageEngines {
    static var nativePage: ((NSRect, String, CraBrowserDelegate?, Bool, String?) -> CraBrowser?)?
    static var isNativePage: ((String) -> Bool)?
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
    func save(_ value: T) { saveNow(value) }
    @discardableResult
    func saveNow(_ value: T) -> Bool {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return (try? encoder.encode(value).write(to: url, options: .atomic)) != nil
    }
}

extension EaselFiles {
    static var deleted: Set<UUID> = []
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
