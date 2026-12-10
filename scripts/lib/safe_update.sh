#!/usr/bin/env bash
# ==============================================================================
# WAGA Module: Checkpoint & Auto-Rollback on Update Failure (v1.5.5)
# ==============================================================================

waga_create_update_checkpoint() {
  local label="${1:-update}"
  local bdir="/var/backups/waga"
  mkdir -p "$bdir"
  local archive="${bdir}/pre-${label}-$(date +%Y%m%d-%H%M%S).tar.gz"
  local items=()
  [[ -f /usr/local/bin/waga ]] && items+=("/usr/local/bin/waga")
  [[ -f /etc/x-ui/x-ui.db ]] && items+=("/etc/x-ui/x-ui.db")
  [[ -d /etc/waga ]] && items+=("/etc/waga")
  [[ -f /usr/local/bin/waga-sub.py ]] && items+=("/usr/local/bin/waga-sub.py")
  [[ -d /usr/local/lib/waga-sub ]] && items+=("/usr/local/lib/waga-sub")
  [[ -d /etc/waga-sub ]] && items+=("/etc/waga-sub")
  if (( ${#items[@]} > 0 )); then
    tar -czf "$archive" "${items[@]}" 2>/dev/null || true
    chmod 600 "$archive" 2>/dev/null || true
    echo "$archive"
  fi
}

waga_verify_or_rollback() {
  local archive="$1"
  sleep 2
  if declare -F waga_sentinel_run >/dev/null 2>&1; then
    if waga_sentinel_run check >/dev/null 2>&1; then
      echo "✓ Проверка Sentinel после обновления пройдена."
      if declare -F waga_tg_send >/dev/null 2>&1; then
        waga_tg_send "✅ Обновление успешно завершено и подтверждено Sentinel."
      fi
      return 0
    fi
  fi

  echo "✗ Ошибка после обновления! Выполняю автоматический откат из ${archive}..." >&2
  if [[ -n "$archive" && -f "$archive" ]]; then
    tar -xzf "$archive" -C / 2>/dev/null || true
    chmod +x /usr/local/bin/waga 2>/dev/null || true
    systemctl restart x-ui nginx waga-sub 2>/dev/null || true
  fi
  if declare -F waga_tg_send >/dev/null 2>&1; then
    waga_tg_send "⚠️ Сбой после обновления! Выполнен автоматический откат из контрольной точки."
  fi
  return 1
}
# WAGA_SAFE_UPDATE_V166: SQLite Online Backup API + строгая проверка архива checkpoint + верификация служб при rollback
_waga_sqlite_online_snapshot() {
  local src_db="${1:-/etc/x-ui/x-ui.db}"
  local dst_db="${2:-}"
  [[ -f "$src_db" && -n "$dst_db" ]] || return 1
  python3 - "$src_db" "$dst_db" <<'PY'
import sqlite3, sys
src = sqlite3.connect(sys.argv[1], timeout=15.0)
dst = sqlite3.connect(sys.argv[2])
try:
    src.backup(dst)
finally:
    dst.close()
    src.close()
PY
}

waga_create_update_checkpoint() {
  local label="${1:-update}"
  local ckpt_root="/var/backups/waga/checkpoints"
  local ts ckpt_dir archive
  ts="$(date +%Y%m%d-%H%M%S)"
  ckpt_dir="${ckpt_root}/${label}-${ts}"
  archive="${ckpt_dir}/checkpoint.tar.gz"
  mkdir -p "$ckpt_dir"
  chmod 700 "$ckpt_root" "$ckpt_dir"

  local items=()
  if [[ -f /etc/x-ui/x-ui.db ]]; then
    _waga_sqlite_online_snapshot /etc/x-ui/x-ui.db "${ckpt_dir}/x-ui.db" || return 1
    items+=("${ckpt_dir}/x-ui.db")
  fi
  [[ -x /usr/local/bin/waga ]] && items+=("/usr/local/bin/waga")
  [[ -d /usr/local/lib/waga-sub ]] && items+=("/usr/local/lib/waga-sub")
  [[ -d /usr/local/share/waga ]] && items+=("/usr/local/share/waga")
  [[ -d /etc/waga ]] && items+=("/etc/waga")

  (( ${#items[@]} > 0 )) || return 1
  tar -czf "$archive" "${items[@]}" || return 1
  tar -tzf "$archive" >/dev/null || return 1
  printf '%s\n' "$ckpt_dir"
}

waga_verify_or_rollback() {
  local ckpt_dir="${1:-}"
  local ok=0

  if [[ -x /usr/local/bin/waga ]]; then
    bash -n /usr/local/bin/waga || ok=1
  fi
  if systemctl is-enabled --quiet x-ui 2>/dev/null; then
    systemctl is-active --quiet x-ui || ok=1
  fi
  if systemctl is-enabled --quiet waga-sub 2>/dev/null; then
    systemctl is-active --quiet waga-sub || ok=1
  fi

  if (( ok == 0 )); then
    return 0
  fi

  printf '[!] Обнаружен сбой после обновления — запускаю откат из %s...\n' "$ckpt_dir" >&2
  [[ -n "$ckpt_dir" && -f "${ckpt_dir}/checkpoint.tar.gz" ]] || return 1
  tar -tzf "${ckpt_dir}/checkpoint.tar.gz" >/dev/null || return 1
  tar -xzf "${ckpt_dir}/checkpoint.tar.gz" -C / || return 1

  if [[ -f "${ckpt_dir}/x-ui.db" ]]; then
    systemctl stop x-ui 2>/dev/null || true
    rm -f /etc/x-ui/x-ui.db-wal /etc/x-ui/x-ui.db-shm
    cp -f "${ckpt_dir}/x-ui.db" /etc/x-ui/x-ui.db
    chmod 600 /etc/x-ui/x-ui.db
  fi

  systemctl daemon-reload 2>/dev/null || true
  systemctl restart x-ui 2>/dev/null || true
  systemctl restart waga-sub 2>/dev/null || true
  systemctl is-enabled --quiet waga-bot 2>/dev/null && systemctl restart waga-bot 2>/dev/null || true

  if systemctl is-enabled --quiet x-ui 2>/dev/null && ! systemctl is-active --quiet x-ui; then
    printf '[!] КРИТИЧНО: x-ui не запустился даже после отката!\n' >&2
    return 1
  fi
  printf '[+] Откат успешно завершён, службы восстановлены.\n' >&2
  return 1
}
