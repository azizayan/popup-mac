# Claude Popup

**Select text anywhere on your Mac → ask Claude (or Gemini via Antigravity) → get the answer in a popup.**

A tiny native macOS menu-bar app. Highlight text in any app (browser, Google Docs,
Notes, Slack, your editor…), trigger it, type what you want, and the answer streams
into a floating popup right next to your cursor. Copy it, replace your selection
with it, or ask a follow-up.

> Unofficial community project. Not affiliated with or endorsed by Anthropic.
> It runs on top of your own [Claude Code](https://docs.anthropic.com/en/docs/claude-code) CLI login,
> or your [Antigravity](https://antigravity.google) login. No API keys.

## Features

- **Three ways to open it**
  - **⌃⌥C** (Control-Option-C) global hotkey
  - **✦ floating button** that appears next to a fresh mouse selection (PopClip-style)
  - **Right-click → Services → Ask Claude** in any app that supports macOS Services
- **Two backends:** Claude Code or Antigravity (Gemini), switchable from the menu bar
- **Streaming answers** rendered as Markdown
- **Quick actions:** Explain · Summarize · Fix grammar · Translate to English
- **Copy** or **Replace selection** (pastes the answer back over your selection)
- **Follow-up questions** in the same popup (keeps the conversation)
- Works with web pages and **Google Docs** (canvas-rendered text)
- Your clipboard is restored after the app copies your selection
- Native Swift/AppKit + SwiftUI, no third-party dependencies, no Dock icon
- Launch at login, toggle the floating button from the menu bar

## Requirements

- macOS 13 Ventura or newer
- Xcode Command Line Tools (`xcode-select --install`) for Swift
- At least one backend, installed **and signed in**:
  - [Claude Code](https://docs.anthropic.com/en/docs/claude-code) (default):
    ```bash
    npm install -g @anthropic-ai/claude-code
    claude   # sign in once
    ```
  - or [Antigravity](https://antigravity.google): install the app and sign in; its CLI
    (`agy`, in `~/.gemini/bin`) is picked up automatically.

## Install

```bash
git clone https://github.com/azizayan/claude-popup-mac.git
cd claude-popup-mac
./scripts/install.sh
```

The installer builds the app from source, installs it to `~/Applications/Claude Popup.app`,
and launches it. Look for the **✦** icon in your menu bar.

Then grant **Accessibility** permission once (the app offers to open the right page):
**System Settings → Privacy & Security → Accessibility → Claude Popup → on.**
It is needed to read your selection for the hotkey and the floating button, and to paste
when you use *Replace selection*. The Services menu works without it.

### Why the installer creates a signing certificate

macOS ties the Accessibility permission to an app's code signature. An unsigned
(ad-hoc) build gets a new identity on every rebuild, so the permission silently stops
working after updates. The installer creates a local self-signed certificate,
*Claude Popup Local Signing*, in your login keychain (only `codesign` may use it), so
the permission survives rebuilds. Skip it with `SKIP_SIGNING=1 ./scripts/install.sh`.

## Usage

1. Select text anywhere.
2. Press **⌃⌥C**, click the **✦** button, or right-click → **Services → Ask Claude**.
3. Type a prompt (or click a quick action) and press **Enter**.
4. **Copy**, **Replace selection**, or type a follow-up. **Esc** closes the popup.

To switch models: click the **✦** menu-bar icon → **Answer With** → *Claude Code* or
*Antigravity (Gemini)*. The popup header shows which one is answering.

No selection? The hotkey still opens the popup for a free-form question.

## How it works

```
 selection ──► Capture ──► Popup (SwiftUI) ──► Claude client ──► `claude -p --output-format stream-json`
               │                                                  (your Claude Code login)
               ├─ Accessibility API (kAXSelectedText)
               └─ fallback: synthetic ⌘C, then restores your clipboard
```

- **Capture** (`Sources/ClaudePopup/Capture`): global hotkey via Carbon
  `RegisterEventHotKey`; reads the selection through the Accessibility API and falls
  back to a synthetic ⌘C (waits for your modifier keys to be released, retries once,
  restores the previous clipboard).
- **Floating button** (`Sources/ClaudePopup/Floating`): watches mouse gestures (drag,
  double/triple click, shift-click) and shows a non-activating ✦ panel. It never touches
  the clipboard; the text is read only when you click it.
- **CLI client** (`Sources/ClaudePopup/Claude`): runs the Claude Code CLI with tools,
  MCP servers, slash commands and settings disabled, a short system prompt, and
  `--include-partial-messages` for streaming; follow-ups use `--resume`. For Antigravity
  it runs `agy -p --output-format stream-json --mode plan --sandbox` (read-only: no file
  edits or commands); follow-ups use `--conversation`.
- **Popup** (`Sources/ClaudePopup/UI`): floating vibrancy panel near the cursor.

## Privacy

- Your selected text and prompt go **only** to the backend you picked (Claude through
  your Claude Code CLI, or Gemini through your Antigravity CLI), and only when you send
  a prompt. Nothing else leaves your Mac.
- Claude Code runs with **no tools** and without your MCP servers or settings.
  Antigravity runs in **plan mode** inside its sandbox, so it can't edit files or run
  commands. It can still use its read-only tools, in a temporary folder.
- A diagnostics log at `~/Library/Logs/ClaudePopup.log` records which capture step ran
  (permission state, app bundle id, character counts). It never contains your text.

## Troubleshooting

| Problem | Fix |
| --- | --- |
| Popup opens but the selection is empty | Re-check Accessibility: remove Claude Popup from the list, add `~/Applications/Claude Popup.app` again, turn it on. |
| "Claude Code is not signed in" | Run `claude` in Terminal and sign in. |
| "Antigravity is not signed in" / "agy not found" | Open the Antigravity app and sign in. If `agy` lives elsewhere: `launchctl setenv AGY_BIN /path/to/agy`, then relaunch. |
| "Claude Code CLI not found" | Install it (see Requirements) or set `CLAUDE_BIN` for the app: `launchctl setenv CLAUDE_BIN /path/to/claude`, then relaunch. |
| Hotkey does nothing | Another app may own ⌃⌥C; the menu item says so. Use the ✦ button or Services. |
| "Ask Claude" missing in Services | Run `/System/Library/CoreServices/pbs -update`, or enable it in System Settings → Keyboard → Keyboard Shortcuts → Services → Text. |

The log (`~/Library/Logs/ClaudePopup.log`) shows exactly which step failed.

## Development

```bash
swift build            # debug build
swift test             # unit tests
./scripts/build-app.sh # bundle to build/Claude Popup.app (add --install to install)
```

`Sources/ClaudePopup/Shared/Contracts.swift` holds the interfaces between the components.

### How it was built

The app was planned by Claude Code and implemented by parallel
[Antigravity](https://antigravity.google) agents coordinated through
Agentmesh (my multi-agent coordination tool, not yet public): each agent owned one folder
(Capture, UI, Claude client, App), worked in its own Git worktree, and every change
landed only after `swift build` (and later `swift test`) passed on the combined result.

## Uninstall

```bash
./scripts/uninstall.sh                            # app, log, preferences
./scripts/uninstall.sh --remove-signing-identity  # also the local certificate
```

## License

[MIT](LICENSE)
