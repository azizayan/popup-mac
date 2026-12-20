#!/usr/bin/env bash
# Build Claude Popup from source and install it to ~/Applications.
set -euo pipefail
cd "$(dirname "$0")/.."

say() { printf '\033[1m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[33mwarning:\033[0m %s\n' "$*"; }

[[ "$(uname)" == "Darwin" ]] || { echo "Claude Popup runs on macOS only." >&2; exit 1; }
MAJOR="$(sw_vers -productVersion | cut -d. -f1)"
(( MAJOR >= 13 )) || { echo "macOS 13 or newer is required." >&2; exit 1; }
command -v swift >/dev/null || { echo "Swift not found. Run: xcode-select --install" >&2; exit 1; }

CLAUDE_FOUND=""
for c in "${CLAUDE_BIN:-}" "$(command -v claude || true)" "$HOME/.npm-global/bin/claude" \
         "$HOME/.local/bin/claude" "$HOME/.claude/local/claude" /opt/homebrew/bin/claude /usr/local/bin/claude; do
    [[ -n "$c" && -x "$c" ]] && { CLAUDE_FOUND="$c"; break; }
done
if [[ -z "$CLAUDE_FOUND" ]]; then
    warn "Claude Code CLI not found. Install it and sign in:  npm install -g @anthropic-ai/claude-code && claude"
else
    say "Using Claude Code CLI at $CLAUDE_FOUND"
fi

if [[ "${SKIP_SIGNING:-0}" != "1" ]]; then
    say "Setting up a local signing identity (keeps the Accessibility permission across updates)"
    ./scripts/setup-signing.sh || warn "Could not create a signing identity; falling back to ad-hoc signing."
fi

say "Building and installing"
pkill -x ClaudePopup 2>/dev/null || true
./scripts/build-app.sh --install

say "Launching Claude Popup"
open "$HOME/Applications/Claude Popup.app"

cat <<'MSG'

Done. Look for the ✦ icon in your menu bar.

One more step: allow Accessibility so the hotkey and floating button can read
your selection: System Settings → Privacy & Security → Accessibility →
turn on "Claude Popup" (the app also offers to open this for you).

Use it: select text anywhere, then press ⌃⌥C, click the ✦ button that appears,
or right-click → Services → Ask Claude.
MSG
