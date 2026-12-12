// Regenerate the Dock previews, bundle icon (--icns), or opaque iOS icons (--ios).
import AppKit

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
func file(_ path: String) -> URL { root.appendingPathComponent(path) }
func load(_ path: String) -> CGImage {
    let source = CGImageSourceCreateWithURL(file(path) as CFURL, nil)!
    return CGImageSourceCreateImageAtIndex(source, 0, nil)!
}

let mark = load("resources/brand/arcadia-mark.png")
let mono = load("resources/brand/arcadia-mark-mono.png")
let glass = load("brand/arcadia-glass.png")
let ios = CommandLine.arguments.contains("--ios")
let makeICNS = CommandLine.arguments.contains("--icns")
let rgb = CGColorSpace(name: CGColorSpace.sRGB)!
let frame = CGRect(x: 0, y: 0, width: 1024, height: 1024)
let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
let emblem = CGRect(x: 155, y: 155, width: 714, height: 714)
func color(_ hex: Int) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat(hex >> 8 & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: 1)
}

func render(_ id: String, size: Int) -> Data {
    let alpha: CGImageAlphaInfo = ios ? .noneSkipLast : .premultipliedLast
    let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                        space: rgb, bitmapInfo: alpha.rawValue)!
    ctx.interpolationQuality = .high
    let scale = CGFloat(size) / (ios ? tile.width : frame.width)
    ctx.scaleBy(x: scale, y: scale)
    if ios {
        ctx.translateBy(x: -tile.minX, y: -tile.minY)
        ctx.setFillColor(color(0xc7c7cc))
        ctx.fill(tile)
    }
    if id == "arcadia" {
        ctx.draw(glass, in: frame)
    } else {
        let colors: [Int]
        switch id {
        case "midnight": colors = [0x2c2e36, 0x16171b]
        case "mono": colors = [0x5a84f8, 0x2f58d8]
        case "violet": colors = [0x220a7e, 0x100146]
        default: colors = [0xf2e3c4, 0xe8d3aa]
        }
        ctx.saveGState()
        if !ios {
            ctx.addPath(CGPath(roundedRect: tile, cornerWidth: 180, cornerHeight: 180, transform: nil))
            ctx.clip()
        }
        ctx.drawLinearGradient(CGGradient(colorsSpace: rgb, colors: colors.map(color) as CFArray, locations: nil)!,
                               start: CGPoint(x: tile.minX, y: tile.maxY), end: CGPoint(x: tile.maxX, y: tile.minY), options: [])
        ctx.restoreGState()
    }
    if id == "mono" {
        ctx.clip(to: emblem, mask: mono)
        ctx.setFillColor(color(0xffffff))
        ctx.fill(emblem)
    } else {
        ctx.draw(mark, in: emblem)
    }
    return NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])!
}

if makeICNS {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).iconset")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    for pt in [16, 32, 128, 256, 512] {
        for scale in 1...2 {
            let name = "icon_\(pt)x\(pt)\(scale == 2 ? "@2x" : "").png"
            try render("arcadia", size: pt * scale).write(to: dir.appendingPathComponent(name))
        }
    }
    let task = Process()
    task.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
    task.arguments = ["-c", "icns", dir.path, "-o", file("resources/AppIcon.icns").path]
    try task.run()
    task.waitUntilExit()
    exit(task.terminationStatus)
}
for id in ["arcadia", "segments", "midnight", "mono", "violet"] {
    if ios {
        if id == "segments" { continue }
        let name = id == "arcadia" ? "AppIcon" : "AppIcon-" + id.capitalized
        let catalog = "iOS/Cra/Resources/Assets.xcassets/"
        try render(id, size: 1024).write(to: file(catalog + name + ".appiconset/AppIcon.png"))
        try render(id, size: 512).write(to: file(catalog + name + "-Preview.imageset/icon.png"))
    } else {
        try render(id, size: 512).write(to: file("resources/app-icons/\(id).png"))
    }
}
