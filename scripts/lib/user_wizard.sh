# shellcheck shell=bash
# ==============================================================================
# WAGA Module: 1-Screen Client Creation Wizard (`waga user add`) + QR (v1.5.5)
# ==============================================================================

waga_user_add_wizard() {
  local db="/etc/x-ui/x-ui.db"
  [[ -f "$db" ]] || { echo "ERROR: База $db не найдена." >&2; return 1; }
  command -v python3 >/dev/null 2>&1 || { echo "ERROR: Требуется python3." >&2; return 1; }

  echo "============================================================"
  echo "  Мастер создания клиента WAGA (1 экран · все протоколы)"
  echo "============================================================"
  local email="" gb_limit="0" days_limit="0"
  read -r -p "Имя клиента (латиница/цифры, например alex_phone): " email
  email=$(printf '%s' "$email" | tr -cd 'a-zA-Z0-9._-')
  [[ -n "$email" ]] || { echo "ERROR: Имя клиента не может быть пустым." >&2; return 1; }

  read -r -p "Лимит трафика в ГБ (0 = безлимит) [0]: " gb_limit
  gb_limit="${gb_limit:-0}"
  [[ "$gb_limit" =~ ^[0-9]+$ ]] || gb_limit="0"

  read -r -p "Срок действия в днях (0 = бессрочно) [0]: " days_limit
  days_limit="${days_limit:-0}"
  [[ "$days_limit" =~ ^[0-9]+$ ]] || days_limit="0"

  mkdir -p /var/backups/waga
  cp -a "$db" "/var/backups/waga/x-ui.db.pre-useradd-$(date +%Y%m%d-%H%M%S)"

  local sub_token
  sub_token=$(python3 - "$db" "$email" "$gb_limit" "$days_limit" <<'PY'
import json, secrets, sqlite3, sys, time, uuid

db_path, email, gb_str, days_str = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4]
total_bytes = int(gb_str) * (1024 ** 3) if int(gb_str) > 0 else 0
expiry_ms = int((time.time() + int(days_str) * 86400) * 1000) if int(days_str) > 0 else 0

client_uuid = str(uuid.uuid4())
sub_id = secrets.token_urlsafe(12)

conn = sqlite3.connect(db_path)
cur = conn.cursor()
cur.execute("SELECT id, remark, protocol, settings, stream_settings FROM inbounds WHERE enable = 1")
added = 0
for iid, remark, proto, raw_settings, raw_stream in cur.fetchall():
    try:
        st = json.loads(raw_settings or "{}")
        stream = json.loads(raw_stream or "{}")
    except Exception:
        continue
    clients = st.get("clients")
    if not isinstance(clients, list):
        continue
    tag_email = f"{email}_{iid}" if added > 0 else email
    entry = {
        "id": client_uuid,
        "email": tag_email,
        "limitIp": 3,
        "totalGB": total_bytes,
        "expiryTime": expiry_ms,
        "enable": True,
        "tgId": "",
        "subId": sub_id,
        "reset": 0
    }
    net = stream.get("network", "tcp")
    sec = stream.get("security", "none")
    if proto == "vless" and net in ("tcp", "raw") and sec in ("reality", "tls"):
        entry["flow"] = "xtls-rprx-vision"
    clients.append(entry)
    st["clients"] = clients
    cur.execute("UPDATE inbounds SET settings = ? WHERE id = ?", (json.dumps(st, ensure_ascii=False), iid))
    added += 1

conn.commit()
print(f"{sub_id}|{added}")
PY
)
  local sub_id count
  sub_id="${sub_token%%|*}"
  count="${sub_token##*|}"

  systemctl restart x-ui 2>/dev/null || true
  sleep 1
  systemctl restart waga-sub 2>/dev/null || true

  local sub_base=""
  if [[ -f /etc/waga/waga.env ]]; then
    # shellcheck disable=SC1091
    [[ -f /etc/waga/waga.env ]] && source /etc/waga/waga.env 2>/dev/null || true
    sub_base="${SUB_BASE:-}"
  fi

  echo "✓ Клиент '${email}' добавлен в ${count} активных инбаундов (лимит: ${gb_limit} ГБ, срок: ${days_limit} дн.)."
  if [[ -n "$sub_base" ]]; then
    local full_url="${sub_base%/}/${sub_id}"
    echo "Единая ссылка подписки: ${full_url}"
    if declare -F waga_show_sub_qr >/dev/null 2>&1; then
      waga_show_sub_qr "$full_url"
    fi
  else
    echo "SubID клиента: ${sub_id}"
  fi
}
