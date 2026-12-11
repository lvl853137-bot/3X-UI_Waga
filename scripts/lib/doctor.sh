# shellcheck shell=bash
# ==============================================================================
# WAGA Module: Unified Diagnostics (`waga doctor`) & Subscription QR (v1.5.4)
# ==============================================================================

_waga_check_secrets_perms() {
  local bad=()
  local f mode owner
  for f in /etc/waga/ddns.env /etc/x-ui/install-result.env /etc/waga/backup.key /etc/waga/tg.env /root/waga.txt; do
    [[ -e "$f" ]] || continue
    mode=$(stat -c '%a' "$f" 2>/dev/null || echo "000")
    owner=$(stat -c '%U:%G' "$f" 2>/dev/null || echo "unknown")
    if [[ "$mode" != "600" || "$owner" != "root:root" ]]; then
      bad+=("${f}(${mode},${owner})")
    fi
  done
  if (( ${#bad[@]} == 0 )); then
    echo "ok"
    return 0
  fi
  echo "${bad[*]}"
  return 1
}

_waga_check_sqlite_db() {
  local db="/etc/x-ui/x-ui.db"
  [[ -f "$db" ]] || { echo "missing"; return 0; }
  command -v sqlite3 >/dev/null 2>&1 || { echo "no_sqlite3"; return 0; }
  local res
  res=$(sqlite3 "$db" "PRAGMA integrity_check;" 2>/dev/null || echo "corrupt")
  echo "$res"
  [[ "$res" == "ok" ]]
}

_waga_check_mtu_dns() {
  local iface mtu dns_servers
  iface=$(ip route show default 2>/dev/null | awk '{print $5; exit}')
  mtu=$(cat "/sys/class/net/${iface}/mtu" 2>/dev/null || echo "1500")
  dns_servers=$(grep -E '^nameserver[[:space:]]+' /etc/resolv.conf 2>/dev/null | awk '{print $2}' | paste -sd ',' -)
  echo "iface=${iface:-none} mtu=${mtu} dns=${dns_servers:-none}"
}

waga_doctor() {
  local json_mode=0
  [[ "${1:-}" == "--json" ]] && json_mode=1

  local perms_res db_res net_res sentinel_res cert_days="n/a"
  perms_res=$(_waga_check_secrets_perms || true)
  db_res=$(_waga_check_sqlite_db || true)
  net_res=$(_waga_check_mtu_dns)
  sentinel_res=$(waga_sentinel_run --json 2>/dev/null || echo '{"ok":false}')

  local cert_file
  cert_file=$(find /etc/letsencrypt/live /root/cert -name "fullchain.pem" 2>/dev/null | head -n1 || true)
  if [[ -n "$cert_file" ]] && command -v openssl >/dev/null 2>&1; then
    local end_ts now_ts
    end_ts=$(date -d "$(openssl x509 -enddate -noout -in "$cert_file" 2>/dev/null | cut -d= -f2)" +%s 2>/dev/null || echo 0)
    now_ts=$(date +%s)
    (( end_ts > now_ts )) && cert_days=$(( (end_ts - now_ts) / 86400 ))
  fi

  if [[ "$cert_days" =~ ^[0-9]+$ ]] && (( cert_days < 14 )); then
    declare -F waga_tg_send >/dev/null 2>&1 && waga_tg_send "⚠️ TLS-сертификат истекает через ${cert_days} дн.!"
  fi

  if (( json_mode == 1 )); then
    printf '{"version":"%s","secrets_perms":"%s","sqlite_integrity":"%s","cert_days":"%s","network":"%s","sentinel":%s}\n' \
      "${WAGA_VERSION:-1.5.4}" "$perms_res" "$db_res" "$cert_days" "$net_res" "$sentinel_res"
    return 0
  fi

  echo "============================================================"
  echo "  WAGA DOCTOR · Диагностика узла (v${WAGA_VERSION:-1.5.4})"
  echo "============================================================"
  echo "  1. Права на секреты (600 root:root): ${perms_res}"
  echo "  2. Целостность базы x-ui.db:        ${db_res}"
  echo "  3. Срок TLS-сертификата (дней):     ${cert_days}"
  echo "  4. Сетевой стек (MTU / DNS):        ${net_res}"
  echo "  5. Sentinel (службы и порты):       ${sentinel_res}"
  echo "============================================================"
  if [[ "$perms_res" != "ok" ]]; then
    echo "  Подсказка: исправить права можно командой:"
    echo "  chmod 600 /etc/waga/*.env /etc/waga/*.key /root/waga.txt 2>/dev/null"
  fi
}

waga_show_sub_qr() {
  local url="${1:-}"
  [[ -n "$url" ]] || { echo "Укажите URL подписки: waga qr <url>" >&2; return 1; }
  echo "Ссылка подписки: $url"
  if command -v qrencode >/dev/null 2>&1; then
    qrencode -t ANSIUTF8 -m 2 "$url"
  else
    echo "(Установите qrencode для отображения QR в терминале: apt-get install -y qrencode)"
  fi
}
