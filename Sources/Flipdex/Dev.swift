#if DEV
import AppKit
import ClipCore

/// Built only by scripts/bench.sh, never into the app. Times the popup and saves pictures of it.
func runDevHooks(store: Store, panel: Panel, app: App) {
  let env = ProcessInfo.processInfo.environment
  if env["FLIPDEX_SETTINGS"] != nil {  // open settings for four seconds, then close
    DispatchQueue.main.asyncAfter(deadline: .now() + 1) { app.showSettings() }
    DispatchQueue.main.asyncAfter(deadline: .now() + 5) { NSApp.windows.first { $0 is SettingsWindow }?.performClose(nil) }
  }
  guard env["FLIPDEX_BENCH"] != nil else { return }
  func ms(_ work: () -> Void) -> Double {
    let start = CACurrentMediaTime(); work(); return (CACurrentMediaTime() - start) * 1000
  }
  func key(_ code: UInt16, _ flags: NSEvent.ModifierFlags = []) {
    panel.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                                     windowNumber: panel.windowNumber, context: nil, characters: "",
                                     charactersIgnoringModifiers: "", isARepeat: false, keyCode: code)!)
  }
  func shot(_ out: String, _ name: String) {
    guard let view = panel.contentView?.superview, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
    view.cacheDisplay(in: view.bounds, to: rep)
    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(out)/\(name).png"))
  }
  DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
    var opens: [Double] = []
    for _ in 0..<20 {
      opens.append(ms { panel.open(); panel.displayIfNeeded(); CATransaction.flush() })
      panel.close()
    }
    print(String(format: "open: first %.1f ms, median %.1f ms", opens[0], opens.sorted()[10]))
    print(String(format: "search 1000 clips: %.1f ms", ms { _ = try? store.clips(matching: "deploy zebra") }))
    panel.open()
    key(48); key(125); key(48); key(36, .command)  // mark two, copy without pasting
    let copied = NSPasteboard(name: .init(env["FLIPDEX_PASTEBOARD"]!)).string(forType: .string) ?? ""
    print("copy two marked clips: \(copied.split(separator: "\n").count == 2 && !panel.isVisible ? "ok" : "FAILED")")
    guard let out = env["FLIPDEX_SHOTS"] else { print("done"); fflush(stdout); return }
    for (name, look, theme) in [("classic", NSAppearance.Name.darkAqua, "classic"),
                                ("plain-dark", .darkAqua, "plain"), ("plain-light", .aqua, "plain")] {
      Prefs.theme = theme
      panel.appearance = NSAppearance(named: look)
      panel.open()
      panel.displayIfNeeded()
      shot(out, "\(name)-open")
      key(48); key(125); key(48)
      panel.deck?.hold(at: 0)
      panel.displayIfNeeded()
      shot(out, "\(name)-marked")
      if let deck = panel.deck {
        deck.hold(at: 3.45)
        shot(out, "\(name)-flip")
        print(String(format: "draw one flip frame: %.1f ms", ms { _ = deck.render() }))
      }
      panel.close()
    }
    Prefs.theme = "classic"
    panel.appearance = nil
    app.showSettings()
    if let window = NSApp.windows.compactMap({ $0 as? SettingsWindow }).first {
      for tab in 0..<5 {
        window.show(tab: tab)
        window.displayIfNeeded()
        guard let view = window.contentView?.superview, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(out)/settings-\(tab).png"))
      }
      window.close()
    }
    print("done"); fflush(stdout)
  }
}
#endif
