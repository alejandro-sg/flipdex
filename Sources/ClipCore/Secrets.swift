import Foundation

/// Finds credentials in text by shape. It catches common formats, not every secret.
public enum Secrets {
  // Where a pattern has a capture group, only that group is the secret.
  private static let patterns: [NSRegularExpression] = [
    #"-----BEGIN [A-Z ]*PRIVATE KEY(?: BLOCK)?-----[\s\S]*?(?:-----END [A-Z ]*PRIVATE KEY(?: BLOCK)?-----|\z)"#,
    #"\bsk-[A-Za-z0-9_-]{20,}"#,
    #"\b[sr]k_(?:live|test)_[A-Za-z0-9]{16,}"#,
    #"\bgh[pousr]_[A-Za-z0-9]{36,}"#,
    #"\bgithub_pat_[A-Za-z0-9_]{50,}"#,
    #"\b(?:AKIA|ASIA)[0-9A-Z]{16}\b"#,
    #"\bxox[abprs]-[A-Za-z0-9-]{10,}"#,
    #"\bAIza[A-Za-z0-9_-]{35}"#,
    #"\beyJ[A-Za-z0-9_-]{10,}\.eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]+"#,
    #"://[^\s:/@]+:((?!\[redacted\])[^\s/@]+)@"#,
    #"(?i)\bAuthorization:\s*Bearer\s+((?!\[redacted\])\S{16,})"#,
    #"(?i)(?:password|passwd|secret|token|api[_-]?key|access[_-]?key)["']?\s*[:=]\s*["']?((?=[^\s"']*[0-9])(?=[^\s"']*[a-z])[^\s"'(){}<>;,]{12,})"#,
  ].map { try! NSRegularExpression(pattern: $0) }

  public static func found(in text: String) -> Bool {
    let all = NSRange(text.startIndex..., in: text)
    return patterns.contains { $0.firstMatch(in: text, range: all) != nil }
  }

  public static func redact(_ text: String) -> String {
    let out = NSMutableString(string: text)
    for pattern in patterns {
      let matches = pattern.matches(in: out as String, range: NSRange(location: 0, length: out.length))
      for match in matches.reversed() {
        out.replaceCharacters(in: match.range(at: match.numberOfRanges - 1), with: "[redacted]")
      }
    }
    return out as String
  }
}
