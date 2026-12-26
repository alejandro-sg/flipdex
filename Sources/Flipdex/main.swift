import AppKit
import ClipCore

// One binary, three jobs. Image import and the agent server run as separate processes.
switch CommandLine.arguments.dropFirst().first {
case "mcp":
  MCP(store: try Store()).run()
case "image":
  let args = Array(CommandLine.arguments.dropFirst(2))
  guard args.count == 4 else { exit(64) }
  let pasteboard = NSPasteboard(name: .init(args[0]))
  // The count proves this is still the image that was seen, not something copied since.
  guard let type = pasteboard.availableType(from: [.png, .tiff]), let data = pasteboard.data(forType: type),
        String(pasteboard.changeCount) == args[1],
        let capture = Images.capture(data, app: args[2], bundleID: args[3]) else { exit(1) }
  let store = try Store()
  guard let id = try store.add(capture) else { exit(0) }
  if store.readsImages, try store.text(id).isEmpty {
    try store.setOCR(id, try Images.recognizeText(capture.contents[0].data))
  }
default:
  let app = NSApplication.shared
  let delegate = App()
  app.delegate = delegate
  app.setActivationPolicy(.accessory)
  app.run()
}
