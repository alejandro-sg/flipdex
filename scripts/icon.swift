// Draws Resources/AppIcon.icns: swift scripts/icon.swift
// A card file in pixel art, on a grid of 52 by 52 dots.
import AppKit

let side = 52
enum Dot { case none, black, white, yellow }
var dots = [Dot](repeating: .none, count: side * side)

func fill(_ dot: Dot, _ x: Int, _ y: Int, _ w: Int, _ h: Int) {
  for j in y..<y + h { for i in x..<x + w { dots[j * side + i] = dot } }
}
/// Outlined in black, with `cut` dots taken off each corner.
func box(_ x: Int, _ y: Int, _ w: Int, _ h: Int, cut: Int, _ dot: Dot = .white) {
  for k in 0...cut { fill(.black, x + cut - k, y + k, w - 2 * (cut - k), h - 2 * k) }
  let inner = max(cut - 1, 0)
  for k in 0...inner { fill(dot, x + 1 + inner - k, y + 1 + k, w - 2 - 2 * (inner - k), h - 2 - 2 * k) }
}

// Cards rising behind, each with a tab.
for (i, tab) in [(3, 3), (2, 10), (1, 18)] {
  let x = 9 + i * 2, y = 21 - i * 4
  fill(.black, x + 1, y + 2, 28, 18)
  box(x + tab, y - 3, 8, 6, cut: 1, .yellow)
  box(x, y, 28, 19, cut: 1)
}
// The front card.
fill(.black, 10, 23, 28, 19)
box(9, 21, 28, 21, cut: 1)
fill(.black, 9, 22, 28, 3)
fill(.white, 11, 23, 9, 1)
let command = [".##.....##.", "#..#...#..#", "#..#...#..#", ".#########.", "...#...#...", "...#...#...", "...#...#...",
               ".#########.", "#..#...#..#", "#..#...#..#", ".##.....##."]
for (j, row) in command.enumerated() { for (i, dot) in row.enumerated() where dot == "#" { fill(.black, 17 + i, 26 + j, 1, 1) } }
// Spindle, knobs and rings.
box(5, 41, 40, 4, cut: 0)
for x in [3, 41] {
  box(x, 37, 7, 11, cut: 2)
  for y in [39, 41, 43, 45] { fill(.black, x + 1, y, 5, 1) }
}
for x in [12, 29] {
  fill(.black, x - 1, 37, 6, 3)
  box(x, 37, 4, 9, cut: 1)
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
  NSColor(srgbRed: 0.37, green: 0.56, blue: 0.84, alpha: 1).setFill()
  NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185).fill()
  for y in 0..<side {
    for x in 0..<side {
      switch dots[y * side + x] {
      case .none: continue
      case .black: NSColor.black.setFill()
      case .white: NSColor.white.setFill()
      case .yellow: NSColor(srgbRed: 1, green: 0.78, blue: 0.24, alpha: 1).setFill()
      }
      NSRect(x: 96 + x * 16, y: 1024 - 96 - (y + 1) * 16, width: 16, height: 16).fill()
    }
  }
}

let folder = FileManager.default.temporaryDirectory.appending(path: "Flipdex.iconset")
try? FileManager.default.removeItem(at: folder)
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
  for (pixels, name) in [(size, "icon_\(size)x\(size).png"), (size * 2, "icon_\(size)x\(size)@2x.png")] {
    let rep = bitmap(pixels) { _ = master.draw(in: NSRect(x: 0, y: 0, width: pixels, height: pixels)) }
    try rep.representation(using: .png, properties: [:])!.write(to: folder.appending(path: name))
  }
}
let tool = Process()
tool.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
tool.arguments = ["-c", "icns", folder.path, "-o", "Resources/AppIcon.icns"]
try tool.run()
tool.waitUntilExit()
exit(tool.terminationStatus)
