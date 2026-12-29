import CraCore
import CraEngine
import Foundation

/// The filter lists' page scripts (#845): their scriptlets run in every frame's own world before the page's
/// scripts (Resources/blocklist/scriptlets.js, given the ScriptletTable of the lists in use), and their procedural
/// hiding runs in Cra's world once a page commits (Resources/blocklist/procedural.js, BrowserManager). The scriptlets
/// go in with PageScript's own document-start script, so the Chromium engine installs them in a page before its first
/// load, and installs them again in open pages when the lists or the paused sites change. WebKit pages run the same
/// script as a user script (`mainWorld`, WebKitBrowser), installed again in open pages the same way.
@MainActor
enum FilterPageScripts {
    static let scriptlets = bundled("scriptlets")
    static let hostGate = bundled("scriptlet-host-gate")
    static let procedural = bundled("procedural")

    private static func bundled(_ name: String) -> String {
        Bundle.main.path(forResource: name, ofType: "js", inDirectory: "blocklist")
            .flatMap { try? String(contentsOfFile: $0, encoding: .utf8) } ?? ""
    }

    /// The table the last run ended with, so pages restored at launch get their scriptlets from their first load,
    /// before the lists are read again.
    nonisolated static var keptURL: URL { BlockLists.folder.appendingPathComponent("page-scriptlets.json") }

    nonisolated static var kept: String? { try? String(contentsOf: keptURL, encoding: .utf8) }

    nonisolated private static var webKitURL: URL { BlockLists.folder.appendingPathComponent("webkit-page-scriptlets.json") }
    nonisolated static var keptWebKit: String? { try? String(contentsOf: webKitURL, encoding: .utf8) }
    private static let writer = DispatchQueue(label: "dk.kildahl.cra.page-scriptlets", qos: .utility)

    private static var installed: String?
    private static var installedInChromium: String?

    /// PageScript's page-world script with the scriptlets in use: what WebKit pages run (WebKitBrowser).
    private(set) static var mainWorld = PageScript.mainWorld

    private static func script(_ table: String) -> String {
        let main: String
        let runs = !scriptlets.isEmpty && table.hasPrefix("{") && table != "{}"
        if runs {
            // Host gate for targeted tables (up to 24 host keys, no global rules) so non-matching frames skip
            // running the 43 KB scriptlets runtime (and JavaScriptCore skips compiling it).
            if let hostGate = ScriptletTable.hostGateExpression(for: table, gate: Self.hostGate) {
                main = PageScript.mainWorld + "\n;if(" + hostGate + "){(" + scriptlets + ")(" + table + ", globalThis);}"
            } else {
                main = PageScript.mainWorld + "\n;(" + scriptlets + ")(" + table + ", globalThis);"
            }
        } else {
            main = PageScript.mainWorld
        }
        return main
    }

    /// Normally the engines share a table. Only a selection over Chromium's limit
    /// needs a separate WebKit table. Keep both for the first load after restart.
    static func install(table json: String?, inChromium: Bool, webKitTable: String? = nil) {
        let table = json ?? kept ?? ""
        let extra = json == nil ? keptWebKit : webKitTable
        if let json {
            writer.async {
                try? json.write(to: keptURL, atomically: true, encoding: .utf8)
                if let extra {
                    try? extra.write(to: webKitURL, atomically: true, encoding: .utf8)
                } else {
                    try? FileManager.default.removeItem(at: webKitURL)
                }
            }
        }
        let shared = script(table)
        let main = extra.map(script) ?? shared
        let chromium = inChromium ? shared : PageScript.mainWorld
        guard main != installed || chromium != installedInChromium else { return }
        if chromium != installedInChromium {
            installedInChromium = chromium
            CraEngineRuntime.setDocumentStartScript(chromium, isolatedScript: PageScript.isolatedWorld, world: PageScript.world)
        }
        if main != installed {
            installed = main
            mainWorld = main
            WebKitContentBlocking.shared.scriptsChanged()
        }
        if json != nil { CraLog.note("filter page scripts: scriptlets \(shared == PageScript.mainWorld ? "off" : "on"), \(table.utf8.count / 1024) KB") }
    }

    /// The expression that runs the procedural selectors of a page's host in Cra's world (an empty list takes back
    /// what an earlier one hid).
    static func proceduralExpression(_ selectors: [String]) -> String? {
        guard !procedural.isEmpty, let data = try? JSONSerialization.data(withJSONObject: selectors),
              let list = String(data: data, encoding: .utf8) else { return nil }
        return "(" + procedural + ")(" + list + ", globalThis)"
    }
}
