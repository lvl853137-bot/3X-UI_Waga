#!/usr/bin/env python3
import hashlib
import os
import re
import shutil
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent
VERSION_FILE = ROOT / "VERSION"
WAGA_SH = ROOT / "scripts" / "waga.sh"
INSTALL_SH = ROOT / "scripts" / "waga-install.sh"
SENTINEL_SH = ROOT / "scripts" / "lib" / "sentinel.sh"
BUILD_SH = ROOT / "tools" / "build-waga.sh"
COMPAT_SH = ROOT / "tools" / "core-compat.sh"
CI_YML = ROOT / ".github" / "workflows" / "ci.yml"
RELEASE_YML = ROOT / ".github" / "workflows" / "release.yml"
SHA256_FILE = ROOT / "SHA256SUMS"
TEST_SEC = ROOT / "tests" / "test_security.py"

NEW_VERSION = "1.6.2"

MANDATORY_FILES = [
    "VERSION",
    "scripts/waga.sh",
    "scripts/waga-install.sh",
    "scripts/waga-sub.py",
    "tools/backup_crypto.py",
    "tools/core-compat.sh",
    "data/domains.json",
    "data/routing.json",
]

WAGA_INSTALL_V162 = """#!/usr/bin/env bash
set -Eeuo pipefail
[[ "${1:-}" == "--source-only" ]] && { return 0 2>/dev/null || exit 0; }

WAGA_REPO="${WAGA_REPO:-lvl853137-bot/3X-UI_Waga}"
WAGA_RELEASE_TAG="${WAGA_RELEASE_TAG:-latest}"
if [[ -z "${WAGA_RAW_BASE:-}" ]]; then
  if [[ "$WAGA_RELEASE_TAG" == "latest" ]]; then
    WAGA_RAW_BASE="https://github.com/${WAGA_REPO}/releases/latest/download"
  else
    WAGA_RAW_BASE="https://github.com/${WAGA_REPO}/releases/download/${WAGA_RELEASE_TAG}"
  fi
fi
WAGA_PINNED_SIGNERS_DEFAULT='waga-release@3x-ui-waga ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIIkTEyhu1783GyWx++i4Fh3/lppN4b7GtAOLEV3JdM1M'

MANDATORY_FILES=(
  "VERSION"
  "scripts/waga.sh"
  "scripts/waga-install.sh"
  "scripts/waga-sub.py"
  "tools/backup_crypto.py"
  "tools/core-compat.sh"
  "data/domains.json"
  "data/routing.json"
)

log() { printf '[waga-install] %s\\n' "$*"; }
die() { printf '[waga-install] ERROR: %s\\n' "$*" >&2; exit 1; }

waga_install_verify_stage() {
  local stage_dir="$1"
  local sums_file="${stage_dir}/SHA256SUMS"
  local sig_file="${stage_dir}/SHA256SUMS.sig"

  [[ -s "$sums_file" && -s "$sig_file" ]] || die "Отсутствуют SHA256SUMS или SHA256SUMS.sig — установка запрещена."
  command -v ssh-keygen >/dev/null 2>&1 || die "Требуется ssh-keygen (OpenSSH) для проверки подписи Ed25519."
  command -v sha256sum >/dev/null 2>&1 || die "Требуется sha256sum."

  local clean_sums signers_tmp
  clean_sums=$(mktemp /tmp/waga_install_sums.XXXXXX)
  signers_tmp=$(mktemp /tmp/waga_install_signers.XXXXXX)
  tr -d '\\r' <"$sums_file" >"$clean_sums"

  if [[ -f /etc/waga/allowed_signers ]]; then
    cp -f /etc/waga/allowed_signers "$signers_tmp"
  else
    printf '%s\\n' "${WAGA_PINNED_SIGNERS:-$WAGA_PINNED_SIGNERS_DEFAULT}" >"$signers_tmp"
  fi
  chmod 600 "$signers_tmp"

  local signer_id="${WAGA_SIGNER_IDENTITY:-waga-release@3x-ui-waga}"
  if ! ssh-keygen -Y verify -f "$signers_tmp" -I "$signer_id" -n "waga-release" -s "$sig_file" <"$sums_file" >/dev/null 2>&1; then
    rm -f "$signers_tmp" "$clean_sums"
    die "Цифровая подпись Ed25519 SHA256SUMS.sig не прошла проверку!"
  fi
  rm -f "$signers_tmp"

  local rel
  for rel in "${MANDATORY_FILES[@]}"; do
    [[ -f "${stage_dir}/${rel}" ]] || { rm -f "$clean_sums"; die "Отсутствует обязательный файл релиза: ${rel}"; }
    grep -Eq "^[0-9a-f]{64}[[:space:]]+${rel}$" "$clean_sums" || { rm -f "$clean_sums"; die "Файл ${rel} не зафиксирован в SHA256SUMS."; }
  done

  if ! (cd "$stage_dir" && sha256sum -c "$clean_sums" >/dev/null 2>&1); then
    rm -f "$clean_sums"
    die "Контрольная сумма SHA-256 не совпадает с SHA256SUMS!"
  fi
  rm -f "$clean_sums"
}

waga_install_init_security() {
  install -d -m 700 /etc/waga /var/backups/waga /var/lib/waga
  install -d -m 755 /usr/local/share/waga /usr/local/share/waga/tools

  if [[ ! -s /etc/waga/backup.key ]]; then
    (
      umask 077
      if command -v openssl >/dev/null 2>&1; then
        openssl rand -base64 32 >/etc/waga/backup.key
      else
        python3 -c 'import secrets; print(secrets.token_urlsafe(32))' >/etc/waga/backup.key
      fi
    )
    chown root:root /etc/waga/backup.key
    chmod 600 /etc/waga/backup.key
    log "Создан ключ шифрования резервных копий /etc/waga/backup.key (0600)."
  fi

  if [[ ! -f /etc/waga/allowed_signers ]]; then
    printf '%s\\n' "$WAGA_PINNED_SIGNERS_DEFAULT" >/etc/waga/allowed_signers
    chown root:root /etc/waga/allowed_signers
    chmod 644 /etc/waga/allowed_signers
  fi
}

waga_install_deploy_from_dir() {
  local src_dir="$1"
  waga_install_verify_stage "$src_dir"
  waga_install_init_security

  install -m 755 "${src_dir}/scripts/waga.sh" /usr/local/bin/waga
  install -m 755 "${src_dir}/scripts/waga-install.sh" /usr/local/bin/waga-install
  install -m 755 "${src_dir}/scripts/waga-sub.py" /usr/local/bin/waga-sub.py
  install -m 755 "${src_dir}/tools/backup_crypto.py" /usr/local/share/waga/tools/backup_crypto.py
  install -m 755 "${src_dir}/tools/core-compat.sh" /usr/local/share/waga/tools/core-compat.sh
  install -m 644 "${src_dir}/data/domains.json" /usr/local/share/waga/domains.json
  install -m 644 "${src_dir}/data/routing.json" /usr/local/share/waga/routing.json

  local ver
  ver=$(tr -d ' \\t\\r\\n' <"${src_dir}/VERSION")
  log "WAGA v${ver} успешно установлен и верифицирован (Ed25519 + SHA256SUMS)."
}

main() {
  if [[ "${1:-}" == "--help" || "${1:-}" == "-h" ]]; then
    cat <<'HELP'
Использование: waga-install.sh [--local-dir <dir>]
  Без аргументов скачивает подписанный релиз WAGA из GitHub Releases,
  проверяет Ed25519 и SHA256SUMS и устанавливает компоненты в /usr/local/bin и /usr/local/share/waga.
HELP
    return 0
  fi

  [[ ${EUID:-$(id -u)} -eq 0 ]] || die "Запустите установщик от имени root."

  if [[ "${1:-}" == "--local-dir" ]]; then
    [[ -n "${2:-}" && -d "${2:-}" ]] || die "Укажите существующий каталог после --local-dir"
    waga_install_deploy_from_dir "$2"
    return 0
  fi

  local stage_dir
  stage_dir=$(mktemp -d /tmp/waga-install.XXXXXX)
  trap 'rm -rf "$stage_dir"' EXIT

  mkdir -p "${stage_dir}/scripts" "${stage_dir}/tools" "${stage_dir}/data"
  curl -fsSL --retry 3 --connect-timeout 10 --max-time 30 "${WAGA_RAW_BASE}/SHA256SUMS" -o "${stage_dir}/SHA256SUMS"
  curl -fsSL --retry 3 --connect-timeout 10 --max-time 30 "${WAGA_RAW_BASE}/SHA256SUMS.sig" -o "${stage_dir}/SHA256SUMS.sig"

  local rel base_name
  for rel in "${MANDATORY_FILES[@]}"; do
    base_name="$(basename "$rel")"
    if ! curl -fsSL --retry 3 --connect-timeout 10 --max-time 30 "${WAGA_RAW_BASE}/${base_name}" -o "${stage_dir}/${rel}" 2>/dev/null; then
      curl -fsSL --retry 3 --connect-timeout 10 --max-time 30 "${WAGA_RAW_BASE}/${rel}" -o "${stage_dir}/${rel}"
    fi
  done

  waga_install_deploy_from_dir "$stage_dir"
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  main "$@"
fi
"""

SENTINEL_V162 = """# ==============================================================================
# WAGA Module: 4-Level Sentinel Health Engine & Anti-Loop Self-Healing (v1.6.2)
# ==============================================================================

WAGA_SENTINEL_STATE_DIR="${WAGA_SENTINEL_STATE_DIR:-/var/lib/waga/sentinel}"
WAGA_SUB_NODES_CONF="${WAGA_SUB_NODES_CONF:-/etc/waga/sub-nodes.conf}"
WAGA_SENTINEL_MAX_RESTARTS="${WAGA_SENTINEL_MAX_RESTARTS:-3}"
WAGA_SENTINEL_WINDOW_SEC="${WAGA_SENTINEL_WINDOW_SEC:-600}"

_waga_sentinel_check_port() {
  local port="$1" proto="${2:-tcp}"
  if [[ "$proto" == "udp" ]]; then
    ss -H -uln 2>/dev/null | awk '{print $4}' | grep -qE "(:|\\])${port}$"
  else
    ss -H -tln 2>/dev/null | awk '{print $4}' | grep -qE "(:|\\])${port}$"
  fi
}

_waga_sentinel_probe_local() {
  local port="$1"
  timeout 3 bash -c "exec 3<>/dev/tcp/127.0.0.1/${port}" 2>/dev/null
}

_waga_sentinel_probe_tls() {
  local host="$1" port="${2:-443}" sni="${3:-$1}"
  command -v openssl >/dev/null 2>&1 || return 0
  timeout 4 openssl s_client -connect "${host}:${port}" -servername "${sni}" </dev/null >/dev/null 2>&1
}

_waga_sentinel_can_restart() {
  local unit="$1"
  local max_restarts="${WAGA_SENTINEL_MAX_RESTARTS:-3}"
  local window_sec="${WAGA_SENTINEL_WINDOW_SEC:-600}"
  mkdir -p "$WAGA_SENTINEL_STATE_DIR"
  local stamp_file="${WAGA_SENTINEL_STATE_DIR}/${unit}.restarts"
  local now cutoff count
  now=$(date +%s)
  cutoff=$((now - window_sec))
  touch "$stamp_file"
  awk -v cutoff="$cutoff" '$1 >= cutoff' "$stamp_file" >"${stamp_file}.tmp" && mv "${stamp_file}.tmp" "$stamp_file"
  count=$(wc -l <"$stamp_file" | tr -d ' ')
  if (( count >= max_restarts )); then
    return 1
  fi
  echo "$now" >>"$stamp_file"
  return 0
}

_waga_sentinel_update_sub_nodes() {
  mkdir -p "$WAGA_SENTINEL_STATE_DIR"
  local dead_file="${WAGA_SENTINEL_STATE_DIR}/dead_nodes.list"
  : >"$dead_file"
  [[ -f "$WAGA_SUB_NODES_CONF" ]] || return 0
  local host port label
  while IFS='|' read -r host port label || [[ -n "${host:-}" ]]; do
    host="${host//$'\r'/}"
    port="${port//$'\r'/}"
    [[ -z "$host" || "$host" == \\#* ]] && continue
    port="${port:-443}"
    if ! timeout 4 bash -c "exec 3<>/dev/tcp/${host}/${port}" 2>/dev/null; then
      echo "$host" >>"$dead_file"
    fi
  done <"$WAGA_SUB_NODES_CONF"
}

_waga_sentinel_check_integrity() {
  local ok=1
  if command -v nginx >/dev/null 2>&1 && [[ -f /etc/nginx/nginx.conf ]]; then
    if ! nginx -t >/dev/null 2>&1; then
      echo "nginx_config_invalid"
      ok=0
    fi
  fi
  if command -v sqlite3 >/dev/null 2>&1 && [[ -f /etc/x-ui/x-ui.db ]]; then
    local qcheck
    qcheck=$(sqlite3 -cmd ".timeout 2000" /etc/x-ui/x-ui.db "PRAGMA quick_check;" 2>/dev/null | head -n1 || echo "err")
    if [[ "$qcheck" != "ok" ]]; then
      echo "xui_db_corrupt"
      ok=0
    fi
  fi
  (( ok == 1 ))
}

_waga_sentinel_heal_unit() {
  local unit="$1"
  if _waga_sentinel_can_restart "$unit"; then
    systemctl restart "$unit" 2>/dev/null || true
    return 0
  fi
  return 1
}

waga_sentinel_run() {
  local mode="${1:-check}"
  local lock_dir="/run/lock"
  [[ -w "$lock_dir" ]] || lock_dir="/tmp"
  local lock_file="${lock_dir}/waga-sentinel.lock"
  mkdir -p "$WAGA_SENTINEL_STATE_DIR"

  if command -v flock >/dev/null 2>&1; then
    exec 9>"$lock_file"
    if ! flock -n 9; then
      exec 9>&-
      echo "Sentinel уже выполняется"
      return 0
    fi
    trap 'exec 9>&- 2>/dev/null || true' RETURN
  fi

  local issues=()
  local healed=()
  local blocked=()
  local l1_ok=1 l2_ok=1 l3_ok=1 l4_ok=1
  local xui_proc=0 xray_proc=0 nginx_proc=0 sub_proc=0
  local need_nginx=0 need_sub=0

  # --- Level 1: Systemd & Process Health ---
  systemctl is-active --quiet x-ui 2>/dev/null && xui_proc=1
  pgrep -f '[x]ray' >/dev/null 2>&1 && xray_proc=1

  if [[ -f /etc/nginx/conf.d/waga-stream.conf || -f /etc/nginx/streams-enabled/waga-stream.conf ]] || systemctl is-enabled --quiet nginx 2>/dev/null; then
    need_nginx=1
    systemctl is-active --quiet nginx 2>/dev/null && nginx_proc=1
  else
    systemctl is-active --quiet nginx 2>/dev/null && nginx_proc=1
  fi

  if systemctl is-enabled --quiet waga-sub 2>/dev/null || [[ -f /etc/waga-sub/sub.env ]]; then
    need_sub=1
    systemctl is-active --quiet waga-sub 2>/dev/null && sub_proc=1
  else
    systemctl is-active --quiet waga-sub 2>/dev/null && sub_proc=1
  fi

  if (( xui_proc == 0 )); then issues+=("x-ui_down"); l1_ok=0; fi
  if (( xray_proc == 0 )); then issues+=("xray_down"); l1_ok=0; fi
  if (( need_nginx == 1 && nginx_proc == 0 )); then issues+=("nginx_down"); l1_ok=0; fi
  if (( need_sub == 1 && sub_proc == 0 )); then issues+=("waga-sub_down"); l1_ok=0; fi

  # --- Level 2: Local Socket & Loopback Port Probes (pipefail-safe) ---
  if (( xray_proc == 1 )); then
    local listen_ports
    listen_ports=$({ ss -H -tlnp 2>/dev/null | grep -i xray || true; } | awk '{print $4}' | sed -E 's/.*:([0-9]+)$/\\1/' | sort -u)
    if [[ -z "$listen_ports" ]]; then
      issues+=("xray_no_ports")
      l2_ok=0
    else
      local p
      for p in $listen_ports; do
        if ! _waga_sentinel_probe_local "$p"; then
          issues+=("xray_port_${p}_unresponsive")
          l2_ok=0
        fi
      done
    fi
  fi

  if (( sub_proc == 1 )); then
    local sub_port="${WAGA_SUB_PORT:-8843}"
    if ! _waga_sentinel_probe_local "$sub_port"; then
      issues+=("waga-sub_port_${sub_port}_unresponsive")
      l2_ok=0
    fi
  fi

  # --- Level 3: External Nodes & Optional TLS/SNI Probe ---
  _waga_sentinel_update_sub_nodes
  if [[ -s "${WAGA_SENTINEL_STATE_DIR}/dead_nodes.list" ]]; then
    l3_ok=0
  fi
  if [[ "${WAGA_SENTINEL_TLS_CHECK:-0}" == "1" && -n "${WAGA_TLS_PROBE_HOST:-}" ]]; then
    if ! _waga_sentinel_probe_tls "${WAGA_TLS_PROBE_HOST}" "${WAGA_TLS_PROBE_PORT:-443}" "${WAGA_TLS_PROBE_SNI:-$WAGA_TLS_PROBE_HOST}"; then
      issues+=("external_tls_handshake_failed")
      l3_ok=0
    fi
  fi

  # --- Level 4: Configuration & Database Integrity ---
  local integrity_out item
  integrity_out=$(_waga_sentinel_check_integrity || true)
  if [[ -n "$integrity_out" ]]; then
    l4_ok=0
    for item in $integrity_out; do
      issues+=("$item")
    done
  fi

  if [[ "$mode" == "--json" ]]; then
    printf '{"ok":%s,"L1_procs":%d,"L2_ports":%d,"L3_external":%d,"L4_integrity":%d,"xui":%d,"xray":%d,"nginx":%d,"waga_sub":%d,"issues":"%s"}\\n' \
      "$([[ ${#issues[@]} -eq 0 ]] && echo true || echo false)" \
      "$l1_ok" "$l2_ok" "$l3_ok" "$l4_ok" \
      "$xui_proc" "$xray_proc" "$nginx_proc" "$sub_proc" \
      "${issues[*]:-none}"
    return 0
  fi

  if (( ${#issues[@]} == 0 )); then
    echo "✓ Sentinel (4-Level): все службы, порты и конфигурации работают штатно."
    return 0
  fi

  echo "! Sentinel обнаружил проблемы: ${issues[*]}"
  if [[ "$mode" == "heal" ]]; then
    local issue_str=" ${issues[*]} "

    if [[ "$issue_str" == *" xui_db_corrupt "* ]]; then
      blocked+=("x-ui:db_corrupt")
    elif [[ "$issue_str" == *" x-ui_down "* || "$issue_str" == *" xray_down "* || "$issue_str" == *" xray_no_ports "* || "$issue_str" == *" xray_port_"* ]]; then
      if _waga_sentinel_heal_unit "x-ui"; then
        healed+=("x-ui")
        sleep 2
      else
        blocked+=("x-ui")
      fi
    fi

    if [[ "$issue_str" == *" nginx_config_invalid "* ]]; then
      blocked+=("nginx:config_invalid")
    elif [[ "$issue_str" == *" nginx_down "* ]]; then
      if _waga_sentinel_heal_unit "nginx"; then
        healed+=("nginx")
      else
        blocked+=("nginx")
      fi
    fi

    if [[ "$issue_str" == *" waga-sub_down "* || "$issue_str" == *" waga-sub_port_"* ]]; then
      if _waga_sentinel_heal_unit "waga-sub"; then
        healed+=("waga-sub")
      else
        blocked+=("waga-sub")
      fi
    fi

    if (( ${#healed[@]} > 0 )); then
      echo "↻ Sentinel выполнил контролируемый перезапуск: ${healed[*]}"
    fi

    if (( ${#blocked[@]} > 0 )); then
      echo "✗ Sentinel заблокировал авторестарт (анти-луп или ошибка целостности): ${blocked[*]}" >&2
      if declare -F waga_tg_send >/dev/null 2>&1; then
        waga_tg_send "🚨 Sentinel: автоперезапуск заблокирован (${blocked[*]})! Проблемы: ${issues[*]}"
      fi
      return 1
    fi
  fi
  return 1
}
"""

BUILD_WAGA_V162 = """#!/usr/bin/env bash
set -Eeuo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WAGA_MAIN="${ROOT_DIR}/scripts/waga.sh"
VERSION_FILE="${ROOT_DIR}/VERSION"
LIB_DIR="${ROOT_DIR}/scripts/lib"
MOD_DIR="${ROOT_DIR}/scripts/modules"

[[ -f "$WAGA_MAIN" ]] || { echo "ERROR: Не найден $WAGA_MAIN" >&2; exit 1; }

if [[ -f "$VERSION_FILE" ]]; then
  VER="$(tr -d '[:space:]' < "$VERSION_FILE")"
  if [[ "$VER" =~ ^[0-9]+\\.[0-9]+\\.[0-9]+$ ]]; then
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
trap 'rm -f "$TMP_BODY" "$TMP_MAIN"' EXIT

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
_waga_render_main_menu() {
  local selected="${1:-0}"
  local cols="${COLUMNS:-80}"
  local ver="${WAGA_VERSION:-1.6.2}"
  local items=(
    "1) Пользователи (добавить / список / ссылки / лимиты)"
    "2) Сеть и SNI (REALITY / XHTTP / ротация SNI / порты)"
    "3) Подписки и QR (waga-sub / шаблоны / приложения)"
    "4) Безопасность и бэкапы (AES-256-GCM / Telegram / Sentinel)"
    "5) Диагностика и обновление (doctor / fix / update)"
    "0) Выход"
  )
  local width=$(( cols < 60 ? 58 : (cols > 96 ? 94 : cols - 2) ))
  local border
  printf -v border '%*s' "$width" ''
  border=${border// /-}
  printf '+%s+\\n' "$border"
  printf '| WAGA v%s · Main Menu (active=%s, cols=%s)\\n' "$ver" "$selected" "$cols"
  printf '+%s+\\n' "$border"
  local idx=0 item mark
  for item in "${items[@]}"; do
    mark=" "
    [[ "$idx" == "$selected" ]] && mark=">"
    printf '| %s %s\\n' "$mark" "$item"
    idx=$((idx + 1))
  done
  printf '+%s+\\n' "$border"
}

main() {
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
      done < <(sni_targets | awk -F'\\t' '$2 == "self" {print $1}') ;;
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
"""

CORE_COMPAT_V162 = """#!/usr/bin/env bash
set -Eeuo pipefail

# Безопасная проверка совместимости ядра в изолированном /tmp без остановки боевого x-ui
WORK_DIR=$(mktemp -d /tmp/waga-compat-XXXXXX)
trap 'rm -rf "$WORK_DIR"' EXIT

XRAY_BIN="${1:-}"
if [[ -z "$XRAY_BIN" ]]; then
  for cand in /usr/local/x-ui/bin/xray-linux-amd64 /usr/local/x-ui/bin/xray-linux-arm64 "$(command -v xray 2>/dev/null || true)"; do
    if [[ -n "$cand" && -x "$cand" ]]; then
      XRAY_BIN="$cand"
      break
    fi
  done
fi

if [[ -z "$XRAY_BIN" || ! -x "$XRAY_BIN" ]]; then
  echo '{"ok":false,"error":"xray_binary_not_found"}'
  exit 1
fi

TEST_PORT=0
for _ in 1 2 3 4 5; do
  cand_port=$(( 49152 + (RANDOM % 10000) ))
  if ! ss -H -tln 2>/dev/null | awk '{print $4}' | grep -qE "(:|\\])${cand_port}$"; then
    TEST_PORT=$cand_port
    break
  fi
done
(( TEST_PORT > 0 )) || TEST_PORT=54321

cat >"$WORK_DIR/config.json" <<EOF
{
  "log": {"loglevel": "error"},
  "inbounds": [{
    "listen": "127.0.0.1",
    "port": ${TEST_PORT},
    "protocol": "dokodemo-door",
    "settings": {"address": "127.0.0.1", "port": 80, "network": "tcp"}
  }],
  "outbounds": [{"protocol": "freedom"}]
}
EOF

"$XRAY_BIN" run -test -config "$WORK_DIR/config.json" >/dev/null 2>&1
XRAY_VER=$("$XRAY_BIN" version | head -n1 | awk '{print $2}')
echo "{\\"ok\\":true,\\"isolated\\":true,\\"port\\":${TEST_PORT},\\"xray\\":\\"${XRAY_VER}\\"}"
"""

TG_VERIFY_AND_SCRIPT_FIX = """_waga_tg_backup_verify() {
  local target="${1:-}"
  local key_file="/etc/waga/backup.key"
  [[ -s "$key_file" ]] || { echo "ERROR: Не найден ключ $key_file" >&2; return 1; }
  local crypto_py
  crypto_py=$(_waga_find_backup_crypto) || { echo "ERROR: Не найден backup_crypto.py" >&2; return 1; }

  if [[ -z "$target" ]]; then
    target=$(ls -1t /var/backups/waga/waga-backup-*.tar.gz.gcm 2>/dev/null | head -n1 || true)
  fi
  [[ -f "$target" ]] || { echo "ERROR: Файл резервной копии не найден: ${target:-<none>}" >&2; return 1; }

  python3 "$crypto_py" verify -i "$target" -k "$key_file"
  local tmp_dec
  tmp_dec=$(mktemp /tmp/waga-verify.XXXXXX.tar.gz)
  trap 'rm -f "$tmp_dec"' RETURN
  python3 "$crypto_py" decrypt -i "$target" -o "$tmp_dec" -k "$key_file"
  tar -tzf "$tmp_dec" >/dev/null
  say "Резервная копия прошла криптографическую и архивную проверку: $target"
}
"""

RENDER_MENU_SHIM = """_waga_render_main_menu() {
  local selected="${1:-0}"
  local cols="${COLUMNS:-80}"
  local ver="${WAGA_VERSION:-1.6.2}"
  local items=(
    "1) Пользователи (добавить / список / ссылки / лимиты)"
    "2) Сеть и SNI (REALITY / XHTTP / ротация SNI / порты)"
    "3) Подписки и QR (waga-sub / шаблоны / приложения)"
    "4) Безопасность и бэкапы (AES-256-GCM / Telegram / Sentinel)"
    "5) Диагностика и обновление (doctor / fix / update)"
    "0) Выход"
  )
  local width=$(( cols < 60 ? 58 : (cols > 96 ? 94 : cols - 2) ))
  local border
  printf -v border '%*s' "$width" ''
  border=${border// /-}
  printf '+%s+\\n' "$border"
  printf '| WAGA v%s · Main Menu (active=%s, cols=%s)\\n' "$ver" "$selected" "$cols"
  printf '+%s+\\n' "$border"
  local idx=0 item mark
  for item in "${items[@]}"; do
    mark=" "
    [[ "$idx" == "$selected" ]] && mark=">"
    printf '| %s %s\\n' "$mark" "$item"
    idx=$((idx + 1))
  done
  printf '+%s+\\n' "$border"
}
"""


def find_bash() -> str | None:
    for cand in (
        shutil.which("bash"),
        r"C:\Program Files\Git\bin\bash.exe",
        r"C:\Program Files\Git\usr\bin\bash.exe",
    ):
        if cand and Path(cand).exists() and "system32" not in cand.lower():
            return cand
    return None


def backup_existing(stamp: str) -> None:
    bdir = ROOT / ".waga-backups" / f"patch0016-v1.6.2-{stamp}"
    bdir.mkdir(parents=True, exist_ok=True)
    for f in (VERSION_FILE, WAGA_SH, INSTALL_SH, SENTINEL_SH, BUILD_SH, COMPAT_SH, SHA256_FILE, TEST_SEC):
        if f.exists():
            shutil.copy2(f, bdir / f.name)


def patch_waga_sh() -> None:
    if not WAGA_SH.exists():
        raise FileNotFoundError(f"Не найден {WAGA_SH}")
    txt = WAGA_SH.read_text(encoding="utf-8").replace("\r\n", "\n")

    # 1. Добавляем _waga_tg_backup_verify перед sec_tg_backup(), если отсутствует
    if "_waga_tg_backup_verify()" not in txt:
        txt, n = re.subn(
            r"^sec_tg_backup\(\)\s*\{",
            TG_VERIFY_AND_SCRIPT_FIX + "\nsec_tg_backup() {",
            txt,
            count=1,
            flags=re.MULTILINE,
        )
        if n == 0:
            raise RuntimeError("Не найдена функция sec_tg_backup() в scripts/waga.sh")

    # 2. Усиливаем генерируемый /usr/local/bin/waga-tg-backup.sh (umask 077 + /root/waga.txt)
    txt = txt.replace(
        'tar -czf "$tmp/payload.tar.gz" -C "$tmp/snap" .',
        '[[ -f /root/waga.txt ]] && { mkdir -p "$tmp/snap/root"; cp -a /root/waga.txt "$tmp/snap/root/"; }\n'
        'umask 077\n'
        'tar -czf "$tmp/payload.tar.gz" -C "$tmp/snap" .',
    )

    if "_waga_render_main_menu()" not in _h:
        txt = re.sub(r'^((?:readonly\s+)?WAGA_VERSION="[^"]*")', r"\1\n\n" + RENDER_MENU_SHIM.strip(), txt, count=1, flags=re.MULTILINE)
    # 3. Добавляем _waga_render_main_menu() перед main(), если отсутствует
    if "_waga_render_main_menu()" not in txt:
        txt, n = re.subn(
            r"^([^\n]*--source-only[^\n]*return[^\n]*)$",
            RENDER_MENU_SHIM + r"\n\1",
            txt,
            count=1,
            flags=re.MULTILINE,
        )
        if n == 0:
            raise RuntimeError("Не найдена функция main() в scripts/waga.sh")

    WAGA_SH.write_text(txt, encoding="utf-8", newline="\n")
    print(f"[PATCHED] {WAGA_SH}")


def write_updated_files() -> None:
    VERSION_FILE.write_text(NEW_VERSION + "\n", encoding="utf-8", newline="\n")
    INSTALL_SH.write_text(WAGA_INSTALL_V162.replace("\r\n", "\n"), encoding="utf-8", newline="\n")
    SENTINEL_SH.write_text(SENTINEL_V162.replace("\r\n", "\n"), encoding="utf-8", newline="\n")
    BUILD_SH.write_text(BUILD_WAGA_V162.replace("\r\n", "\n"), encoding="utf-8", newline="\n")
    COMPAT_SH.write_text(CORE_COMPAT_V162.replace("\r\n", "\n"), encoding="utf-8", newline="\n")

    for p in (INSTALL_SH, BUILD_SH, COMPAT_SH):
        os.chmod(p, 0o755)

    # Удаляем случайный дубликат ci (1).yml из корня, если он присутствует
    dup_ci = ROOT / "ci (1).yml"
    if dup_ci.exists():
        dup_ci.unlink()
        print(f"[REMOVED] {dup_ci}")


def regenerate_sha256sums() -> None:
    lines = []
    for rel in sorted(MANDATORY_FILES):
        fpath = ROOT / rel
        if not fpath.exists():
            raise FileNotFoundError(f"Отсутствует обязательный файл: {fpath}")
        digest = hashlib.sha256(fpath.read_bytes()).hexdigest()
        lines.append(f"{digest}  {rel}")
    SHA256_FILE.write_text("\n".join(lines) + "\n", encoding="utf-8", newline="\n")
    print(f"[UPDATED] {SHA256_FILE}")


def append_v162_tests() -> None:
    if not TEST_SEC.exists():
        return
    txt = TEST_SEC.read_text(encoding="utf-8").replace("\r\n", "\n")
    if "def test_v162_release_fixes" in txt:
        return
    extra = """

def test_v162_release_fixes():
    from pathlib import Path
    import shutil
    import subprocess

    assert (ROOT / "VERSION").read_text(encoding="utf-8").strip() == "1.6.2"
    assert not (ROOT / "ci (1).yml").exists(), "Duplicate ci (1).yml in repo root must be removed"

    install_txt = (ROOT / "scripts" / "waga-install.sh").read_text(encoding="utf-8")
    assert "releases/latest/download" in install_txt
    assert "releases/download/" in install_txt

    sentinel_txt = (ROOT / "scripts" / "lib" / "sentinel.sh").read_text(encoding="utf-8")
    assert "grep -i xray || true" in sentinel_txt

    waga_txt = (ROOT / "scripts" / "waga.sh").read_text(encoding="utf-8")
    assert "_waga_tg_backup_verify()" in waga_txt
    assert "_waga_render_main_menu()" in waga_txt

    bash_exe = None
    for cand in (
        shutil.which("bash"),
        r"C:\\Program Files\\Git\\bin\\bash.exe",
        r"C:\\Program Files\\Git\\usr\\bin\\bash.exe",
    ):
        if cand and Path(cand).exists() and "system32" not in cand.lower():
            bash_exe = cand
            break
    if bash_exe:
        for cols in (60, 80, 100):
            env = dict(os.environ, NO_COLOR="1", WAGA_ASCII="1", WAGA_BANNER="0", COLUMNS=str(cols))
            res = subprocess.run(
                [bash_exe, "-ec", "source scripts/waga.sh --source-only; _waga_render_main_menu 0"],
                cwd=str(ROOT),
                env=env,
                capture_output=True,
                text=True,
                encoding="utf-8",
                check=True,
            )
            assert "WAGA v1.6.2" in res.stdout
"""
    TEST_SEC.write_text(txt.rstrip() + extra + "\n", encoding="utf-8", newline="\n")
    print(f"[UPDATED] {TEST_SEC}")


def main() -> int:
    stamp = time.strftime("%Y%m%d-%H%M%S")
    backup_existing(stamp)
    write_updated_files()
    patch_waga_sh()

    bash_exe = find_bash()
    if bash_exe:
        subprocess.run([bash_exe, "tools/build-waga.sh"], cwd=str(ROOT), check=True)
        for sh_rel in ("scripts/waga.sh", "scripts/waga-install.sh", "scripts/lib/sentinel.sh", "tools/build-waga.sh", "tools/core-compat.sh"):
            subprocess.run([bash_exe, "-n", sh_rel], cwd=str(ROOT), check=True)
        print("[OK] Сборка scripts/waga.sh и проверка синтаксиса bash -n выполнены.")

    regenerate_sha256sums()
    append_v162_tests()
    subprocess.run([sys.executable, "-m", "pytest", "-v", "tests/"], cwd=str(ROOT), check=True)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())