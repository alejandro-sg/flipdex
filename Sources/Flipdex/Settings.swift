import AppKit
import ClipCore
import ServiceManagement
import UniformTypeIdentifiers

/// Built when opened and released when closed, so it costs nothing the rest of the time.
final class SettingsWindow: NSWindow {
  private let store: Store
  private let app: App
  private let work = DispatchQueue(label: "trim", qos: .userInitiated)
  private let diskUse = NSTextField(labelWithString: "")

  init(store: Store, app: App) {
    self.store = store
    self.app = app
    super.init(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: true)
    isReleasedWhenClosed = false
    toolbarStyle = .preference
    let tabs = NSTabViewController()
    tabs.tabStyle = .toolbar
    for (title, symbol, view) in [
      ("General", "gearshape", general()), ("Appearance", "macwindow", appearance()), ("Storage", "internaldrive", storage()),
      ("Privacy", "hand.raised", privacy()), ("AI", "sparkles", ai()),
    ] {
      let page = NSViewController()
      page.view = view
      page.title = title
      page.preferredContentSize = view.fittingSize
      let item = NSTabViewItem(viewController: page)
      item.label = title
      item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
      tabs.addTabViewItem(item)
    }
    contentViewController = tabs
    center()
  }

  func show(tab: Int) { (contentViewController as? NSTabViewController)?.selectedTabViewItemIndex = tab }

  // MARK: Panes

  private func general() -> NSView {
    let recorder = Recorder()
    recorder.onListen = { [app] in app.suspendShortcut($0) }
    recorder.onRecord = { [app] in app.setShortcut($0) }
    let trusted = AXIsProcessTrusted()
    let access = NSStackView(views: [NSTextField(labelWithString: trusted ? "Allowed" : "Not allowed yet")])
    if !trusted {
      access.addArrangedSubview(Push("Open System Settings…") {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
      })
    }
    weak var login: Check?
    let loginCheck = Check("Open at login", SMAppService.mainApp.status == .enabled) { on in
      do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } } catch {
        login?.state = SMAppService.mainApp.status == .enabled ? .on : .off
        NSAlert(error: error).runModal()
      }
    }
    login = loginCheck
    return form([
      ("Startup:", [loginCheck]),
      ("Open history:", [recorder, note("Click, then press the keys you want.")]),
      ("Return key:", [
        Choice([("Pastes into the app you're using", true), ("Only copies", false)], Prefs.pasteOnReturn, label: "Return key") {
          Prefs.pasteOnReturn = $0
        },
        Check("Remove formatting", Prefs.plainByDefault) { Prefs.plainByDefault = $0 },
        note("Hold ⇧ to do the opposite with formatting, or ⌘ to do the opposite with pasting."),
      ]),
      ("Accessibility:", [access, note("macOS requires this permission to paste for you. Copying works without it.")]),
    ])
  }

  private func appearance() -> NSView {
    form([
      ("Theme:", [Choice([("Classic card file", Prefs.Theme.classic.rawValue), ("Plain list", Prefs.Theme.plain.rawValue)], Prefs.theme, label: "Theme") {
        Prefs.theme = $0
      }]),
      ("Show popup:", [
        Choice([("In the center of the screen", Prefs.Position.center.rawValue), ("At the pointer", Prefs.Position.cursor.rawValue),
                ("Under the menu bar icon", Prefs.Position.menuBar.rawValue), ("Where I left it", Prefs.Position.last.rawValue)],
               Prefs.position, label: "Popup position") { Prefs.position = $0 },
        note("Drag the popup's edges to resize it. It remembers its size."),
      ]),
      ("Pinned clips:", [Choice([("At the top", false), ("At the bottom", true)], store.pinsAtBottom, label: "Pinned clips") { [store] in
        store.pinsAtBottom = $0
      }]),
      ("Show:", [
        Check("Key hints in the popup", Prefs.showHints) { Prefs.showHints = $0 },
        Check("Menu bar icon", Prefs.showMenuIcon) { Prefs.showMenuIcon = $0 },
        note("With the icon hidden, press ⌘, in the popup to get back here."),
      ]),
    ])
  }

  private func storage() -> NSView {
    func kind(_ title: String, _ kind: Kind) -> Check {
      Check(title, !Prefs.ignoredKinds.contains(kind.rawValue)) { on in
        Prefs.ignoredKinds = Prefs.ignoredKinds.filter { $0 != kind.rawValue } + (on ? [] : [kind.rawValue])
      }
    }
    updateDiskUse()
    return form([
      ("Record:", [kind("Text", .text), kind("Images", .image), kind("Files", .file)]),
      ("Keep up to:", [
        Choice([100, 200, 500, 1000, 5000, 10000].map { ("\($0.formatted()) clips", $0) }, store.maxClips, label: "Number of clips") { [weak self] in
          self?.store.maxClips = $0; self?.trim()
        },
        Choice([(100, "100 MB"), (500, "500 MB"), (1000, "1 GB"), (5000, "5 GB")].map { ($1, $0) }, store.maxMegabytes, label: "Disk space") { [weak self] in
          self?.store.maxMegabytes = $0; self?.trim()
        },
      ]),
      ("Delete after:", [
        Choice([("Never", 0), ("1 day", 1), ("1 week", 7), ("1 month", 30), ("1 year", 365)], store.maxAgeDays, label: "Delete after") { [weak self] in
          self?.store.maxAgeDays = $0; self?.trim()
        },
        note("Limits apply right away and never remove pinned clips."),
      ]),
      ("Sort by:", [Choice([("Last copied", .lastCopied), ("First copied", .firstCopied), ("Most copied", .mostCopied)],
                           store.order, label: "Sort by") { [store] (order: Store.Order) in store.order = order }]),
      ("Clearing:", [
        Check("Clear history when quitting", Prefs.clearOnQuit) { Prefs.clearOnQuit = $0 },
        Check("Also clear what's on the clipboard now", Prefs.clearPasteboardToo) { Prefs.clearPasteboardToo = $0 },
      ]),
      ("On disk:", [diskUse, Push("Clear History…") { [weak self] in self?.app.clear(); self?.updateDiskUse() }]),
    ])
  }

  private func privacy() -> NSView {
    let appName = { (id: String) in
      NSWorkspace.shared.urlForApplication(withBundleIdentifier: id).map { $0.deletingPathExtension().lastPathComponent } ?? id
    }
    return form([
      ("Passwords and keys:", [
        Choice([("Never save", 0), ("Delete after 1 minute", 1), ("Delete after 10 minutes", 10), ("Delete after 1 hour", 60),
                ("Keep like other clips", -1)], store.secretMinutes, label: "Passwords and keys") { [weak self] in
          self?.store.secretMinutes = $0
          if $0 >= 0 { self?.trim() }
        },
        note("Catches common formats only. They are always masked in the list and hidden from AI agents."),
      ]),
      ("Apps:", [
        Choice([("Record all apps except these", false), ("Record only these apps", true)], Prefs.onlyListed, label: "App rule") {
          Prefs.onlyListed = $0
        },
        ListEditor(Prefs.listedApps, label: "Listed apps", show: appName, add: Self.pickApp) { Prefs.listedApps = $0 },
        note("Goes by the app in front when you copy."),
      ]),
      ("Skip text matching:", [
        ListEditor(Prefs.ignoredPatterns, label: "Patterns to skip", show: { $0 }, add: Self.askPattern) { Prefs.ignoredPatterns = $0 },
        note("Regular expressions. For example, ^\\d{6}$ skips six-digit codes."),
      ]),
    ])
  }

  private func ai() -> NSView {
    let path = Bundle.main.executablePath ?? ""
    return form([
      ("AI agents:", [
        Check("Let AI agents read history", store.agentAccess) { [store] in store.agentAccess = $0 },
        note("Agents can search and read clips, but never change them. What an agent reads goes to its AI provider."),
      ]),
      ("Connect an agent:", [
        Push("Copy MCP Configuration") { [app] in
          let config = ["mcpServers": ["flipdex": ["command": path, "args": ["mcp"]] as [String: Any]]]
          let json = try? JSONSerialization.data(withJSONObject: config, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
          app.copy(String(decoding: json ?? Data(), as: UTF8.self))
        },
        note("Paste it into your agent's MCP settings."),
      ]),
      ("Images:", [
        Check("Find text in copied images", store.readsImages) { [store] in store.readsImages = $0 },
        note("Makes screenshots searchable. Runs on this Mac."),
      ]),
    ])
  }

  // MARK: Pieces

  private func form(_ rows: [(String, [NSView])]) -> NSView {
    let grid = NSGridView(numberOfColumns: 2, rows: 0)
    grid.rowSpacing = 16
    grid.columnSpacing = 10
    for (title, views) in rows {
      let stack = NSStackView(views: views)
      stack.orientation = .vertical
      stack.alignment = .leading
      stack.spacing = 6
      grid.addRow(with: [NSTextField(labelWithString: title), stack]).rowAlignment = .firstBaseline
    }
    grid.column(at: 0).xPlacement = .trailing
    grid.column(at: 0).width = 140
    grid.column(at: 1).width = 330
    let page = NSView()
    grid.translatesAutoresizingMaskIntoConstraints = false
    page.addSubview(grid)
    NSLayoutConstraint.activate([
      grid.topAnchor.constraint(equalTo: page.topAnchor, constant: 22), grid.bottomAnchor.constraint(equalTo: page.bottomAnchor, constant: -22),
      grid.leadingAnchor.constraint(equalTo: page.leadingAnchor, constant: 20),
      grid.trailingAnchor.constraint(equalTo: page.trailingAnchor, constant: -20),
    ])
    return page
  }

  private func note(_ text: String) -> NSTextField {
    let label = NSTextField(wrappingLabelWithString: text)
    label.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
    label.textColor = .secondaryLabelColor
    label.isSelectable = false
    label.preferredMaxLayoutWidth = 320
    return label
  }

  private func trim() {
    work.async { [weak self, store] in
      do { try store.trim() } catch { NSLog("Flipdex: could not trim history: \(error)") }
      DispatchQueue.main.async { self?.updateDiskUse() }
    }
  }

  private func updateDiskUse() { diskUse.stringValue = store.bytesOnDisk.formatted(.byteCount(style: .file)) }

  private static func pickApp() -> String? {
    let picker = NSOpenPanel()
    picker.directoryURL = URL(fileURLWithPath: "/Applications")
    picker.allowedContentTypes = [.application]
    picker.prompt = "Add"
    guard picker.runModal() == .OK, let url = picker.url else { return nil }
    return Bundle(url: url)?.bundleIdentifier
  }

  private static func askPattern() -> String? {
    let alert = NSAlert(), field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
    alert.messageText = "Skip text matching"
    alert.informativeText = "Enter a regular expression."
    alert.accessoryView = field
    alert.addButton(withTitle: "Add")
    alert.addButton(withTitle: "Cancel")
    alert.window.initialFirstResponder = field
    while alert.runModal() == .alertFirstButtonReturn, !field.stringValue.isEmpty {
      do { _ = try NSRegularExpression(pattern: field.stringValue); return field.stringValue } catch {
        alert.informativeText = "That isn't a valid regular expression. Check brackets and backslashes."
      }
    }
    return nil
  }
}
