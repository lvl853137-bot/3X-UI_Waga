#!/usr/bin/env bash
# ==============================================================================
# WAGA Module: Auto-Heal Broken Reality SNI & XHTTP (Port 443) v1.6.0
# ==============================================================================

WAGA_XUI_DB="${WAGA_XUI_DB:-/etc/x-ui/x-ui.db}"

waga_fix_broken_reality_sni() {
  local db_path="${1:-$WAGA_XUI_DB}"
  if [[ ! -f "$db_path" ]]; then
    echo "База 3X-UI не найдена: $db_path"
    return 1
  fi
  python3 - "$db_path" <<'PY'
import json, socket, sqlite3, ssl, subprocess, sys

db_path = sys.argv[1]
candidates = [
    "www.microsoft.com", "www.apple.com", "dl.google.com",
    "www.cloudflare.com", "www.samsung.com", "www.amd.com",
    "www.nvidia.com", "www.intel.com", "www.sony.com", "www.oracle.com"
]

def probe_tls13_h2(host: str, port: int = 443, timeout: float = 3.5) -> bool:
    if not host or "." not in host:
        return False
    try:
        ctx = ssl.create_default_context()
        ctx.minimum_version = ssl.TLSVersion.TLSv1_3
        ctx.set_alpn_protocols(["h2"])
        with socket.create_connection((host, port), timeout=timeout) as sock:
            with ctx.wrap_socket(sock, server_hostname=host) as ssock:
                return ssock.version() == "TLSv1.3" and ssock.selected_alpn_protocol() == "h2"
    except Exception:
        return False

def pick_healthy_sni(exclude: set[str]) -> str | None:
    for host in candidates:
        if host not in exclude and probe_tls13_h2(host):
            return host
    return None

con = sqlite3.connect(db_path)
cur = con.cursor()
rows = cur.execute("SELECT id, remark, protocol, port, stream_settings FROM inbounds").fetchall()

own_domains = set()
for _, _, _, _, sraw in rows:
    if not sraw:
        continue
    try:
        st = json.loads(sraw)
        tls = st.get("tlsSettings") or {}
        if tls.get("serverName"):
            own_domains.add(tls["serverName"].strip().lower())
    except Exception:
        pass

updated = 0
replacement = None
for row_id, remark, proto, port, sraw in rows:
    if not sraw:
        continue
    try:
        stream = json.loads(sraw)
    except Exception:
        continue
    if stream.get("security") != "reality":
        continue
    rs = stream.get("realitySettings") or {}
    dest = str(rs.get("dest") or rs.get("target") or "")
    dest_host = dest.split(":")[0].strip()
    dest_port = dest.split(":")[1] if ":" in dest else "443"
    snames = [s.strip() for s in (rs.get("serverNames") or []) if str(s).strip()]

    broken = [h for h in ([dest_host] + snames) if h and not probe_tls13_h2(h)]
    if not broken:
        continue

    if replacement is None:
        replacement = pick_healthy_sni(own_domains)
    if not replacement:
        print("Не удалось подобрать рабочий SNI с TLS 1.3 и HTTP/2")
        con.close()
        return 2

    if "dest" in rs:
        rs["dest"] = f"{replacement}:{dest_port}"
    if "target" in rs:
        rs["target"] = f"{replacement}:{dest_port}"
    rs["serverNames"] = [replacement]
    stream["realitySettings"] = rs
    cur.execute(
        "UPDATE inbounds SET stream_settings = ? WHERE id = ?",
        (json.dumps(stream, ensure_ascii=False), row_id),
    )
    updated += 1
    print(f"✔ {remark} ({proto}:{port}): SNI {', '.join(dict.fromkeys(broken))} → {replacement}")

con.commit()
con.close()

if updated > 0 and db_path == "/etc/x-ui/x-ui.db":
    subprocess.run(["systemctl", "restart", "x-ui"], check=False)
print(f"Исправлено Reality/XHTTP SNI: {updated}")
PY
}

waga_fix_xhttp() {
  local db_path="${1:-$WAGA_XUI_DB}"
  waga_fix_broken_reality_sni "$db_path" || return $?
  if [[ -d /etc/nginx ]] && command -v nginx >/dev/null 2>&1; then
    if nginx -t >/dev/null 2>&1; then
      systemctl reload nginx >/dev/null 2>&1 || true
    fi
  fi
  if command -v systemctl >/dev/null 2>&1 && systemctl is-enabled x-ui >/dev/null 2>&1; then
    systemctl restart x-ui >/dev/null 2>&1 || true
  fi
}
