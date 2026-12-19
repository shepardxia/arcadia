import CraCore
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum EaselWebExport {
    struct Entry: Sendable {
        let document: Easel
        let pictures: URL
        let created: Date
        let edited: Date
    }

    struct Source: Sendable {
        let directory: URL
        let open: [UUID: Easel]
        let deleted: Set<UUID>
        let selected: UUID?

        func read() throws -> (entries: [Entry], failures: [String]) {
            let fm = FileManager.default
            let keys: Set<URLResourceKey> = [.creationDateKey, .contentModificationDateKey, .isRegularFileKey, .isSymbolicLinkKey]
            let files = try fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys))
            var entries: [Entry] = [], failures: [String] = []
            let decoder = Easel.documentDecoder()
            var pending = open
            func append(_ doc: Easel, created: Date, edited: Date) {
                entries.append(Entry(document: doc, pictures: directory.appendingPathComponent(doc.id.uuidString),
                                     created: created, edited: edited))
            }
            for file in files where file.pathExtension == "json" {
                try Task.checkCancellation()
                guard let id = UUID(uuidString: file.deletingPathExtension().lastPathComponent),
                      !deleted.contains(id), selected == nil || selected == id else { continue }
                do {
                    let values = try file.resourceValues(forKeys: keys)
                    guard values.isRegularFile == true, values.isSymbolicLink != true else { throw CocoaError(.fileReadInvalidFileName) }
                    let doc = try pending.removeValue(forKey: id) ?? decoder.decode(Easel.self, from: Data(contentsOf: file))
                    guard doc.id == id else { throw CocoaError(.fileReadCorruptFile) }
                    append(doc, created: values.creationDate ?? Date(), edited: values.contentModificationDate ?? Date())
                } catch {
                    if selected != nil { throw error }
                    failures.append("\(file.lastPathComponent): \(error.localizedDescription)")
                }
            }
            for (id, doc) in pending where !deleted.contains(id) && (selected == nil || selected == id) {
                append(doc, created: Date(), edited: Date())
            }
            if entries.isEmpty && (selected != nil || !failures.isEmpty) { throw CocoaError(.fileReadCorruptFile) }
            entries.sort { $0.edited == $1.edited ? $0.document.id.uuidString < $1.document.id.uuidString : $0.edited > $1.edited }
            return (entries, failures)
        }
    }

    struct Report: Sendable {
        let saved: Int
        let skipped: Int
        let missingImages: Bool
    }

    static func archive(source: Source, resources: URL, destination: URL, theme: SpaceTheme,
                        progress: @escaping @Sendable (String) -> Void) async throws -> Report {
        let fm = FileManager.default
        let scratch = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: destination, create: true)
        defer { try? fm.removeItem(at: scratch) }
        let batch = try source.read()
        let single = source.selected != nil
        let name = single ? folderName(batch.entries[0].document.title) : "Easels"
        let collection = scratch.appendingPathComponent("content").appendingPathComponent(name, isDirectory: true)
        let log = try write(batch.entries, to: collection, resources: resources, single: single, theme: theme, failures: batch.failures) {
            i, title in progress("Saving \(title) (\(i) of \(batch.entries.count))")
        }
        try Task.checkCancellation()
        progress("Preparing your archive…")
        let zip = scratch.appendingPathComponent("export.zip")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-c", "-k", "--keepParent", "--norsrc", collection.path, zip.path]
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
                process.terminationHandler = { _ in done.resume() }
                do {
                    try process.run()
                    if Task.isCancelled, process.isRunning { process.terminate() }
                } catch {
                    process.terminationHandler = nil
                    done.resume(throwing: error)
                }
            }
        } onCancel: {
            if process.isRunning { process.terminate() }
        }
        try Task.checkCancellation()
        guard process.terminationStatus == 0 else { throw CocoaError(.fileWriteUnknown) }
        if fm.fileExists(atPath: destination.path) {
            _ = try fm.replaceItemAt(destination, withItemAt: zip)
        } else {
            try fm.moveItem(at: zip, to: destination)
        }
        return Report(saved: batch.entries.count, skipped: batch.failures.count, missingImages: log.count > batch.failures.count)
    }

    /// Write into a fresh directory. Only the completed archive is published by the caller.
    static func write(_ entries: [Entry], to root: URL, resources: URL, single: Bool,
                      theme: SpaceTheme, failures: [String] = [],
                      progress: @Sendable (Int, String) -> Void = { _, _ in }) throws -> [String] {
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        for name in ["EaselExportViewer.css", "EaselExportViewer.js", "EaselExportSquiggle.svg", "fonts"] {
            try fm.copyItem(at: resources.appendingPathComponent(name), to: root.appendingPathComponent(name))
        }
        try fm.copyItem(at: resources.appendingPathComponent("EaselExportFontLicenses.txt"),
                        to: root.appendingPathComponent("FONT-LICENSES.txt"))
        func template(_ name: String) throws -> String {
            try String(contentsOf: resources.appendingPathComponent(name), encoding: .utf8)
        }
        let viewer = try template("EaselExportViewer.html")
        var used = Set(try fm.contentsOfDirectory(atPath: root.path).map { $0.lowercased() })
        used.formUnion(["index.html", "readme.md"])
        var log = failures, rows: [String] = []
        for (index, entry) in entries.enumerated() {
            try Task.checkCancellation()
            let doc = entry.document
            let title = doc.title.isEmpty ? "Untitled Easel" : doc.title
            progress(index + 1, title)
            let base = folderName(title)
            var name = base, n = 2
            while used.contains(name.lowercased()) { name = "\(base) (\(n))"; n += 1 }
            used.insert(name.lowercased())
            let dir = single ? root : root.appendingPathComponent(name, isDirectory: true)
            let images = dir.appendingPathComponent("images", isDirectory: true)
            try fm.createDirectory(at: images, withIntermediateDirectories: true)
            var assets: [String: String] = [:]
            func image(_ file: String?) throws -> String? {
                guard let file, !file.isEmpty else { return nil }
                if let saved = assets[file] { return saved.isEmpty ? nil : saved }
                try Task.checkCancellation()
                let source = entry.pictures.appendingPathComponent(file)
                guard (try? entry.pictures.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) != true,
                      file == source.lastPathComponent, file != ".", file != "..",
                      (try? source.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) != true,
                      let bitmap = CGImageSourceCreateWithURL(source as CFURL, nil),
                      let type = CGImageSourceGetType(bitmap), let ext = UTType(type as String)?.preferredFilenameExtension else {
                    assets[file] = ""
                    log.append("\(title): image \(file) was unavailable.")
                    return nil
                }
                let relative = "images/image-\(assets.count + 1).\(ext)"
                try fm.copyItem(at: source, to: dir.appendingPathComponent(relative))
                assets[file] = relative
                return relative
            }
            let objects = try objects(in: doc, image: image)
            let data: [String: Any] = ["id": doc.id.uuidString, "title": title,
                                       "palette": (doc.palette == .chill ? "chill" : "vibrant"), "objects": objects]
            let json = try JSONSerialization.data(withJSONObject: data, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            try json.write(to: dir.appendingPathComponent("easel.json"))
            let html = render(viewer, ["TITLE": escape(title), "ASSETS": single ? "" : "../",
                                       "EASEL_JSON": String(decoding: json, as: UTF8.self).replacingOccurrences(of: "<", with: "\\u003c")])
            try html.write(to: dir.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
            let path = name.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? name
            let created = entry.created.formatted(date: .abbreviated, time: .omitted)
            let edited = entry.edited.formatted(date: .abbreviated, time: .omitted)
            rows.append("""
                <li data-title="\(escape(title))" data-shared="false" data-created="\(Int(entry.created.timeIntervalSince1970))" data-edited="\(Int(entry.edited.timeIntervalSince1970))"><a class="row" href="\(path)/index.html"><img src="EaselExportSquiggle.svg" alt=""><h2>\(escape(title))</h2><div class="dates">Created \(escape(created))<br>Last edited \(escape(edited))</div></a></li>
                """)
        }
        let title = single ? entries.first?.document.title ?? "Easel" : "Easels"
        var values = ["TITLE": escape(title), "COUNT": String(entries.count),
                      "DATE": Date().formatted(date: .long, time: .omitted), "ITEMS": rows.joined(separator: "\n")]
        if !single {
            for dark in [true, false] {
                let variant = theme.resolved(systemDark: dark)
                let palette = Dictionary(uniqueKeysWithValues: ArcThemeData.palette(theme: variant, dark: dark))
                let suffix = dark ? "DARK" : "LIGHT"
                values["PAGE_" + suffix] = palette["background"]?.css
                values["ACCENT_" + suffix] = palette["focus"]?.css
            }
            let html = render(try template("EaselExportCollection.html"), values)
            try html.write(to: root.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
        }
        values["TITLE"] = title
        values["SUMMARY"] = entries.count == 1 ? "1 Easel" : "\(entries.count) Easels"
        values["OPEN"] = single ? "Open `index.html` to view your Easel."
            : "Open `index.html` to browse your Easels, or open the `index.html` inside any Easel's folder to view just that one."
        let prefix = single ? "" : "<Easel name>/"
        var files: [String] = []
        if !single { files.append("- `index.html`: the list of all your Easels.") }
        files += ["- `\(prefix)index.html`: one Easel, with its data inlined.",
                  "- `\(prefix)easel.json`: the same data in JSON, for anything you want to build.",
                  "- `\(prefix)images/`: every image, favicon, and link thumbnail that could be saved."]
        values["FILES"] = files.joined(separator: "\n")
        values["LOG"] = log.isEmpty ? "All Easels were saved." : log.joined(separator: "\n")
        try render(try template("EaselExportREADME.md"), values)
            .write(to: root.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
        return log
    }

    private static func objects(in doc: Easel, image: (String?) throws -> String?) throws -> [[String: Any]] {
        typealias JSON = [String: Any]
        let page = Easel.pageBounds(items: doc.items)
        let left = page.x, top = page.y, width = page.width
        func text(_ string: String, style: Easel.FontStyle?, size: Double, title: Bool = false) -> JSON {
            let family = switch style { case .mono: "mono"; case .wide: "hip"; case .serif: "fancy"; default: "clean" }
            let weight = switch style { case .mono: 700; case .wide: 800; case .serif: 400; default: title ? 700 : 500 }
            let paragraph = size >= 70 ? "ultra" : size >= 52 ? "h0" : size >= 34 ? "h1" : size >= 22 || title ? "h2" : "body"
            return ["type": "text", "string": string, "paragraphStyle": paragraph, "fontFamily": family,
                    "pointSize": size * Easel.pageWidth / width, "fontWeight": weight,
                    "horizontalInset": Easel.textPadding / 2 * Easel.pageWidth / width,
                    "alignment": title ? "center" : "left"]
        }
        func object(_ id: UUID, _ frame: Easel.Rect, _ z: Int, _ content: JSON) -> JSON {
            ["id": id.uuidString, "zIndex": z, "content": content,
             "frame": ["x": (frame.x - left) / width, "y": (frame.y - top) / width, "width": frame.width / width, "height": frame.height / width]]
        }
        let heading = Easel.Rect(x: (Easel.pageWidth - Easel.titleWidth) / 2, y: Easel.titleTop, width: Easel.titleWidth, height: 48)
        var out = [object(doc.id, heading, 0, text(doc.title, style: doc.titleStyle, size: doc.titleSize ?? 34, title: true))]
        for (i, item) in doc.items.enumerated() {
            try Task.checkCancellation()
            var frame = item.frame
            // A horizontal or vertical stroke still needs a nonzero SVG viewport.
            if frame.width < 2.5 { frame.x -= (2.5 - frame.width) / 2; frame.width = 2.5 }
            if frame.height < 2.5 { frame.y -= (2.5 - frame.height) / 2; frame.height = 2.5 }
            func point(_ p: Easel.Point) -> [String: Double] {
                ["x": (p.x - frame.x) / frame.width, "y": (p.y - frame.y) / frame.height]
            }
            var content: JSON
            switch item.kind {
            case .text(let string, let size):
                content = text(string, style: item.style, size: size)
                if let runs = item.emphasis, !runs.isEmpty {
                    content["type"] = "richText"
                    content["text"] = content.removeValue(forKey: "string")
                    let textLength = string.utf16.count
                    content["formats"] = runs.flatMap { run -> [JSON] in
                        guard run.start >= 0, run.start <= textLength, run.length > 0,
                              run.length <= textLength - run.start else { return [] }
                        let marks = [("bold", run.bold), ("italic", run.italic), ("underline", run.underline),
                                     ("strikethrough", run.strikethrough == true)]
                        var formats: [JSON] = marks.compactMap { name, enabled in
                            enabled ? ["type": name, "location": run.start, "length": run.length] : nil
                        }
                        if let url = run.link.flatMap(Easel.webAddress) {
                            formats.append(["type": "link", "url": url, "location": run.start, "length": run.length])
                        }
                        return formats
                    }
                }
            case .ellipse: content = ["type": "shape", "kind": "circle"]
            case .rectangle: content = ["type": "shape", "kind": "rectangle"]
            case .freehand(let points): content = ["type": "shape", "kind": "freehand", "points": points.map(point)]
            case .arrow(let a, let b): content = ["type": "shape", "kind": "arrow", "arrow": ["start": point(a), "end": point(b)]]
            case .image(let file):
                content = ["type": "image", "altText": item.altText ?? ""]
                content["src"] = try image(file)
            case .link(let link):
                content = ["type": "link", "source": link.url, "title": link.title ?? link.host, "description": link.summary ?? ""]
                content["image"] = try image(link.image).map { ["src": $0] }
                content["favicon"] = try image(link.icon).map { ["src": $0] }
                if Easel.isVideo(link.url) { content["video"] = ["url": link.url] }
            case .capture(let capture):
                content = ["type": "webCard", "url": capture.url, "title": capture.title ?? capture.url]
                content["image"] = try image(capture.image).map { ["src": $0, "altText": item.altText ?? ""] }
            }
            if let shade = item.shade {
                content["color"] = shade.rawValue
            } else if let hex = item.color, HexColor.components(hex) != nil, hex.count == 7, hex.first == "#" {
                content["hexColor"] = hex
            }
            out.append(object(item.id, frame, i + 1, content))
        }
        return out
    }

    private static func folderName(_ title: String) -> String {
        let excluded = CharacterSet(charactersIn: "/:\\").union(.controlCharacters)
        let clean = title.components(separatedBy: excluded).joined(separator: "-").trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        var prefix = ""
        for char in clean {
            guard prefix.utf8.count + String(char).utf8.count <= 140 else { break }
            prefix.append(char)
        }
        return prefix.isEmpty ? "Untitled Easel" : prefix
    }

    private static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    /// Match the original template once so braces in a user title or JSON string remain literal.
    private static func render(_ template: String, _ values: [String: String]) -> String {
        template.replacing(#/\{\{([A-Z_]+)\}\}/#) { match in values[String(match.1)] ?? String(match.0) }
    }
}
