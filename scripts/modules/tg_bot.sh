#!/usr/bin/env bash
# ==============================================================================
# WAGA Module: Admin Telegram Bot & Concurrent IP Guard v1.6.0
# ==============================================================================

WAGA_TG_ENV="/etc/waga-sub/tg_bot.env"

waga_tg_bot_daemon() {
  [[ -f "$WAGA_TG_ENV" ]] || { echo "Создайте $WAGA_TG_ENV с TG_BOT_TOKEN и TG_ADMIN_ID"; return 1; }
  set -a
  # shellcheck disable=SC1090
  source "$WAGA_TG_ENV"
  set +a
  python3 - <<'PY'
import json, os, subprocess, time, urllib.parse, urllib.request

token = os.environ.get("TG_BOT_TOKEN", "").strip()
admin_id = str(os.environ.get("TG_ADMIN_ID", "")).strip()
if not token or not admin_id:
    raise SystemExit("TG_BOT_TOKEN и TG_ADMIN_ID обязательны")

api = f"https://api.telegram.org/bot{token}"

def send_msg(chat_id: str, text: str) -> None:
    data = urllib.parse.urlencode({"chat_id": chat_id, "text": text[:4000]}).encode()
    urllib.request.urlopen(f"{api}/sendMessage", data=data, timeout=15).read()

def run_cmd(cmd: list[str]) -> str:
    res = subprocess.run(cmd, capture_output=True, text=True, timeout=30)
    return (res.stdout + res.stderr).strip() or "(пусто)"

offset = 0
while True:
    try:
        resp = urllib.request.urlopen(f"{api}/getUpdates?timeout=25&offset={offset}", timeout=35).read()
        payload = json.loads(resp)
        for upd in payload.get("result", []):
            offset = upd["update_id"] + 1
            msg = upd.get("message") or {}
            chat_id = str((msg.get("chat") or {}).get("id", ""))
            text = (msg.get("text") or "").strip()
            if chat_id != admin_id or not text:
                continue
            if text in ("/start", "/help"):
                send_msg(chat_id, "WAGA Admin Bot v1.6.0\n/status — статус сервера\n/fix — автопочинка SNI и служб\n/restart — перезапуск x-ui")
            elif text == "/status":
                send_msg(chat_id, run_cmd(["waga", "status", "--oneline"]))
            elif text == "/fix":
                send_msg(chat_id, run_cmd(["waga", "fix"]))
            elif text == "/restart":
                run_cmd(["systemctl", "restart", "x-ui"])
                send_msg(chat_id, "✔ Служба x-ui перезапущена")
    except Exception:
        time.sleep(5)
PY
}

waga_sec_ip_limit() {
  local action="${1:-status}"
  local max_ips="${2:-5}"
  local cfg="/etc/waga-sub/ip_limit.env"
  mkdir -p /etc/waga-sub
  case "$action" in
    on)
      printf 'IP_LIMIT_ENABLED=1
IP_LIMIT_MAX=%d
IP_LIMIT_WINDOW_SEC=600
' "$max_ips" > "$cfg"
      echo "✔ Контроль одновременных IP включён (лимит: $max_ips IP за 10 мин)"
      ;;
    off)
      printf 'IP_LIMIT_ENABLED=0
' > "$cfg"
      echo "✔ Контроль одновременных IP отключён"
      ;;
    status|*)
      [[ -f "$cfg" ]] && cat "$cfg" || echo "IP_LIMIT_ENABLED=0"
      ;;
  esac
}
