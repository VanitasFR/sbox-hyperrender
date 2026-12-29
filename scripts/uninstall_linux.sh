#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# One-click auto-uninstaller for sbox-hyperrender (Linux x64).
# Auto-detects s&box (arg/--game, current dir, ../sbox-public/game, or Steam libraryfolders.vdf),
# removes libhyperrender_native.so, restores <GameDir>/.hyperrender-backup/ automatically,
# and asks before deleting downloaded USVK model assets (~/.local/share/universal-scalers).
set -euo pipefail

GAME_DIR=""
BACKUP_DIR=""
REMOVE_ASSETS=0
ASSUME_YES=0

for arg in "$@"; do
    case "$arg" in
        --game=*) GAME_DIR="${arg#*=}" ;;
        --backup=*) BACKUP_DIR="${arg#*=}" ;;
        --remove-assets) REMOVE_ASSETS=1 ;;
        -y|--yes) ASSUME_YES=1 ;;
        -h|--help)
            echo "Usage: $0 [--game=<path>] [--backup=<path>] [--remove-assets] [-y]"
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
if [[ ! -d "$GAME_DIR" ]]; then
    echo "ERROR: Game directory not found: $GAME_DIR" >&2
    exit 1
fi

AUTO_BACKUP="$GAME_DIR/.hyperrender-backup"
if [[ -z "$BACKUP_DIR" && -d "$AUTO_BACKUP" ]]; then
    BACKUP_DIR="$AUTO_BACKUP"
fi

echo "Target s&box folder: $GAME_DIR"
if [[ "$ASSUME_YES" -ne 1 ]]; then
    read -r -p "Uninstall sbox-hyperrender and restore stock files? [y/N] " confirm
    case "$confirm" in
        y|Y|yes|YES) ;;
        *) echo "Cancelled."; exit 0 ;;
    esac
fi

if pgrep -x sbox >/dev/null 2>&1 || pgrep -x sbox-dev >/dev/null 2>&1; then
    echo "ERROR: Please close s&box before uninstalling." >&2
    exit 1
fi

# 1. Remove HyperRender native bridge SO
HR_SO="$GAME_DIR/bin/linuxsteamrt64/libhyperrender_native.so"
if [[ -f "$HR_SO" ]]; then
    rm -f "$HR_SO"
    echo "[OK] Removed $HR_SO"
else
    echo "[SKIP] libhyperrender_native.so not found."
fi

# 2. Restore overwritten files from automatic backup (or custom --backup)
if [[ -n "$BACKUP_DIR" && -d "$BACKUP_DIR" ]]; then
    echo "Restoring stock managed DLLs, menu addon, and hud_composite shader from $BACKUP_DIR ..."
    [[ -d "$BACKUP_DIR/bin/managed" ]] && cp -f "$BACKUP_DIR/bin/managed/"*.dll "$GAME_DIR/bin/managed/"
    [[ -d "$BACKUP_DIR/addons/menu/.bin" ]] && cp -f "$BACKUP_DIR/addons/menu/.bin/"* "$GAME_DIR/addons/menu/.bin/"
    HUD_REL="addons/sandbox/Assets/shaders/hud_composite.shader_c"
    [[ -f "$BACKUP_DIR/$HUD_REL" ]] && cp -f "$BACKUP_DIR/$HUD_REL" "$GAME_DIR/$HUD_REL"
    [[ "$BACKUP_DIR" == "$AUTO_BACKUP" ]] && rm -rf "$AUTO_BACKUP"
    echo "[OK] Restored stock files and cleaned up backup."
else
    echo "[INFO] No .hyperrender-backup found. To restore stock bin/managed/*.dll, menu addon, and shader:"
    echo "       - sbox-public checkout: run 'git checkout master && ./Setup.sh'."
    echo "       - Staged copy: delete the staged folder (original install is untouched)."
fi

# 3. Optionally remove USVK model assets
ASSET_DIR="${USVK_DATA_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/universal-scalers}"
if [[ -d "$ASSET_DIR" ]]; then
    if [[ "$REMOVE_ASSETS" -ne 1 && "$ASSUME_YES" -ne 1 ]]; then
        read -r -p "Also delete downloaded USVK model assets at '$ASSET_DIR'? [y/N] " rm_assets
        case "$rm_assets" in
            y|Y|yes|YES) REMOVE_ASSETS=1 ;;
        esac
    fi
    if [[ "$REMOVE_ASSETS" -eq 1 ]]; then
        rm -rf "$ASSET_DIR"
        echo "[OK] Removed USVK assets: $ASSET_DIR"
    else
        echo "[KEEP] Kept USVK assets at $ASSET_DIR"
    fi
fi

echo "HyperRender uninstall complete."
