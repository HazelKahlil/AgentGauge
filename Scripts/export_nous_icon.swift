#!/usr/bin/env swift
// From the repository root: xcrun swift Scripts/export_nous_icon.swift
// Icon Composer owns the master. Export the same geometry for older systems, Settings and the web.
import AppKit

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let source = try String(contentsOf: root.appendingPathComponent("Resources/AppIcon.icon/Assets/Lyre.svg"), encoding: .utf8)
let layer = source[source.range(of: "<g ")!.lowerBound..<source.range(of: "</svg>")!.lowerBound]
let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
let set = temp.appendingPathComponent("AppIcon.iconset")
try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: temp) }

func render(_ svg: String, at pixels: Int) throws -> Data {
    let image = NSImage(data: Data(svg.utf8))!
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    NSGraphicsContext.current?.imageInterpolation = .high
    image.draw(in: NSRect(x: 0, y: 0, width: pixels, height: pixels))
    return bitmap.representation(using: .png, properties: [:])!
}

for dark in [false, true] {
    let (paper, ink) = dark ? ("#09090A", "#FFFFFF") : ("#FFFFFF", "#09090A")
    let lyre = layer.replacingOccurrences(of: "#101012", with: ink)
    // A macOS icon has an 824-unit tile on a 1024-unit canvas. Composer applies this inset itself.
    let svg = """
    <svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">
      <title>Nous</title>
      <path fill="\(paper)" stroke="\(ink)" stroke-opacity="0.12" stroke-width="3"
        d="M 386 100 H 638 C 747 100 797 100 849 136 C 898 170 924 226 924 340 V 684 C 924 798 898 854 849 888 C 797 924 747 924 638 924 H 386 C 277 924 227 924 175 888 C 126 854 100 798 100 684 V 340 C 100 226 126 170 175 136 C 227 100 277 100 386 100 Z"/>
      <g transform="translate(100 100) scale(0.40234375)">
        \(lyre)
      </g>
    </svg>

    """
    try svg.write(to: root.appendingPathComponent("Resources/AppIcon\(dark ? "Dark" : "").svg"), atomically: true, encoding: .utf8)
    let png = try render(svg, at: 1024)
    try png.write(to: root.appendingPathComponent("Website/assets/icons/agentgauge\(dark ? "-dark" : "").png"))
    if !dark {
        for size in [16, 32, 128, 256, 512] {
            for scale in [1, 2] {
                let name = "icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"
                try render(svg, at: size * scale).write(to: set.appendingPathComponent(name))
            }
        }
    }
}
let task = Process()
task.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
task.arguments = ["-c", "icns", set.path, "-o", root.appendingPathComponent("Resources/AppIcon.icns").path]
try task.run()
task.waitUntilExit()
exit(task.terminationStatus)
