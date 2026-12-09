#!/usr/bin/env bash
# ==============================================================================
# WAGA Module: Server Migration & Log Rotation v1.6.0
# ==============================================================================

waga_migrate_export() {
  local out_file="${1:-/root/waga-migrate-$(date +%Y%m%d-%H%M%S).tar.gz.enc}"
  local pass="${WAGA_MIGRATE_PASS:-}"
  [[ -n "$pass" ]] || { echo "Задайте пароль шифрования в переменной WAGA_MIGRATE_PASS"; return 1; }
  local items=()
  for p in /etc/x-ui /etc/waga-sub /etc/letsencrypt /root/cert; do
    [[ -e "$p" ]] && items+=("$p")
  done
  [[ ${#items[@]} -gt 0 ]] || { echo "Нет данных для миграции"; return 1; }
  tar -czf - "${items[@]}" 2>/dev/null | openssl enc -aes-256-cbc -pbkdf2 -salt -pass "pass:$pass" -out "$out_file"
  chmod 600 "$out_file"
  echo "✔ Зашифрованный пакет миграции создан: $out_file"
}

waga_migrate_import() {
  local in_file="${1:-}"
  local pass="${WAGA_MIGRATE_PASS:-}"
  [[ -f "$in_file" ]] || { echo "Укажите путь к архиву: waga migrate import <file.tar.gz.enc>"; return 1; }
  [[ -n "$pass" ]] || { echo "Задайте пароль расшифровки в переменной WAGA_MIGRATE_PASS"; return 1; }
  openssl enc -d -aes-256-cbc -pbkdf2 -pass "pass:$pass" -in "$in_file" | tar -xzf - -C /
  systemctl restart x-ui nginx waga-sub 2>/dev/null || true
  echo "✔ Миграция успешно развёрнута и службы перезапущены"
}

waga_sec_logrotate() {
  local action="${1:-on}"
  local lr_file="${WAGA_LOGROTATE_FILE:-/etc/logrotate.d/waga}"
  case "$action" in
    on)
      mkdir -p "$(dirname "$lr_file")"
      cat > "$lr_file" <<'EOF'
/var/log/xray/*.log /var/log/nginx/*.log /var/log/waga-*.log {
    daily
    rotate 5
    maxsize 50M
    missingok
    notifempty
    compress
    delaycompress
    copytruncate
}
EOF
      if command -v journalctl >/dev/null 2>&1; then
        journalctl --vacuum-size=100M >/dev/null 2>&1 || true
      fi
      echo "✔ Ротация логов настроена ($lr_file, лимит 50M/файл, journald 100M)"
      ;;
    off)
      rm -f "$lr_file"
      echo "✔ Конфигурация ротации логов удалена"
      ;;
    now)
      command -v logrotate >/dev/null 2>&1 && logrotate -f "$lr_file" || true
      echo "✔ Принудительная ротация логов выполнена"
      ;;
  esac
}
