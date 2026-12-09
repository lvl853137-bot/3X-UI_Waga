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
    sed -i -E "s/^WAGA_VERSION=\"[^\"]*\"/WAGA_VERSION=\"${VER}\"/" "$WAGA_MAIN"
  fi
fi

MARKER_MOD_START="# >>> WAGA_BUNDLED_MODULES_START >>>"
MARKER_MOD_END="# <<< WAGA_BUNDLED_MODULES_END <<<"
MARKER_MAIN_START="# >>> WAGA_MAIN_ENTRYPOINT_START >>>"
MARKER_MAIN_END="# <<< WAGA_MAIN_ENTRYPOINT_END <<<"

TMP_BODY=$(mktemp)
TMP_MAIN=$(mktemp)
trap 'rm -f "$TMP_BODY" "$TMP_MAIN"' EXIT

# Извлекаем существующий блок main() в конец файла
awk -v ms="$MARKER_MAIN_START" -v me="$MARKER_MAIN_END" '
  $0 == ms { capture=1 }
  capture { print }
  $0 == me { capture=0 }
' "$WAGA_MAIN" >"$TMP_MAIN"

# Удаляем старые секции модулей и main() из тела скрипта
awk -v s="$MARKER_MOD_START" -v e="$MARKER_MOD_END" -v ms="$MARKER_MAIN_START" -v me="$MARKER_MAIN_END" '
  $0 == s { skip_mod=1; next }
  $0 == e { skip_mod=0; next }
  $0 == ms { skip_main=1; next }
  $0 == me { skip_main=0; next }
  !skip_mod && !skip_main { print }
' "$WAGA_MAIN" >"$TMP_BODY"

{
  echo ""
  echo "$MARKER_MOD_START"
  if [[ -d "$LIB_DIR" ]]; then
    for mod in "$LIB_DIR"/*.sh; do
      [[ -f "$mod" ]] || continue
      echo "# --- Bundled lib: $(basename "$mod") ---"
      cat "$mod"
      echo ""
    done
  fi
  if [[ -d "$MOD_DIR" ]]; then
    for mod in "$MOD_DIR"/*.sh; do
      [[ -f "$mod" ]] || continue
      echo "# --- Bundled module: $(basename "$mod") ---"
      cat "$mod"
      echo ""
    done
  fi
  echo "$MARKER_MOD_END"
  echo ""
  if [[ -s "$TMP_MAIN" ]]; then
    cat "$TMP_MAIN"
  else
    cat <<'ENTRYPOINT'
# >>> WAGA_MAIN_ENTRYPOINT_START >>>
main() {
  if [[ "${1:-}" == "--source-only" ]]; then
    return 0
  fi

  local cmd_key="${1:-} ${2:-}"
  cmd_key=${cmd_key,,}
  cmd_key=${cmd_key/users /user }

  case "$cmd_key" in
    " ") if [[ -t 0 && -t 1 ]]; then menu_main; else usage; fi ;;
    "doctor "*) shift; waga_doctor "$@" ;;
    "qr "*) shift; waga_show_sub_qr "$@" ;;
    "status "*) shift; waga_status "$@" ;;
    "completion "*) shift; waga_completion "$@" ;;
    "user add")
      shift 2
      if [[ $# -eq 0 ]] && declare -F waga_user_add_wizard >/dev/null 2>&1; then
        waga_user_add_wizard
      else
        cmd_add "$@"
      fi
      update_hint
      ;;
    "user list") cmd_list; update_hint ;;
    "user link") shift 2; cmd_link "$@" ;;
    "links "*) shift; cmd_links "$@" ;;
    "user limit") shift 2; cmd_limit "$@" ;;
    "user off") cmd_toggle "${3:-}" false ;;
    "user on") cmd_toggle "${3:-}" true ;;
    "user del") shift 2; cmd_del "$@" ;;
    "user import") shift 2; cmd_import "$@" ;;
    "user enforce") shift 2; cmd_enforce "$@" ;;
    "user vision") shift 2; cmd_vision "$@" ;;
    "net ") shift; cmd_net; update_hint ;;
    "net xhttp-preset") shift 2; net_xhttp_preset "$@" ;;
    "gemini "*) shift; net_gemini "$@" ;;
    "net "*) shift; cmd_net "$@" ;;
    "sni rotate") shift 2; sni_rotate "$@" ;;
    "sni "*) [[ -z ${2:-} ]] || die "Команда: waga net site"; sni_show ;;
    "port set") shift 2; port_set "$@" ;;
    "port "*) [[ -z ${2:-} ]] || die "Команда: waga net port имя порт"; net_show ;;
    "reality add") shift 2; reality_add "$@" ;;
    "panel update") shift 2; panel_update "$@" ;;
    "__limit-timer on") limit_timer_on ;;
    "__xver "*)
      [[ ${2:-} =~ ^[01]$ ]] || exit 1
      while read -r _id; do
        inbound_patch "$_id" '.streamSettings |= ((if type == "string" then fromjson else . end) | .realitySettings.xver = $x)' --argjson x "$2" || true
      done < <(sni_targets | awk -F'\t' '$2 == "self" {print $1}') ;;
    "__links "*) links_block "${2:-}" "${3:-}" ;;
    "__subextra "*)
      limit_timer_enabled || limit_timer_on >/dev/null 2>&1 || true
      (mt_sync) >/dev/null 2>&1 || true
      (grace_cleanup) >/dev/null 2>&1 || true
      sub_extra_sync ;;
    "__mtproto "*) mt_sync "${2:-}" ;;
    "__applinks "*) app_links "${2:-}" ;;
    "update "*)
      shift
      if [[ " $* " != *" --check "* && " $* " != *" --dry-run "* ]] && declare -F waga_create_update_checkpoint >/dev/null 2>&1; then
        local _ckpt=""
        _ckpt=$(waga_create_update_checkpoint "update" || true)
        cmd_update "$@"
        if [[ -n "$_ckpt" ]] && declare -F waga_verify_or_rollback >/dev/null 2>&1; then
          waga_verify_or_rollback "$_ckpt"
        fi
      else
        cmd_update "$@"
      fi
      ;;
    "backup "*) cmd_backup ;;
    "uninstall"*) shift; cmd_uninstall "$@" ;;
    "sec tg-backup") shift 2; sec_tg_backup "$@" ;;
    "sec cascade-watch") shift 2; sec_cascade_watch "$@" ;;
    "sec ") shift; cmd_sec ;;
    "sec "*) shift; cmd_sec "$@" ;;
    "speed"*) cmd_speedtest ;;
    "res"*) cmd_resources ;;
    "online"*) cmd_online ;;
    "check "*) shift; cmd_check "$@" ;;
    "fix sni") shift 2; waga_fix_broken_reality_sni "$@" ;;
    "fix ")
      shift
      if declare -F waga_fix_safe >/dev/null 2>&1; then
        waga_fix_safe
      else
        cmd_fix
      fi
      ;;
    "fix "*) shift; cmd_fix "$@" ;;
    "version "*|"--version "*|"-v "*) cmd_version ;;
    *) usage; update_hint ;;
  esac
}

if [[ "${1:-}" == "--source-only" ]]; then
  return 0 2>/dev/null || exit 0
fi

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  main "$@"
fi
# <<< WAGA_MAIN_ENTRYPOINT_END <<<
ENTRYPOINT
  fi
} >>"$TMP_BODY"

mv "$TMP_BODY" "$WAGA_MAIN"
chmod +x "$WAGA_MAIN"
echo "Bundled scripts/lib/*.sh and scripts/modules/*.sh into scripts/waga.sh (main at EOF)"
