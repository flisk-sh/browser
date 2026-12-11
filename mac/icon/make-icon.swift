// Draws the Flisk bolt app icon and writes mac/Resources/AppIcon.icns. Run: swift mac/icon/make-icon.swift
// (Not in mac/ itself: build.sh compiles every *.swift there into the app.)
import AppKit

func draw(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(px)
    // macOS icon grid: the body is 80% of the canvas, corners 22.4% of the body.
    let body = NSRect(x: s * 0.1, y: s * 0.1, width: s * 0.8, height: s * 0.8)
    let shape = NSBezierPath(roundedRect: body, xRadius: body.width * 0.224, yRadius: body.width * 0.224)
    NSColor(srgbRed: 0x0B / 255, green: 0x12 / 255, blue: 0x20 / 255, alpha: 1).setFill()
    shape.fill()
    let p = NSBezierPath()
    func pt(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: body.minX + body.width * x, y: body.minY + body.height * y) }
    p.move(to: pt(0.60, 0.88)); p.line(to: pt(0.27, 0.46)); p.line(to: pt(0.46, 0.46))
    p.line(to: pt(0.36, 0.12)); p.line(to: pt(0.73, 0.57)); p.line(to: pt(0.54, 0.57)); p.close()
    p.lineJoinStyle = .round
    p.lineWidth = body.width * 0.02
    NSGradient(starting: NSColor(srgbRed: 0, green: 0xD0 / 255, blue: 0x84 / 255, alpha: 1), ending: NSColor(srgbRed: 0x2B / 255, green: 0xE6 / 255, blue: 0xB0 / 255, alpha: 1))!.draw(in: p, angle: 60)
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let set = "mac/icon/AppIcon.iconset"
try? FileManager.default.removeItem(atPath: set)
try! FileManager.default.createDirectory(atPath: set, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    try! draw(base).write(to: URL(fileURLWithPath: "\(set)/icon_\(base)x\(base).png"))
    try! draw(base * 2).write(to: URL(fileURLWithPath: "\(set)/icon_\(base)x\(base)@2x.png"))
}
let task = Process()
task.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
task.arguments = ["-c", "icns", set, "-o", "mac/Resources/AppIcon.icns"]
try! task.run(); task.waitUntilExit()
try? FileManager.default.removeItem(atPath: set)
