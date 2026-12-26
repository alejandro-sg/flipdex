// Draws Resources/AppIcon.icns: swift scripts/icon.swift
// Four cards flipping over make a striped F, in 1970s colors.
import AppKit

func color(_ hex: Int, _ alpha: CGFloat = 1) -> NSColor {
  NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: alpha)
}

let cream = color(0xFBF1DC)
let cards = [color(0xC2412D), color(0xE9752F), color(0xF2B33D), cream]  // back to front
let width: CGFloat = 50, left: CGFloat = 292, bottom: CGFloat = 240
let bend = NSPoint(x: 542, y: 534)

/// A card seen edge on: straight up, around the bend, then right to `end`.
func card(_ index: Int) -> NSBezierPath {
  let inset = CGFloat(index) * width, radius = bend.x - left - inset
  let end = 732 - CGFloat(cards.count - 1 - index) * 34, top = bend.y + radius, corner: CGFloat = 22
  // Reaches a little under the next card, so no gap shows between them.
  let thick = index == cards.count - 1 ? width : width + 14
  let path = NSBezierPath()
  path.move(to: NSPoint(x: left + inset, y: bottom))
  path.appendArc(withCenter: bend, radius: radius, startAngle: 180, endAngle: 90, clockwise: true)
  path.appendArc(withCenter: NSPoint(x: end - corner, y: top - corner), radius: corner, startAngle: 90, endAngle: 0, clockwise: true)
  path.line(to: NSPoint(x: end, y: top - thick))
  path.appendArc(withCenter: bend, radius: radius - thick, startAngle: 90, endAngle: 180)
  path.line(to: NSPoint(x: left + inset + thick, y: bottom))
  path.close()
  return path
}

func bitmap(_ pixels: Int, _ draw: () -> Void) -> NSBitmapImageRep {
  let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4,
                             hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
  NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
  NSGraphicsContext.current?.imageInterpolation = .high
  draw()
  return rep
}

let master = bitmap(1024) {
  let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185)
  NSGradient(starting: color(0x23605C), ending: color(0x0F2A29))!.draw(in: tile, angle: -90)
  for (index, fill) in cards.enumerated() {
    NSGraphicsContext.saveGraphicsState()
    if index > 0 {
      let shadow = NSShadow()
      shadow.shadowBlurRadius = 14
      shadow.shadowOffset = NSSize(width: -3, height: 3)
      shadow.shadowColor = color(0x0A1A1A, 0.35)
      shadow.set()
    }
    fill.setFill()
    card(index).fill()
    NSGraphicsContext.restoreGraphicsState()
  }
  // The F's middle bar: square where it meets the front card, rounded at the end.
  cream.setFill()
  let bar = NSRect(x: 467, y: 392, width: 195, height: 100)
  NSBezierPath(roundedRect: bar, xRadius: 22, yRadius: 22).fill()
  NSRect(x: bar.minX, y: bar.minY, width: 60, height: bar.height).fill()
}

let folder = FileManager.default.temporaryDirectory.appending(path: "Flipdex.iconset")
try? FileManager.default.removeItem(at: folder)
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
// Nothing under 64 pixels: macOS 26 puts small images in a gray frame, but shrinks larger ones cleanly.
for (size, scale) in [(32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)] {
  let pixels = size * scale
  let rep = bitmap(pixels) { _ = master.draw(in: NSRect(x: 0, y: 0, width: pixels, height: pixels)) }
  try rep.representation(using: .png, properties: [:])!.write(to: folder.appending(path: "icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"))
}
let tool = Process()
tool.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
tool.arguments = ["-c", "icns", folder.path, "-o", "Resources/AppIcon.icns"]
try tool.run()
tool.waitUntilExit()
exit(tool.terminationStatus)
