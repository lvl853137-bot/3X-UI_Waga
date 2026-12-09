#!/usr/bin/env bash
set -Eeuo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WAGA_MAIN="${ROOT_DIR}/scripts/waga.sh"
LIB_DIR="${ROOT_DIR}/scripts/lib"

[[ -f "$WAGA_MAIN" ]] || { echo "ERROR: Не найден $WAGA_MAIN" >&2; exit 1; }
[[ -d "$LIB_DIR" ]] || exit 0

MARKER_START="# >>> WAGA_BUNDLED_MODULES_START >>>"
MARKER_END="# <<< WAGA_BUNDLED_MODULES_END <<<"

TMP_OUT=$(mktemp)
trap 'rm -f "$TMP_OUT"' EXIT

awk -v s="$MARKER_START" -v e="$MARKER_END" '
  $0 == s { skip=1; next }
  $0 == e { skip=0; next }
  !skip { print }
' "$WAGA_MAIN" >"$TMP_OUT"

{
  echo ""
  echo "$MARKER_START"
  for mod in "$LIB_DIR"/*.sh; do
    [[ -f "$mod" ]] || continue
    echo "# --- Bundled module: $(basename "$mod") ---"
    cat "$mod"
    echo ""
  done
  echo "$MARKER_END"
} >>"$TMP_OUT"

mv "$TMP_OUT" "$WAGA_MAIN"
chmod +x "$WAGA_MAIN"
echo "Bundled modules from scripts/lib/ into scripts/waga.sh"
