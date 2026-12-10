#!/usr/bin/env bash
# Module: Telegram Bot, Sentinel (L1-L4 + UDP), Alert Cooldown & Encrypted TG Backups

_waga_tg_env_path() {
  if [[ -n "${WAGA_TG_ENV_FILE:-}" ]]; then
    printf '%s\n' "$WAGA_TG_ENV_FILE"
  elif [[ -n "${WAGA_ENV_FILE:-}" ]]; then
    printf '%s\n' "$WAGA_ENV_FILE"
  else
    printf '%s\n' "/etc/waga/tg.env"
  fi
}

_waga_tg_load_vars() {
  local tg_file legacy_file val=""
  tg_file="$(_waga_tg_env_path)"
  : "${TG_BOT_TOKEN:=}"
  : "${TG_CHAT_ID:=}"
  : "${TELEGRAM_BOT_TOKEN:=}"
  : "${TELEGRAM_CHAT_ID:=}"

  if [[ -f "$tg_file" ]]; then
    if [[ -z "$TG_BOT_TOKEN" ]]; then
      val="$(_waga_env_get "$tg_file" "TG_BOT_TOKEN" 2>/dev/null || _waga_env_get "$tg_file" "TELEGRAM_BOT_TOKEN" 2>/dev/null || _waga_env_get "$tg_file" "WAGA_TG_TOKEN" 2>/dev/null || true)"
      [[ -n "$val" ]] && TG_BOT_TOKEN="$val"
    fi
    if [[ -z "$TG_CHAT_ID" ]]; then
      val="$(_waga_env_get "$tg_file" "TG_CHAT_ID" 2>/dev/null || _waga_env_get "$tg_file" "TELEGRAM_CHAT_ID" 2>/dev/null || _waga_env_get "$tg_file" "WAGA_TG_CHAT_ID" 2>/dev/null || true)"
      [[ -n "$val" ]] && TG_CHAT_ID="$val"
    fi
  fi

  # Миграция из legacy /etc/waga/waga.env или /etc/waga/config.env при первом чтении
  if [[ -z "$TG_BOT_TOKEN" || -z "$TG_CHAT_ID" ]]; then
    for legacy_file in /etc/waga/waga.env /etc/waga/config.env; do
      [[ -f "$legacy_file" && "$legacy_file" != "$tg_file" ]] || continue
      if [[ -z "$TG_BOT_TOKEN" ]]; then
        val="$(_waga_env_get "$legacy_file" "TG_BOT_TOKEN" 2>/dev/null || _waga_env_get "$legacy_file" "TELEGRAM_BOT_TOKEN" 2>/dev/null || true)"
        [[ -n "$val" ]] && TG_BOT_TOKEN="$val"
      fi
      if [[ -z "$TG_CHAT_ID" ]]; then
        val="$(_waga_env_get "$legacy_file" "TG_CHAT_ID" 2>/dev/null || _waga_env_get "$legacy_file" "TELEGRAM_CHAT_ID" 2>/dev/null || true)"
        [[ -n "$val" ]] && TG_CHAT_ID="$val"
      fi
    done
    if [[ -n "$TG_BOT_TOKEN" && -n "$TG_CHAT_ID" && ! -f "$tg_file" ]]; then
      _waga_tg_save_vars "$TG_BOT_TOKEN" "$TG_CHAT_ID" >/dev/null 2>&1 || true
    fi
  fi

  TELEGRAM_BOT_TOKEN="$TG_BOT_TOKEN"
  TELEGRAM_CHAT_ID="$TG_CHAT_ID"
  return 0
}

_waga_tg_save_vars() {
  local new_token="${1:-}"
  local new_chat="${2:-}"
  local tg_file
  tg_file="$(_waga_tg_env_path)"

  _waga_env_set "$tg_file" "TG_BOT_TOKEN" "$new_token"
  _waga_env_set "$tg_file" "TG_CHAT_ID" "$new_chat"
  _waga_env_set "$tg_file" "TELEGRAM_BOT_TOKEN" "$new_token"
  _waga_env_set "$tg_file" "TELEGRAM_CHAT_ID" "$new_chat"

  TG_BOT_TOKEN="$new_token"
  TG_CHAT_ID="$new_chat"
  TELEGRAM_BOT_TOKEN="$new_token"
  TELEGRAM_CHAT_ID="$new_chat"
  return 0
}

_waga_tg_mask_token() {
  local tok="${1:-}"
  local len=${#tok}
  if (( len <= 10 )); then
    printf '***'
  else
    printf '%s***%s' "${tok:0:6}" "${tok:len-4:4}"
  fi
}

_waga_tg_send_raw() {
  local text="${1:-}"
  _waga_tg_load_vars
  if [[ -z "${TG_BOT_TOKEN:-}" || -z "${TG_CHAT_ID:-}" ]]; then
    return 1
  fi
  command -v curl >/dev/null 2>&1 || return 1

  local resp
  resp="$(curl -sS --max-time 15 --config - \
    --data-urlencode "chat_id=${TG_CHAT_ID}" \
    --data-urlencode "text=${text}" <<EOF 2>&1 || true
url = "https://api.telegram.org/bot${TG_BOT_TOKEN}/sendMessage"
request = "POST"
EOF
)"
  [[ "$resp" == *'"ok":true'* ]]
}

_waga_tg_send_test() {
  _waga_tg_load_vars
  if [[ -z "${TG_BOT_TOKEN:-}" || -z "${TG_CHAT_ID:-}" ]]; then
    printf '\n[!] Сначала укажите Bot Token и Chat ID (пункт 1).\n'
    return 1
  fi
  if ! command -v curl >/dev/null 2>&1; then
    printf '\n[!] Утилита curl не установлена.\n'
    return 1
  fi

  local host_label msg resp
  host_label="$(hostname 2>/dev/null || printf 'VPS')"
  msg="WAGA Sentinel (${host_label}): тестовое уведомление успешно доставлено (конфиг: $(_waga_tg_env_path))."

  resp="$(curl -sS --max-time 15 --config - \
    --data-urlencode "chat_id=${TG_CHAT_ID}" \
    --data-urlencode "text=${msg}" <<EOF 2>&1 || true
url = "https://api.telegram.org/bot${TG_BOT_TOKEN}/sendMessage"
request = "POST"
EOF
)"
  if [[ "$resp" == *'"ok":true'* ]]; then
    printf '\n[+] Тестовое сообщение успешно отправлено в Telegram (Chat ID: %s).\n' "$TG_CHAT_ID"
    return 0
  else
    printf '\n[!] Ошибка отправки в Telegram: %s\n' "$resp"
    return 1
  fi
}

# Антифлуд и дедупликация уведомлений Sentinel (Cooldown + Recovery summary)
_waga_tg_notify_unit() {
  local unit="${1:-unknown}"
  local state="${2:-DOWN}"
  local details="${3:-}"
  local state_dir="${WAGA_ALERT_STATE_DIR:-/run/waga/alert_state}"
  local cooldown="${WAGA_ALERT_COOLDOWN_SEC:-900}"
  local safe_unit state_file now prev_ts="" prev_state="" host_label

  mkdir -p "$state_dir" 2>/dev/null || {
    state_dir="/tmp/waga-alert-state"
    mkdir -p "$state_dir" 2>/dev/null || true
  }
  safe_unit="${unit//[^A-Za-z0-9_.-]/_}"
  state_file="${state_dir}/${safe_unit}.state"
  now="$(date +%s)"
  host_label="$(hostname 2>/dev/null || printf 'VPS')"

  if [[ -f "$state_file" ]]; then
    IFS='|' read -r prev_ts prev_state < "$state_file" || true
  fi

  if [[ "$state" == "OK" || "$state" == "RECOVERED" ]]; then
    if [[ "$prev_state" == "DOWN" ]]; then
      rm -f "$state_file" 2>/dev/null || true
      _waga_tg_send_raw "WAGA Sentinel (${host_label}): восстановлен сервис/узел ${unit}. ${details}" || true
    fi
    return 0
  fi

  if [[ "$prev_state" == "DOWN" && "$prev_ts" =~ ^[0-9]+$ ]]; then
    if (( now - prev_ts < cooldown )); then
      return 0
    fi
  fi

  printf '%s|DOWN\n' "$now" > "$state_file"
  _waga_tg_send_raw "WAGA Sentinel (${host_label}) [ALERT]: сбой ${unit}. ${details}" || true
  return 0
}

# Функциональная проверка TCP и UDP (WireGuard/AWG Type-1 Handshake / QUIC Initial)
_waga_sentinel_probe_endpoint() {
  local host="${1:-}"
  local port="${2:-}"
  local proto="${3:-tcp}"
  local timeout_sec="${4:-4}"
  [[ -n "$host" && "$port" =~ ^[0-9]+$ ]] || return 1

  if [[ "${proto,,}" == "udp" ]]; then
    python3 - "$host" "$port" "$timeout_sec" <<'PY'
import os, socket, struct, sys

host = sys.argv[1]
port = int(sys.argv[2])
timeout = float(sys.argv[3])

# WireGuard / AmneziaWG Type-1 Handshake Initiation (148 bytes) or QUIC Initial packet
if port == 443:
    # QUIC v1 Initial long header packet (1200 bytes)
    payload = b"\xc0\x00\x00\x00\x01\x08" + os.urandom(8) + b"\x00\x00\x01\x00" + os.urandom(1180)
else:
    # WireGuard / AWG Type 1 initiation (type=1, reserved=0, sender_index, random ephemeral + encrypted payload)
    payload = struct.pack("<II", 1, int.from_bytes(os.urandom(4), "little")) + os.urandom(140)

family = socket.AF_INET6 if ":" in host else socket.AF_INET
sock = socket.socket(family, socket.SOCK_DGRAM)
sock.settimeout(timeout)
try:
    sock.connect((host, port))
    sock.send(payload)
    try:
        data = sock.recv(2048)
        # Valid response received (e.g., WG Type 2 response or QUIC Version Negotiation/Initial)
        sys.exit(0 if len(data) > 0 else 1)
    except socket.timeout:
        # Silent drop is normal for silent-drop WireGuard/AWG servers when port is open (no ICMP Port Unreachable)
        sys.exit(0)
except ConnectionRefusedError:
    # ICMP Port Unreachable received -> UDP service is definitely closed/down
    sys.exit(1)
except OSError:
    sys.exit(1)
finally:
    sock.close()
PY
    return $?
  else
    if declare -F _waga_sentinel_tcp_connect >/dev/null 2>&1; then
      _waga_sentinel_tcp_connect "$host" "$port" "$timeout_sec"
      return $?
    fi
    python3 -c 'import socket,sys; s=socket.create_connection((sys.argv[1], int(sys.argv[2])), float(sys.argv[3])); s.close()' "$host" "$port" "$timeout_sec" >/dev/null 2>&1
    return $?
  fi
}

_waga_sentinel_is_active() {
  if command -v systemctl >/dev/null 2>&1; then
    if systemctl is-active --quiet waga-sentinel.timer 2>/dev/null || systemctl is-active --quiet waga-sentinel.service 2>/dev/null; then
      return 0
    fi
  fi
  if [[ -f /etc/cron.d/waga-sentinel ]] || (crontab -l 2>/dev/null | grep -q 'waga.*sentinel'); then
    return 0
  fi
  return 1
}

_waga_sentinel_status_text() {
  if command -v systemctl >/dev/null 2>&1; then
    if systemctl is-active --quiet waga-sentinel.timer 2>/dev/null || systemctl is-active --quiet waga-sentinel.service 2>/dev/null; then
      printf 'активен (systemd)'
      return 0
    fi
  fi
  if [[ -f /etc/cron.d/waga-sentinel ]] || (crontab -l 2>/dev/null | grep -q 'waga.*sentinel'); then
    printf 'активен (cron)'
    return 0
  fi
  printf 'остановлен'
}

_waga_sentinel_toggle() {
  local action="${1:-enable}"
  if [[ "$action" == "enable" ]]; then
    if declare -F _waga_sentinel_install >/dev/null 2>&1; then
      _waga_sentinel_install || true
    elif declare -F waga_sentinel_setup >/dev/null 2>&1; then
      waga_sentinel_setup || true
    elif command -v systemctl >/dev/null 2>&1 && [[ -f /etc/systemd/system/waga-sentinel.timer || -f /usr/lib/systemd/system/waga-sentinel.timer ]]; then
      systemctl daemon-reload 2>/dev/null || true
      systemctl enable --now waga-sentinel.timer 2>/dev/null || systemctl enable --now waga-sentinel.service 2>/dev/null || true
    elif [[ -x /usr/local/bin/waga ]]; then
      cat > /etc/cron.d/waga-sentinel <<'EOF'
SHELL=/bin/bash
PATH=/usr/local/sbin:/usr/local/bin:/sbin:/bin:/usr/sbin:/usr/bin
*/2 * * * * root /usr/local/bin/waga --sentinel >/var/log/waga-sentinel.log 2>&1
EOF
      chmod 644 /etc/cron.d/waga-sentinel
    fi

    if _waga_sentinel_is_active; then
      printf '\n[+] Sentinel включён и активен (%s).\n' "$(_waga_sentinel_status_text)"
      return 0
    else
      printf '\n[!] Не удалось запустить Sentinel (проверьте systemd или наличие /usr/local/bin/waga).\n'
      return 1
    fi
  else
    if command -v systemctl >/dev/null 2>&1; then
      systemctl disable --now waga-sentinel.timer 2>/dev/null || true
      systemctl disable --now waga-sentinel.service 2>/dev/null || true
    fi
    rm -f /etc/cron.d/waga-sentinel 2>/dev/null || true
    if _waga_sentinel_is_active; then
      printf '\n[!] Не удалось полностью остановить Sentinel.\n'
      return 1
    fi
    printf '\n[+] Sentinel отключён.\n'
    return 0
  fi
}

_waga_sentinel_run_now() {
  printf '\n[*] Запуск проверки Sentinel...\n'
  if declare -F waga_sentinel_run >/dev/null 2>&1; then
    waga_sentinel_run
  elif declare -F _waga_sentinel_run >/dev/null 2>&1; then
    _waga_sentinel_run
  elif declare -F waga_sentinel_check >/dev/null 2>&1; then
    waga_sentinel_check
  elif [[ -x /usr/local/bin/waga ]]; then
    /usr/local/bin/waga --sentinel
  else
    printf '[!] Обработчик Sentinel не найден.\n'
    return 1
  fi
}

_waga_bot_status_text() {
  if command -v systemctl >/dev/null 2>&1 && systemctl is-active --quiet waga-bot.service 2>/dev/null; then
    printf 'активен (systemd)'
  else
    printf 'остановлен'
  fi
}

_waga_bot_toggle() {
  local action="${1:-enable}"
  if ! command -v systemctl >/dev/null 2>&1; then
    printf '\n[!] systemd недоступен.\n'
    return 1
  fi
  if [[ "$action" == "enable" ]]; then
    _waga_tg_load_vars
    if [[ -z "${TG_BOT_TOKEN:-}" || -z "${TG_CHAT_ID:-}" ]]; then
      printf '\n[!] Сначала настройте Bot Token и Chat ID (пункт 1).\n'
      return 1
    fi
    cat > /etc/systemd/system/waga-bot.service <<'EOF'
[Unit]
Description=WAGA Two-Way Telegram Command Bot
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
ExecStart=/usr/local/bin/waga --bot
Restart=always
RestartSec=5
NoNewPrivileges=yes
ProtectSystem=strict
ReadWritePaths=/etc/waga /var/backups /var/log /run/waga /tmp

[Install]
WantedBy=multi-user.target
EOF
    systemctl daemon-reload
    systemctl enable --now waga-bot.service
    if systemctl is-active --quiet waga-bot.service; then
      printf '\n[+] Демон команд Telegram (waga-bot) запущен.\n'
      return 0
    fi
    printf '\n[!] Ошибка запуска waga-bot.service.\n'
    return 1
  else
    systemctl disable --now waga-bot.service 2>/dev/null || true
    printf '\n[+] Демон команд Telegram (waga-bot) остановлен.\n'
    return 0
  fi
}

_waga_run_tg_encrypted_backup() {
  _waga_tg_load_vars
  if [[ -z "${TG_BOT_TOKEN:-}" || -z "${TG_CHAT_ID:-}" ]]; then
    printf '[!] Telegram не настроен (/etc/waga/tg.env).\n'
    return 1
  fi

  local crypto_tool="/usr/local/share/waga/tools/backup_crypto.py"
  [[ -f "$crypto_tool" ]] || crypto_tool="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/tools/backup_crypto.py"
  if [[ ! -f "$crypto_tool" ]]; then
    printf '[!] Не найден backup_crypto.py.\n'
    return 1
  fi

  local key_file="/etc/waga/backup.key"
  mkdir -p /etc/waga /var/backups/waga
  chmod 700 /etc/waga /var/backups/waga
  if [[ ! -s "$key_file" ]]; then
    python3 -c 'import secrets; print(secrets.token_urlsafe(32))' > "$key_file"
    chmod 600 "$key_file"
  fi

  local ts host_label tmp_tar out_enc
  ts="$(date +%Y%m%d-%H%M%S)"
  host_label="$(hostname 2>/dev/null || printf 'vps')"
  tmp_tar="$(mktemp /tmp/waga-backup-XXXXXX.tar.gz)"
  out_enc="/var/backups/waga/waga-${host_label}-${ts}.tar.gz.enc"

  local stage_dir
  stage_dir="$(mktemp -d /tmp/waga-bkp-stage-XXXXXX)"
  local items=()
  if [[ -f /etc/x-ui/x-ui.db ]]; then
    if declare -F _waga_sqlite_online_snapshot >/dev/null 2>&1; then
      _waga_sqlite_online_snapshot /etc/x-ui/x-ui.db "${stage_dir}/x-ui.db"
    else
      python3 -c 'import sqlite3,sys; s=sqlite3.connect(sys.argv[1],timeout=15.0); d=sqlite3.connect(sys.argv[2]); s.backup(d); d.close(); s.close()' /etc/x-ui/x-ui.db "${stage_dir}/x-ui.db"
    fi
    items+=("-C" "$stage_dir" "x-ui.db")
  fi
  [[ -d /etc/waga ]] && items+=("-C" "/" "etc/waga")
  if (( ${#items[@]} == 0 )); then
    rm -rf "$tmp_tar" "$stage_dir"
    printf '[!] Нет данных для резервного копирования.\n'
    return 1
  fi

  tar -czf "$tmp_tar" "${items[@]}"
  rm -rf "$stage_dir"
  python3 "$crypto_tool" encrypt -i "$tmp_tar" -o "$out_enc" -k "$key_file"
  rm -f "$tmp_tar"
  chmod 600 "$out_enc"

  # Ротация локальных копий (оставляем 7 последних)
  ls -1t /var/backups/waga/waga-*.tar.gz.enc 2>/dev/null | tail -n +8 | xargs -r rm -f --

  local resp
  resp="$(curl -sS --max-time 60 --config - \
    -F "chat_id=${TG_CHAT_ID}" \
    -F "caption=WAGA Encrypted Backup (${host_label}, ${ts})" \
    -F "document=@${out_enc}" <<EOF 2>&1 || true
url = "https://api.telegram.org/bot${TG_BOT_TOKEN}/sendDocument"
request = "POST"
EOF
)"
  if [[ "$resp" == *'"ok":true'* ]]; then
    printf '[+] Зашифрованный бэкап отправлен в Telegram: %s\n' "$(basename "$out_enc")"
    return 0
  else
    printf '[!] Ошибка отправки бэкапа в Telegram: %s\n' "$resp"
    return 1
  fi
}

_waga_tg_backup_timer_toggle() {
  if ! command -v systemctl >/dev/null 2>&1; then
    printf '\n[!] systemd недоступен.\n'
    return 1
  fi
  if systemctl is-active --quiet waga-tg-backup.timer 2>/dev/null; then
    systemctl disable --now waga-tg-backup.timer 2>/dev/null || true
    printf '\n[+] Ежедневный автобэкап в Telegram отключён.\n'
    return 0
  fi

  cat > /etc/systemd/system/waga-tg-backup.service <<'EOF'
[Unit]
Description=WAGA Daily Encrypted Backup to Telegram
After=network-online.target

[Service]
Type=oneshot
ExecStart=/usr/local/bin/waga --tg-backup
EOF

  cat > /etc/systemd/system/waga-tg-backup.timer <<'EOF'
[Unit]
Description=Run WAGA Encrypted Telegram Backup Daily

[Timer]
OnCalendar=*-*-* 04:15:00
RandomizedDelaySec=900
Persistent=true

[Install]
WantedBy=timers.target
EOF

  systemctl daemon-reload
  systemctl enable --now waga-tg-backup.timer
  if systemctl is-active --quiet waga-tg-backup.timer; then
    printf '\n[+] Ежедневный зашифрованный бэкап в Telegram включён (04:15).\n'
    return 0
  fi
  printf '\n[!] Не удалось включить таймер waga-tg-backup.timer.\n'
  return 1
}

_waga_menu_telegram_sentinel() {
  local choice="" tok_in="" chat_in="" confirm_del=""
  while true; do
    _waga_tg_load_vars
    local tg_state sent_state bot_state bkp_state env_path
    env_path="$(_waga_tg_env_path)"
    sent_state="$(_waga_sentinel_status_text)"
    bot_state="$(_waga_bot_status_text)"
    if command -v systemctl >/dev/null 2>&1 && systemctl is-active --quiet waga-tg-backup.timer 2>/dev/null; then
      bkp_state="включён (ежедневно 04:15)"
    else
      bkp_state="отключён"
    fi
    if [[ -n "${TG_BOT_TOKEN:-}" && -n "${TG_CHAT_ID:-}" ]]; then
      tg_state="настроен ($(_waga_tg_mask_token "$TG_BOT_TOKEN"), Chat ID: ${TG_CHAT_ID})"
    else
      tg_state="не настроен"
    fi

    printf '\n============================================================\n'
    printf '  Telegram-бот и Sentinel (автовосстановление 4 уровней)\n'
    printf '============================================================\n'
    printf '  Telegram   : %s\n' "$tg_state"
    printf '  Sentinel   : %s\n' "$sent_state"
    printf '  Бот команд : %s\n' "$bot_state"
    printf '  Автобэкап  : %s\n' "$bkp_state"
    printf '  Конфиг     : %s\n' "$env_path"
    printf -- '------------------------------------------------------------\n'
    printf '  1. Настроить Telegram-бота (Bot Token и Chat ID)\n'
    printf '  2. Отправить тестовое уведомление в Telegram\n'
    printf '  3. Включить / перезапустить Sentinel\n'
    printf '  4. Отключить Sentinel\n'
    printf '  5. Запустить диагностику Sentinel сейчас\n'
    printf '  6. Включить / отключить двустороннего бота команд (/status, /backup)\n'
    printf '  7. Отправить зашифрованный бэкап в Telegram сейчас\n'
    printf '  8. Включить / отключить ежедневный автобэкап в Telegram\n'
    printf '  9. Сбросить настройки Telegram\n'
    printf '  0. Назад\n'
    printf -- '------------------------------------------------------------\n'
    read -r -p 'Выбор [0-9]: ' choice || return 0

    case "$choice" in
      1)
        read -r -p 'Введите Bot Token (от @BotFather): ' tok_in || continue
        tok_in="${tok_in//[[:space:]]/}"
        if [[ ! "$tok_in" =~ ^[0-9]{6,15}:[A-Za-z0-9_-]{25,64}$ ]]; then
          printf '[!] Неверный формат Bot Token (ожидается вид 123456789:AA...).\n'
          continue
        fi
        read -r -p 'Введите Chat ID (число или -100... для группы/канала): ' chat_in || continue
        chat_in="${chat_in//[[:space:]]/}"
        if [[ ! "$chat_in" =~ ^-?[0-9]{5,20}$ ]]; then
          printf '[!] Неверный формат Chat ID (ожидается целое число).\n'
          continue
        fi
        _waga_tg_save_vars "$tok_in" "$chat_in"
        printf '[+] Настройки Telegram сохранены в %s (права 600).\n' "$env_path"
        ;;
      2)
        _waga_tg_send_test || true
        ;;
      3)
        _waga_sentinel_toggle enable || true
        ;;
      4)
        _waga_sentinel_toggle disable || true
        ;;
      5)
        _waga_sentinel_run_now || true
        ;;
      6)
        if [[ "$bot_state" == активен* ]]; then
          _waga_bot_toggle disable || true
        else
          _waga_bot_toggle enable || true
        fi
        ;;
      7)
        _waga_run_tg_encrypted_backup || true
        ;;
      8)
        _waga_tg_backup_timer_toggle || true
        ;;
      9)
        read -r -p 'Удалить сохранённый Bot Token и Chat ID? [y/N]: ' confirm_del || continue
        if [[ "$confirm_del" =~ ^[yYdDдД]$ ]]; then
          _waga_tg_save_vars "" ""
          printf '[+] Настройки Telegram очищены.\n'
        fi
        ;;
      0|"")
        return 0
        ;;
      *)
        printf '[!] Неизвестный пункт: %s\n' "$choice"
        ;;
    esac
  done
}
# WAGA_SENTINEL_MODES_V166: явное разделение режимов monitor | automatic | disabled
_waga_sentinel_mode_get() {
  local tg_file mode=""
  tg_file="$(_waga_tg_env_path)"
  if [[ -f "$tg_file" ]]; then
    mode="$(_waga_env_get "$tg_file" "WAGA_SENTINEL_MODE" 2>/dev/null || true)"
  fi
  case "$mode" in
    monitor|automatic|disabled) printf '%s\n' "$mode" ;;
    *)
      if _waga_sentinel_is_active; then
        printf 'monitor\n'
      else
        printf 'disabled\n'
      fi
      ;;
  esac
}

_waga_sentinel_mode_set() {
  local new_mode="${1:-monitor}"
  local tg_file
  tg_file="$(_waga_tg_env_path)"
  case "$new_mode" in
    monitor|automatic|disabled)
      _waga_env_set "$tg_file" "WAGA_SENTINEL_MODE" "$new_mode"
      ;;
    *) return 1 ;;
  esac
}

_waga_sentinel_cli_dispatch() {
  local sub="${1:-auto}"
  local mode
  mode="$(_waga_sentinel_mode_get)"
  case "$sub" in
    status)
      printf 'Sentinel: %s | Режим: %s\n' "$(_waga_sentinel_status_text)" "$mode"
      return 0
      ;;
    check)
      WAGA_SENTINEL_ACTION="check" waga_sentinel_run
      return $?
      ;;
    heal)
      local state_dir="/run/waga/sentinel"
      mkdir -p "$state_dir" 2>/dev/null || state_dir="/tmp/waga-sentinel"
      mkdir -p "$state_dir" 2>/dev/null || true
      local fail_file="${state_dir}/fail_count"
      local heal_log="${state_dir}/heal_timestamps"
      local count=0
      [[ -f "$fail_file" ]] && count="$(tr -dc '0-9' < "$fail_file")"
      : "${count:=0}"

      if WAGA_SENTINEL_ACTION="check" waga_sentinel_run; then
        rm -f "$fail_file"
        return 0
      fi

      count=$(( count + 1 ))
      printf '%s\n' "$count" > "$fail_file"
      if (( count < 2 )); then
        printf '[!] Sentinel: первичный сбой (%s/2), ожидание подтверждения перед heal.\n' "$count"
        return 1
      fi

      local now recent=0 ts_line
      now="$(date +%s)"
      if [[ -f "$heal_log" ]]; then
        while IFS= read -r ts_line; do
          if [[ "$ts_line" =~ ^[0-9]+$ ]] && (( now - ts_line < 3600 )); then
            recent=$(( recent + 1 ))
          fi
        done < "$heal_log"
      fi
      if (( recent >= 3 )); then
        printf '[!] Sentinel: превышен лимит попыток автовосстановления (3/час).\n' >&2
        return 1
      fi

      printf '%s\n' "$now" >> "$heal_log"
      WAGA_SENTINEL_ACTION="heal" waga_sentinel_run
      return $?
      ;;
    auto|"")
      if [[ "$mode" == "automatic" ]]; then
        _waga_sentinel_cli_dispatch heal
      else
        _waga_sentinel_cli_dispatch check
      fi
      return $?
      ;;
    *)
      printf 'Использование: waga sentinel [status|check|heal]\n' >&2
      return 1
      ;;
  esac
}
