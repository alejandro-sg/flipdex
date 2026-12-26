# Flipdex

A small, fast clipboard history for macOS, drawn as a card file. Swift and AppKit, no dependencies.

[Website](https://alejandro-sg.github.io/flipdex/)

![Flipdex showing clips as a card file](docs/flipdex.png)

It looks like a rotary card file on a 1984 Macintosh: the newest clip is the front card, older ones rise behind it, and
`↓`, `↑` or scrolling flips through them. **Settings > Appearance > Theme** switches to a plain list that follows light and
dark mode.

## Requirements

- macOS 14 or later
- Xcode Command Line Tools with Swift 6 or later (`xcode-select --install`)

## Install

There is no prebuilt download. You build it yourself.

```sh
git clone https://github.com/alejandro-sg/flipdex.git
cd flipdex
scripts/install.sh    # builds, copies to /Applications, starts it
```

## Accessibility permission

To paste for you, Flipdex sends `⌘V` to the app you are using. macOS only allows that with the Accessibility permission,
and asks for it the first time. Without it, copying still works and you paste by hand.

By default the build is signed ad hoc, so every rebuild loses the permission. To keep it, create a self-signed code signing
certificate named `Clipboard Dev`, which `build.sh` then uses. To give the app to other people, sign it with an Apple
Developer ID and notarize it.

## Uninstall

1. If you turned on **Open at login**, turn it off in Settings.
2. Quit the app.
3. Delete `/Applications/Flipdex.app`.
4. Delete `~/Library/Application Support/Clipboard`. This erases your history.

## Develop

```sh
scripts/build.sh      # makes build/Flipdex.app
scripts/test.sh
scripts/bench.sh      # popup speed, idle memory, idle CPU
```

## Keys

`⇧⌘C` opens the popup. Some apps use the same keys, such as browser developer tools. To change it, press `⌘,` in the popup
and click the shortcut next to **Open history**.

| Key | Does |
|---|---|
| `↩` | Paste |
| `⇧↩` | Paste as plain text. For an image, pastes the text in it |
| `⌥↩` | Paste for AI: each clip labelled with its source app, credentials removed |
| `⇥` | Mark several clips, then use any of the above on all of them |
| `⌘↩` or `⌘C` | Copy without pasting |
| `⌘1` to `⌘9` | Paste that clip |
| `⌘P` / `⌘⌫` | Pin / delete |
| `⌘,` | Settings |

Settings can make `↩` copy instead of paste, or strip formatting. `⌘↩` and `⇧↩` then do the opposite.

## AI agents

`/Applications/Flipdex.app/Contents/MacOS/Flipdex mcp` is a read-only MCP server over stdio with two tools, `search_clips`
and `get_clip`. It returns images too. It refuses every call until you turn on **Let AI Agents Read History** in the menu
or Settings. **Settings > AI > Copy MCP Configuration** gives you the JSON for your agent.

Whatever an agent reads goes to that agent's model provider.

## Privacy

- History is a local, unencrypted SQLite file in `~/Library/Application Support/Clipboard`. The app makes no network calls.
- Clips that password managers mark as hidden are never recorded.
- Text that looks like a credential is masked, kept from agents, and deleted after 10 minutes unless pinned. You can
  change the time. This matches common formats only, so don't rely on it to catch everything.
- You can skip apps, kinds of content, and text matching a pattern.
- Keeps 1,000 clips or 500 MB by default, whichever comes first. Pins are extra.
- If the history file is damaged, the app offers to start empty and keeps the old file.

## License

[MIT](LICENSE)
