import AppKit
import ClipCore

/// A setting kept in user defaults.
@propertyWrapper struct Pref<Value> {
  let key: String
  let fallback: Value
  init(wrappedValue: Value, _ key: String) { self.key = key; fallback = wrappedValue }
  var wrappedValue: Value {
    get { Prefs.defaults.object(forKey: key) as? Value ?? fallback }
    nonmutating set { Prefs.defaults.set(newValue, forKey: key); Prefs.onChange() }
  }
}

/// Settings only the app needs. Those shared with helper processes are in Store.
enum Prefs {
  static let defaults = ProcessInfo.processInfo.environment["FLIPDEX_DIR"] == nil
    ? UserDefaults.standard : UserDefaults(suiteName: "io.github.alejandro-sg.flipdex.dev")!
  static var onChange: () -> Void = {}

  enum Theme: String { case classic, plain }
  enum Position: String { case center, cursor, menuBar, last }

  @Pref("shortcutKey") static var shortcutKey = 8  // C
  @Pref("shortcutFlags") static var shortcutFlags = Int(NSEvent.ModifierFlags([.shift, .command]).rawValue)
  @Pref("pasteOnReturn") static var pasteOnReturn = true
  @Pref("plainByDefault") static var plainByDefault = false
  @Pref("theme") static var theme = Theme.classic.rawValue
  @Pref("position") static var position = Position.center.rawValue
  @Pref("showMenuIcon") static var showMenuIcon = true
  @Pref("showHints") static var showHints = true
  @Pref("clearOnQuit") static var clearOnQuit = false
  @Pref("clearPasteboardToo") static var clearPasteboardToo = false
  @Pref("ignoredKinds") static var ignoredKinds: [String] = []
  @Pref("listedApps") static var listedApps: [String] = []
  @Pref("onlyListed") static var onlyListed = false
  @Pref("ignoredPatterns") static var ignoredPatterns: [String] = []
  // Where the popup was left. Saved quietly, since nothing needs to react.
  static var frame: NSRect? {
    get { defaults.string(forKey: "frame").map(NSRectFromString) }
    set { defaults.set(newValue.map(NSStringFromRect), forKey: "frame") }
  }

  static var rules: Rules {
    Rules(kinds: Set([Kind.text, .image, .file].filter { !ignoredKinds.contains($0.rawValue) }),
          apps: Set(listedApps), onlyListed: onlyListed, patterns: ignoredPatterns)
  }
}
