import AppKit
import ClipCore

final class App: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
  private var store: Store!
  private var monitor: Monitor!
  private var panel: Panel!
  private var hotKey: HotKey?
  private var status: NSStatusItem!
  private var settings: SettingsWindow?

  func applicationDidFinishLaunching(_ notification: Notification) {
    if let other = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "-")
      .first(where: { $0 != .current }) {
      other.activate()
      exit(0)  // two copies would record everything twice
    }
    guard let store = openStore() else { exit(1) }
    self.store = store
    let pasteboard = ProcessInfo.processInfo.environment["CLIPBOARD_PASTEBOARD"]
      .map { NSPasteboard(name: .init($0)) } ?? .general
    monitor = Monitor(store: store, pasteboard: pasteboard)
    panel = Panel(store: store, monitor: monitor)
    panel.openSettings = { [weak self] in self?.showSettings() }
    panel.menuBarIcon = { [weak self] in
      guard let button = self?.status.button, self?.status.isVisible == true else { return nil }
      return button.window?.convertToScreen(button.convert(button.bounds, to: nil))
    }
    monitor.onChange = { [weak panel] in panel?.refresh() }

    status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    status.menu = NSMenu()
    status.menu?.delegate = self
    NSApp.mainMenu = Self.mainMenu()
    Prefs.onChange = { [weak self] in self?.apply() }
    suspendShortcut(false)
    apply()
    panel.warmUp()
    #if DEV
    runDevHooks(store: store, panel: panel, app: self)
    #endif
  }

  /// Opening the app while it runs shows the popup, so it never looks like nothing happened.
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
    if let settings { settings.makeKeyAndOrderFront(nil) } else if !panel.isVisible { panel.open() }
    return false
  }

  func applicationWillTerminate(_ notification: Notification) {
    if Prefs.clearOnQuit { clearNow() }
  }

  private func openStore() -> Store? {
    do { return try Store() } catch {
      let alert = NSAlert()
      alert.messageText = "Flipdex can't open its history"
      alert.informativeText = "\((error as? Store.Failure)?.message ?? error.localizedDescription)\n\n"
        + "You can start with an empty history. The old file is kept in \(Store.directory.path)."
      alert.addButton(withTitle: "Start Empty")
      alert.addButton(withTitle: "Quit")
      NSApp.activate()
      guard alert.runModal() == .alertFirstButtonReturn else { return nil }
      do { try Store.setAside(); return try Store() } catch { NSAlert(error: error).runModal(); return nil }
    }
  }

  private func apply() {
    status.isVisible = Prefs.showMenuIcon
    status.button?.image = Pixels.image(Pixels.menuBar)
    status.button?.appearsDisabled = monitor.paused
    status.button?.setAccessibilityLabel(monitor.paused ? "Flipdex, paused" : "Flipdex")
    monitor.rules = Prefs.rules
    panel.applyPrefs()
  }

  // MARK: Shortcut

  func suspendShortcut(_ suspended: Bool) {
    hotKey = nil  // release the old one before registering again
    if !suspended { hotKey = HotKey(.saved) { [weak panel] in panel?.toggle() } }
  }

  func setShortcut(_ shortcut: Shortcut) -> Bool {
    guard HotKey(shortcut, action: {}) != nil else { return false }
    Shortcut.saved = shortcut
    return true
  }

  // MARK: Menus

  // Built when opened, so checkmarks are always current.
  func menuNeedsUpdate(_ menu: NSMenu) {
    menu.removeAllItems()
    func add(_ title: String, _ action: Selector, on: Bool = false, key: String = "") {
      let item = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
      item.target = self
      item.state = on ? .on : .off
    }
    add(hotKey == nil ? "Show History" : "Show History  \(Shortcut.saved.label)", #selector(show))
    menu.addItem(.separator())
    add("Pause Recording", #selector(togglePause), on: monitor.paused)
    add("Ignore Next Copy", #selector(toggleIgnoreNext), on: monitor.ignoresNext)
    add("Let AI Agents Read History", #selector(toggleAgents), on: store.agentAccess)
    menu.addItem(.separator())
    add("Clear History…", #selector(clear))
    add("Settings…", #selector(showSettings), key: ",")
    add("Quit", #selector(quit), key: "q")
  }

  /// Never seen, but it makes ⌘C, ⌘V, ⌘W and the rest work in the settings window.
  private static func mainMenu() -> NSMenu {
    let main = NSMenu()
    func submenu(_ title: String, _ items: [(String, Selector, String)]) {
      let menu = NSMenu(title: title)
      for item in items { menu.addItem(withTitle: item.0, action: item.1, keyEquivalent: item.2) }
      main.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = menu
    }
    submenu("Flipdex", [("Settings…", #selector(showSettings), ","), ("Quit", #selector(NSApplication.terminate(_:)), "q")])
    submenu("Edit", [("Undo", Selector(("undo:")), "z"), ("Cut", #selector(NSText.cut(_:)), "x"), ("Copy", #selector(NSText.copy(_:)), "c"),
                     ("Paste", #selector(NSText.paste(_:)), "v"), ("Select All", #selector(NSText.selectAll(_:)), "a")])
    submenu("Window", [("Close", #selector(NSWindow.performClose(_:)), "w")])
    return main
  }

  // Let the menu finish closing first, or it takes key focus back from the panel.
  @objc private func show() { DispatchQueue.main.async { self.panel.open() } }
  @objc private func togglePause() { monitor.paused.toggle(); apply() }
  @objc private func toggleIgnoreNext() { monitor.ignoresNext.toggle() }
  @objc private func toggleAgents() { store.agentAccess.toggle() }
  @objc private func quit() { NSApp.terminate(nil) }

  @objc func showSettings() {
    if settings == nil {
      settings = SettingsWindow(store: store, app: self)
      settings?.delegate = self
    }
    if NSApp.isHidden { NSApp.unhideWithoutActivation() }
    NSApp.activate(ignoringOtherApps: true)
    settings?.makeKeyAndOrderFront(nil)
  }

  func windowWillClose(_ notification: Notification) {
    suspendShortcut(false)  // in case it closed while recording a shortcut
    DispatchQueue.main.async {
      self.settings = nil
      NSApp.hide(nil)  // back to the app you came from
    }
  }

  func copy(_ text: String) { monitor.copy(text) }

  @objc func clear() {
    let alert = NSAlert()
    alert.messageText = "Clear clipboard history?"
    alert.informativeText = "This deletes every clip except pinned ones. It can't be undone."
    alert.addButton(withTitle: "Clear History").hasDestructiveAction = true
    alert.addButton(withTitle: "Cancel")
    NSApp.activate(ignoringOtherApps: true)
    if alert.runModal() == .alertFirstButtonReturn { clearNow() }
  }

  private func clearNow() {
    do { try store.clearUnpinned() } catch { NSAlert(error: error).runModal() }
    if Prefs.clearPasteboardToo { monitor.clearPasteboard() }
  }
}
