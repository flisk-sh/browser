#!/bin/bash
# Renders mac/icon/browser.svg (the Flisk Browser logo, same file as flisk-emoji apps/browser.svg)
# into mac/Resources/AppIcon.icns. Run from anywhere: mac/icon/make-icon.sh
# Kept out of mac/*.swift because build.sh compiles every Swift file there into the app.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
set="$tmp/AppIcon.iconset"; mkdir "$set"
cat > "$tmp/render.swift" <<'SWIFT'
import AppKit
let a = CommandLine.arguments
guard let svg = NSImage(contentsOfFile: a[1]) else { fatalError("cannot read svg") }
let px = Int(a[2])!
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
// macOS icon grid: the logo body is 80% of the canvas, centred.
let m = CGFloat(px) * 0.1
svg.draw(in: NSRect(x: m, y: m, width: CGFloat(px) - 2 * m, height: CGFloat(px) - 2 * m))
NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: a[3]))
SWIFT
swiftc -O "$tmp/render.swift" -o "$tmp/render"
for base in 16 32 128 256 512; do
  "$tmp/render" "$here/browser.svg" "$base" "$set/icon_${base}x${base}.png"
  "$tmp/render" "$here/browser.svg" "$((base * 2))" "$set/icon_${base}x${base}@2x.png"
done
iconutil -c icns "$set" -o "$here/../Resources/AppIcon.icns"
