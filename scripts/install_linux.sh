#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# One-click auto-installer for sbox-hyperrender (Linux x64).
# Auto-detects s&box (arg/--game, current dir, ../sbox-public/game, or Steam libraryfolders.vdf),
# backs up ONLY overwritten files (~65 MB) into <GameDir>/.hyperrender-backup/,
# installs libhyperrender_native.so + managed overlay + menu addon + hud_composite shader,
# and drops uninstall_linux.sh right into <GameDir>/.
set -euo pipefail

RELEASE_REPO="VanitasFR/sbox-hyperrender"
RELEASE_TAG="v1.0.0-pre.2"
ZIP_NAME="sbox-hyperrender-${RELEASE_TAG}-linux-x64.zip"

GAME_DIR=""
ASSUME_YES=0

for arg in "$@"; do
    case "$arg" in
        --game=*) GAME_DIR="${arg#*=}" ;;
        -y|--yes) ASSUME_YES=1 ;;
        -h|--help)
            echo "Usage: $0 [--game=<path>] [-y]"
            exit 0
            ;;
        *) GAME_DIR="$arg" ;;
    esac
done

find_steam_sbox() {
    local vdf="$HOME/.local/share/Steam/steamapps/libraryfolders.vdf"
    [[ -f "$vdf" ]] || return 0
    local p
    while IFS= read -r p; do
        if [[ -f "$p/steamapps/common/sbox/sbox" ]]; then
            echo "$p/steamapps/common/sbox"
            return 0
        fi
    done < <(grep '"path"' "$vdf" | sed 's/.*"path"[[:space:]]*"\([^"]*\)".*/\1/')
}

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [[ -z "$GAME_DIR" ]]; then
    if [[ -f "$SCRIPT_DIR/sbox" ]]; then
        GAME_DIR="$SCRIPT_DIR"
    elif [[ -f "$SCRIPT_DIR/../sbox-public/game/sbox" ]]; then
        GAME_DIR="$(cd "$SCRIPT_DIR/../sbox-public/game" && pwd)"
    else
        GAME_DIR="$(find_steam_sbox || true)"
    fi
fi
if [[ -z "$GAME_DIR" ]]; then
    read -r -p "Enter path to your s&box game folder (containing ./sbox): " GAME_DIR
fi
if [[ ! -f "$GAME_DIR/sbox" ]]; then
    echo "ERROR: ./sbox not found in: $GAME_DIR" >&2
    exit 1
fi

echo "Target s&box folder: $GAME_DIR"
if [[ "$ASSUME_YES" -ne 1 ]]; then
    read -r -p "Install sbox-hyperrender $RELEASE_TAG into this folder? (A lightweight backup will be created) [y/N] " confirm
    case "$confirm" in
        y|Y|yes|YES) ;;
        *) echo "Cancelled."; exit 0 ;;
    esac
fi

if pgrep -x sbox >/dev/null 2>&1 || pgrep -x sbox-dev >/dev/null 2>&1; then
    echo "ERROR: Please close s&box before installing." >&2
    exit 1
fi

# Locate payload (extracted beside script, or auto-download from GitHub Releases)
PAYLOAD_DIR="$SCRIPT_DIR"
TEMP_DIR=""
cleanup() { [[ -n "$TEMP_DIR" && -d "$TEMP_DIR" ]] && rm -rf "$TEMP_DIR"; }
trap cleanup EXIT

if [[ ! -f "$PAYLOAD_DIR/bin/linuxsteamrt64/libhyperrender_native.so" ]]; then
    echo "Payload not found beside script; downloading $ZIP_NAME from GitHub Releases..."
    TEMP_DIR="$(mktemp -d)"
    ZIP_PATH="$TEMP_DIR/$ZIP_NAME"
    if command -v gh >/dev/null 2>&1; then
        gh release download "$RELEASE_TAG" -R "$RELEASE_REPO" -p "$ZIP_NAME" -D "$TEMP_DIR" --clobber
    else
        curl -fsSL -o "$ZIP_PATH" "https://github.com/$RELEASE_REPO/releases/download/$RELEASE_TAG/$ZIP_NAME"
    fi
    EXTRACT_DIR="$TEMP_DIR/extract"
    mkdir -p "$EXTRACT_DIR"
    python3 -c "import zipfile; zipfile.ZipFile('$ZIP_PATH').extractall('$EXTRACT_DIR')"
    PAYLOAD_DIR="$EXTRACT_DIR"
fi

# 1. Lightweight backup (never overwrites existing backup)
BACKUP_DIR="$GAME_DIR/.hyperrender-backup"
if [[ ! -d "$BACKUP_DIR" ]]; then
    echo "[1/3] Creating lightweight backup at $BACKUP_DIR ..."
    mkdir -p "$BACKUP_DIR/bin/managed"
    cp -f "$GAME_DIR/bin/managed/"*.dll "$BACKUP_DIR/bin/managed/"
    if [[ -d "$GAME_DIR/addons/menu/.bin" ]]; then
        mkdir -p "$BACKUP_DIR/addons/menu/.bin"
        cp -f "$GAME_DIR/addons/menu/.bin/"* "$BACKUP_DIR/addons/menu/.bin/"
    fi
    HUD_REL="addons/sandbox/Assets/shaders/hud_composite.shader_c"
    if [[ -f "$GAME_DIR/$HUD_REL" ]]; then
        mkdir -p "$(dirname "$BACKUP_DIR/$HUD_REL")"
        cp -f "$GAME_DIR/$HUD_REL" "$BACKUP_DIR/$HUD_REL"
    fi
    echo "[OK] Backup created."
else
    echo "[KEEP] Existing backup found at $BACKUP_DIR (leaving untouched)."
fi

# 2. Install HyperRender files
echo "[2/3] Installing HyperRender files..."
mkdir -p "$GAME_DIR/bin/linuxsteamrt64" "$GAME_DIR/bin/managed"
cp -f "$PAYLOAD_DIR/bin/linuxsteamrt64/libhyperrender_native.so" "$GAME_DIR/bin/linuxsteamrt64/libhyperrender_native.so"
cp -f "$PAYLOAD_DIR/bin/managed/"*.dll "$GAME_DIR/bin/managed/"
if [[ -d "$PAYLOAD_DIR/addons/menu/.bin" ]]; then
    mkdir -p "$GAME_DIR/addons/menu/.bin"
    cp -f "$PAYLOAD_DIR/addons/menu/.bin/"* "$GAME_DIR/addons/menu/.bin/"
fi
HUD_REL="addons/sandbox/Assets/shaders/hud_composite.shader_c"
if [[ -f "$PAYLOAD_DIR/$HUD_REL" ]]; then
    mkdir -p "$(dirname "$GAME_DIR/$HUD_REL")"
    cp -f "$PAYLOAD_DIR/$HUD_REL" "$GAME_DIR/$HUD_REL"
fi

# 3. Drop 1-click uninstaller right into GameDir
echo "[3/3] Installing 1-click uninstaller..."
SRC_U="$PAYLOAD_DIR/uninstall_linux.sh"
[[ -f "$SRC_U" ]] || SRC_U="$SCRIPT_DIR/uninstall_linux.sh"
if [[ -f "$SRC_U" ]]; then
    cp -f "$SRC_U" "$GAME_DIR/uninstall_linux.sh"
    chmod +x "$GAME_DIR/uninstall_linux.sh"
fi

echo ""
echo "sbox-hyperrender $RELEASE_TAG installed successfully!"
echo "  - Launch (Wayland HDR): cd '$GAME_DIR' && SDL_VIDEODRIVER=wayland ./sbox"
echo "  - Uninstall anytime:    '$GAME_DIR/uninstall_linux.sh'"
echo "  - Optional ML models (FSR 4, XeSS, DLSS): not bundled; use usvk-setup -> ~/.local/share/universal-scalers"
