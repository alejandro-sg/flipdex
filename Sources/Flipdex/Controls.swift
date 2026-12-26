import AppKit

/// Small AppKit controls that read and write one setting each.

final class Check: NSButton {
  private var write: (Bool) -> Void = { _ in }

  convenience init(_ title: String, _ value: Bool, _ write: @escaping (Bool) -> Void) {
    self.init(checkboxWithTitle: title, target: nil, action: #selector(changed))
    target = self
    state = value ? .on : .off
    self.write = write
  }
  @objc private func changed() { write(state == .on) }
}

final class Choice<Value: Equatable>: NSPopUpButton {
  private var options: [(String, Value)] = []
  private var write: (Value) -> Void = { _ in }

  convenience init(_ options: [(String, Value)], _ value: Value, label: String, _ write: @escaping (Value) -> Void) {
    self.init(frame: .zero, pullsDown: false)
    self.options = options
    self.write = write
    addItems(withTitles: options.map(\.0))
    // A value set some other way, such as with `defaults write`, may not be listed.
    if let index = options.firstIndex(where: { $0.1 == value }) { selectItem(at: index) } else { select(nil) }
    target = self
    action = #selector(changed)
    setAccessibilityLabel(label)
  }
  @objc private func changed() { write(options[indexOfSelectedItem].1) }
}

final class Push: NSButton {
  private var run: () -> Void = {}

  convenience init(_ title: String, _ run: @escaping () -> Void) {
    self.init(title: title, target: nil, action: #selector(pushed))
    target = self
    self.run = run
  }
  @objc private func pushed() { run() }
}

/// Click, then press the new shortcut. Esc cancels.
final class Recorder: NSButton {
  /// Returns false if the system refused the shortcut.
  var onRecord: (Shortcut) -> Bool = { _ in true }
  /// Called with true while listening, so the current shortcut can be typed instead of triggering.
  var onListen: (Bool) -> Void = { _ in }
  private var listening = false

  convenience init() {
    self.init(title: Shortcut.saved.label, target: nil, action: #selector(clicked))
    target = self
    widthAnchor.constraint(greaterThanOrEqualToConstant: 130).isActive = true
    setAccessibilityLabel("Shortcut to open history")
  }

  override var acceptsFirstResponder: Bool { true }

  @objc private func clicked() {
    guard !listening else { return stop() }
    listening = true
    title = "Press keys…"
    window?.makeFirstResponder(self)
    onListen(true)
  }

  private func stop() {
    guard listening else { return }
    listening = false
    title = Shortcut.saved.label
    onListen(false)
  }

  override func resignFirstResponder() -> Bool { stop(); return super.resignFirstResponder() }
  override func performKeyEquivalent(with event: NSEvent) -> Bool { listening ? take(event) : super.performKeyEquivalent(with: event) }
  override func keyDown(with event: NSEvent) { if !listening || !take(event) { super.keyDown(with: event) } }

  private func take(_ event: NSEvent) -> Bool {
    let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
    let key = Int(event.keyCode)
    if key == 53, flags.isEmpty { stop(); return true }
    // Without one of these, the shortcut would block ordinary typing.
    guard !flags.isDisjoint(with: [.command, .control, .option]) || Keyboard.isFunctionKey(key),
          onRecord(Shortcut(key: key, flags: flags)) else { NSSound.beep(); return true }
    stop()
    return true
  }
}

/// A short list with add and remove buttons.
final class ListEditor: NSView, NSTableViewDataSource, NSTableViewDelegate {
  private let table = NSTableView()
  private let buttons = NSSegmentedControl(labels: ["+", "−"], trackingMode: .momentary, target: nil, action: nil)
  private var items: [String]
  private let show: (String) -> String
  private let add: () -> String?
  private let write: ([String]) -> Void

  init(_ items: [String], label: String, show: @escaping (String) -> String, add: @escaping () -> String?,
       write: @escaping ([String]) -> Void) {
    self.items = items
    self.show = show
    self.add = add
    self.write = write
    super.init(frame: .zero)
    let scroll = NSScrollView()
    scroll.documentView = table
    scroll.borderType = .bezelBorder
    scroll.hasVerticalScroller = true
    table.addTableColumn(NSTableColumn(identifier: .init("item")))
    table.headerView = nil
    table.dataSource = self
    table.delegate = self
    table.setAccessibilityLabel(label)
    buttons.target = self
    buttons.action = #selector(edit)
    buttons.setToolTip("Add", forSegment: 0)
    buttons.setToolTip("Remove", forSegment: 1)
    buttons.setEnabled(false, forSegment: 1)
    for view in [scroll, buttons] { view.translatesAutoresizingMaskIntoConstraints = false; addSubview(view) }
    NSLayoutConstraint.activate([
      scroll.topAnchor.constraint(equalTo: topAnchor), scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
      scroll.trailingAnchor.constraint(equalTo: trailingAnchor), scroll.heightAnchor.constraint(equalToConstant: 84),
      scroll.widthAnchor.constraint(equalToConstant: 300), buttons.topAnchor.constraint(equalTo: scroll.bottomAnchor, constant: 6),
      buttons.leadingAnchor.constraint(equalTo: leadingAnchor), buttons.bottomAnchor.constraint(equalTo: bottomAnchor),
    ])
  }
  required init?(coder: NSCoder) { nil }

  func numberOfRows(in tableView: NSTableView) -> Int { items.count }
  func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
    let label = NSTextField(labelWithString: show(items[row]))
    label.lineBreakMode = .byTruncatingTail
    return label
  }
  func tableViewSelectionDidChange(_ notification: Notification) { buttons.setEnabled(table.selectedRow >= 0, forSegment: 1) }

  @objc private func edit() {
    if buttons.selectedSegment == 0 {
      guard let item = add(), !items.contains(item) else { return }
      items.append(item)
    } else if table.selectedRow >= 0 {
      items.remove(at: table.selectedRow)
    }
    table.reloadData()
    buttons.setEnabled(false, forSegment: 1)
    write(items)
  }
}
