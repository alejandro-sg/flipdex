# Flipdex

macOS clipboard history. Lean is the main feature: no dependencies, and measure with `scripts/bench.sh` after changes.

- `Sources/ClipCore`: storage, secret detection, AI formatting, MCP server. Tested, no UI.
- `Sources/Flipdex`: the app. One binary: no argument runs the app, `mcp` the agent server, `image` imports one image.
- Image work stays in the `image` helper. In the app it left 40 to 70 MB behind.
- Plain AppKit only. SwiftData needs full Xcode; this builds with Command Line Tools.
- For manual tests set `FLIPDEX_DIR` and `FLIPDEX_PASTEBOARD`, so your real history and clipboard stay untouched.
- Agents must never receive clips with `secret=1`, or anything while agent access is off. Tests cover both.
- Settings a helper process needs live in the history database (`Store`). The rest are user defaults (`Prefs`).
- The settings window is built when opened and released when closed.
- Two themes: `Deck` draws the classic card file, `Row` and the table draw the plain list. `Panel` owns the keys for both.
- `Deck` draws at 1 pixel per point with no antialiasing, then scales up. Keep coordinates whole and pass text through
  `Pixels.snap`. Text is cached in `stamps`, because drawing it on every frame of a flip took 13 ms.
- The bundle id is `io.github.alejandro-sg.flipdex` and the certificate is `Flipdex Dev`. Changing either loses the Accessibility permission. Until December 2026 they were `local.clipboard` and `Clipboard Dev`, with history in a `Clipboard` folder; `install.sh` moves that history over.
- Keys are listed in `README.md` and `docs/index.html`. When you change one in the code, change both.
- `docs/` is the website, served by GitHub Pages from `main`. One HTML file, no build step, no trackers or web fonts. It has a light and a dark theme: use the role colors (`--page`, `--text`, `--line`), and check both. The public address is `https://alejandrosierra.com/flipdex`: the alejandrosierra.com repo proxies it to GitHub Pages. That address has no trailing slash, so link files in `docs/` as `/flipdex/file`, not `file`. Its numbers come from `scripts/bench.sh`, and its screenshots use made-up clips.
