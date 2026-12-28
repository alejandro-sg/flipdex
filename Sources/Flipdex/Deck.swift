import AppKit
import ClipCore

/// The classic theme: a rotary card file in a 1984 Macintosh window. The chosen clip is the front card, older clips rise
/// behind it, and moving on flips the front card down.
/// Drawn at one pixel per point without antialiasing and scaled up, so the pixels are real and a frame is about 1 MB.
/// A flip is one number, `position`, sliding to the next card.
final class Deck: NSView {
  var thumb: (Clip) -> NSImage? = { _ in nil }
  var onPick: (Int) -> Void = { _ in }
  var onUse: () -> Void = {}
  var onSpin: (Int) -> Void = { _ in }
  var onClose: () -> Void = {}
  var footer = (left: "", right: "") { didSet { needsDisplay = true } }

  private var clips: [Clip] = []
  private var marked: [Int64] = []
  private var words: [String] = []
  private var message = ""
  private var searching = false
  private var target = 0
  private var position: CGFloat = 0
  private var link: CADisplayLink?
  private var scrolled: CGFloat = 0
  private var canvas: CGContext?
  private var stamps: [String: CGImage] = [:]
  private let photo = CALayer()
  private var photoID: Int64?

  // Krungthep, Geneva and Monaco ship with macOS and still hold the original Mac bitmaps at these sizes.
  static let chicago = NSFont(name: "Krungthep", size: 12) ?? .boldSystemFont(ofSize: 12)
  static let geneva = NSFont(name: "Geneva", size: 12) ?? .systemFont(ofSize: 12)
  private static let monaco = NSFont(name: "Monaco", size: 10) ?? .monospacedSystemFont(ofSize: 10, weight: .regular)
  /// The grey of the old desktop: every other pixel.
  private static let grey: NSColor = {
    let tile = CGContext(data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                         bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    tile.setFillColor(.white)
    tile.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
    tile.setFillColor(.black)
    tile.fill([CGRect(x: 0, y: 0, width: 1, height: 1), CGRect(x: 1, y: 1, width: 1, height: 1)])
    return NSColor(patternImage: NSImage(cgImage: tile.makeImage()!, size: NSSize(width: 2, height: 2)))
  }()

  private static let titleBar: CGFloat = 19, top: CGFloat = 52, bottom: CGFloat = 23
  private static let margin: CGFloat = 36, spindle: CGFloat = 26, header: CGFloat = 20, line: CGFloat = 17
  static let searchLeft: CGFloat = 58

  override init(frame: NSRect) {
    super.init(frame: frame)
    wantsLayer = true
    layerContentsRedrawPolicy = .onSetNeedsDisplay
    layer?.magnificationFilter = .nearest
    photo.magnificationFilter = .nearest
    photo.isHidden = true
    photo.actions = ["contents": NSNull(), "hidden": NSNull(), "bounds": NSNull(), "position": NSNull()]
    layer?.addSublayer(photo)
  }
  required init?(coder: NSCoder) { nil }

  override var isFlipped: Bool { true }
  override var wantsUpdateLayer: Bool { true }
  override var mouseDownCanMoveWindow: Bool { false }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override func setFrameSize(_ size: NSSize) { super.setFrameSize(size); needsDisplay = true }

  func show(_ clips: [Clip], row: Int, marked: [Int64], words: [String], searching: Bool, message: String, jump: Bool) {
    if jump || stamps.count > 60 { stamps = [:] }
    self.clips = clips
    self.marked = marked
    self.words = words
    self.searching = searching
    self.message = message
    target = max(row, 0)
    // A long way off, skip the cards in between.
    if abs(CGFloat(target) - position) > 9 { position = CGFloat(target) + (CGFloat(target) > position ? -3 : 3) }
    if jump || window?.isVisible != true || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { hold(at: CGFloat(target)) }
    if position != CGFloat(target), link == nil {
      link = displayLink(target: self, selector: #selector(step))
      link?.add(to: .main, forMode: .common)
    }
    setAccessibilityElement(true)
    setAccessibilityRole(.staticText)
    setAccessibilityLabel(clips.indices.contains(target) ? Row.spoken(clips[target], mark: mark(clips[target])) : message)
    needsDisplay = true
  }

  /// Stops any flip and shows this position.
  func hold(at position: CGFloat) {
    link?.invalidate()
    link = nil
    self.position = position
    needsDisplay = true
  }

  /// Gives the pictures back while the popup is closed.
  func empty() {
    hold(at: 0)
    clips = []
    canvas = nil
    stamps = [:]
    photo.contents = nil
    photoID = nil
    layer?.contents = nil
  }

  @objc private func step(_ link: CADisplayLink) {
    let gap = CGFloat(target) - position
    guard abs(gap) > 0.012 else { return hold(at: CGFloat(target)) }
    position += gap * (1 - exp(-CGFloat(link.targetTimestamp - link.timestamp) * 22))
    needsDisplay = true
  }

  // MARK: Geometry

  private var width: CGFloat { bounds.width - 2 }  // the last two pixels are the window's shadow
  private var height: CGFloat { bounds.height - 2 }
  private var base: CGFloat { height - Self.bottom - Self.spindle }
  private var cardHeight: CGFloat { min(max((height - Self.top - Self.bottom) * 0.45, 88), 210).rounded() }

  /// Where a card sits, `depth` cards behind the front one. Whole pixels only.
  private func frame(depth: CGFloat) -> NSRect {
    let rise = 22 * (1 - pow(0.975, depth)) / 0.025, inset = (depth * 6).rounded()
    return NSRect(x: Self.margin + inset, y: base - cardHeight - rise.rounded(), width: width - (Self.margin + inset) * 2, height: cardHeight)
  }

  private func mark(_ clip: Clip) -> Int? { marked.firstIndex(of: clip.id).map { $0 + 1 } }

  // MARK: Drawing

  override func updateLayer() { layer?.contents = render() }

  func render() -> CGImage? {
    let columns = Int(bounds.width), rows = Int(bounds.height)
    if canvas?.width != columns || canvas?.height != rows {
      canvas = CGContext(data: nil, width: columns, height: rows, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                         bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
      canvas?.translateBy(x: 0, y: CGFloat(rows))
      canvas?.scaleBy(x: 1, y: -1)
      canvas?.setShouldSmoothFonts(false)
    }
    guard let canvas else { return nil }
    canvas.clear(bounds)
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = NSGraphicsContext(cgContext: canvas, flipped: true)
    NSGraphicsContext.current?.shouldAntialias = false
    drawWindow()
    drawCards()
    drawFooter()
    return canvas.makeImage()
  }

  private func fill(_ color: NSColor, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) {
    color.setFill()
    NSRect(x: x, y: y, width: w, height: h).fill()
  }

  /// A black outline around white, with the corners knocked off by `cut` pixels.
  private func box(_ r: NSRect, cut: CGFloat = 0) {
    for (color, r) in [(NSColor.black, r), (.white, r.insetBy(dx: 1, dy: 1))] {
      for i in stride(from: 0, through: cut, by: 1) { fill(color, r.minX + cut - i, r.minY + i, r.width - (cut - i) * 2, r.height - i * 2) }
    }
  }

  private func text(_ string: String, _ font: NSFont = Deck.geneva, _ color: NSColor = .black) -> NSAttributedString {
    Pixels.snap(NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: color]))
  }

  /// Draws text once and reuses the picture, since a flip moves the same words many times. Long titles are cut at the edge.
  private func stamp(_ key: String, in area: NSRect, wide: CGFloat? = nil, _ text: () -> NSAttributedString) {
    guard area.width > 0, let canvas else { return }
    let size = NSSize(width: wide ?? area.width, height: area.height), key = "\(key) \(size)"
    if stamps[key] == nil, let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                                                   space: canvas.colorSpace!, bitmapInfo: canvas.bitmapInfo.rawValue) {
      context.translateBy(x: 0, y: size.height)
      context.scaleBy(x: 1, y: -1)
      context.setShouldSmoothFonts(false)
      NSGraphicsContext.saveGraphicsState()
      NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
      NSGraphicsContext.current?.shouldAntialias = false
      text().draw(with: NSRect(origin: .zero, size: size), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
      NSGraphicsContext.restoreGraphicsState()
      stamps[key] = context.makeImage()
    }
    guard let image = stamps[key] else { return }
    canvas.saveGState()
    canvas.clip(to: area)
    canvas.interpolationQuality = .none
    canvas.translateBy(x: area.minX, y: area.minY + size.height)
    canvas.scaleBy(x: 1, y: -1)
    canvas.draw(image, in: CGRect(origin: .zero, size: size))
    canvas.restoreGState()
  }

  private func drawWindow() {
    fill(.black, 2, 2, width, height)  // hard shadow
    box(NSRect(x: 0, y: 0, width: width, height: height))
    for y in stride(from: CGFloat(4), through: 14, by: 2) { fill(.black, 2, y, width - 4, 1) }
    let title = text("Flipdex", Self.chicago), wide = title.size().width.rounded(.up)
    fill(.white, ((width - wide) / 2).rounded() - 7, 2, wide + 14, 16)
    title.draw(at: NSPoint(x: ((width - wide) / 2).rounded(), y: 1))
    fill(.white, 8, 3, 13, 13)
    box(NSRect(x: 9, y: 4, width: 11, height: 11))
    fill(.black, 0, Self.titleBar - 1, width, 1)

    text("Find:", Self.chicago).draw(at: NSPoint(x: 15, y: 27))
    box(NSRect(x: 54, y: 25, width: width - 54 - 14, height: 21))
    if !searching { text("clips, apps, text in images").draw(at: NSPoint(x: 62, y: 27)) }
    fill(.black, 0, Self.top - 1, width, 1)
    fill(Self.grey, 1, Self.top, width - 2, height - Self.top - Self.bottom)
  }

  private func drawFooter() {
    fill(.black, 0, height - Self.bottom, width, 1)
    let keys = text(footer.right), info = text(footer.left)
    let left = width - 14 - keys.size().width.rounded(.up)
    keys.draw(at: NSPoint(x: left, y: height - 19))
    info.draw(with: NSRect(x: 14, y: height - 19, width: max(0, left - 30), height: 17), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
  }

  private func drawCards() {
    drawSpindle()
    let front = Int(position.rounded(.up))
    if clips.isEmpty {
      let card = frame(depth: 0)
      drawBlank(card)
      let words = text(message)
      words.draw(at: NSPoint(x: (card.midX - words.size().width / 2).rounded(), y: card.minY + Self.header + 5 + Self.line))
    }
    var last = front
    while last + 1 < clips.count, frame(depth: CGFloat(last + 1) - position).minY >= Self.top + 5 { last += 1 }
    if front < clips.count { for row in stride(from: last, through: front, by: -1) { drawCard(row, depth: CGFloat(row) - position) } }
    // The card on its way down is only an outline, as things in motion were.
    if CGFloat(front) > position {
      let upright = CGFloat(front) - position, card = frame(depth: 0), tall = max((card.height * upright).rounded(), 6)
      drawBlank(NSRect(x: card.minX, y: base - tall, width: card.width, height: tall), scale: upright)
    }
    for x in [(width / 2).rounded() - 72, (width / 2).rounded() + 64] {
      fill(.black, x - 3, base - 12, 14, 9)
      fill(.black, x - 2, base - 13, 12, 11)
      box(NSRect(x: x, y: base - 9, width: 8, height: 24), cut: 2)
      fill(.black, x + 5, base - 5, 1, 16)
    }
    showPhoto()
  }

  private func drawBlank(_ card: NSRect, scale: CGFloat = 1) {
    box(card, cut: 2)
    fill(.black, card.minX + 1, card.minY + 2, card.width - 2, (Self.header * scale).rounded() - 2)
    drawRules(card, scale: scale)
  }

  private func drawRules(_ card: NSRect, scale: CGFloat = 1) {
    var y = (Self.header + 3 + Self.line) * scale
    while y < card.height - 14 * scale {
      fill(Self.grey, card.minX + 1, card.minY + y.rounded(), card.width - 2, 1)
      y += max(Self.line * scale, 3)
    }
  }

  private func drawCard(_ row: Int, depth: CGFloat) {
    let clip = clips[row], card = frame(depth: depth), front = depth < 0.5
    if front { drawBlank(card) } else { box(card, cut: 2) }
    let ink = front ? NSColor.white : .black, y = card.minY + 2
    let left = card.minX + 10
    if let mark = mark(clip) {
      let number = text("\(mark)", Self.chicago, front ? .black : .white)
      ink.setFill()
      NSBezierPath(roundedRect: NSRect(x: left, y: y + 1, width: 22, height: 15), xRadius: 5, yRadius: 5).fill()
      number.draw(at: NSPoint(x: (left + 11 - number.size().width / 2).rounded(), y: y))
    } else if row < 9 {
      text("⌘\(row + 1)", Self.chicago, ink).draw(at: NSPoint(x: left, y: y))
    }
    let age = text(Row.age(clip.used), Self.geneva, ink)
    var right = card.maxX - 12 - age.size().width.rounded(.up)
    age.draw(at: NSPoint(x: right, y: y))
    if clip.pinned || clip.secret {
      right -= 16
      draw(clip.pinned ? Pixels.pin : Pixels.lock, x: right, y: y + 3, ink)
    }
    let room = { NSRect(x: left + 32, y: y, width: right - left - 42, height: 17) }
    let options: NSString.DrawingOptions = [.usesLineFragmentOrigin, .truncatesLastVisibleLine]
    guard front else { return stamp("title \(clip.id)", in: room(), wide: width - Self.margin * 2) { content(clip, expanded: false) } }
    text(clip.app, Self.chicago, ink).draw(with: room(), options: options)

    var area = body(card)
    if let print = print(clip, in: area) {
      box(print.insetBy(dx: -1, dy: -1))
      area = NSRect(x: print.maxX + 14, y: area.minY, width: area.maxX - print.maxX - 14, height: area.height)
    } else if let color = Row.hexColor(clip) {
      box(NSRect(x: area.minX, y: area.minY + 3, width: 52, height: 45))
      fill(color, area.minX + 2, area.minY + 5, 48, 41)
      area = NSRect(x: area.minX + 64, y: area.minY, width: area.width - 64, height: area.height)
    }
    stamp("body \(clip.id)", in: area) { content(clip, expanded: true) }
  }

  /// Whole lines only, so none is cut in half.
  private func body(_ card: NSRect) -> NSRect {
    NSRect(x: card.minX + 42, y: card.minY + Self.header + 2, width: card.width - 56,
           height: max(((card.height - Self.header - 16) / Self.line).rounded(.down), 1) * Self.line)
  }

  private func content(_ clip: Clip, expanded: Bool) -> NSAttributedString {
    Pixels.snap(Row.content(clip, expanded: expanded, words: words, style: .init(
      font: Self.geneva, code: Self.monaco, ink: .black, dim: .black, highlight: .black, highlightInk: .white,
      lineHeight: expanded ? Self.line : 0)))
  }

  private func drawSpindle() {
    box(NSRect(x: 20, y: base + 5, width: width - 40, height: 6))
    for i in 0..<min(Int(position.rounded()), 3) {  // cards already flipped past
      let inset = CGFloat(i) * 5 + 4
      box(NSRect(x: Self.margin + inset, y: base - 1 + CGFloat(i) * 3, width: width - (Self.margin + inset) * 2, height: 4))
    }
    for x in [7, width - 25] {  // knobs, whose grooves turn with the cards
      box(NSRect(x: x, y: base - 10, width: 18, height: 34), cut: 3)
      for i in 0..<6 {
        let turn = (CGFloat(i) + position * 1.5).truncatingRemainder(dividingBy: 6) / 6
        fill(.black, x + 3, (base + 7 - cos(turn * .pi) * 13).rounded(), 12, 1)
      }
    }
  }

  private func draw(_ rows: [String], x: CGFloat, y: CGFloat, _ color: NSColor) {
    for (j, row) in rows.enumerated() { for (i, dot) in row.enumerated() where dot == "#" { fill(color, x + CGFloat(i), y + CGFloat(j), 1, 1) } }
  }

  // MARK: Pictures

  private func print(_ clip: Clip, in area: NSRect) -> NSRect? {
    guard clip.kind == .image, let size = thumb(clip)?.size, size.width > 0, size.height > 0 else { return nil }
    let scale = min((area.height - 4) / size.height, area.width * 0.6 / size.width)
    return NSRect(x: area.minX, y: area.minY + 3, width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
  }

  /// The front card's picture, in black and white dots half a point wide. Hidden while a card is moving.
  private func showPhoto() {
    guard position == CGFloat(target), clips.indices.contains(target), let image = thumb(clips[target]),
          let place = print(clips[target], in: body(frame(depth: 0))) else { return photo.isHidden = true }
    if photoID != clips[target].id || photo.bounds.size != place.size {
      photo.contents = Pixels.dither(image, columns: Int(place.width) * 2, rows: Int(place.height) * 2)
      photoID = clips[target].id
    }
    photo.frame = place
    photo.isHidden = false
  }

  // MARK: Mouse

  override func mouseDown(with event: NSEvent) {
    let point = convert(event.locationInWindow, from: nil)
    if point.y < Self.titleBar {
      if point.x < 24 { onClose() } else { window?.performDrag(with: event) }
      return
    }
    guard let row = (target..<max(clips.count, target)).prefix(40).first(where: {
      let card = frame(depth: CGFloat($0 - target))
      return card.minY >= Self.top + 5 && card.contains(point)
    }) else { return }
    if event.clickCount == 2 { onUse() } else if row != target { onPick(row) }
  }

  override func scrollWheel(with event: NSEvent) {
    if event.phase == .began { scrolled = 0 }
    scrolled -= event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 1 : 26)
    let cards = Int(scrolled / 26)
    guard cards != 0 else { return }
    scrolled -= CGFloat(cards) * 26
    onSpin(cards)
  }
}

/// Small one-bit pictures.
enum Pixels {
  static let pin = ["..#####..", "...###...", "...###...", "...###...", "..#####..", ".#######.", "....#....", "....#....", "....#....", "....#...."]
  static let lock = ["..#####..", ".##...##.", ".##...##.", ".##...##.", "#########", "####.####", "####.####", "#########", "#########"]
  static let menuBar = [
    "................", "...##########...", "...#........#...", ".##############.", ".#............#.", "################", "################",
    "#..............#", "#.##########...#", "#..............#", "#.#######......#", "#..##......##..#", "####.######.####", "...##......##...",
  ]

  static func image(_ rows: [String]) -> NSImage {
    let image = NSImage(size: NSSize(width: rows[0].count, height: rows.count), flipped: true) { _ in
      NSColor.black.setFill()
      for (y, row) in rows.enumerated() { for (x, dot) in row.enumerated() where dot == "#" { NSRect(x: x, y: y, width: 1, height: 1).fill() } }
      return true
    }
    image.isTemplate = true
    return image
  }

  private static var gaps: [NSFont: [unichar: CGFloat]] = [:]

  /// Rounds every letter's width to whole pixels, as bitmap fonts had. Otherwise the gaps between letters look uneven.
  static func snap(_ text: NSAttributedString) -> NSAttributedString {
    let out = NSMutableAttributedString(attributedString: text), string = text.string as NSString
    out.addAttribute(.ligature, value: 0, range: NSRange(location: 0, length: string.length))
    text.enumerateAttribute(.font, in: NSRange(location: 0, length: string.length)) { value, range, _ in
      guard let font = value as? NSFont else { return }
      for i in range.location..<NSMaxRange(range) {
        let letter = string.character(at: i)
        let gap = gaps[font]?[letter] ?? {
          var letter = letter, glyph = CGGlyph(), size = CGSize.zero
          guard CTFontGetGlyphsForCharacters(font, &letter, &glyph, 1) else { return 0 }
          CTFontGetAdvancesForGlyphs(font, .horizontal, &glyph, &size, 1)
          return size.width.rounded() - size.width + (letter == 45 ? 1 : 0)  // keeps "--" from joining into one dash
        }()
        gaps[font, default: [:]][letter] = gap
        out.addAttribute(.kern, value: gap, range: NSRange(location: i, length: 1))
      }
    }
    return out
  }

  /// Bill Atkinson's dithering, from the first Mac's picture tools: each pixel passes on three quarters of its error.
  static func dither(_ image: NSImage, columns: Int, rows: Int) -> CGImage? {
    guard columns > 0, rows > 0, let source = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
          let context = CGContext(data: nil, width: columns, height: rows, bitsPerComponent: 8, bytesPerRow: columns, space: CGColorSpaceCreateDeviceGray(),
                                  bitmapInfo: CGImageAlphaInfo.none.rawValue), let data = context.data else { return nil }
    let area = CGRect(x: 0, y: 0, width: columns, height: rows)
    context.setFillColor(gray: 1, alpha: 1)
    context.fill(area)
    context.interpolationQuality = .high
    context.draw(source, in: area)
    let pixels = data.assumingMemoryBound(to: UInt8.self)
    var level = (0..<columns * rows).map { Int(pixels[$0]) }
    for y in 0..<rows {
      for x in 0..<columns {
        let i = y * columns + x, on = level[i] > 127, share = (level[i] - (on ? 255 : 0)) / 8
        pixels[i] = on ? 255 : 0
        for (dx, dy) in [(1, 0), (2, 0), (-1, 1), (0, 1), (1, 1), (0, 2)] where x + dx >= 0 && x + dx < columns && y + dy < rows {
          level[i + dy * columns + dx] += share
        }
      }
    }
    return context.makeImage()
  }
}

/// Types into the search field with the same hard pixels.
final class PixelEditor: NSTextView {
  override func draw(_ dirty: NSRect) {
    NSGraphicsContext.current?.shouldAntialias = false
    super.draw(dirty)
  }
}
