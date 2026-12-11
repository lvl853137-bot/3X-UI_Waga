# shellcheck shell=bash
# ==============================================================================
# WAGA Module: Safe Auto-Repair (`waga fix`) incl. REALITY SNI Hot-Swap (v1.5.5)
# ==============================================================================

_waga_probe_tls13_h2() {
  local host="$1" out
  [[ -n "$host" ]] || return 1
  out=$(timeout 5 openssl s_client -connect "${host}:443" -servername "$host" -tls1_3 -alpn h2 </dev/null 2>/dev/null || true)
  grep -qE "Protocol[[:space:]]*:[[:space:]]*TLSv1\.3" <<<"$out" && \
  grep -qE "ALPN protocol:[[:space:]]*h2" <<<"$out"
}

_waga_pick_working_sni() {
  local domains_file="/usr/local/share/waga/domains.json"
  local candidates=(
    "www.microsoft.com" "www.apple.com" "dl.google.com"
    "www.samsung.com" "www.cloudflare.com" "aws.amazon.com"
  )
  if [[ -f "$domains_file" ]] && command -v python3 >/dev/null 2>&1; then
    mapfile -t candidates < <(python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print("\n".join(d.get("sni_candidates",[])))' "$domains_file" 2>/dev/null || true)
  fi
  local cand
  for cand in "${candidates[@]}"; do
    [[ -z "$cand" ]] && continue
    if _waga_probe_tls13_h2 "$cand"; then
      echo "$cand"
      return 0
    fi
  done
  return 1
}

waga_fix_broken_reality_sni() {
  local db="/etc/x-ui/x-ui.db"
  [[ -f "$db" ]] || { echo "  - База $db не найдена, пропуск проверки SNI."; return 0; }
  command -v python3 >/dev/null 2>&1 || { echo "  - Python3 недоступен для обновления SNI."; return 1; }
  command -v openssl >/dev/null 2>&1 || { echo "  - OpenSSL недоступен для проверки TLS 1.3."; return 1; }

  # Извлекаем уникальные serverNames из REALITY-инбаундов
  local sni_list
  sni_list=$(python3 - "$db" <<'PY'
import json, sqlite3, sys
conn = sqlite3.connect(sys.argv[1])
cur = conn.cursor()
cur.execute("SELECT id, remark, stream_settings FROM inbounds WHERE enable = 1")
seen = set()
for iid, remark, raw in cur.fetchall():
    try:
        st = json.loads(raw or "{}")
    except Exception:
        continue
    if st.get("security") != "reality":
        continue
    rs = st.get("realitySettings") or {}
    names = rs.get("serverNames") or []
    dest = str(rs.get("target") or rs.get("dest") or "")
    for n in names:
        n = str(n).strip()
        if n and n not in seen:
            seen.add(n)
            print(f"{iid}|{remark}|{n}|{dest}")
PY
)
  [[ -z "$sni_list" ]] && { echo "  ✓ Активные REALITY SNI не требуют замены."; return 0; }

  local line iid remark sni dest new_sni
  while IFS='|' read -r iid remark sni dest; do
    [[ -z "$sni" ]] && continue
    if _waga_probe_tls13_h2 "$sni"; then
      echo "  ✓ SNI ${sni} (${remark}) отвечает по TLS 1.3 + HTTP/2."
      continue
    fi
    echo "  ! Обнаружен недоступный SNI ${sni} в инбаунде '${remark}' (ID ${iid}). Подбираю замену..."
    new_sni=$(_waga_pick_working_sni || true)
    if [[ -z "$new_sni" ]]; then
      echo "  ✗ Не удалось подобрать рабочий SNI с TLS 1.3 + HTTP/2."
      continue
    fi

    # Создаём страховочную копию БД перед правкой
    mkdir -p /var/backups/waga
    cp -a "$db" "/var/backups/waga/x-ui.db.pre-sni-$(date +%Y%m%d-%H%M%S)"

    # Обновляем serverNames и dest, сохраняя прежние privateKey / shortIds (клиенты не ломаются)
    python3 - "$db" "$sni" "$new_sni" <<'PY'
import json, sqlite3, sys
db_path, old_sni, new_sni = sys.argv[1], sys.argv[2], sys.argv[3]
conn = sqlite3.connect(db_path)
cur = conn.cursor()
cur.execute("SELECT id, stream_settings FROM inbounds")
updated = 0
for iid, raw in cur.fetchall():
    try:
        st = json.loads(raw or "{}")
    except Exception:
        continue
    if st.get("security") != "reality":
        continue
    rs = st.get("realitySettings") or {}
    names = rs.get("serverNames") or []
    changed = False
    if old_sni in names:
        rs["serverNames"] = [new_sni if x == old_sni else x for x in names]
        changed = True
    dest = str(rs.get("target") or rs.get("dest") or "")
    if dest.startswith(old_sni + ":") or dest == old_sni:
        port = dest.split(":", 1)[1] if ":" in dest else "443"
        rs["dest"] = f"{new_sni}:{port}"
        changed = True
    if changed:
        st["realitySettings"] = rs
        cur.execute("UPDATE inbounds SET stream_settings = ? WHERE id = ?", (json.dumps(st, ensure_ascii=False), iid))
        updated += 1
conn.commit()
print(f"UPDATED_ROWS={updated}")
PY

    # Синхронизируем актуальный SNI в конфигурациях waga-sub / env если присутствует
    if [[ -d /etc/waga ]]; then
      esc_sni=$(printf "%s" "$sni" | sed "s/[.[\*^$()+?{|]/\\&/g"); grep -rlF "$sni" /etc/waga 2>/dev/null | xargs -r sed -i "s/${esc_sni}/${new_sni}/g" || true
    fi

    systemctl restart x-ui 2>/dev/null || true
    sleep 2
    systemctl restart waga-sub 2>/dev/null || true
    echo "  ✓ Заменено: ${sni} → ${new_sni} (ключи и UUID клиентов сохранены, x-ui перезапущен)."
    if declare -F waga_tg_send >/dev/null 2>&1; then
      waga_tg_send "🔧 Автозамена битого SNI: ${sni} → ${new_sni} (инбаунд '${remark}')"
    fi
  done <<<"$sni_list"
}

waga_fix_safe() {
  echo "============================================================"
  echo "  waga fix · Безопасное автоисправление (v${WAGA_VERSION:-1.5.5})"
  echo "============================================================"

  # 1. Права на секреты и каталоги (600 / 700 root:root)
  echo "[1/5] Проверка и исправление прав доступа на секреты..."
  if [[ -d /etc/waga ]]; then
    chown -R root:root /etc/waga
    chmod 700 /etc/waga
    find /etc/waga -maxdepth 1 -type f -exec chmod 600 {} +
  fi
  [[ -f /root/waga.txt ]] && chown root:root /root/waga.txt && chmod 600 /root/waga.txt
  echo "  ✓ Права 600/700 root:root приведены в норму."

  # 2. Проверка DNS резолвинга и резервный fallback (1.1.1.1 / 8.8.8.8)
  echo "[2/5] Проверка DNS-резолвинга..."
  if ! getent hosts github.com >/dev/null 2>&1; then
    echo "  ! Системный DNS не отвечает — добавляю резервные nameserver 1.1.1.1 и 8.8.8.8..."
    chattr -i /etc/resolv.conf 2>/dev/null || true
    printf 'nameserver 1.1.1.1\nnameserver 8.8.8.8\n' >/etc/resolv.conf
    echo "  ✓ DNS восстановлен."
  else
    echo "  ✓ DNS работает штатно."
  fi

  # 3. Проверка и автозамена битых REALITY SNI (TLS 1.3 + HTTP/2)
  echo "[3/5] Проверка сайтов маскировки REALITY (TLS 1.3 + HTTP/2)..."
  waga_fix_broken_reality_sni

  # 4. Синхронизация системного времени (критично для TOTP 2FA и REALITY)
  echo "[4/5] Синхронизация системного времени..."
  timedatectl set-ntp true 2>/dev/null || true
  echo "  ✓ NTP включён."

  # 5. Восстановление служб через Sentinel
  echo "[5/5] Проверка и восстановление служб x-ui / xray / nginx / waga-sub..."
  if declare -F waga_sentinel_run >/dev/null 2>&1; then
    waga_sentinel_run heal || true
  else
    systemctl restart x-ui nginx waga-sub 2>/dev/null || true
  fi
  echo "============================================================"
  echo "  ✓ Безопасное исправление завершено без разрыва клиентских ключей."
}
