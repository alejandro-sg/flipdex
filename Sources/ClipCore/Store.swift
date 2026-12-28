import CryptoKit
import Foundation
import SQLite3

public enum Kind: String { case text, image, file }

/// What the list needs. Full content stays on disk until it is pasted.
public struct Clip {
  public let id: Int64
  public let kind: Kind
  public let preview: String
  public let app: String
  public let bundleID: String
  public let used: Date
  public let pinned: Bool
  public let secret: Bool
  public let chars: Int
}

public struct Capture {
  public var kind: Kind
  public var text: String
  public var preview: String
  public var contents: [(type: String, data: Data)]
  public var thumb: Data?
  public var app: String
  public var bundleID: String

  public init(kind: Kind, text: String, preview: String? = nil, contents: [(type: String, data: Data)],
              thumb: Data? = nil, app: String = "", bundleID: String = "") {
    self.kind = kind
    self.text = text
    self.preview = preview ?? text
    self.contents = contents
    self.thumb = thumb
    self.app = app
    self.bundleID = bundleID
  }
}

public final class Store {
  public static var directory: URL {
    if let path = ProcessInfo.processInfo.environment["FLIPDEX_DIR"] { return URL(fileURLWithPath: path) }
    return URL.applicationSupportDirectory.appending(path: "Flipdex")
  }

  private let db: OpaquePointer
  private let lock = NSRecursiveLock()

  public struct Failure: Error { public let message: String }

  public init(directory: URL = Store.directory) throws {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                            attributes: [.posixPermissions: 0o700])
    try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
    let file = directory.appending(path: "history.sqlite")
    var handle: OpaquePointer?
    guard sqlite3_open(file.path, &handle) == SQLITE_OK, let handle else {
      sqlite3_close_v2(handle)
      throw Failure(message: "cannot open history database")
    }
    try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    db = handle
    sqlite3_busy_timeout(db, 2000)
    // text and ocr come last so listing rows never reads their overflow pages.
    let schema = """
      PRAGMA journal_mode=WAL; PRAGMA synchronous=NORMAL; PRAGMA foreign_keys=ON;
      PRAGMA secure_delete=ON; PRAGMA cache_size=-1000;
      CREATE TABLE IF NOT EXISTS clips(
        id INTEGER PRIMARY KEY AUTOINCREMENT, hash BLOB NOT NULL UNIQUE, kind TEXT NOT NULL, app TEXT NOT NULL,
        bundle TEXT NOT NULL, used REAL NOT NULL, pinned INTEGER NOT NULL DEFAULT 0, secret INTEGER NOT NULL,
        chars INTEGER NOT NULL, size INTEGER NOT NULL, preview TEXT NOT NULL,
        ocr TEXT NOT NULL DEFAULT '', text TEXT NOT NULL);
      CREATE INDEX IF NOT EXISTS clips_order ON clips(pinned DESC, used DESC);
      CREATE TABLE IF NOT EXISTS contents(
        clip INTEGER NOT NULL REFERENCES clips(id) ON DELETE CASCADE, type TEXT NOT NULL, data BLOB NOT NULL);
      CREATE INDEX IF NOT EXISTS contents_clip ON contents(clip);
      CREATE TABLE IF NOT EXISTS thumbs(
        clip INTEGER PRIMARY KEY REFERENCES clips(id) ON DELETE CASCADE, data BLOB NOT NULL);
      CREATE TABLE IF NOT EXISTS stats(
        clip INTEGER PRIMARY KEY REFERENCES clips(id) ON DELETE CASCADE, first REAL NOT NULL, copies INTEGER NOT NULL);
      CREATE TABLE IF NOT EXISTS settings(key TEXT PRIMARY KEY, value INTEGER NOT NULL);
      """
    guard sqlite3_exec(db, schema, nil, nil, nil) == SQLITE_OK else { throw lastError }
  }

  /// Moves a damaged history out of the way, keeping it, so the app can start again.
  public static func setAside(directory: URL = Store.directory) throws {
    let stamp = Int(Date().timeIntervalSince1970)
    for suffix in ["", "-wal", "-shm"] {
      let file = directory.appending(path: "history.sqlite\(suffix)")
      guard FileManager.default.fileExists(atPath: file.path) else { continue }
      try FileManager.default.moveItem(at: file, to: directory.appending(path: "damaged-\(stamp).sqlite\(suffix)"))
    }
  }

  deinit { sqlite3_close_v2(db) }

  // MARK: Writing

  /// Returns nil when the clip is a secret and secrets are not to be saved.
  @discardableResult
  public func add(_ capture: Capture, now: Date = Date()) throws -> Int64? {
    lock.lock(); defer { lock.unlock() }
    var hasher = SHA256()
    hasher.update(data: Data(capture.kind.rawValue.utf8))
    hasher.update(data: capture.kind == .image ? capture.contents.first?.data ?? Data() : Data(capture.text.utf8))
    let secret = Secrets.found(in: capture.text)
    if secret, secretMinutes == 0 { return nil }
    // Redact before cutting, so a cut cannot leave half a secret unrecognised.
    let rawPreview = capture.kind == .image && !capture.text.isEmpty ? capture.text : capture.preview
    let preview = String((secret ? Secrets.redact(rawPreview) : rawPreview).prefix(600))
    let ocr = capture.kind == .image ? capture.text : ""
    let text = capture.kind == .image ? "" : capture.text
    let size = capture.text.utf8.count + capture.contents.reduce(0) { $0 + $1.data.count }

    try exec("BEGIN IMMEDIATE")
    do {
      let id = try rows("""
        INSERT INTO clips(hash, kind, app, bundle, used, secret, chars, size, preview, ocr, text)
        VALUES(?,?,?,?,?,?,?,?,?,?,?)
        ON CONFLICT(hash) DO UPDATE SET used=excluded.used, app=excluded.app, bundle=excluded.bundle,
          ocr=CASE WHEN clips.ocr='' THEN excluded.ocr ELSE clips.ocr END,
          chars=CASE WHEN clips.ocr='' AND excluded.ocr<>'' THEN excluded.chars ELSE clips.chars END,
          secret=CASE WHEN clips.ocr='' AND excluded.ocr<>'' THEN excluded.secret ELSE clips.secret END,
          preview=CASE WHEN clips.ocr='' AND excluded.ocr<>'' THEN excluded.preview ELSE clips.preview END
        RETURNING id
        """, [Data(hasher.finalize()), capture.kind.rawValue, capture.app, capture.bundleID,
              now.timeIntervalSince1970, secret, capture.text.count, size, preview, ocr, text]) { $0.int(0) }[0]
      try exec("DELETE FROM contents WHERE clip=?", [id])
      for item in capture.contents {
        try exec("INSERT INTO contents VALUES(?,?,?)", [id, item.type, item.data])
      }
      try exec("INSERT INTO stats VALUES(?,?,1) ON CONFLICT(clip) DO UPDATE SET copies=copies+1",
               [id, now.timeIntervalSince1970])
      if let thumb = capture.thumb { try exec("INSERT OR REPLACE INTO thumbs VALUES(?,?)", [id, thumb]) }
      try prune(keeping: id)
      try exec("COMMIT")
      return id
    } catch {
      try? exec("ROLLBACK")
      throw error
    }
  }

  private func prune(keeping id: Int64 = 0) throws {
    try exec("""
      DELETE FROM clips WHERE pinned=0 AND id<>? AND id IN (
        SELECT id FROM (SELECT id, ROW_NUMBER() OVER w AS n, SUM(size) OVER w AS total
          FROM clips WHERE pinned=0 WINDOW w AS (ORDER BY used DESC, id DESC))
        WHERE n>? OR total>?)
      """, [id, maxClips, maxMegabytes * 1_000_000])
  }

  /// The words in an image describe it better than its size, so they become the preview.
  public func setOCR(_ id: Int64, _ text: String) throws {
    guard !text.isEmpty else { return }
    if secretMinutes == 0, Secrets.found(in: text) { return try delete(id) }
    try exec("UPDATE clips SET ocr=?, chars=?, secret=?, preview=? WHERE id=?",
             [text, text.count, Secrets.found(in: text), String(Secrets.redact(text).prefix(600)), id])
  }

  public func touch(_ id: Int64, now: Date = Date()) throws {
    try exec("UPDATE clips SET used=? WHERE id=?", [now.timeIntervalSince1970, id])
  }

  public func togglePin(_ id: Int64) throws { try exec("UPDATE clips SET pinned=1-pinned WHERE id=?", [id]) }
  public func delete(_ id: Int64) throws { try exec("DELETE FROM clips WHERE id=?", [id]) }

  public func clearUnpinned() throws {
    try exec("DELETE FROM clips WHERE pinned=0")
    try exec("VACUUM")
    checkpoint()
  }

  /// Deletes unpinned clips that are too old, including from the write-ahead log. Secrets have their own, shorter limit.
  public func expire(now: Date = Date()) throws {
    let now = now.timeIntervalSince1970
    // A negative number of minutes, or zero days, means no limit.
    let secretCutoff = secretMinutes < 0 ? 0 : now - Double(secretMinutes) * 60
    let cutoff = maxAgeDays == 0 ? 0 : now - Double(maxAgeDays) * 86400
    let gone = try rows("DELETE FROM clips WHERE pinned=0 AND (used<? OR (secret=1 AND used<?)) RETURNING id",
                        [cutoff, secretCutoff]) { $0.int(0) }
    if !gone.isEmpty { checkpoint() }
  }

  /// Applies lowered limits now and gives the space back.
  public func trim() throws {
    try expire()
    try prune()
    try exec("VACUUM")
    checkpoint()
  }

  public var bytesOnDisk: Int64 {
    (try? rows("SELECT page_count * page_size FROM pragma_page_count(), pragma_page_size()") { $0.int(0) }.first) ?? 0
  }

  private func checkpoint() { _ = try? rows("PRAGMA wal_checkpoint(TRUNCATE)") { _ in } }

  // MARK: Reading

  /// Every word must appear in the text, the text found in an image, or the app name.
  public func clips(matching query: String = "", limit: Int = 1000, includeSecrets: Bool = true) throws -> [Clip] {
    var sql = "SELECT \(Self.columns) FROM clips WHERE 1"
    var values: [Any] = []
    if !includeSecrets { sql += " AND secret=0" }
    for word in query.split(whereSeparator: \.isWhitespace) {
      let escaped = word.replacingOccurrences(of: "\\", with: "\\\\")
        .replacingOccurrences(of: "%", with: "\\%").replacingOccurrences(of: "_", with: "\\_")
      sql += " AND (text LIKE ? ESCAPE '\\' OR ocr LIKE ? ESCAPE '\\' OR app LIKE ? ESCAPE '\\')"
      values += Array(repeating: "%\(escaped)%", count: 3)
    }
    let key = switch order {
    case .lastCopied: "used"
    case .firstCopied: "COALESCE((SELECT first FROM stats WHERE clip=id), used)"
    case .mostCopied: "COALESCE((SELECT copies FROM stats WHERE clip=id), 1)"
    }
    // Agents ask for the latest clips, so pins and sorting only apply in the popup.
    sql += includeSecrets ? " ORDER BY pinned \(pinsAtBottom ? "ASC" : "DESC"), \(key) DESC, used DESC, id DESC LIMIT ?"
      : " ORDER BY used DESC, id DESC LIMIT ?"
    return try rows(sql, values + [limit], Self.clip)
  }

  /// One clip an agent may read: never a secret.
  func agentClip(_ id: Int64) throws -> Clip? {
    try rows("SELECT \(Self.columns) FROM clips WHERE id=? AND secret=0", [id], Self.clip).first
  }

  private static let columns = "id, kind, preview, app, bundle, used, pinned, secret, chars"
  private static func clip(_ row: Row) -> Clip {
    Clip(id: row.int(0), kind: Kind(rawValue: row.text(1)) ?? .text, preview: row.text(2), app: row.text(3),
         bundleID: row.text(4), used: Date(timeIntervalSince1970: row.double(5)), pinned: row.int(6) == 1,
         secret: row.int(7) == 1, chars: Int(row.int(8)))
  }

  /// The clip as text. For an image, the text found in it.
  public func text(_ id: Int64) throws -> String {
    try rows("SELECT CASE kind WHEN 'image' THEN ocr ELSE text END FROM clips WHERE id=?", [id]) { $0.text(0) }.first ?? ""
  }

  public func contents(_ id: Int64) throws -> [(type: String, data: Data)] {
    try rows("SELECT type, data FROM contents WHERE clip=? ORDER BY rowid", [id]) { ($0.text(0), $0.data(1)) }
  }

  public func thumb(_ id: Int64) throws -> Data? {
    try rows("SELECT data FROM thumbs WHERE clip=?", [id]) { $0.data(0) }.first
  }

  // MARK: Settings
  // These live with the history because helper processes need them too.

  public enum Order: Int { case lastCopied, firstCopied, mostCopied }

  /// Off by default. Agents read history only while this is on.
  public var agentAccess: Bool {
    get { setting("agentAccess", 0) == 1 }
    set { set("agentAccess", newValue ? 1 : 0) }
  }
  public var readsImages: Bool {
    get { setting("readsImages", 1) == 1 }
    set { set("readsImages", newValue ? 1 : 0) }
  }
  public var pinsAtBottom: Bool {
    get { setting("pinsAtBottom", 0) == 1 }
    set { set("pinsAtBottom", newValue ? 1 : 0) }
  }
  public var order: Order {
    get { Order(rawValue: setting("order", 0)) ?? .lastCopied }
    set { set("order", newValue.rawValue) }
  }
  public var maxClips: Int { get { setting("maxClips", 1000) } set { set("maxClips", newValue) } }
  public var maxMegabytes: Int { get { setting("maxMegabytes", 500) } set { set("maxMegabytes", newValue) } }
  /// Zero keeps clips however old they are.
  public var maxAgeDays: Int { get { setting("maxAgeDays", 0) } set { set("maxAgeDays", newValue) } }
  /// Zero never saves secrets. Negative treats them like any other clip.
  public var secretMinutes: Int { get { setting("secretMinutes", 10) } set { set("secretMinutes", newValue) } }

  private func setting(_ key: String, _ fallback: Int) -> Int {
    (try? rows("SELECT value FROM settings WHERE key=?", [key]) { Int($0.int(0)) }.first) ?? fallback
  }

  private func set(_ key: String, _ value: Int) {
    do { try exec("INSERT OR REPLACE INTO settings VALUES(?,?)", [key, value]) } catch {
      NSLog("Flipdex: could not save setting \(key): \(error)")
    }
  }

  // MARK: SQLite

  struct Row {
    let stmt: OpaquePointer
    func int(_ i: Int32) -> Int64 { sqlite3_column_int64(stmt, i) }
    func double(_ i: Int32) -> Double { sqlite3_column_double(stmt, i) }
    func text(_ i: Int32) -> String { sqlite3_column_text(stmt, i).map { String(cString: $0) } ?? "" }
    func data(_ i: Int32) -> Data {
      guard let bytes = sqlite3_column_blob(stmt, i) else { return Data() }
      return Data(bytes: bytes, count: Int(sqlite3_column_bytes(stmt, i)))
    }
  }

  private var lastError: Failure { Failure(message: String(cString: sqlite3_errmsg(db))) }

  private func exec(_ sql: String, _ values: [Any] = []) throws { _ = try rows(sql, values) { _ in } }

  private func rows<T>(_ sql: String, _ values: [Any] = [], _ map: (Row) -> T) throws -> [T] {
    lock.lock(); defer { lock.unlock() }
    var stmt: OpaquePointer?
    guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { throw lastError }
    defer { sqlite3_finalize(stmt) }
    let copy = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    for (index, value) in values.enumerated() {
      let i = Int32(index + 1)
      switch value {
      case let v as Data:
        if v.isEmpty {
          sqlite3_bind_zeroblob(stmt, i, 0)
        } else {
          _ = v.withUnsafeBytes { sqlite3_bind_blob(stmt, i, $0.baseAddress, Int32($0.count), copy) }
        }
      case let v as String: sqlite3_bind_text(stmt, i, v, -1, copy)
      case let v as Bool: sqlite3_bind_int64(stmt, i, v ? 1 : 0)
      case let v as Int: sqlite3_bind_int64(stmt, i, Int64(v))
      case let v as Int64: sqlite3_bind_int64(stmt, i, v)
      case let v as Double: sqlite3_bind_double(stmt, i, v)
      default: throw Failure(message: "unsupported value")
      }
    }
    var out: [T] = []
    while true {
      switch sqlite3_step(stmt) {
      case SQLITE_ROW: out.append(map(Row(stmt: stmt)))
      case SQLITE_DONE: return out
      default: throw lastError
      }
    }
  }
}
