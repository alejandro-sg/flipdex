import AppKit
import Carbon.HIToolbox

struct Shortcut: Equatable {
  var key: Int
  var flags: NSEvent.ModifierFlags

  static var saved: Shortcut {
    get { Shortcut(key: Prefs.shortcutKey, flags: .init(rawValue: UInt(Prefs.shortcutFlags))) }
    set { Prefs.shortcutKey = newValue.key; Prefs.shortcutFlags = Int(newValue.flags.rawValue) }
  }

  var label: String {
    let marks: [(NSEvent.ModifierFlags, String)] = [(.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
    return marks.filter { flags.contains($0.0) }.map(\.1).joined() + Keyboard.name(key)
  }
}

enum Keyboard {
  private static let names: [Int: String] = [
    kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦", kVK_Escape: "⎋",
    kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓", kVK_Home: "↖", kVK_End: "↘",
    kVK_PageUp: "⇞", kVK_PageDown: "⇟", kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5",
    kVK_F6: "F6", kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
    kVK_F13: "F13", kVK_F14: "F14", kVK_F15: "F15", kVK_F16: "F16", kVK_F17: "F17", kVK_F18: "F18", kVK_F19: "F19",
  ]

  static func name(_ key: Int) -> String { names[key] ?? character(key).uppercased() }
  static func isFunctionKey(_ key: Int) -> Bool { names[key]?.first == "F" }

  /// The key that types "v" while ⌘ is held. It differs on layouts such as Dvorak.
  static var pasteKey: CGKeyCode {
    CGKeyCode((0..<50).first { character($0, command: true) == "v" } ?? kVK_ANSI_V)
  }

  private static func character(_ key: Int, command: Bool = false) -> String {
    guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
          let pointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return "" }
    let layout = Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue() as Data
    var dead: UInt32 = 0, length = 0
    var chars = [UniChar](repeating: 0, count: 4)
    let status = layout.withUnsafeBytes {
      UCKeyTranslate($0.bindMemory(to: UCKeyboardLayout.self).baseAddress!, UInt16(key), UInt16(kUCKeyActionDisplay),
                     command ? UInt32(cmdKey >> 8) : 0, UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysMask),
                     &dead, chars.count, &length, &chars)
    }
    return status == noErr ? String(utf16CodeUnits: chars, count: length) : ""
  }
}

/// System-wide shortcut. Carbon's API needs no permission, unlike an event tap.
final class HotKey {
  let shortcut: Shortcut
  private let action: () -> Void
  private var ref: EventHotKeyRef?
  private var handler: EventHandlerRef?

  /// Returns nil if the system refuses the shortcut, for example because another app holds it.
  init?(_ shortcut: Shortcut, action: @escaping () -> Void) {
    self.shortcut = shortcut
    self.action = action
    var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    InstallEventHandler(GetApplicationEventTarget(), { _, _, context in
      Unmanaged<HotKey>.fromOpaque(context!).takeUnretainedValue().action()
      return noErr
    }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
    let carbon: [(NSEvent.ModifierFlags, Int)] = [(.command, cmdKey), (.shift, shiftKey), (.option, optionKey), (.control, controlKey)]
    let flags = carbon.filter { shortcut.flags.contains($0.0) }.reduce(0) { $0 | $1.1 }
    guard RegisterEventHotKey(UInt32(shortcut.key), UInt32(flags), EventHotKeyID(signature: 0x434C_4950, id: 1),
                              GetApplicationEventTarget(), 0, &ref) == noErr else { return nil }
  }

  deinit {
    if let ref { UnregisterEventHotKey(ref) }
    if let handler { RemoveEventHandler(handler) }
  }
}
