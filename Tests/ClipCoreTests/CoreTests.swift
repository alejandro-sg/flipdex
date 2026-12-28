import Foundation
import Testing
@testable import ClipCore

private func tempDir() -> URL { FileManager.default.temporaryDirectory.appending(path: "clip-\(UUID().uuidString)") }
private func makeStore() throws -> Store { try Store(directory: tempDir()) }

private func text(_ s: String, app: String = "Notes") -> Capture {
  Capture(kind: .text, text: s, contents: [("public.utf8-plain-text", Data(s.utf8))], app: app)
}

// Built from parts so secret scanners don't flag this file.
private let fakeKey = "sk-" + String(repeating: "a1B2", count: 8)
private let start = Date(timeIntervalSince1970: 1_000_000)

@Test func copyingAgainMovesToTopWithoutDuplicate() throws {
  let store = try makeStore()
  let a = try #require(try store.add(text("a"), now: start))
  try store.add(text("b"), now: start + 1)
  #expect(try store.add(text("a"), now: start + 2) == a)
  #expect(try store.clips().map(\.preview) == ["a", "b"])
  #expect(try store.contents(a).count == 1)
}

@Test func pruneKeepsPinsAndNewest() throws {
  let store = try makeStore()
  store.maxClips = 2
  let pin = try #require(try store.add(text("pin"), now: start))
  try store.togglePin(pin)
  for i in 1...4 { try store.add(text("t\(i)"), now: start + Double(i)) }
  #expect(try store.clips().map(\.preview) == ["pin", "t4", "t3"])
}

@Test func trimAppliesLowerLimits() throws {
  let store = try makeStore()
  for i in 1...3 { try store.add(text(String(repeating: "\(i)", count: 300_000)), now: Date() + Double(i)) }
  #expect(try store.clips().count == 3)
  store.maxMegabytes = 1
  try store.trim()
  #expect(try store.clips().count == 1)
  #expect(store.bytesOnDisk < 1_000_000)
}

@Test func searchNeedsEveryWordAndTreatsWildcardsLiterally() throws {
  let store = try makeStore()
  try store.add(text("Deploy 100% done", app: "Safari"))
  try store.add(text("deploy 1000 done"))
  #expect(try store.clips(matching: "DEPLOY safari").count == 1)
  #expect(try store.clips(matching: "100%").count == 1)
  #expect(try store.clips(matching: "deploy missing").isEmpty)
}

@Test func searchFindsTextInImages() throws {
  let store = try makeStore()
  let id = try #require(try store.add(Capture(kind: .image, text: "", preview: "10 × 10", contents: [("public.png", Data([1]))])))
  try store.setOCR(id, "Error 404")
  #expect(try store.clips(matching: "404").map(\.preview) == ["Error 404"])
  try store.setOCR(id, fakeKey)
  #expect(try store.clips()[0].secret)
  #expect(try store.clips()[0].preview == "[redacted]")
}

@Test func secretsAreFoundAndRedacted() {
  let samples = [
    fakeKey, "AKIA" + "IOSFODNN7EXAMPLE", "ghp_" + String(repeating: "x", count: 36),
    "-----BEGIN RSA PRIVATE KEY-----\nabc\n-----END RSA PRIVATE KEY-----",
    "-----BEGIN PGP PRIVATE KEY BLOCK-----\nabc\n-----END PGP PRIVATE KEY BLOCK-----",
    "Authorization: Bearer abcdef1234567890",
    "DB_PASSWORD=hunter2hunter2", "postgres://user:pa55@host/db", #""api_key": "abcdef123456789""#,
  ]
  for sample in samples {
    #expect(Secrets.found(in: sample), "\(sample)")
    #expect(!Secrets.found(in: Secrets.redact(sample)), "\(sample)")
  }
  #expect(Secrets.redact("DB_PASSWORD=hunter2hunter2 ok") == "DB_PASSWORD=[redacted] ok")
  #expect(Secrets.redact("Authorization: Bearer abcdef1234567890") == "Authorization: Bearer [redacted]")
  for plain in ["let token = makeToken(user1)", "https://example.com:8080/a@b", "ask-me-anything-about-this-topic", "password: ",
                "Authorization: Bearer short"] {
    #expect(!Secrets.found(in: plain), "\(plain)")
  }
}

@Test func secretsAreMaskedThenExpireUnlessPinned() throws {
  let store = try makeStore()
  try store.add(text("key \(fakeKey)"), now: start)
  let kept = try #require(try store.add(text("pinned \(fakeKey)"), now: start))
  try store.togglePin(kept)
  #expect(try store.clips().allSatisfy { !$0.preview.contains(fakeKey) })
  try store.expire(now: start + 599)
  #expect(try store.clips().count == 2)
  try store.expire(now: start + 601)
  #expect(try store.clips().map(\.id) == [kept])
}

@Test func previewNeverHoldsPartOfASecret() throws {
  let store = try makeStore()
  try store.add(text(String(repeating: "x", count: 590) + " " + fakeKey))
  #expect(try !store.clips()[0].preview.contains("sk-"))
}

@Test func contextLabelsAndRedacts() throws {
  let store = try makeStore()
  let id = try #require(try store.add(text("use \(fakeKey)", app: "Terminal")))
  let out = Context.format([(try store.clips()[0], try store.text(id))])
  #expect(out == "<clip source=\"Terminal\" kind=\"text\">\nuse [redacted]\n</clip>")
}

private func request(_ store: Store, _ tool: String, _ args: String) -> String {
  let line = #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"\#(tool)","arguments":\#(args)}}"#
  return String(decoding: MCP(store: store).handle(line) ?? Data(), as: UTF8.self)
}

@Test func agentsAreRefusedUntilAllowed() throws {
  let store = try makeStore()
  let id = try #require(try store.add(text("visible note")))
  #expect(request(store, "search_clips", "{}").contains("Access is off"))
  #expect(!request(store, "get_clip", "{\"id\":\(id)}").contains("visible note"))
  store.agentAccess = true
  #expect(request(store, "search_clips", "{}").contains("visible note"))
  #expect(request(store, "get_clip", "{\"id\":\(id)}").contains("visible note"))
}

@Test func agentsNeverSeeSecrets() throws {
  let store = try makeStore()
  store.agentAccess = true
  let id = try #require(try store.add(text("key \(fakeKey)")))
  #expect(!request(store, "search_clips", "{}").contains("key"))
  #expect(request(store, "get_clip", "{\"id\":\(id)}").contains("No clip"))
}

@Test func protocolBasics() throws {
  let mcp = MCP(store: try makeStore())
  #expect(mcp.handle(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#) == nil)
  let hello = mcp.handle(#"{"jsonrpc":"2.0","id":0,"method":"initialize","params":{"protocolVersion":"2025-06-18"}}"#)!
  #expect(String(decoding: hello, as: UTF8.self).contains("\"protocolVersion\":\"2025-06-18\""))
  #expect(String(decoding: mcp.handle("nope")!, as: UTF8.self).contains("-32700"))
}

@Test func secretsCanBeNeverSavedOrKept() throws {
  let store = try makeStore()
  store.secretMinutes = 0
  #expect(try store.add(text(fakeKey)) == nil)
  let image = try #require(try store.add(Capture(kind: .image, text: "", contents: [("public.png", Data([1]))])))
  try store.setOCR(image, fakeKey)
  #expect(try store.clips().isEmpty)
  store.secretMinutes = -1
  try store.add(text(fakeKey), now: start)
  try store.expire(now: start + 1_000_000)
  #expect(try store.clips().count == 1)
}

@Test func oldClipsExpire() throws {
  let store = try makeStore()
  store.maxAgeDays = 7
  try store.add(text("old"), now: start)
  try store.add(text("new"), now: start + 5 * 86400)
  try store.expire(now: start + 8 * 86400)
  #expect(try store.clips().map(\.preview) == ["new"])
}

@Test func sortingAndPinPlacement() throws {
  let store = try makeStore()
  for (i, s) in ["a", "b", "a", "a", "c", "b"].enumerated() { try store.add(text(s), now: start + Double(i)) }
  #expect(try store.clips().map(\.preview) == ["b", "c", "a"])
  store.order = .firstCopied
  #expect(try store.clips().map(\.preview) == ["c", "b", "a"])
  store.order = .mostCopied
  #expect(try store.clips().map(\.preview) == ["a", "b", "c"])
  try store.togglePin(try store.clips()[0].id)
  store.pinsAtBottom = true
  #expect(try store.clips().map(\.preview) == ["b", "c", "a"])
}

@Test func settingsAreSharedBetweenProcesses() throws {
  let dir = tempDir()
  let app = try Store(directory: dir), helper = try Store(directory: dir)
  app.maxClips = 42
  #expect(helper.maxClips == 42)
}

@Test func damagedHistoryIsSetAsideNotDeleted() throws {
  let dir = tempDir()
  try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
  try Data(repeating: 7, count: 5000).write(to: dir.appending(path: "history.sqlite"))
  #expect(throws: Store.Failure.self) { try Store(directory: dir) }
  try Store.setAside(directory: dir)
  #expect(try Store(directory: dir).clips().isEmpty)
  #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path).contains { $0.hasPrefix("damaged-") })
}

@Test func rulesDecideWhatIsRecorded() {
  #expect(!Rules(kinds: [.text]).allow(.image, from: "a"))
  #expect(!Rules(apps: ["bank"]).allow(.text, from: "bank"))
  #expect(Rules(apps: ["bank"]).allow(.text, from: "notes"))
  #expect(Rules(apps: ["notes"], onlyListed: true).allow(.text, from: "notes"))
  #expect(!Rules(apps: ["notes"], onlyListed: true).allow(.text, from: "bank"))
  let rules = Rules(patterns: ["(", #"^\d{6}$"#])  // the broken pattern is skipped
  #expect(!rules.allow("123456"))
  #expect(rules.allow("1234567"))
}

@Test func imageOCRSecretNeverExposedToAgentsAndRespectsSecretMinutesZero() throws {
  let store = try makeStore()
  store.agentAccess = true
  store.secretMinutes = 0
  let dropped = try store.add(Capture(kind: .image, text: "key \(fakeKey)", preview: "10 × 10",
                                      contents: [("public.png", Data([1]))]))
  #expect(dropped == nil)
  #expect(try store.clips().isEmpty)
  #expect(!request(store, "search_clips", "{}").contains("key"))

  store.secretMinutes = 10
  let id = try #require(try store.add(Capture(kind: .image, text: "key \(fakeKey)", preview: "10 × 10",
                                              contents: [("public.png", Data([2]))])))
  let clip = try #require(try store.clips().first)
  #expect(clip.secret)
  #expect(clip.preview == "key [redacted]")
  #expect(try store.text(id) == "key \(fakeKey)")
  #expect(!request(store, "search_clips", "{}").contains("key"))
  #expect(request(store, "get_clip", "{\"id\":\(id)}").contains("No clip"))
}

@Test func emptyDataFlavorSavesWithoutNullError() throws {
  let store = try makeStore()
  let id = try #require(try store.add(Capture(kind: .text, text: "hello",
                                              contents: [("public.utf8-plain-text", Data("hello".utf8)), ("public.rtf", Data())])))
  let contents = try store.contents(id)
  #expect(contents.count == 2)
  #expect(contents[1].type == "public.rtf")
  #expect(contents[1].data.isEmpty)
}

@Test func mcpGetClipRejectsBooleansAndFloats() throws {
  let store = try makeStore()
  store.agentAccess = true
  let id = try #require(try store.add(text("first clip")))
  #expect(id == 1)
  #expect(request(store, "get_clip", "{\"id\":true}").contains("No clip"))
  #expect(request(store, "get_clip", "{\"id\":false}").contains("No clip"))
  #expect(request(store, "get_clip", "{\"id\":1.5}").contains("No clip"))
  #expect(request(store, "get_clip", "{\"id\":\"1\"}").contains("No clip"))
  #expect(request(store, "get_clip", "{\"id\":1}").contains("first clip"))
}

@Test func storeHardensDirectoryAndDatabasePermissions() throws {
  let dir = tempDir()
  try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755])
  _ = try Store(directory: dir)
  let dirMode = (try FileManager.default.attributesOfItem(atPath: dir.path)[.posixPermissions] as? NSNumber)?.intValue
  let dbMode = (try FileManager.default.attributesOfItem(atPath: dir.appending(path: "history.sqlite").path)[.posixPermissions] as? NSNumber)?.intValue
  #expect(dirMode == 0o700)
  #expect(dbMode == 0o600)
}
