import AppKit
import Carbon.HIToolbox
import ClipCore

/// The popup. Built once, then shown and hidden. It takes typing without activating the app,
/// so the app you were in stays active and receives the paste.
final class Panel: NSPanel, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate, NSWindowDelegate {
  var openSettings: () -> Void = {}
  var menuBarIcon: () -> NSRect? = { nil }

  private let store: Store
  private let monitor: Monitor
  private let search = NSTextField()
  private let table = NSTableView()
  private let info = NSTextField(labelWithString: "")
  private let keys = NSTextField(labelWithString: "")
  private let empty = NSTextField(labelWithString: "")
  private let thumbs = NSCache<NSNumber, NSImage>()
  private var theme: Prefs.Theme?
  private(set) var deck: Deck?  // nil in the plain theme, which uses the table

  private var clips: [Clip] = []
  private var marked: [Int64] = []
  private var expandedRow = -1

  private lazy var editor: PixelEditor = {
    let editor = PixelEditor(usingTextLayoutManager: false)
    editor.isFieldEditor = true
    editor.insertionPointColor = .black
    return editor
  }()

  private static let glassStyle: NSWindow.StyleMask = [.nonactivatingPanel, .titled, .resizable, .fullSizeContentView]
  private static let defaultSize = NSSize(width: 580, height: 440)

  init(store: Store, monitor: Monitor) {
    self.store = store
    self.monitor = monitor
    super.init(contentRect: NSRect(origin: .zero, size: Self.defaultSize),
               styleMask: Self.glassStyle, backing: .buffered, defer: false)
    titleVisibility = .hidden
    titlebarAppearsTransparent = true
    title = "Flipdex"
    level = .statusBar
    collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .transient]
    hidesOnDeactivate = false
    isMovableByWindowBackground = true
    animationBehavior = .none
    backgroundColor = .clear
    delegate = self
    thumbs.countLimit = 40
    minSize = NSSize(width: 460, height: 260)
    setUpTable()
    applyPrefs()
    if let saved = Prefs.frame { setFrame(saved, display: false) }
  }

  func applyPrefs() {
    let wanted = Prefs.Theme(rawValue: Prefs.theme) ?? .classic
    if wanted != theme {
      theme = wanted
      buildViews(classic: wanted == .classic)
    }
    updateFooter()
  }

  override var canBecomeKey: Bool { true }

  private func setUpTable() {
    search.isBordered = false
    search.drawsBackground = false
    search.focusRingType = .none
    search.delegate = self
    search.setAccessibilityLabel("Search history")

    table.addTableColumn(NSTableColumn(identifier: .init("clip")))
    table.headerView = nil
    table.style = .plain
    table.backgroundColor = .clear
    table.selectionHighlightStyle = .none
    table.intercellSpacing = .zero
    table.refusesFirstResponder = true
    table.dataSource = self
    table.delegate = self
    table.target = self
    table.doubleAction = #selector(doubleClicked)
    table.setAccessibilityLabel("Clips")
  }

  private func buildViews(classic: Bool) {
    let size = contentView?.frame.size ?? Self.defaultSize
    // The classic theme draws its own square window.
    styleMask = classic ? [.nonactivatingPanel, .borderless, .resizable] : Self.glassStyle
    // Changing the style brings these back. Esc or a click elsewhere closes the popup, so it needs none.
    for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
      standardWindowButton(button)?.isHidden = true
    }
    hasShadow = !classic
    search.font = classic ? Deck.geneva : .systemFont(ofSize: 18)
    search.textColor = classic ? .black : .labelColor
    search.appearance = classic ? NSAppearance(named: .aqua) : nil  // black on white in dark mode too
    search.placeholderString = classic ? nil : "Search clips, apps and text in images"
    if classic {
      let deck = Deck(frame: NSRect(origin: .zero, size: size))
      deck.thumb = { [weak self] in self?.thumb($0.id) }
      deck.onPick = { [weak self] in self?.select($0) }
      deck.onSpin = { [weak self] in self?.move($0) }
      deck.onUse = { [weak self] in self?.use(.usual) }
      deck.onClose = { [weak self] in self?.close() }
      contentView = deck
      search.frame = NSRect(x: Deck.searchLeft, y: 27, width: size.width - Deck.searchLeft - 20, height: 17)
      search.autoresizingMask = [.width, .maxYMargin]
      deck.addSubview(search)
      self.deck = deck
      return
    }
    deck = nil
    let back = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
    back.material = .popover
    back.state = .active
    contentView = back
    search.frame = NSRect(x: 18, y: size.height - 40, width: size.width - 36, height: 26)
    search.autoresizingMask = [.width, .minYMargin]
    for label in [info, keys] {
      label.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
      label.textColor = .secondaryLabelColor
      label.lineBreakMode = .byTruncatingTail
    }
    info.translatesAutoresizingMaskIntoConstraints = false
    keys.translatesAutoresizingMaskIntoConstraints = false
    keys.alignment = .right
    keys.setContentCompressionResistancePriority(.required, for: .horizontal)
    info.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    [search, info, keys].forEach(back.addSubview)
    NSLayoutConstraint.activate([
      info.leadingAnchor.constraint(equalTo: back.leadingAnchor, constant: 18),
      info.bottomAnchor.constraint(equalTo: back.bottomAnchor, constant: -8),
      keys.trailingAnchor.constraint(equalTo: back.trailingAnchor, constant: -18),
      keys.bottomAnchor.constraint(equalTo: back.bottomAnchor, constant: -8),
      info.trailingAnchor.constraint(lessThanOrEqualTo: keys.leadingAnchor, constant: -12),
    ])
    addTable(to: back)
  }

  func windowWillReturnFieldEditor(_ sender: NSWindow, to client: Any?) -> Any? { deck == nil ? nil : editor }

  private func addTable(to back: NSView) {
    let width = back.bounds.width, height = back.bounds.height
    let scroll = NSScrollView(frame: NSRect(x: 0, y: 32, width: width, height: height - 32 - 54))
    scroll.documentView = table
    scroll.drawsBackground = false
    scroll.hasVerticalScroller = true
    scroll.scrollerStyle = .overlay
    scroll.automaticallyAdjustsContentInsets = false
    table.sizeLastColumnToFit()

    for y in [32, height - 54] {
      let line = NSBox(frame: NSRect(x: 0, y: y, width: width, height: 1))
      line.boxType = .separator
      line.autoresizingMask = y == 32 ? [.width] : [.width, .minYMargin]
      back.addSubview(line)
    }
    empty.frame = NSRect(x: 0, y: height / 2 - 10, width: width, height: 20)
    empty.alignment = .center
    empty.textColor = .secondaryLabelColor
    scroll.autoresizingMask = [.width, .height]
    empty.autoresizingMask = [.width, .minYMargin, .maxYMargin]
    [scroll, empty].forEach(back.addSubview)
  }

  // MARK: Showing

  /// Draws once while invisible, so the first real opening is as fast as the rest.
  func warmUp() {
    alphaValue = 0
    load(select: 0)
    orderFrontRegardless()
    displayIfNeeded()
    close()
    alphaValue = 1
  }

  func toggle() { isVisible ? close() : open() }

  func open() {
    if NSApp.isHidden { NSApp.unhideWithoutActivation() }
    search.stringValue = ""
    marked = []
    try? store.expire()
    load(select: 0)
    place()
    makeKeyAndOrderFront(nil)
    makeFirstResponder(search)
  }

  private func place() {
    let pointer = NSEvent.mouseLocation
    let centered = { (area: NSRect) in
      NSPoint(x: area.midX - self.frame.width / 2, y: area.minY + (area.height - self.frame.height) * 0.62)
    }
    var target = pointer  // picks the screen
    var origin: NSPoint?
    switch Prefs.Position(rawValue: Prefs.position) ?? .center {
    case .center: break
    case .cursor: origin = NSPoint(x: pointer.x, y: pointer.y - frame.height)
    case .menuBar:
      if let icon = menuBarIcon() {
        target = NSPoint(x: icon.midX, y: icon.midY)
        origin = NSPoint(x: icon.midX - frame.width / 2, y: icon.minY - frame.height - 6)
      }
    case .last:
      if let saved = Prefs.frame {
        target = NSPoint(x: saved.midX, y: saved.midY)
        origin = saved.origin
      }
    }
    // A saved spot can be on a display that is no longer connected.
    guard let area = (NSScreen.screens.first { $0.frame.contains(target) } ?? NSScreen.main)?.visibleFrame else { return }
    let size = NSSize(width: min(frame.width, area.width), height: min(frame.height, area.height))
    if size != frame.size { setContentSize(size) }
    let point = origin ?? centered(area)
    setFrameOrigin(NSPoint(x: min(max(point.x, area.minX), area.maxX - frame.width),
                           y: min(max(point.y, area.minY), area.maxY - frame.height)))
  }

  func windowDidEndLiveResize(_ notification: Notification) { if expandedRow >= 0 { select(expandedRow) } }

  override func close() {
    if isVisible, alphaValue == 1 { Prefs.frame = frame }
    orderOut(nil)
    clips = []
    expandedRow = -1
    table.reloadData()
    deck?.empty()
    thumbs.removeAllObjects()
    // Opened from Finder or a terminal, the app is active. Hand focus back so a paste lands there.
    let hasWindow = NSApp.windows.contains { $0 !== self && $0.isVisible && $0.canBecomeMain }
    if NSApp.isActive, !hasWindow { NSApp.hide(nil) }
  }

  func windowDidResignKey(_ notification: Notification) { close() }

  /// Something new was copied while the popup is open.
  func refresh() {
    guard isVisible else { return }
    let id = current?.id
    load(select: 0)
    if let row = clips.firstIndex(where: { $0.id == id }) { select(row) }
  }

  private func load(select row: Int) {
    clips = (try? store.clips(matching: search.stringValue)) ?? []
    empty.isHidden = !clips.isEmpty
    empty.stringValue = search.stringValue.isEmpty ? "Copy something and it shows up here." : "No clips match."
    expandedRow = clips.isEmpty ? -1 : min(max(row, 0), clips.count - 1)
    table.reloadData()
    select(expandedRow, jump: true)
  }

  private var words: [String] { search.stringValue.split(whereSeparator: \.isWhitespace).map(String.init) }

  private func updateDeck(jump: Bool) {
    deck?.show(clips, row: expandedRow, marked: marked, words: words, searching: !search.stringValue.isEmpty, message: empty.stringValue, jump: jump)
  }

  // MARK: Table

  func numberOfRows(in tableView: NSTableView) -> Int { deck == nil ? clips.count : 0 }

  func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
    row == expandedRow ? Row.expandedHeight(clips[row], width: tableView.bounds.width) : Row.height
  }

  func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
    let id = NSUserInterfaceItemIdentifier("row")
    let view = tableView.makeView(withIdentifier: id, owner: nil) as? Row ?? Row()
    view.identifier = id
    configure(view, row)
    return view
  }

  private func configure(_ view: Row, _ row: Int) {
    let clip = clips[row]
    view.show(clip, thumb: clip.kind == .image ? thumb(clip.id) : nil, expanded: row == expandedRow,
              mark: marked.firstIndex(of: clip.id).map { $0 + 1 },
              words: words)
  }

  private func thumb(_ id: Int64) -> NSImage? {
    if let image = thumbs.object(forKey: id as NSNumber) { return image }
    guard let image = (try? store.thumb(id)).flatMap({ $0 }).flatMap(NSImage.init(data:)) else { return nil }
    thumbs.setObject(image, forKey: id as NSNumber)
    return image
  }

  func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
    if row != expandedRow { select(row) }
    return false  // selection is ours: the expanded row
  }

  private var current: Clip? { clips.indices.contains(expandedRow) ? clips[expandedRow] : nil }
  private var targets: [Clip] {
    marked.isEmpty ? [current].compactMap { $0 } : marked.compactMap { id in clips.first { $0.id == id } }
  }

  private func select(_ row: Int, jump: Bool = false) {
    let old = expandedRow
    expandedRow = clips.indices.contains(row) ? row : -1
    if deck != nil {
      updateDeck(jump: jump)
    } else {
      let changed = IndexSet([old, expandedRow].filter { clips.indices.contains($0) })
      NSAnimationContext.runAnimationGroup {
        $0.duration = 0
        table.noteHeightOfRows(withIndexesChanged: changed)
      }
      redrawVisible()
      if expandedRow >= 0 { table.scrollRowToVisible(expandedRow) }
    }
    updateFooter()
    if let clip = current {
      NSAccessibility.post(element: self, notification: .announcementRequested, userInfo: [
        .announcement: String(clip.preview.prefix(120)), .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }
  }

  private func redrawVisible() {
    table.enumerateAvailableRowViews { rowView, row in
      if self.clips.indices.contains(row), let view = rowView.view(atColumn: 0) as? Row { self.configure(view, row) }
    }
  }

  private func updateFooter() {
    let chosen = targets
    let count = marked.isEmpty ? (chosen.first?.app ?? "") : "\(chosen.count) marked"
    let chars = chosen.reduce(0) { $0 + $1.chars }
    info.stringValue = [count, chars > 0 ? Context.tokens(chars: chars) : ""].filter { !$0.isEmpty }.joined(separator: "  ·  ")
    keys.isHidden = !Prefs.showHints
    let hints = [Prefs.pasteOnReturn ? "↩ paste" : "↩ copy", Prefs.plainByDefault ? "⇧↩ formatted" : "⇧↩ plain",
                 "⌥↩ for AI", "⇥ mark"].joined(separator: "   ")
    keys.stringValue = Prefs.showHints ? hints : ""
    deck?.footer = (info.stringValue, Prefs.showHints ? hints : "")
  }

  // MARK: Keys

  func controlTextDidChange(_ notification: Notification) {
    marked = []
    load(select: 0)
  }

  override func sendEvent(_ event: NSEvent) {
    // Leave keys alone while an input method is composing text.
    let composing = (firstResponder as? NSTextView)?.hasMarkedText() ?? false
    if event.type == .keyDown, !composing, handle(event) { return }
    super.sendEvent(event)
  }

  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    handle(event) || super.performKeyEquivalent(with: event)
  }

  private func handle(_ event: NSEvent) -> Bool {
    let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
    switch (Int(event.keyCode), flags) {
    case (kVK_Escape, _): close()
    case (kVK_DownArrow, []): move(1)
    case (kVK_UpArrow, []): move(-1)
    case (kVK_PageDown, []): move(8)
    case (kVK_PageUp, []): move(-8)
    case (kVK_Tab, []): toggleMark()
    case (kVK_Return, []), (kVK_ANSI_KeypadEnter, []): use(.usual)
    case (kVK_Return, .shift), (kVK_ANSI_KeypadEnter, .shift): use(.alternate)
    case (kVK_Return, .option), (kVK_ANSI_KeypadEnter, .option): use(.context)
    case (kVK_Return, .command), (kVK_ANSI_KeypadEnter, .command): use(.usual, paste: !Prefs.pasteOnReturn)
    case (kVK_Delete, .command): change { try store.delete($0.id) }
    default:
      guard flags == .command, let key = event.charactersIgnoringModifiers?.lowercased() else { return false }
      switch key {
      case ",": close(); openSettings()
      case "p": change { try store.togglePin($0.id) }
      case "c" where search.currentEditor()?.selectedRange.length == 0: use(.usual, paste: false)
      // There is no Edit menu, so route these to the search field.
      case "c": NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: self)
      case "v": NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: self)
      case "x": NSApp.sendAction(#selector(NSText.cut(_:)), to: nil, from: self)
      case "a": NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: self)
      case "1"..."9":
        guard let n = Int(key), n <= clips.count else { return true }
        marked = []
        expandedRow = n - 1
        use(.usual)
      default: return false
      }
    }
    return true
  }

  private func move(_ delta: Int) {
    guard !clips.isEmpty else { return }
    select(min(max(expandedRow + delta, 0), clips.count - 1))
  }

  private func toggleMark() {
    guard let clip = current else { return }
    if let index = marked.firstIndex(of: clip.id) { marked.remove(at: index) } else { marked.append(clip.id) }
    if expandedRow < clips.count - 1 { move(1) } else { select(expandedRow) }
  }

  private func change(_ action: (Clip) throws -> Void) {
    guard let clip = current else { return }
    do { try action(clip) } catch { NSSound.beep() }
    marked.removeAll { $0 == clip.id }
    load(select: expandedRow)
  }

  @objc private func doubleClicked() { if table.clickedRow >= 0 { use(.usual) } }

  // MARK: Using clips

  private enum Form { case usual, alternate, context }

  private func use(_ form: Form, paste: Bool? = nil) {
    let chosen = targets
    guard !chosen.isEmpty else { return }
    do {
      // By default, plainByDefault only strips formatting from text; ⇧↩ on an image always pastes its OCR text.
      let keepsKind = switch (form, chosen.first?.kind) {
      case (.usual, .text): !Prefs.plainByDefault
      case (.usual, _): true
      case (.alternate, .text): Prefs.plainByDefault
      case (.alternate, _), (.context, _): false
      }
      if keepsKind, chosen.count == 1 {
        try monitor.copy(chosen[0])
      } else {
        let texts = try chosen.map { (clip: $0, text: try store.text($0.id)) }.filter { !$0.text.isEmpty }
        guard !texts.isEmpty else { return NSSound.beep() }  // an image with no text in it
        monitor.copy(form == .context ? Context.format(texts) : texts.map(\.text).joined(separator: "\n"))
      }
    } catch { return NSSound.beep() }
    close()
    guard paste ?? Prefs.pasteOnReturn else { return }
    // Give the window server a moment to return key focus to the app underneath.
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { self.monitor.sendPaste() }
  }
}
