#!/usr/bin/env bash
set -Eeuo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WAGA_MAIN="${ROOT_DIR}/scripts/waga.sh"
VERSION_FILE="${ROOT_DIR}/VERSION"
LIB_DIR="${ROOT_DIR}/scripts/lib"
MOD_DIR="${ROOT_DIR}/scripts/modules"

[[ -f "$WAGA_MAIN" ]] || { echo "ERROR: Не найден $WAGA_MAIN" >&2; exit 1; }

if [[ -f "$VERSION_FILE" ]]; then
  VER="$(tr -d '[:space:]' < "$VERSION_FILE")"
  if [[ "$VER" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    TMP_VER=$(mktemp)
    awk -v ver="$VER" '
      BEGIN { q = sprintf("%c", 34) }
      !done && $0 ~ /^(readonly[[:space:]]+)?WAGA_VERSION="[^"]*"/ {
        sub(/WAGA_VERSION="[^"]*"/, "WAGA_VERSION=" q ver q)
        done=1
      }
      { print }
    ' "$WAGA_MAIN" >"$TMP_VER" && mv "$TMP_VER" "$WAGA_MAIN"
  fi
fi

MARKER_MOD_START="# >>> WAGA_BUNDLED_MODULES_START >>>"
MARKER_MOD_END="# <<< WAGA_BUNDLED_MODULES_END <<<"
MARKER_MAIN_START="# >>> WAGA_MAIN_ENTRYPOINT_START >>>"
MARKER_MAIN_END="# <<< WAGA_MAIN_ENTRYPOINT_END <<<"

TMP_BODY=$(mktemp)
TMP_MAIN=$(mktemp)
TMP_OUT=$(mktemp)
trap 'rm -f "$TMP_BODY" "$TMP_MAIN" "$TMP_OUT"' EXIT

awk -v ms="$MARKER_MAIN_START" -v me="$MARKER_MAIN_END" '
  $0 == ms { capture=1 }
  capture { print }
  $0 == me { capture=0 }
' "$WAGA_MAIN" >"$TMP_MAIN"

awk -v s="$MARKER_MOD_START" -v e="$MARKER_MOD_END" -v ms="$MARKER_MAIN_START" -v me="$MARKER_MAIN_END" '
  $0 == s { skip_mod=1; next }
  $0 == e { skip_mod=0; next }
  $0 == ms { skip_main=1; next }
  $0 == me { skip_main=0; next }
  !skip_mod && !skip_main {
    lines[++n] = $0
  }
  END {
    while (n > 0 && lines[n] ~ /^[[:space:]]*$/) {
      n--
    }
    for (i = 1; i <= n; i++) {
      print lines[i]
    }
  }
' "$WAGA_MAIN" >"$TMP_BODY"

{
  cat "$TMP_BODY"
  printf '\n%s\n' "$MARKER_MOD_START"
  if [[ -d "$LIB_DIR" ]]; then
    for mod in "$LIB_DIR"/*.sh; do
      [[ -f "$mod" ]] || continue
      printf '# --- Bundled lib: %s ---\n' "$(basename "$mod")"
      awk '{ lines[++n]=$0 } END { while (n>0 && lines[n] ~ /^[[:space:]]*$/) n--; for (i=1; i<=n; i++) print lines[i] }' "$mod"
      printf '\n'
    done
  fi
  if [[ -d "$MOD_DIR" ]]; then
    for mod in "$MOD_DIR"/*.sh; do
      [[ -f "$mod" ]] || continue
      printf '# --- Bundled module: %s ---\n' "$(basename "$mod")"
      awk '{ lines[++n]=$0 } END { while (n>0 && lines[n] ~ /^[[:space:]]*$/) n--; for (i=1; i<=n; i++) print lines[i] }' "$mod"
      printf '\n'
    done
  fi
  printf '%s\n' "$MARKER_MOD_END"
  if [[ -s "$TMP_MAIN" ]]; then
    printf '\n'
    awk '{ lines[++n]=$0 } END { while (n>0 && lines[n] ~ /^[[:space:]]*$/) n--; for (i=1; i<=n; i++) print lines[i] }' "$TMP_MAIN"
  fi
} >"$TMP_OUT"

if ! cmp -s "$TMP_OUT" "$WAGA_MAIN"; then
  mv "$TMP_OUT" "$WAGA_MAIN"
  chmod +x "$WAGA_MAIN"
fi
echo "Bundled scripts/lib/*.sh and scripts/modules/*.sh into scripts/waga.sh (idempotent)"
# WAGA_BUILD_GUARD_165: enforce shebang on line 1 & sync embedded version with VERSION
if [[ -f VERSION ]]; then
  _ver_sync="$(tr -d '\r\n' < VERSION)"
  _ver_sync="${_ver_sync#v}"
  _py_bin=""
  for _cand in python3 python; do
    if command -v "$_cand" >/dev/null 2>&1 && "$_cand" -c "import sys" >/dev/null 2>&1; then
      _py_bin="$_cand"
      break
    fi
  done
  [[ -n "$_py_bin" ]] || { echo "Python interpreter not found" >&2; exit 1; }
  "$_py_bin" - "$_ver_sync" <<'PY'
import re, sys
from pathlib import Path
ver = sys.argv[1]
p = Path("scripts/waga.sh")
txt = p.read_text(encoding="utf-8").replace("\r\n", "\n")
lines = txt.splitlines()
sb = next((i for i, l in enumerate(lines) if l.strip() == "#!/usr/bin/env bash"), None)
if sb is not None and sb > 0:
    lines = ["#!/usr/bin/env bash"] + [l for i, l in enumerate(lines) if i != sb]
    txt = "\n".join(lines) + "\n"
txt = re.sub(r'(WAGA_VERSION\s*=\s*["\'])1\.6\.[0-9]+(["\'])', rf'\g<1>{ver}\g<2>', txt)
p.write_text(txt, encoding="utf-8", newline="\n")
PY
fi
