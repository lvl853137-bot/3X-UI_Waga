#!/usr/bin/env bash
# Module: Telegram Bot & Sentinel interactive configuration (Section 4, item 14)

_waga_tg_env_path() {
  if [[ -n "${WAGA_ENV_FILE:-}" ]]; then
    printf '%s\n' "$WAGA_ENV_FILE"
  elif [[ -f "/etc/waga/waga.env" ]]; then
    printf '%s\n' "/etc/waga/waga.env"
  elif [[ -f "/etc/waga/config.env" ]]; then
    printf '%s\n' "/etc/waga/config.env"
  else
    printf '%s\n' "/etc/waga/waga.env"
  fi
}

_waga_tg_load_vars() {
  local env_file
  env_file="$(_waga_tg_env_path)"
  : "${TG_BOT_TOKEN:=}"
  : "${TG_CHAT_ID:=}"
  : "${TELEGRAM_BOT_TOKEN:=}"
  : "${TELEGRAM_CHAT_ID:=}"
  : "${WAGA_TG_TOKEN:=}"
  : "${WAGA_TG_CHAT_ID:=}"

  if [[ -f "$env_file" ]]; then
    local line key val
    while IFS= read -r line || [[ -n "$line" ]]; do
      [[ "$line" =~ ^[[:space:]]*# ]] && continue
      [[ "$line" != *=* ]] && continue
      key="${line%%=*}"
      key="${key//[[:space:]]/}"
      val="${line#*=}"
      val="${val%$'\r'}"
      val="${val#\"}"; val="${val%\"}"
      val="${val#\'}"; val="${val%\'}"
      case "$key" in
        TG_BOT_TOKEN|TELEGRAM_BOT_TOKEN|WAGA_TG_TOKEN)
          if [[ -z "$TG_BOT_TOKEN" && -n "$val" ]]; then
            TG_BOT_TOKEN="$val"
          fi
          ;;
        TG_CHAT_ID|TELEGRAM_CHAT_ID|WAGA_TG_CHAT_ID)
          if [[ -z "$TG_CHAT_ID" && -n "$val" ]]; then
            TG_CHAT_ID="$val"
          fi
          ;;
      esac
    done < "$env_file"
  fi
  return 0
}

_waga_tg_save_vars() {
  local new_token="${1:-}"
  local new_chat="${2:-}"
  local env_file env_dir tmp_file
  env_file="$(_waga_tg_env_path)"
  env_dir="$(dirname "$env_file")"
  mkdir -p "$env_dir"
  chmod 700 "$env_dir" 2>/dev/null || true

  tmp_file="$(mktemp "${env_file}.tmp.XXXXXX")"
  if [[ -f "$env_file" ]]; then
    grep -vE '^[[:space:]]*(TG_BOT_TOKEN|TG_CHAT_ID|TELEGRAM_BOT_TOKEN|TELEGRAM_CHAT_ID|WAGA_TG_TOKEN|WAGA_TG_CHAT_ID)=' "$env_file" > "$tmp_file" || true
  fi

  if [[ -n "$new_token" && -n "$new_chat" ]]; then
    {
      printf 'TG_BOT_TOKEN="%s"\n' "$new_token"
      printf 'TG_CHAT_ID="%s"\n' "$new_chat"
      printf 'TELEGRAM_BOT_TOKEN="%s"\n' "$new_token"
      printf 'TELEGRAM_CHAT_ID="%s"\n' "$new_chat"
    } >> "$tmp_file"
  fi

  chmod 600 "$tmp_file"
  mv -f "$tmp_file" "$env_file"
  TG_BOT_TOKEN="$new_token"
  TG_CHAT_ID="$new_chat"
  TELEGRAM_BOT_TOKEN="$new_token"
  TELEGRAM_CHAT_ID="$new_chat"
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
  msg="WAGA Sentinel (${host_label}): тестовое уведомление успешно доставлено."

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
      _waga_sentinel_install
      return $?
    elif declare -F waga_sentinel_setup >/dev/null 2>&1; then
      waga_sentinel_setup
      return $?
    fi
    if command -v systemctl >/dev/null 2>&1 && [[ -f /etc/systemd/system/waga-sentinel.timer || -f /usr/lib/systemd/system/waga-sentinel.timer ]]; then
      systemctl daemon-reload 2>/dev/null || true
      systemctl enable --now waga-sentinel.timer 2>/dev/null || systemctl enable --now waga-sentinel.service 2>/dev/null || true
      printf '\n[+] Sentinel включён.\n'
      return 0
    fi
    if [[ -x /usr/local/bin/waga ]]; then
      cat > /etc/cron.d/waga-sentinel <<'EOF'
SHELL=/bin/bash
PATH=/usr/local/sbin:/usr/local/bin:/sbin:/bin:/usr/sbin:/usr/bin
*/2 * * * * root /usr/local/bin/waga --sentinel >/var/log/waga-sentinel.log 2>&1
EOF
      chmod 644 /etc/cron.d/waga-sentinel
      printf '\n[+] Sentinel включён (проверка каждые 2 минуты через cron).\n'
      return 0
    fi
    printf '\n[!] Исполняемый файл /usr/local/bin/waga не найден.\n'
    return 1
  else
    if command -v systemctl >/dev/null 2>&1; then
      systemctl disable --now waga-sentinel.timer 2>/dev/null || true
      systemctl disable --now waga-sentinel.service 2>/dev/null || true
    fi
    rm -f /etc/cron.d/waga-sentinel 2>/dev/null || true
    printf '\n[+] Sentinel отключён.\n'
  fi
}

_waga_sentinel_run_now() {
  printf '\n[*] Запуск проверки Sentinel...\n'
  if declare -F _waga_sentinel_run >/dev/null 2>&1; then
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

_waga_menu_telegram_sentinel() {
  local choice="" tok_in="" chat_in="" confirm_del=""
  while true; do
    _waga_tg_load_vars
    local tg_state sent_state env_path
    env_path="$(_waga_tg_env_path)"
    sent_state="$(_waga_sentinel_status_text)"
    if [[ -n "${TG_BOT_TOKEN:-}" && -n "${TG_CHAT_ID:-}" ]]; then
      tg_state="настроен ($(_waga_tg_mask_token "$TG_BOT_TOKEN"), Chat ID: ${TG_CHAT_ID})"
    else
      tg_state="не настроен"
    fi

    printf '\n============================================================\n'
    printf '  Telegram-бот и Sentinel (автовосстановление 4 уровней)\n'
    printf '============================================================\n'
    printf '  Telegram : %s\n' "$tg_state"
    printf '  Sentinel : %s\n' "$sent_state"
    printf '  Конфиг   : %s\n' "$env_path"
    printf -- '------------------------------------------------------------\n'
    printf '  1. Настроить Telegram-бота (Bot Token и Chat ID)\n'
    printf '  2. Отправить тестовое уведомление в Telegram\n'
    printf '  3. Включить / перезапустить Sentinel\n'
    printf '  4. Отключить Sentinel\n'
    printf '  5. Запустить диагностику Sentinel сейчас\n'
    printf '  6. Сбросить настройки Telegram\n'
    printf '  0. Назад\n'
    printf -- '------------------------------------------------------------\n'
    read -r -p 'Выбор [0-6]: ' choice || return 0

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
