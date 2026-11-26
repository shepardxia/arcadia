import Foundation
import Observation

@MainActor
@Observable
final class CaptureLibrary {
    static let shared = CaptureLibrary()
    static let directory = AppPaths.supportDir.appendingPathComponent("Captures", isDirectory: true)
    private(set) var revision = 0

    static func fileName() -> String {
        let date = DateFormatter()
        date.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        return "Cra Capture \(date.string(from: Date())).png"
    }

    func replace(_ file: URL, with png: Data) async throws {
        try await Task.detached(priority: .userInitiated) {
            try png.write(to: file, options: .atomic)
        }.value
        revision += 1
    }

    /// A second click removes just the file created for this selection.
    func toggle(_ png: Data, fileName: String, saved: URL?) async throws -> URL? {
        let directory = Self.directory
        let base = (fileName as NSString).deletingPathExtension
        let result: URL? = try await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            if let saved {
                do { try fm.removeItem(at: saved) }
                catch let error as CocoaError where error.code == .fileNoSuchFile { }
                return nil
            }
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
            let scratch = directory.appendingPathComponent("." + UUID().uuidString)
            defer { try? fm.removeItem(at: scratch) }
            try png.write(to: scratch)
            var suffix = 1
            while true {
                let name = suffix == 1 ? base : "\(base) (\(suffix))"
                let url = directory.appendingPathComponent(name).appendingPathExtension("png")
                do {
                    try fm.moveItem(at: scratch, to: url)
                    return url
                } catch let error as CocoaError where error.code == .fileWriteFileExists { suffix += 1 }
            }
        }.value
        revision += 1
        return result
    }
}
