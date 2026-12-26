import Foundation

/// Text shaped for pasting into an AI chat: labelled with where it came from, credentials removed.
public enum Context {
  public static func format(_ clips: [(clip: Clip, text: String)]) -> String {
    clips.map { clip, text in
      let source = clip.app.isEmpty ? "unknown" : clip.app.replacingOccurrences(of: "\"", with: "'")
      let kind = clip.kind == .image ? "text from image" : clip.kind.rawValue
      return "<clip source=\"\(source)\" kind=\"\(kind)\">\n\(Secrets.redact(text))\n</clip>"
    }.joined(separator: "\n\n")
  }

  /// Rough count: about four characters per token in English, fewer in code and other languages.
  public static func tokens(chars: Int) -> String {
    let n = (chars + 3) / 4
    return n < 1000 ? "≈\(n) tokens" : String(format: "≈%.1fk tokens", Double(n) / 1000)
  }
}
