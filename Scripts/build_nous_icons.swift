// Run from Scripts/build_app.sh. The packaged icon and in-app default share one catalog.
// Render the original artwork once at build time, leaving the signed bundle untouched at runtime.
import AppKit
import Foundation

struct Catalog: Decodable {
    struct Entry: Decodable {
        let id: String
        let title: String?
        let scale: Double?
        let offsetY: Double?
    }
    let defaultIcon: String
    let icons: [Entry]
}

enum PreparedArtwork {
    case original(NSImage)
    case transformed(
        image: NSImage,
        canvasWidth: Double,
        canvasHeight: Double,
        cropX: Double,
        cropYBottomUp: Double,
        cropSize: Double
    )
}

func isValidIdentifier(_ id: String) -> Bool {
    !id.isEmpty
        && !id.hasPrefix(".")
        && !id.contains("/")
        && !id.contains("\\")
        && !id.contains("..")
}

func validateCatalog(_ catalog: Catalog) {
    precondition(!catalog.icons.isEmpty, "Catalog must contain at least one icon")
    let ids = catalog.icons.map(\.id)
    precondition(
        Set(ids).count == ids.count && ids.contains(catalog.defaultIcon),
        "Catalog icon IDs must be unique and include defaultIcon"
    )
    let scaleRange = 0.4...2.5
    let offsetRange = -0.5...0.5
    for entry in catalog.icons {
        precondition(isValidIdentifier(entry.id), "Invalid icon identifier: \(entry.id)")
        if let title = entry.title {
            precondition(!title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "Empty title for \(entry.id)")
        }
        if let scale = entry.scale {
            precondition(scale.isFinite && scaleRange.contains(scale), "Scale out of bounds for \(entry.id): \(scale)")
        }
        if let offsetY = entry.offsetY {
            precondition(offsetY.isFinite && offsetRange.contains(offsetY), "offsetY out of bounds for \(entry.id): \(offsetY)")
        }
        if entry.id == "classic" {
            let scale = entry.scale ?? 1.0
            let offsetY = entry.offsetY ?? 0.0
            precondition(scale == 1.0 && offsetY == 0.0, "Transform parameters are not supported for classic")
        }
    }
}

func mirrorIndex(_ index: Int, _ count: Int) -> Int {
    guard count > 1 else { return 0 }
    let period = 2 * (count - 1)
    var m = index % period
    if m < 0 { m += period }
    return m < count ? m : period - m
}

func prepareArtwork(from file: URL, entry: Catalog.Entry) -> PreparedArtwork {
    guard let image = NSImage(contentsOf: file),
          image.size.width > 0,
          image.size.width == image.size.height else {
        fatalError("Invalid Nous icon: \(entry.id)")
    }
    let scale = entry.scale ?? 1.0
    let offsetY = entry.offsetY ?? 0.0
    if scale == 1.0 && offsetY == 0.0 {
        return .original(image)
    }

    var proposedRect = NSRect(origin: .zero, size: image.size)
    guard let cgImage = image.cgImage(forProposedRect: &proposedRect, context: nil, hints: nil),
          cgImage.width == cgImage.height,
          cgImage.width > 1 else {
        fatalError("Invalid Nous icon bitmap: \(entry.id)")
    }

    let sidePx = cgImage.width
    let sourceSide = Double(sidePx)
    let cropSize = sourceSide / scale
    let sxMin = (sourceSide - cropSize) * 0.5
    let syMin = (sourceSide - cropSize) * 0.5 - offsetY * cropSize
    let sxMax = sxMin + cropSize
    let syMax = syMin + cropSize

    let filterMargin = 4.0
    let padLeft = sxMin < filterMargin ? Int(ceil(filterMargin - sxMin)) : 0
    let padRight = sxMax > sourceSide - filterMargin ? Int(ceil(sxMax - (sourceSide - filterMargin))) : 0
    let padTop = syMin < filterMargin ? Int(ceil(filterMargin - syMin)) : 0
    let padBottom = syMax > sourceSide - filterMargin ? Int(ceil(syMax - (sourceSide - filterMargin))) : 0

    if padLeft == 0 && padRight == 0 && padTop == 0 && padBottom == 0 {
        let pixelImage = NSImage(cgImage: cgImage, size: NSSize(width: sidePx, height: sidePx))
        return .transformed(
            image: pixelImage,
            canvasWidth: sourceSide,
            canvasHeight: sourceSide,
            cropX: sxMin,
            cropYBottomUp: sourceSide - syMin - cropSize,
            cropSize: cropSize
        )
    }

    let colorSpace: CGColorSpace = {
        if let space = cgImage.colorSpace, space.model == .rgb {
            return space
        }
        return CGColorSpace(name: CGColorSpace.sRGB)!
    }()
    let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue

    let paddedW = padLeft + sidePx + padRight
    let paddedH = padTop + sidePx + padBottom

    guard let srcContext = CGContext(
              data: nil,
              width: sidePx,
              height: sidePx,
              bitsPerComponent: 8,
              bytesPerRow: sidePx * 4,
              space: colorSpace,
              bitmapInfo: bitmapInfo
          ),
          let dstContext = CGContext(
              data: nil,
              width: paddedW,
              height: paddedH,
              bitsPerComponent: 8,
              bytesPerRow: paddedW * 4,
              space: colorSpace,
              bitmapInfo: bitmapInfo
          ),
          let srcData = srcContext.data,
          let dstData = dstContext.data,
          srcContext.bytesPerRow % 4 == 0,
          dstContext.bytesPerRow % 4 == 0 else {
        fatalError("Failed to allocate bitmap context for Nous icon: \(entry.id)")
    }

    srcContext.interpolationQuality = .none
    srcContext.draw(cgImage, in: CGRect(x: 0, y: 0, width: sidePx, height: sidePx))

    let srcStride = srcContext.bytesPerRow / 4
    let dstStride = dstContext.bytesPerRow / 4
    let srcBase = srcData.assumingMemoryBound(to: UInt32.self)
    let dstBase = dstData.assumingMemoryBound(to: UInt32.self)
    let colMap = (0..<paddedW).map { mirrorIndex($0 - padLeft, sidePx) }

    withExtendedLifetime(srcContext) {
        for y in 0..<sidePx {
            let srcRow = srcBase.advanced(by: y * srcStride)
            let dstRow = dstBase.advanced(by: (padTop + y) * dstStride)
            for x in 0..<padLeft {
                dstRow[x] = srcRow[colMap[x]]
            }
            dstRow.advanced(by: padLeft).update(from: srcRow, count: sidePx)
            for x in (padLeft + sidePx)..<paddedW {
                dstRow[x] = srcRow[colMap[x]]
            }
        }
        for py in 0..<padTop {
            let sy = mirrorIndex(py - padTop, sidePx)
            let fromRow = dstBase.advanced(by: (padTop + sy) * dstStride)
            let toRow = dstBase.advanced(by: py * dstStride)
            toRow.update(from: fromRow, count: paddedW)
        }
        for py in (padTop + sidePx)..<paddedH {
            let sy = mirrorIndex(py - padTop, sidePx)
            let fromRow = dstBase.advanced(by: (padTop + sy) * dstStride)
            let toRow = dstBase.advanced(by: py * dstStride)
            toRow.update(from: fromRow, count: paddedW)
        }
    }

    guard let paddedCG = dstContext.makeImage() else {
        fatalError("Failed to create padded image for Nous icon: \(entry.id)")
    }

    let paddedImage = NSImage(cgImage: paddedCG, size: NSSize(width: paddedW, height: paddedH))
    let cropX = Double(padLeft) + sxMin
    let cropYTopDown = Double(padTop) + syMin
    return .transformed(
        image: paddedImage,
        canvasWidth: Double(paddedW),
        canvasHeight: Double(paddedH),
        cropX: cropX,
        cropYBottomUp: Double(paddedH) - cropYTopDown - cropSize,
        cropSize: cropSize
    )
}

// Reuse the original holly as an independently scaled layer. The clip is in
// the Christmas master's 2048-unit, top-left coordinate system.
func drawHolly(from image: NSImage, in frame: NSRect) {
    let context = NSGraphicsContext.current!.cgContext
    context.saveGState()
    defer { context.restoreGState() }
    let scale: CGFloat = 1.9
    let anchor = CGPoint(x: 1187, y: 1519)
    let unit = frame.width / 2048
    context.translateBy(x: frame.minX + anchor.x * unit, y: frame.maxY - anchor.y * unit)
    context.scaleBy(x: unit * scale, y: -unit * scale)
    // Follow the slope of the lyre and keep the left leaf below the strings.
    context.rotate(by: -.pi / 30)
    context.translateBy(x: -anchor.x, y: -anchor.y)

    let sprig = CGMutablePath()
    func curve(_ cx: CGFloat, _ cy: CGFloat, _ x: CGFloat, _ y: CGFloat) {
        sprig.addQuadCurve(to: CGPoint(x: x, y: y), control: CGPoint(x: cx, y: cy))
    }
    sprig.move(to: CGPoint(x: 1064, y: 1424))
    curve(1104, 1442, 1126, 1423)
    curve(1141, 1462, 1174, 1454)
    curve(1193, 1453, 1203, 1436)
    curve(1242, 1446, 1258, 1393)
    curve(1289, 1416, 1330, 1389)
    curve(1309, 1431, 1328, 1465)
    curve(1277, 1474, 1284, 1521)
    curve(1244, 1509, 1217, 1531)
    sprig.addArc(center: CGPoint(x: 1210, y: 1553), radius: 23, startAngle: -1.28, endAngle: 3.42, clockwise: false)
    sprig.addArc(center: CGPoint(x: 1163, y: 1541), radius: 23, startAngle: 0.24, endAngle: 3.88, clockwise: false)
    curve(1128, 1522, 1110, 1529)
    curve(1106, 1492, 1071, 1486)
    curve(1084, 1458, 1064, 1424)
    sprig.closeSubpath()

    context.setShadow(offset: CGSize(width: 4 * unit, height: -10 * unit), blur: 14 * unit)
    context.beginTransparencyLayer(auxiliaryInfo: nil)
    context.addPath(sprig)
    context.clip()
    context.translateBy(x: 0, y: 2048)
    context.scaleBy(x: 1, y: -1)
    image.draw(in: NSRect(x: 0, y: 0, width: 2048, height: 2048))
    context.endTransparencyLayer()
}

func raster(_ artwork: PreparedArtwork, size: Int, tile: Bool, holly: Bool) throws -> Data {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: size,
        pixelsHigh: size,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current?.imageInterpolation = .high
    let side = CGFloat(size)
    let padding = tile ? (side * 100 / 1024).rounded() : 0
    let rect = NSRect(x: 0, y: 0, width: side, height: side).insetBy(dx: padding, dy: padding)
    if tile {
        let radius = rect.width * 0.225
        NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).addClip()
    }
    let image: NSImage
    let drawRect: NSRect
    switch artwork {
    case .original(let source):
        image = source
        drawRect = rect
    case .transformed(let source, let canvasWidth, let canvasHeight, let cropX, let cropYBottomUp, let cropSize):
        image = source
        let factor = rect.width / CGFloat(cropSize)
        drawRect = NSRect(
            x: rect.minX - CGFloat(cropX) * factor,
            y: rect.minY - CGFloat(cropYBottomUp) * factor,
            width: CGFloat(canvasWidth) * factor,
            height: CGFloat(canvasHeight) * factor
        )
    }
    image.draw(in: drawRect)
    if holly { drawHolly(from: image, in: drawRect) }
    return rep.representation(using: .png, properties: [:])!
}

precondition(CommandLine.arguments.count > 1 && !CommandLine.arguments[1].isEmpty, "Missing output directory argument")
let files = FileManager.default
let resources = URL(fileURLWithPath: files.currentDirectoryPath).appendingPathComponent("Resources")
let source = resources.appendingPathComponent("NousIcons")
let output = URL(fileURLWithPath: CommandLine.arguments[1])
let icons = output.appendingPathComponent("NousIcons")
let thumbnails = icons.appendingPathComponent("Thumbnails")
let composer = output.appendingPathComponent("AppIcon.icon")
let iconSet = output.appendingPathComponent("AppIcon.iconset")
for folder in [icons, thumbnails, composer.appendingPathComponent("Assets"), iconSet] {
    try files.createDirectory(at: folder, withIntermediateDirectories: true)
}
let data = try Data(contentsOf: source.appendingPathComponent("catalog.json"))
let catalog = try JSONDecoder().decode(Catalog.self, from: data)
validateCatalog(catalog)
try data.write(to: icons.appendingPathComponent("catalog.json"))

for entry in catalog.icons where entry.id != "classic" {
    try autoreleasepool {
        let id = entry.id
        let file = source.appendingPathComponent(id + ".jpg")
        let artwork = prepareArtwork(from: file, entry: entry)
        func render(_ size: Int, tile: Bool = true) throws -> Data {
            try raster(artwork, size: size, tile: tile, holly: id == "christmas")
        }
        try render(512).write(to: icons.appendingPathComponent(id + ".png"))
        try render(128).write(to: thumbnails.appendingPathComponent(id + ".png"))
        guard id == catalog.defaultIcon else { return }

        // Icon Composer applies its own continuous corner mask and inset. Do not apply either twice.
        try render(1024, tile: false).write(to: composer.appendingPathComponent("Assets/Artwork.png"))
        let definition = """
        {
          "fill": {"solid": "srgb:0,0,0,1"},
          "groups": [{
            "layers": [{"name": "Nous", "image-name": "Artwork.png", "glass": false}],
            "shadow": {"kind": "neutral", "opacity": 0},
            "translucency": {"enabled": false, "value": 0}
          }],
          "supported-platforms": {"squares": ["macOS"]}
        }
        """
        try definition.write(to: composer.appendingPathComponent("icon.json"), atomically: true, encoding: .utf8)
        for size in [16, 32, 128, 256, 512] {
            for scale in [1, 2] {
                let name = "icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"
                try render(size * scale).write(to: iconSet.appendingPathComponent(name))
            }
        }
    }
}
if catalog.defaultIcon == "classic" {
    for file in ["icon.json", "Assets/Lyre.svg"] {
        try Data(contentsOf: resources.appendingPathComponent("AppIcon.icon/" + file))
            .write(to: composer.appendingPathComponent(file))
    }
    try Data(contentsOf: resources.appendingPathComponent("AppIcon.icns")).write(to: output.appendingPathComponent("AppIcon.icns"))
} else {
    let tool = Process()
    tool.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
    tool.arguments = ["-c", "icns", iconSet.path, "-o", output.appendingPathComponent("AppIcon.icns").path]
    try tool.run()
    tool.waitUntilExit()
    exit(tool.terminationStatus)
}
