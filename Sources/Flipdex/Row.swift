import AppKit
import ClipCore

/// One clip, drawn directly instead of built from subviews, to keep scrolling cheap.
/// Reads as a logbook line: age, a spine in the source app's colour, then the content.
final class Row: NSView {
  static let height: CGFloat = 34
  private static let contentX: CGFloat = 70
  private static let inset: CGFloat = 9
  private static let maxExpanded: CGFloat = 116

  private var clip: Clip?
  private var thumb: NSImage?
  private var expanded = false
  private var mark: Int?
  private var words: [String] = []

  override var isFlipped: Bool { true }

  func show(_ clip: Clip, thumb: NSImage?, expanded: Bool, mark: Int?, words: [String]) {
    self.clip = clip
    self.thumb = thumb
    self.expanded = expanded
    self.mark = mark
    self.words = words
    setAccessibilityElement(true)
    setAccessibilityRole(.staticText)
    setAccessibilityLabel(Self.spoken(clip, mark: mark))
    needsDisplay = true
  }

  static func spoken(_ clip: Clip, mark: Int?) -> String {
    let state = [mark.map { "Marked \($0)" }, clip.pinned ? "Pinned" : nil, clip.secret ? "Secret" : nil].compactMap { $0 }
    return (state + [clip.kind.rawValue, clip.preview, "from \(clip.app)", age(clip.used)]).joined(separator: ", ")
  }

  static func expandedHeight(_ clip: Clip, width: CGFloat) -> CGFloat {
    if clip.kind == .image { return maxExpanded }
    let box = content(clip, expanded: true).boundingRect(
      with: NSSize(width: width - contentX - 40, height: 1000), options: [.usesLineFragmentOrigin])
    return min(max(ceil(box.height) + inset * 2, height), maxExpanded)
  }

  override func draw(_ dirty: NSRect) {
    guard let clip else { return }
    let tint = AppColor.of(clip.bundleID)
    if expanded {
      tint.withAlphaComponent(0.16).setFill()
      NSBezierPath(roundedRect: bounds.insetBy(dx: 6, dy: 1), xRadius: 7, yRadius: 7).fill()
    }

    let age = NSAttributedString(string: Self.age(clip.used), attributes: Self.small)
    age.draw(at: NSPoint(x: 48 - age.size().width, y: Self.inset + 2))

    if let mark {
      let disc = NSRect(x: 51, y: Self.inset, width: 16, height: 16)
      NSColor.controlAccentColor.setFill()
      NSBezierPath(ovalIn: disc).fill()
      let number = NSAttributedString(string: "\(mark)", attributes: [
        .font: NSFont.systemFont(ofSize: 10, weight: .bold), .foregroundColor: NSColor.white])
      number.draw(at: NSPoint(x: disc.midX - number.size().width / 2, y: disc.midY - number.size().height / 2))
    } else {
      tint.setFill()
      let width: CGFloat = expanded ? 4 : 3
      NSBezierPath(roundedRect: NSRect(x: 59 - width / 2, y: 7, width: width, height: bounds.height - 14),
                   xRadius: width / 2, yRadius: width / 2).fill()
    }

    if clip.pinned || clip.secret {
      let symbol = NSImage(systemSymbolName: clip.pinned ? "pin.fill" : "lock.fill", accessibilityDescription: nil)?
        .withSymbolConfiguration(.init(pointSize: 10, weight: .medium).applying(.init(hierarchicalColor: .secondaryLabelColor)))
      if let symbol {
        symbol.draw(in: NSRect(origin: NSPoint(x: bounds.width - 30, y: Self.inset + 2), size: symbol.size),
                    from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
      }
    }

    var x = Self.contentX
    if let thumb, thumb.size.height > 0 {
      let height = expanded ? bounds.height - 16 : 22
      let scale = min(height / thumb.size.height, (expanded ? 260 : 60) / thumb.size.width)
      let size = NSSize(width: thumb.size.width * scale, height: thumb.size.height * scale)
      let frame = NSRect(x: x, y: expanded ? 8 : (bounds.height - size.height) / 2, width: size.width, height: size.height)
      NSGraphicsContext.saveGraphicsState()
      NSBezierPath(roundedRect: frame, xRadius: 3, yRadius: 3).addClip()
      thumb.draw(in: frame, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
      NSGraphicsContext.restoreGraphicsState()
      x += size.width + 10
    }
    if let color = Self.hexColor(clip) {
      let swatch = NSBezierPath(roundedRect: NSRect(x: x + 0.5, y: Self.inset + 0.5, width: 15, height: 15), xRadius: 4, yRadius: 4)
      color.setFill()
      swatch.fill()
      NSColor.separatorColor.setStroke()
      swatch.stroke()
      x += 24
    }
    Self.content(clip, expanded: expanded, words: words).draw(
      with: NSRect(x: x, y: Self.inset, width: bounds.width - x - 40, height: bounds.height - Self.inset * 2 + 2),
      options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
  }

  private static let small: [NSAttributedString.Key: Any] = [
    .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular), .foregroundColor: NSColor.secondaryLabelColor]

  struct Style {
    var font = NSFont.systemFont(ofSize: 13)
    var code = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
    var ink = NSColor.labelColor
    var dim = NSColor.secondaryLabelColor
    var highlight = NSColor.findHighlightColor.withAlphaComponent(0.35)
    var highlightInk = NSColor.labelColor
    var lineHeight: CGFloat = 0
  }

  static func content(_ clip: Clip, expanded: Bool, words: [String] = [], style look: Style = Style()) -> NSAttributedString {
    var text = clip.preview.trimmingCharacters(in: .whitespacesAndNewlines)
    if !expanded { text = String(text.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(120)) }
    let isCode = clip.kind == .text && ["{", "};", "=>", "()", "</", "$ ", "://", " = "].contains { clip.preview.contains($0) }
    let style = NSMutableParagraphStyle()
    style.lineBreakMode = expanded ? .byCharWrapping : .byTruncatingTail
    if expanded, !isCode { style.lineBreakMode = .byWordWrapping }
    style.allowsDefaultTighteningForTruncation = false
    style.minimumLineHeight = look.lineHeight
    style.maximumLineHeight = look.lineHeight
    let out = NSMutableAttributedString(string: text, attributes: [
      .font: isCode ? look.code : look.font,
      .foregroundColor: clip.kind == .image ? look.dim : look.ink,
      .paragraphStyle: style,
    ])
    for word in words {
      let string = text as NSString
      var from = 0
      while case let hit = string.range(of: word, options: .caseInsensitive, range: NSRange(location: from, length: string.length - from)),
            hit.length > 0 {
        out.addAttributes([.backgroundColor: look.highlight, .foregroundColor: look.highlightInk], range: hit)
        from = NSMaxRange(hit)
      }
    }
    return out
  }

  static func hexColor(_ clip: Clip) -> NSColor? {
    let text = clip.preview.trimmingCharacters(in: .whitespacesAndNewlines)
    guard clip.kind == .text, text.hasPrefix("#"), [4, 7].contains(text.count), let value = Int(text.dropFirst(), radix: 16) else { return nil }
    let parts = text.count == 7 ? [value >> 16, value >> 8 & 255, value & 255] : [(value >> 8) * 17, (value >> 4 & 15) * 17, (value & 15) * 17]
    return NSColor(srgbRed: CGFloat(parts[0]) / 255, green: CGFloat(parts[1]) / 255, blue: CGFloat(parts[2]) / 255, alpha: 1)
  }

  static func age(_ date: Date) -> String {
    let s = Int(max(0, -date.timeIntervalSinceNow))
    if s < 60 { return "now" }
    if s < 3600 { return "\(s / 60)m" }
    if s < 86400 { return "\(s / 3600)h" }
    return "\(s / 86400)d"
  }
}

/// The strongest colour in an app's icon.
enum AppColor {
  private static var cache: [String: NSColor] = [:]

  static func of(_ bundleID: String) -> NSColor {
    if let color = cache[bundleID] { return color }
    let color = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
      .flatMap { dominant(NSWorkspace.shared.icon(forFile: $0.path)) } ?? .systemGray
    cache[bundleID] = color
    return color
  }

  private static func dominant(_ icon: NSImage) -> NSColor? {
    let side = 16
    guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8,
                                        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                        bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    icon.draw(in: NSRect(x: 0, y: 0, width: side, height: side))
    NSGraphicsContext.restoreGraphicsState()

    // Vote by hue, weighted by saturation, so grey backgrounds don't win.
    var votes = [CGFloat](repeating: 0, count: 12)
    for y in 0..<side {
      for x in 0..<side {
        guard let c = bitmap.colorAt(x: x, y: y), c.alphaComponent > 0.5 else { continue }
        votes[min(Int(c.hueComponent * 12), 11)] += c.saturationComponent * c.brightnessComponent
      }
    }
    guard let best = votes.indices.max(by: { votes[$0] < votes[$1] }), votes[best] > 6 else { return nil }
    return NSColor(hue: (CGFloat(best) + 0.5) / 12, saturation: 0.72, brightness: 0.86, alpha: 1)
  }
}
