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
