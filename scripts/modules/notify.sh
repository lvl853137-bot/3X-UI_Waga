# shellcheck shell=bash
# ==============================================================================
# WAGA Module: Hardened Telegram Alerts, Configurator & Secret-Safe Backup v1.5.7
# ==============================================================================

WAGA_TG_ENV="/etc/waga/tg.env"
WAGA_BACKUP_KEY_FILE="/etc/waga/backup.key"
WAGA_BACKUP_CONF="/etc/waga/backup.conf"

_waga_read_secret() {
  local cred_name="$1"
  local fallback_file="$2"
  local var_name="${3:-}"

  if [[ -n "${CREDENTIALS_DIRECTORY:-}" && -r "${CREDENTIALS_DIRECTORY}/${cred_name}" ]]; then
    tr -d '\r\n' <"${CREDENTIALS_DIRECTORY}/${cred_name}"
    return 0
  fi

  if [[ -f "$fallback_file" ]]; then
    if [[ -n "$var_name" ]]; then
      python3 -c '
import pathlib, re, sys
p = pathlib.Path(sys.argv[1])
key = sys.argv[2]
for line in p.read_text(encoding="utf-8", errors="ignore").splitlines():
    m = re.match(r"^\s*" + re.escape(key) + r"\s*=\s*[\"\x27]?(.*?)[\"\x27]?\s*$", line)
    if m:
        print(m.group(1), end="")
        break
' "$fallback_file" "$var_name" 2>/dev/null || true
    else
      tr -d '\r\n' <"$fallback_file"
    fi
  fi
}

waga_tg_send() {
  local text="$1"
  local token chat_id
  token=$(_waga_read_secret "tg_bot_token" "$WAGA_TG_ENV" "TG_BOT_TOKEN")
  chat_id=$(_waga_read_secret "tg_chat_id" "$WAGA_TG_ENV" "TG_CHAT_ID")
  [[ -n "$token" && -n "$chat_id" ]] || return 0

  local host_tag resp
  host_tag=$(hostname -s 2>/dev/null || echo "waga-node")

  resp=$(printf 'url = "https://api.telegram.org/bot%s/sendMessage"\n' "$token" | \
    timeout 20 curl -fsS -m 15 --config - \
      --data-urlencode "chat_id=${chat_id}" \
      --data-urlencode "text=[WAGA · ${host_tag}] ${text}" 2>/dev/null || true)

  printf '%s' "$resp" | grep -q '"ok"[[:space:]]*:[[:space:]]*true'
}

waga_tg_send_document_safe() {
  local doc_path="$1"
  local caption="${2:-WAGA Encrypted Backup}"
  [[ -f "$doc_path" ]] || return 1

  local token chat_id
  token=$(_waga_read_secret "tg_bot_token" "$WAGA_TG_ENV" "TG_BOT_TOKEN")
  chat_id=$(_waga_read_secret "tg_chat_id" "$WAGA_TG_ENV" "TG_CHAT_ID")
  [[ -n "$token" && -n "$chat_id" ]] || {
    echo "ERROR: TG_BOT_TOKEN или TG_CHAT_ID не настроены." >&2
    return 1
  }

  local resp
  resp=$(printf 'url = "https://api.telegram.org/bot%s/sendDocument"\n' "$token" | \
    timeout 60 curl -fsS --connect-timeout 10 --max-time 50 --config - \
      -F "chat_id=${chat_id}" \
      -F "caption=${caption}" \
      -F "document=@${doc_path}" 2>/dev/null || true)

  if ! printf '%s' "$resp" | grep -q '"ok"[[:space:]]*:[[:space:]]*true'; then
    echo "ERROR: Telegram API не подтвердил доставку документа (ok != true)." >&2
    return 1
  fi
  return 0
}

_waga_normalize_backup_key() {
  local key_file="${1:-${WAGA_BACKUP_KEY_FILE:-/etc/waga/backup.key}}"
  [[ -f "$key_file" ]] || return 1
  local raw
  raw="$(tr -d '\r\n' < "$key_file")"
  raw="${raw#BACKUP_PASS=}"
  raw="${raw#\"}"
  raw="${raw%\"}"
  raw="${raw#\'}"
  raw="${raw%\'}"
  [[ -n "$raw" ]] || return 1
  printf '%s' "$raw"
}

_waga_create_encrypted_backup_archive() {
  local out_dir="${1:-/var/backups/waga}"
  local key_file="${2:-${WAGA_BACKUP_KEY_FILE:-/etc/waga/backup.key}}"
  mkdir -p "$out_dir" 2>/dev/null || return 1
  chmod 700 "$out_dir" 2>/dev/null || true

  local pass
  pass="$(_waga_normalize_backup_key "$key_file")" || return 1

  local stage ts raw_tar enc_file
  stage="$(mktemp -d "${out_dir}/.stage.XXXXXX")" || return 1
  ts="$(date +%Y%m%d-%H%M%S)"
  raw_tar="${stage}/waga-backup-${ts}.tar.gz"
  enc_file="${out_dir}/waga-backup-${ts}.tar.gz.gcm"

  if [[ -f /etc/x-ui/x-ui.db ]]; then
    if ! python3 -c '
import sqlite3, sys
src = sqlite3.connect("/etc/x-ui/x-ui.db", timeout=15.0)
dst = sqlite3.connect(sys.argv[1])
try:
    src.backup(dst)
finally:
    dst.close()
    src.close()
' "${stage}/x-ui.db" 2>/dev/null; then
      rm -rf "$stage"
      echo "ERROR: SQLite Online Backup API завершился ошибкой — резервная копия отменена." >&2
      declare -F waga_tg_send >/dev/null 2>&1 && waga_tg_send "🚨 WAGA Backup: ошибка SQLite Online Backup API (x-ui.db), копия не создана." || true
      return 1
    fi
  fi

  [[ -d /etc/waga ]] && cp -a /etc/waga "${stage}/etc-waga"
  [[ -d /etc/waga-sub ]] && cp -a /etc/waga-sub "${stage}/etc-waga-sub"

  tar -czf "$raw_tar" -C "$stage" . || { rm -rf "$stage"; return 1; }
  WAGA_BACKUP_KEY_FILE="$key_file" waga_sec_tg_backup_safe "$raw_tar" "$enc_file" || { rm -rf "$stage"; return 1; }
  rm -rf "$stage"

  local keep_days="${BACKUP_RETENTION_DAYS:-14}"
  find "$out_dir" -maxdepth 1 -type f \( -name 'waga-backup-*.gcm' -o -name 'waga-backup-*.enc' \) -mtime "+${keep_days}" -delete 2>/dev/null || true
  printf '%s\n' "$enc_file"
}

_waga_tg_backup() {
  if [[ $# -gt 0 ]]; then
    echo "ERROR: Передача TG_BOT_TOKEN/TG_CHAT_ID через аргументы запрещена. Используйте /etc/waga/tg.env." >&2
    return 1
  fi
  _waga_create_encrypted_backup_archive /var/backups/waga "${WAGA_BACKUP_KEY_FILE:-/etc/waga/backup.key}" >/dev/null
}

waga_sec_tg_backup_safe() {
  local src_tar="$1"
  local out_enc="$2"
  [[ -f "$src_tar" ]] || return 1

  local pass
  pass=$(_waga_read_secret "backup_pass" "$WAGA_BACKUP_KEY_FILE" "BACKUP_PASS")
  if [[ -z "$pass" ]]; then
    echo "ERROR: Не задан ключ шифрования бекапа (/etc/waga/backup.key или LoadCredential=backup_pass)." >&2
    return 1
  fi

  local crypto_py="" p
  for p in /usr/local/share/waga/tools/backup_crypto.py "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." 2>/dev/null && pwd)/tools/backup_crypto.py"; do
    [[ -f "$p" ]] && { crypto_py="$p"; break; }
  done
  if [[ -z "$crypto_py" ]]; then
    echo "ERROR: Не найден tools/backup_crypto.py для AES-256-GCM шифрования." >&2
    return 1
  fi

  local tmp_key
  tmp_key=$(mktemp /tmp/waga_bkey.XXXXXX) || return 1
  chmod 600 "$tmp_key"
  printf '%s\n' "$pass" >"$tmp_key"

  umask 077
  if ! timeout 60 python3 "$crypto_py" encrypt -i "$src_tar" -o "$out_enc" -k "$tmp_key" 2>/dev/null \
    || ! python3 "$crypto_py" verify -i "$out_enc" -k "$tmp_key" 2>/dev/null; then
    rm -f "$tmp_key" "$out_enc"
    echo "ERROR: Ошибка шифрования AES-256-GCM резервной копии." >&2
    return 1
  fi
  rm -f "$tmp_key"
  chown root:root "$out_enc" 2>/dev/null || true
  chmod 600 "$out_enc"

  local host_tag ts
  host_tag=$(hostname -s 2>/dev/null || echo "waga-node")
  ts=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  waga_tg_send_document_safe "$out_enc" "🔐 WAGA AES-256-GCM Backup · ${host_tag} · ${ts}"
}

waga_tg_setup_menu() {
  echo "========================================================="
  echo "  Настройка Telegram-уведомлений и ключа бекапа WAGA"
  echo "========================================================="
  local cur_token cur_chat cur_pass
  cur_token=$(_waga_read_secret "tg_bot_token" "$WAGA_TG_ENV" "TG_BOT_TOKEN")
  cur_chat=$(_waga_read_secret "tg_chat_id" "$WAGA_TG_ENV" "TG_CHAT_ID")
  cur_pass=$(_waga_read_secret "backup_pass" "$WAGA_BACKUP_KEY_FILE" "BACKUP_PASS")

  echo "Текущий Chat ID: ${cur_chat:-не задан}"
  read -r -p "Введите Bot Token (Enter — оставить текущий): " inp_token
  read -r -p "Введите Chat ID (Enter — оставить текущий): " inp_chat
  read -r -s -p "Пароль шифрования TG-бекапов (Enter — оставить/сгенерировать): " inp_pass
  echo ""

  local final_token="${inp_token:-$cur_token}"
  local final_chat="${inp_chat:-$cur_chat}"
  local final_pass="${inp_pass:-$cur_pass}"
  if [[ -z "$final_pass" ]]; then
    final_pass=$(openssl rand -base64 32 | tr -d '\r\n')
    echo "✓ Сгенерирован новый 256-битный ключ шифрования в $WAGA_BACKUP_KEY_FILE"
  fi

  if [[ -z "$final_token" || -z "$final_chat" ]]; then
    echo "! Токен или Chat ID не заданы. Изменения не сохранены."
    return 1
  fi

  mkdir -p /etc/waga
  chmod 700 /etc/waga
  umask 077

  printf 'TG_BOT_TOKEN="%s"\nTG_CHAT_ID="%s"\n' "$final_token" "$final_chat" >"$WAGA_TG_ENV"
  chown root:root "$WAGA_TG_ENV" && chmod 600 "$WAGA_TG_ENV"

  printf 'BACKUP_PASS="%s"\n' "$final_pass" >"$WAGA_BACKUP_KEY_FILE"
  chown root:root "$WAGA_BACKUP_KEY_FILE" && chmod 600 "$WAGA_BACKUP_KEY_FILE"

  if [[ ! -f "$WAGA_BACKUP_CONF" ]]; then
    printf 'BACKUP_RETENTION_DAYS=14\nBACKUP_VERIFY_ON_CREATE=1\n' >"$WAGA_BACKUP_CONF"
    chown root:root "$WAGA_BACKUP_CONF" && chmod 640 "$WAGA_BACKUP_CONF"
  fi

  echo "✓ Секреты сохранены отдельно (600 root:root): $WAGA_TG_ENV и $WAGA_BACKUP_KEY_FILE."
  if waga_tg_send "✅ testing WAGA v${WAGA_VERSION:-1.5.6} (JSON ok:true)!"; then
    echo "✓ Тестовое сообщение подтверждено Telegram API."
  else
    echo "! Не удалось подтвердить доставку в Telegram. Проверьте токен и Chat ID."
  fi
}
