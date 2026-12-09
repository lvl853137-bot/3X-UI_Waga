#!/usr/bin/env bash
# ==============================================================================
# WAGA Module: sing-box JSON, Router Wizard & CDN Fallback v1.6.0
# ==============================================================================

waga_generate_singbox_json() {
  local db_path="${1:-/etc/x-ui/x-ui.db}"
  local out_path="${2:--}"
  python3 - "$db_path" "$out_path" <<'PY'
import json, sqlite3, sys

db_path, out_path = sys.argv[1], sys.argv[2]
outbounds = [
    {"type": "selector", "tag": "proxy", "outbounds": ["auto", "direct"]},
    {"type": "urltest", "tag": "auto", "outbounds": [], "url": "https://www.gstatic.com/generate_204", "interval": "5m"},
    {"type": "direct", "tag": "direct"},
    {"type": "block", "tag": "block"},
]

if sqlite3.connect(db_path):
    con = sqlite3.connect(db_path)
    for remark, proto, port, settings_raw, stream_raw in con.execute(
        "SELECT remark, protocol, port, settings, stream_settings FROM inbounds WHERE enable = 1"
    ).fetchall():
        if proto != "vless":
            continue
        settings = json.loads(settings_raw or "{}")
        stream = json.loads(stream_raw or "{}")
        clients = settings.get("clients") or []
        if not clients:
            continue
        uuid = clients[0].get("id", "")
        rs = stream.get("realitySettings") or {}
        sni = (rs.get("serverNames") or ["www.microsoft.com"])[0]
        pbk = ((rs.get("settings") or {}).get("publicKey")) or ""
        sid = (rs.get("shortIds") or [""])[0]
        tag = f"vless-{remark or port}"
        ob = {
            "type": "vless",
            "tag": tag,
            "server": "YOUR_SERVER_HOST",
            "server_port": int(port),
            "uuid": uuid,
            "tls": {
                "enabled": True,
                "server_name": sni,
                "utls": {"enabled": True, "fingerprint": "chrome"},
                "reality": {"enabled": stream.get("security") == "reality", "public_key": pbk, "short_id": sid},
            },
        }
        outbounds.append(ob)
        outbounds[0]["outbounds"].append(tag)
        outbounds[1]["outbounds"].append(tag)
    con.close()

cfg = {
    "log": {"level": "warn"},
    "dns": {
        "servers": [
            {"tag": "dns-ru", "address": "https://77.88.8.8/dns-query", "detour": "direct"},
            {"tag": "dns-proxy", "address": "https://8.8.8.8/dns-query", "detour": "proxy"},
        ],
        "rules": [{"rule_set": ["geosite-category-ru"], "server": "dns-ru"}],
    },
    "outbounds": outbounds,
    "route": {
        "rules": [
            {"protocol": "dns", "action": "hijack-dns"},
            {"ip_is_private": True, "outbound": "direct"},
            {"rule_set": ["geosite-category-ads"], "outbound": "block"},
            {"rule_set": ["geosite-category-ru"], "outbound": "direct"},
        ],
        "final": "proxy",
    },
}

rendered = json.dumps(cfg, ensure_ascii=False, indent=2)
if out_path == "-":
    print(rendered)
else:
    with open(out_path, "w", encoding="utf-8") as f:
        f.write(rendered + "
")
PY
}

waga_net_router() {
  local target="${1:-keenetic}"
  local out_dir="/etc/waga-sub/router"
  mkdir -p "$out_dir"
  case "$target" in
    keenetic|openwrt|singbox)
      waga_generate_singbox_json "${WAGA_XUI_DB:-/etc/x-ui/x-ui.db}" "$out_dir/sing-box-${target}.json"
      echo "✔ Конфиг для роутера ($target) сохранён: $out_dir/sing-box-${target}.json"
      ;;
    *)
      echo "Использование: waga net router [keenetic|openwrt|singbox]"
      return 1
      ;;
  esac
}

waga_net_cdn_fallback() {
  local action="${1:-status}"
  local domain="${2:-}"
  local env_file="/etc/waga-sub/cdn_fallback.env"
  mkdir -p /etc/waga-sub
  case "$action" in
    on)
      [[ -n "$domain" ]] || { echo "Укажите CDN-домен: waga net cdn-fallback on cdn.example.com"; return 1; }
      printf 'CDN_FALLBACK_ENABLED=1
CDN_FALLBACK_HOST=%q
CDN_FALLBACK_PORT=8443
CDN_FALLBACK_PATH=/waga-cdn
' "$domain" > "$env_file"
      echo "✔ CDN fallback включён для домена $domain (порт 8443, путь /waga-cdn)"
      ;;
    off)
      printf 'CDN_FALLBACK_ENABLED=0
' > "$env_file"
      echo "✔ CDN fallback отключён"
      ;;
    status|*)
      if [[ -f "$env_file" ]]; then
        cat "$env_file"
      else
        echo "CDN_FALLBACK_ENABLED=0"
      fi
      ;;
  esac
}
