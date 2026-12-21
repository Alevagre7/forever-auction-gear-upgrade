#!/usr/bin/env bash
# Symlink ForeverAuctionUpgrades into World of Warcraft: Forever's AddOns folder.
#
# Usage:
#   ./scripts/install-local.sh [WOW_PATH]
#   ./scripts/install-local.sh --force [WOW_PATH]
#   ./scripts/install-local.sh --uninstall [WOW_PATH]
#
# WOW_PATH may be:
#   - Your World of Warcraft root directory (containing _forever_/)
#   - Your _forever_ directory
#   - Your _forever_/Interface/AddOns directory
# You may also set the WOW_PATH environment variable.

set -euo pipefail

ADDON_NAME="ForeverAuctionUpgrades"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
SOURCE_DIR="${REPO_ROOT}/${ADDON_NAME}"

FORCE=0
UNINSTALL=0
USER_WOW_PATH=""

usage() {
  cat <<EOF
Usage: $(basename "$0") [OPTIONS] [WOW_PATH]

Symlinks ${ADDON_NAME}/ into _forever_/Interface/AddOns/${ADDON_NAME}.

Options:
  -f, --force      Replace an existing non-symlink directory or file at the target path
  -u, --uninstall  Remove the installed symlink
  -h, --help       Show this help message

Arguments:
  WOW_PATH         Path to 'World of Warcraft', '_forever_', or '_forever_/Interface/AddOns'
                   (falls back to \$WOW_PATH or common install locations)
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    -f|--force)
      FORCE=1
      shift
      ;;
    -u|--uninstall)
      UNINSTALL=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    --)
      shift
      break
      ;;
    -*)
      echo "Error: Unknown option '$1'" >&2
      usage >&2
      exit 1
      ;;
    *)
      if [[ -n "$USER_WOW_PATH" ]]; then
        echo "Error: Multiple paths provided ('$USER_WOW_PATH' and '$1')" >&2
        exit 1
      fi
      USER_WOW_PATH="$1"
      shift
      ;;
  esac
done

if [[ ! -f "${SOURCE_DIR}/${ADDON_NAME}.toc" ]]; then
  echo "Error: Could not find ${SOURCE_DIR}/${ADDON_NAME}.toc" >&2
  exit 1
fi

detect_wow_path() {
  local candidates=(
    "/Applications/World of Warcraft"
    "${HOME}/Applications/World of Warcraft"
    "${HOME}/Games/world-of-warcraft/drive_c/Program Files (x86)/World of Warcraft"
    "${HOME}/Games/battlenet/drive_c/Program Files (x86)/World of Warcraft"
    "${HOME}/.wine/drive_c/Program Files (x86)/World of Warcraft"
    "/mnt/c/Program Files (x86)/World of Warcraft"
    "/mnt/c/Program Files/World of Warcraft"
    "/mnt/d/World of Warcraft"
    "/mnt/d/Games/World of Warcraft"
  )

  local candidate
  for candidate in "${candidates[@]}"; do
    if [[ -d "${candidate}/_forever_" ]]; then
      printf '%s\n' "$candidate"
      return 0
    fi
  done
  return 1
}

canonicalize_path() {
  local p="$1"
  if command -v readlink >/dev/null 2>&1 && readlink -f "$p" >/dev/null 2>&1; then
    readlink -f "$p"
  elif [[ -d "$p" ]]; then
    (cd "$p" && pwd -P)
  else
    local dir base
    dir="$(dirname "$p")"
    base="$(basename "$p")"
    if [[ -d "$dir" ]]; then
      printf '%s/%s\n' "$(cd "$dir" && pwd -P)" "$base"
    else
      printf '%s\n' "$p"
    fi
  fi
}

resolve_addons_dir() {
  local raw="${1%/}"
  local abs="$raw"
  if [[ -d "$raw" ]]; then
    abs="$(canonicalize_path "$raw")"
  fi

  if [[ "$abs" == */Interface/AddOns || "$abs" == "Interface/AddOns" ]]; then
    printf '%s\n' "$abs"
    return 0
  fi

  if [[ "$abs" == */_forever_ || "$abs" == "_forever_" ]]; then
    printf '%s/Interface/AddOns\n' "$abs"
    return 0
  fi

  if [[ -d "${abs}/_forever_" ]]; then
    printf '%s/_forever_/Interface/AddOns\n' "$abs"
    return 0
  fi

  if [[ -d "${abs}/Interface/AddOns" ]]; then
    printf '%s/Interface/AddOns\n' "$abs"
    return 0
  fi

  echo "Error: Could not locate '_forever_' inside '${raw}'." >&2
  echo "Pass the path to your 'World of Warcraft', '_forever_', or '_forever_/Interface/AddOns' directory." >&2
  return 1
}

RAW_PATH="${USER_WOW_PATH:-${WOW_PATH:-}}"
if [[ -z "$RAW_PATH" ]]; then
  if RAW_PATH="$(detect_wow_path)"; then
    echo "Auto-detected WoW installation: ${RAW_PATH}"
  else
    echo "Error: Could not auto-detect your World of Warcraft: Forever installation." >&2
    echo "Run: $0 \"/path/to/World of Warcraft\" (or set WOW_PATH)." >&2
    exit 1
  fi
fi

ADDONS_DIR="$(resolve_addons_dir "$RAW_PATH")"
TARGET_PATH="${ADDONS_DIR}/${ADDON_NAME}"

if [[ "$UNINSTALL" -eq 1 ]]; then
  if [[ -L "$TARGET_PATH" ]]; then
    rm "$TARGET_PATH"
    echo "Removed symlink: ${TARGET_PATH}"
  elif [[ -e "$TARGET_PATH" ]]; then
    if [[ "$FORCE" -eq 1 ]]; then
      rm -rf "$TARGET_PATH"
      echo "Removed directory/file: ${TARGET_PATH}"
    else
      echo "Refusing to remove non-symlink '${TARGET_PATH}'. Re-run with --force to delete it." >&2
      exit 1
    fi
  else
    echo "Nothing to uninstall at ${TARGET_PATH}."
  fi
  exit 0
fi

mkdir -p "$ADDONS_DIR"

if [[ -L "$TARGET_PATH" ]]; then
  CURRENT_TARGET="$(canonicalize_path "$TARGET_PATH")"
  CANONICAL_SOURCE="$(canonicalize_path "$SOURCE_DIR")"
  if [[ "$CURRENT_TARGET" == "$CANONICAL_SOURCE" ]]; then
    echo "Already linked: ${TARGET_PATH} -> ${CANONICAL_SOURCE}"
  else
    rm "$TARGET_PATH"
    ln -s "$CANONICAL_SOURCE" "$TARGET_PATH"
    echo "Updated symlink: ${TARGET_PATH} -> ${CANONICAL_SOURCE}"
  fi
elif [[ -e "$TARGET_PATH" ]]; then
  if [[ "$FORCE" -eq 1 ]]; then
    rm -rf "$TARGET_PATH"
    ln -s "$SOURCE_DIR" "$TARGET_PATH"
    echo "Replaced existing path with symlink: ${TARGET_PATH} -> ${SOURCE_DIR}"
  else
    echo "Error: '${TARGET_PATH}' already exists and is not a symlink." >&2
    echo "Remove it manually or re-run with --force to replace it." >&2
    exit 1
  fi
else
  ln -s "$SOURCE_DIR" "$TARGET_PATH"
  echo "Created symlink: ${TARGET_PATH} -> ${SOURCE_DIR}"
fi

if [[ ! -d "${ADDONS_DIR}/ForeverLevelingBiS" ]]; then
  echo ""
  echo "Note: 'ForeverLevelingBiS' was not found in ${ADDONS_DIR}."
  echo "ForeverAuctionUpgrades requires ForeverLevelingBiS (API v4+, recommended v8 / v1.19.0+)."
  echo "Install it from CurseForge (Project ID 1719370) or https://github.com/thunder426/ForeverLevelingBiS-releases"
fi

echo ""
echo "Next steps in-game:"
echo "  1. Run /reload (or launch World of Warcraft: Forever)"
echo "  2. Enable script errors for testing: /console scriptErrors 1"
echo "  3. Open the Auction House or run /fau"
