#!/usr/bin/env bash
# Remove Claude Popup. Pass --remove-signing-identity to also delete the local signing certificate.
set -euo pipefail
pkill -x ClaudePopup 2>/dev/null || true
rm -rf "$HOME/Applications/Claude Popup.app"
rm -f "$HOME/Library/Logs/ClaudePopup.log"
defaults delete com.local.claude-popup >/dev/null 2>&1 || true
/System/Library/CoreServices/pbs -update || true
if [[ "${1:-}" == "--remove-signing-identity" ]]; then
    security delete-identity -c "Claude Popup Local Signing" >/dev/null 2>&1 \
        && echo "Removed signing identity." || echo "No signing identity found."
fi
echo "Claude Popup removed. You can also remove it from System Settings → Privacy & Security → Accessibility."
