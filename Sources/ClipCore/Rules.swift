import Foundation

/// The user's choices about what gets recorded.
public struct Rules {
  public var kinds: Set<Kind>
  public var apps: Set<String>
  /// Record only the listed apps, instead of everything but them.
  public var onlyListed: Bool
  private let patterns: [NSRegularExpression]

  public init(kinds: Set<Kind> = [.text, .image, .file], apps: Set<String> = [], onlyListed: Bool = false, patterns: [String] = []) {
    self.kinds = kinds
    self.apps = apps
    self.onlyListed = onlyListed
    self.patterns = patterns.compactMap { try? NSRegularExpression(pattern: $0) }
  }

  public func allow(_ kind: Kind, from bundleID: String) -> Bool {
    kinds.contains(kind) && apps.contains(bundleID) == onlyListed
  }

  /// Checks the first 100,000 characters, so a slow pattern can't stall on a huge clip.
  public func allow(_ text: String) -> Bool {
    let head = String(text.prefix(100_000))
    let all = NSRange(head.startIndex..., in: head)
    return !patterns.contains { $0.firstMatch(in: head, range: all) != nil }
  }
}
