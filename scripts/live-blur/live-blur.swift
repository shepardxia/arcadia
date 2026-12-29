// live-blur: whether the sidebar blurs what is behind the window, read from a recording of the display. A screenshot makes
// the window server draw the window again and shows the blur even where the display has lost it (space-swipe-keeps-blur).
//   live-blur stripes <pid>          sharp black and white stripes right behind the app's front browser window and 60 pt past it,
//                                    until killed: "stripes behind <x>,<y> <w>x<h>"
//   live-blur read <pid> <movie>     records the window for a second: "live blur: stripes=<n> beside=<n>", how strongly the
//                                    stripes show in the sidebar's empty part (0: blurred) and beside the window (about 160)
// Built by scripts/scenario.sh for `stripes` and `expect-live-blur`.
import AppKit
import AVFoundation

let period = 12.0, margin = 60.0

func fail(_ why: String) -> Never { print("live blur: \(why)"); exit(1) }

func window(of pid: Int) -> (number: Int, frame: CGRect)? {
    let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
    return list.compactMap { w -> (Int, CGRect)? in
        guard w[kCGWindowOwnerPID as String] as? Int == pid, w[kCGWindowLayer as String] as? Int == 0,
              let n = w[kCGWindowNumber as String] as? Int, let b = w[kCGWindowBounds as String] as? NSDictionary,
              let f = CGRect(dictionaryRepresentation: b) else { return nil }
        return (n, f)
    // Front to back, so the browser window comes before its drawn shadow's.
    }.first { $0.1.width >= 500 && $0.1.height >= 400 }
}

final class Stripes: NSView {
    override func draw(_ dirty: NSRect) {
        NSColor.white.setFill(); bounds.fill()
        NSColor.black.setFill()
        for x in stride(from: 0, to: bounds.width, by: period) { NSRect(x: x, y: 0, width: period / 2, height: bounds.height).fill() }
    }
}

/// How strongly stripes of `period` points show in `rect` (points) of the picture: 0 for a plain one, 162 for black and white.
func strength(_ rep: NSBitmapImageRep, _ rect: CGRect, scale: Double) -> Double {
    var columns = [Double]()
    for x in Int(rect.minX * scale)..<Int(rect.maxX * scale) {
        var sum = 0.0, n = 0.0
        for y in stride(from: Int(rect.minY * scale), to: Int(rect.maxY * scale), by: 3) {
            var p = [Int](repeating: 0, count: 5)
            rep.getPixel(&p, atX: x, y: y)
            sum += Double(p[1]); n += 1
        }
        columns.append(sum / max(1, n))
    }
    // Whole periods only, so a plain slope across the strip counts for little.
    let per = period * scale
    columns = Array(columns.prefix(Int((Double(columns.count) / per).rounded(.down) * per)))
    guard !columns.isEmpty else { return 0 }
    let mean = columns.reduce(0, +) / Double(columns.count)
    var re = 0.0, im = 0.0
    for (i, c) in columns.enumerated() {
        let a = 2 * Double.pi * Double(i) / per
        re += (c - mean) * cos(a); im += (c - mean) * sin(a)
    }
    return 2 * (re * re + im * im).squareRoot() / Double(columns.count)
}

let args = CommandLine.arguments
guard args.count >= 3, let pid = Int(args[2]) else { fail("usage: live-blur stripes|read <pid> [movie]") }
guard let target = window(of: pid) else { fail("no window") }

if args[1] == "stripes" {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let f = target.frame.insetBy(dx: -margin, dy: 0)
    let top = NSScreen.screens.first?.frame.maxY ?? 0
    let w = NSWindow(contentRect: NSRect(x: f.minX, y: top - f.maxY, width: f.width, height: f.height),
                     styleMask: .borderless, backing: .buffered, defer: false)
    w.contentView = Stripes()
    w.ignoresMouseEvents = true
    // To the front, then under the copy's window, which is in front of every other app's.
    w.orderFrontRegardless()
    w.order(.below, relativeTo: target.number)
    print("stripes behind \(Int(target.frame.minX)),\(Int(target.frame.minY)) \(Int(target.frame.width))x\(Int(target.frame.height))")
    fflush(stdout)
    app.run()
}

guard args[1] == "read", args.count >= 4 else { fail("usage: live-blur read <pid> <movie>") }
let f = target.frame
guard f.minX >= margin else { fail("the window is under \(Int(margin)) pt from the display's left edge") }
// From 48 pt left of the window over the sidebar, in the lower part of a sidebar with no tabs.
let area = CGRect(x: f.minX - 48, y: f.minY + f.height * 0.55, width: 48 + 200, height: f.height * 0.25)
let movie = URL(fileURLWithPath: args[3])
try? FileManager.default.removeItem(at: movie)
let recorder = Process()
recorder.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
recorder.arguments = ["-x", "-v", "-V", "1", "-R", "\(Int(area.minX)),\(Int(area.minY)),\(Int(area.width)),\(Int(area.height))", movie.path]
do { try recorder.run() } catch { fail("screencapture didn't start") }
recorder.waitUntilExit()
let asset = AVURLAsset(url: movie)
let frames = AVAssetImageGenerator(asset: asset)
frames.requestedTimeToleranceBefore = .zero
frames.requestedTimeToleranceAfter = .positiveInfinity
guard let picture = try? frames.copyCGImage(at: CMTime(seconds: 0.5, preferredTimescale: 600), actualTime: nil) else { fail("no recording") }
let rep = NSBitmapImageRep(cgImage: picture)
let scale = Double(picture.width) / Double(Int(area.width))
let height = Double(picture.height) / scale
let sidebar = strength(rep, CGRect(x: 48 + 20, y: 4, width: 168, height: height - 8), scale: scale)
let beside = strength(rep, CGRect(x: 4, y: 4, width: 36, height: height - 8), scale: scale)
print(String(format: "live blur: stripes=%.1f beside=%.1f", sidebar, beside))
