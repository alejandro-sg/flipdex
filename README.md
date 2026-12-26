# Flipdex

A small, fast clipboard history for macOS 14+. Swift and AppKit, no dependencies.

It looks like a rotary card file on a 1984 Macintosh: the newest clip is the front card, older ones rise behind it, and
`↓`, `↑` or scrolling flips through them. **Settings > Appearance > Theme** switches to a plain list that follows light and
dark mode.

## Install

```sh
scripts/install.sh    # builds, copies to /Applications, starts it
```

Command Line Tools are enough. Paste needs Accessibility permission, which macOS asks for the first time. An ad hoc build
loses that permission on every rebuild. To keep it, create a self-signed code signing certificate named `Clipboard Dev`,
which `build.sh` then uses. To give the app to other people, sign it with an Apple Developer ID and notarize it.

## Develop

```sh
scripts/build.sh      # makes build/Flipdex.app
scripts/test.sh
scripts/bench.sh      # popup speed, idle memory, idle CPU
```

## Keys

`⌃⌘V` opens the popup. Change it in Settings (`⌘,` in the popup).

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

`Flipdex mcp` is a read-only MCP server over stdio with two tools, `search_clips` and `get_clip`. It returns images
too. It refuses every call until you turn on **Let AI Agents Read History** in the menu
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
