#!/usr/bin/env swift
// Builds Resources/AppIcon.icns from brand/app-icon-source.png: finds the square in the artwork, crops
// inside its curved corners so no light background survives, and masks it to the macOS icon shape.
// Run from the repository root: swift bin/make-app-icon.swift
import AppKit

let source = NSBitmapImageRep(data: try! Data(contentsOf: URL(fileURLWithPath: "brand/app-icon-source.png")))!
let width = source.pixelsWide, height = source.pixelsHigh

/// The artwork is a dark square on a white background, so darkness finds its edges. Its soft shadow
/// stays light enough not to count.
func isArtwork(_ x: Int, _ y: Int) -> Bool {
    guard let color = source.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { return false }
    return color.brightnessComponent < 0.5
}

let middleX = width / 2, middleY = height / 2
guard let left = (0 ..< width).first(where: { isArtwork($0, middleY) }),
      let right = (0 ..< width).last(where: { isArtwork($0, middleY) }),
      let top = (0 ..< height).first(where: { isArtwork(middleX, $0) }),
      let bottom = (0 ..< height).last(where: { isArtwork(middleX, $0) })
else {
    fatalError("no artwork below 0.5 brightness across the middle of brand/app-icon-source.png; adjust isArtwork")
}

let side = CGFloat(min(right - left, bottom - top))
let center = CGPoint(x: CGFloat(left + right) / 2, y: CGFloat(top + bottom) / 2)
print("artwork \(left)...\(right) by \(top)...\(bottom)")

/// How much of the artwork survives; a smaller share reaches further inside its rounder corners.
let keep: CGFloat = 0.94
let crop = side * keep

func superellipse(in rect: CGRect, exponent: CGFloat = 5) -> NSBezierPath {
    let path = NSBezierPath()
    let steps = 720
    for step in 0 ..< steps {
        let angle = CGFloat(step) / CGFloat(steps) * 2 * .pi
        let cosine = cos(angle), sine = sin(angle)
        let x = rect.midX + rect.width / 2 * copysign(pow(abs(cosine), 2 / exponent), cosine)
        let y = rect.midY + rect.height / 2 * copysign(pow(abs(sine), 2 / exponent), sine)
        step == 0 ? path.move(to: NSPoint(x: x, y: y)) : path.line(to: NSPoint(x: x, y: y))
    }
    path.close()
    return path
}

func render(pixels: Int) -> Data {
    let scale = CGFloat(pixels) / 1024
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    )!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current?.imageInterpolation = .high
    // Apple's macOS grid: an 824 point shape centered on a 1024 canvas, with room for its shadow.
    let shape = CGRect(x: 100 * scale, y: 100 * scale, width: 824 * scale, height: 824 * scale)
    let path = superellipse(in: shape)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.3)
    shadow.shadowOffset = NSSize(width: 0, height: -10 * scale)
    shadow.shadowBlurRadius = 20 * scale
    shadow.set()
    NSColor.black.setFill()
    path.fill()
    NSGraphicsContext.restoreGraphicsState()
    path.addClip()
    let image = NSImage(size: NSSize(width: width, height: height))
    image.addRepresentation(source)
    // Source coordinates count up from the bottom when drawing, and the artwork's center is measured from the top.
    let from = NSRect(x: center.x - crop / 2, y: CGFloat(height) - center.y - crop / 2, width: crop, height: crop)
    image.draw(in: shape, from: from, operation: .sourceOver, fraction: 1)
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let iconset = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("AppIcon.iconset")
try? FileManager.default.removeItem(at: iconset)
try! FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    try! render(pixels: size).write(to: iconset.appendingPathComponent("icon_\(size)x\(size).png"))
    try! render(pixels: size * 2).write(to: iconset.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}

let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", iconset.path, "-o", "Resources/AppIcon.icns"]
try! iconutil.run()
iconutil.waitUntilExit()
print("iconutil exit \(iconutil.terminationStatus); iconset at \(iconset.path)")
exit(iconutil.terminationStatus)
