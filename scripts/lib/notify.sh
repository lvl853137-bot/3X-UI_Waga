# shellcheck shell=bash
# ==============================================================================
# WAGA Module: Telegram Alerts & Interactive Bot Configurator (v1.5.5)
# ==============================================================================

WAGA_TG_ENV="/etc/waga/tg.env"

waga_tg_send() {
  local text="$1"
  [[ -f "$WAGA_TG_ENV" ]] || return 0
  local TG_BOT_TOKEN="" TG_CHAT_ID=""
  # shellcheck disable=SC1090
  [[ -f "$WAGA_TG_ENV" ]] && source "$WAGA_TG_ENV" 2>/dev/null || true
  [[ -n "${TG_BOT_TOKEN:-}" && -n "${TG_CHAT_ID:-}" ]] || return 0
  local host_tag
  host_tag=$(hostname -s 2>/dev/null || echo "waga-node")
  curl -fsS -m 10 -X POST "https://api.telegram.org/bot${TG_BOT_TOKEN}/sendMessage" \
    --data-urlencode "chat_id=${TG_CHAT_ID}" \
    --data-urlencode "text=[WAGA · ${host_tag}] ${text}" >/dev/null 2>&1 || true
}

waga_tg_setup_menu() {
  echo "============================================================"
  echo "  Настройка Telegram-уведомлений WAGA"
  echo "============================================================"
  local cur_token="" cur_chat=""
  if [[ -f "$WAGA_TG_ENV" ]]; then
    # shellcheck disable=SC1090
    [[ -f "$WAGA_TG_ENV" ]] && source "$WAGA_TG_ENV" 2>/dev/null || true
    cur_token="${TG_BOT_TOKEN:-}"
    cur_chat="${TG_CHAT_ID:-}"
  fi
  echo "Текущий Chat ID: ${cur_chat:-не задан}"
  read -r -p "Введите Bot Token (Enter — оставить текущий): " inp_token
  read -r -p "Введите Chat ID (Enter — оставить текущий): " inp_chat
  local final_token="${inp_token:-$cur_token}"
  local final_chat="${inp_chat:-$cur_chat}"
  if [[ -z "$final_token" || -z "$final_chat" ]]; then
    echo "! Токен или Chat ID не заданы. Изменения не сохранены."
    return 1
  fi
  mkdir -p /etc/waga
  chmod 700 /etc/waga
  printf 'TG_BOT_TOKEN="%s"\nTG_CHAT_ID="%s"\n' "$final_token" "$final_chat" >"$WAGA_TG_ENV"
  chown root:root "$WAGA_TG_ENV"
  chmod 600 "$WAGA_TG_ENV"
  echo "✓ Конфигурация сохранена в $WAGA_TG_ENV (права 600 root:root)."
  waga_tg_send "✅ Тестовое уведомление WAGA v${WAGA_VERSION:-1.5.5} успешно настроено!"
  echo "✓ Тестовое сообщение отправлено в Telegram."
}
