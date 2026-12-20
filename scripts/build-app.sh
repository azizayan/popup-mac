#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
cd "${ROOT_DIR}"

INSTALL=0
for arg in "$@"; do
    case "$arg" in
        --install)
            INSTALL=1
            ;;
        -h|--help)
            echo "Usage: $0 [--install]"
            exit 0
            ;;
        *)
            echo "Unknown option: $arg" >&2
            echo "Usage: $0 [--install]" >&2
            exit 1
            ;;
    esac
done

swift build -c release
BIN_DIR="$(swift build -c release --show-bin-path)"
BINARY="${BIN_DIR}/ClaudePopup"

if [[ ! -x "${BINARY}" ]]; then
    echo "Error: built binary not found at ${BINARY}" >&2
    exit 1
fi

APP_NAME="Claude Popup.app"
APP_DIR="${ROOT_DIR}/build/${APP_NAME}"
CONTENTS_DIR="${APP_DIR}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"

rm -rf "${APP_DIR}"
mkdir -p "${MACOS_DIR}"
cp "${BINARY}" "${MACOS_DIR}/ClaudePopup"
cp "${ROOT_DIR}/Resources/Info.plist" "${CONTENTS_DIR}/Info.plist"
printf 'APPL????' > "${CONTENTS_DIR}/PkgInfo"

SIGN_IDENTITY="${SIGN_IDENTITY:-Claude Popup Local Signing}"
if security find-identity -p codesigning 2>/dev/null | grep -q "\"${SIGN_IDENTITY}\""; then
    codesign --force --sign "${SIGN_IDENTITY}" "${APP_DIR}"
    echo "Signed with \"${SIGN_IDENTITY}\" (Accessibility permission survives rebuilds)"
else
    codesign --force --sign - "${APP_DIR}"
    echo "Note: no \"${SIGN_IDENTITY}\" identity found; Rebuilt ad-hoc builds need Accessibility permission re-granted (remove and re-add the app in System Settings > Privacy & Security > Accessibility)."
fi

echo "Built and signed ${APP_DIR}"

if [[ "${INSTALL}" -eq 1 ]]; then
    INSTALL_DIR="${HOME}/Applications"
    mkdir -p "${INSTALL_DIR}"
    rm -rf "${INSTALL_DIR}/${APP_NAME}"
    cp -R "${APP_DIR}" "${INSTALL_DIR}/${APP_NAME}"
    /System/Library/CoreServices/pbs -update
    echo "Installed to ${INSTALL_DIR}/${APP_NAME} and refreshed Services"
fi
