# shellcheck shell=bash
# ==============================================================================
# WAGA Module: 4-Level Sentinel Health Engine & Anti-Loop Self-Healing (v1.6.3)
# ==============================================================================

WAGA_SENTINEL_STATE_DIR="${WAGA_SENTINEL_STATE_DIR:-/var/lib/waga/sentinel}"
WAGA_SUB_NODES_CONF="${WAGA_SUB_NODES_CONF:-/etc/waga/sub-nodes.conf}"
WAGA_SENTINEL_MAX_RESTARTS="${WAGA_SENTINEL_MAX_RESTARTS:-3}"
WAGA_SENTINEL_WINDOW_SEC="${WAGA_SENTINEL_WINDOW_SEC:-600}"

_waga_sentinel_valid_endpoint() {
  local host="$1" port="$2"
  [[ "$port" =~ ^[0-9]{1,5}$ ]] || return 1
  (( 10#$port >= 1 && 10#$port <= 65535 )) || return 1
  [[ ${#host} -ge 1 && ${#host} -le 253 ]] || return 1
  if [[ "$host" =~ ^[A-Za-z0-9]([A-Za-z0-9.-]{0,251}[A-Za-z0-9])?$ ]]; then
    return 0
  fi
  if [[ "$host" =~ ^[0-9A-Fa-f:]+$ && "$host" == *:* ]]; then
    return 0
  fi
  return 1
}

_waga_sentinel_tcp_connect() {
  local host="$1" port="$2" timeout_sec="${3:-4}"
  _waga_sentinel_valid_endpoint "$host" "$port" || return 1
  local py_bin=""
  if command -v python3 >/dev/null 2>&1; then
    py_bin="python3"
  elif command -v python >/dev/null 2>&1; then
    py_bin="python"
  fi
  if [[ -n "$py_bin" ]]; then
    "$py_bin" - "$host" "$port" "$timeout_sec" <<'PY'
import socket, sys
host = sys.argv[1]
port = int(sys.argv[2])
tout = float(sys.argv[3])
with socket.create_connection((host, port), timeout=tout):
    pass
PY
    return $?
  fi
  timeout "$timeout_sec" nc -z -w "$timeout_sec" "$host" "$port" >/dev/null 2>&1
}

_waga_sentinel_probe_local() {
  local port="$1" host="${2:-127.0.0.1}"
  _waga_sentinel_tcp_connect "$host" "$port" "3"
}

_waga_sentinel_probe_tls() {
  local host="$1" port="${2:-443}" sni="${3:-$1}"
  _waga_sentinel_valid_endpoint "$host" "$port" || return 1
  _waga_sentinel_valid_endpoint "$sni" "443" || return 1
  command -v openssl >/dev/null 2>&1 || return 1
  timeout 4 openssl s_client -connect "${host}:${port}" -servername "${sni}" </dev/null >/dev/null 2>&1
}

_waga_sentinel_can_restart() {
  local unit="$1"
  local max_restarts="${WAGA_SENTINEL_MAX_RESTARTS:-3}"
  local window_sec="${WAGA_SENTINEL_WINDOW_SEC:-600}"
  mkdir -p "$WAGA_SENTINEL_STATE_DIR"
  local stamp_file="${WAGA_SENTINEL_STATE_DIR}/${unit}.restarts"
  local now cutoff count
  now=$(date +%s)
  cutoff=$((now - window_sec))
  touch "$stamp_file"
  awk -v cutoff="$cutoff" '$1 >= cutoff' "$stamp_file" >"${stamp_file}.tmp.$$" && mv -f "${stamp_file}.tmp.$$" "$stamp_file"
  count=$(wc -l <"$stamp_file" | tr -d ' ')
  if (( count >= max_restarts )); then
    return 1
  fi
  echo "$now" >>"$stamp_file"
  return 0
}

# Коды возврата зондов узлов:
#   0 = HEALTHY (подтверждено TCP/TLS handshake)
#   1 = OFFLINE (явный отказ/недоступность TCP/TLS или некорректный адрес)
#   2 = UNKNOWN (UDP/QUIC/Hysteria2/AmneziaWG без нативного handshake-клиента)
_waga_sentinel_udp_probe() {
  local host="$1" port="$2"
  _waga_sentinel_valid_endpoint "$host" "$port" || return 1
  return 2
}

_waga_sentinel_probe_node() {
  local host="$1" port="$2" transport="${3:-tcp}" sni="${4:-$1}"
  _waga_sentinel_valid_endpoint "$host" "$port" || return 1
  case "${transport,,}" in
    udp|quic|hysteria2|hy2|tuic|wireguard|wg|amneziawg|awg|awg3)
      _waga_sentinel_udp_probe "$host" "$port"
      return $?
      ;;
    tls)
      if _waga_sentinel_probe_tls "$host" "$port" "$sni"; then
        return 0
      fi
      return 1
      ;;
    *)
      if _waga_sentinel_tcp_connect "$host" "$port" "4"; then
        return 0
      fi
      return 1
      ;;
  esac
}

_waga_sentinel_update_sub_nodes() {
  mkdir -p "$WAGA_SENTINEL_STATE_DIR"
  chmod 0755 "$WAGA_SENTINEL_STATE_DIR" 2>/dev/null || true
  local dead_file="${WAGA_SENTINEL_STATE_DIR}/dead_nodes.list"
  local opt_dead_file="${WAGA_SENTINEL_STATE_DIR}/dead_optional_nodes.list"
  local unknown_file="${WAGA_SENTINEL_STATE_DIR}/unknown_nodes.list"
  local tmp_dead="${dead_file}.tmp.$$"
  local tmp_opt="${opt_dead_file}.tmp.$$"
  local tmp_unk="${unknown_file}.tmp.$$"
  : >"$tmp_dead"
  : >"$tmp_opt"
  : >"$tmp_unk"
  if [[ ! -f "$WAGA_SUB_NODES_CONF" ]]; then
    : >"$dead_file"
    : >"$opt_dead_file"
    : >"$unknown_file"
    chmod 0644 "$dead_file" "$opt_dead_file" "$unknown_file" 2>/dev/null || true
    rm -f "$tmp_dead" "$tmp_opt" "$tmp_unk"
    return 0
  fi
  local host port transport role
  while IFS='|' read -r host port transport role || [[ -n "${host:-}" ]]; do
    host="${host//$'\r'/}"
    port="${port//$'\r'/}"
    transport="${transport//$'\r'/}"
    role="${role//$'\r'/}"
    host="${host#"${host%%[![:space:]]*}"}"
    host="${host%"${host##*[![:space:]]}"}"
    port="${port#"${port%%[![:space:]]*}"}"
    port="${port%"${port##*[![:space:]]}"}"
    transport="${transport#"${transport%%[![:space:]]*}"}"
    transport="${transport%"${transport##*[![:space:]]}"}"
    role="${role#"${role%%[![:space:]]*}"}"
    role="${role%"${role##*[![:space:]]}"}"
    [[ -z "$host" || "$host" == \#* ]] && continue
    port="${port:-443}"
    transport="${transport:-tcp}"
    if ! _waga_sentinel_valid_endpoint "$host" "$port"; then
      echo "invalid_node_entry" >>"$tmp_dead"
      continue
    fi
    local probe_rc=0
    _waga_sentinel_probe_node "$host" "$port" "${transport,,}" "$host" || probe_rc=$?
    if (( probe_rc == 2 )); then
      echo "${host}|${port}|${transport,,}|UNKNOWN" >>"$tmp_unk"
    elif (( probe_rc != 0 )); then
      if [[ "${role,,}" == "optional" || "${role,,}" == "backup" ]]; then
        echo "$host" >>"$tmp_opt"
      else
        echo "$host" >>"$tmp_dead"
      fi
    fi
  done <"$WAGA_SUB_NODES_CONF"
  chmod 0644 "$tmp_dead" "$tmp_opt" "$tmp_unk" 2>/dev/null || true
  mv -f "$tmp_dead" "$dead_file"
  mv -f "$tmp_opt" "$opt_dead_file"
  mv -f "$tmp_unk" "$unknown_file"
}

_waga_sentinel_check_integrity() {
  local ok=1
  if command -v nginx >/dev/null 2>&1 && [[ -f /etc/nginx/nginx.conf ]]; then
    if ! nginx -t >/dev/null 2>&1; then
      echo "nginx_config_invalid"
      ok=0
    fi
  elif [[ "${WAGA_SENTINEL_REQUIRE_NGINX:-0}" == "1" ]]; then
    echo "nginx_check_unavailable"
    ok=0
  fi

  if [[ -f /etc/x-ui/x-ui.db ]]; then
    if command -v sqlite3 >/dev/null 2>&1; then
      local qcheck
      qcheck=$(sqlite3 -cmd ".timeout 2000" /etc/x-ui/x-ui.db "PRAGMA quick_check;" 2>/dev/null | head -n1 || echo "err")
      if [[ "$qcheck" != "ok" ]]; then
        echo "xui_db_corrupt"
        ok=0
      fi
    elif command -v python3 >/dev/null 2>&1; then
      if ! python3 -c "import sqlite3,sys; c=sqlite3.connect('/etc/x-ui/x-ui.db',timeout=2.0); r=c.execute('PRAGMA quick_check;').fetchone(); sys.exit(0 if r and r[0]=='ok' else 1)" 2>/dev/null; then
        echo "xui_db_corrupt"
        ok=0
      fi
    else
      echo "xui_db_check_unavailable"
      ok=0
    fi
  elif [[ "${WAGA_SENTINEL_REQUIRE_DB:-0}" == "1" ]]; then
    echo "xui_db_missing"
    ok=0
  fi
  (( ok == 1 ))
}

_waga_sentinel_heal_unit() {
  local unit="$1"
  if ! _waga_sentinel_can_restart "$unit"; then
    return 2
  fi
  if ! systemctl restart "$unit" >/dev/null 2>&1; then
    return 1
  fi
  sleep 1
  if ! systemctl is-active --quiet "$unit" 2>/dev/null; then
    return 1
  fi
  if [[ "$unit" == "x-ui" ]]; then
    pgrep -f '[x]ray' >/dev/null 2>&1 || return 1
  fi
  return 0
}

waga_sentinel_run() {
  local mode="${1:-${WAGA_SENTINEL_ACTION:-check}}"
  local lock_dir="/run/lock"
  [[ -w "$lock_dir" ]] || lock_dir="/tmp"
  local lock_file="${lock_dir}/waga-sentinel.lock"
  mkdir -p "$WAGA_SENTINEL_STATE_DIR"

  if command -v flock >/dev/null 2>&1; then
    exec 9>"$lock_file"
    if ! flock -n 9; then
      exec 9>&-
      if [[ "$mode" == "--json" ]]; then
        printf '{"ok":false,"status":"BUSY","issues":"sentinel_busy"}\n'
      else
        echo "BUSY: Sentinel уже выполняется"
      fi
      return 75
    fi
    trap 'exec 9>&- 2>/dev/null || true' RETURN
  fi

  local issues=()
  local healed=()
  local blocked=()
  local l1_ok=1 l2_tcp_ok=1 l2_udp_ok=1 l3_ok=1 l4_ok=1
  local xui_proc=0 xray_proc=0 nginx_proc=0 sub_proc=0
  local need_nginx=0 need_sub=0

  # --- Level 1: Systemd & Process Health ---
  systemctl is-active --quiet x-ui 2>/dev/null && xui_proc=1
  pgrep -f '[x]ray' >/dev/null 2>&1 && xray_proc=1

  if [[ -f /etc/nginx/conf.d/waga-stream.conf || -f /etc/nginx/streams-enabled/waga-stream.conf ]] || systemctl is-enabled --quiet nginx 2>/dev/null; then
    need_nginx=1
    systemctl is-active --quiet nginx 2>/dev/null && nginx_proc=1
  else
    systemctl is-active --quiet nginx 2>/dev/null && nginx_proc=1
  fi

  if systemctl is-enabled --quiet waga-sub 2>/dev/null || [[ -f /etc/waga-sub/sub.env ]]; then
    need_sub=1
    systemctl is-active --quiet waga-sub 2>/dev/null && sub_proc=1
  else
    systemctl is-active --quiet waga-sub 2>/dev/null && sub_proc=1
  fi

  if (( xui_proc == 0 )); then issues+=("x-ui_down"); l1_ok=0; fi
  if (( xray_proc == 0 )); then issues+=("xray_down"); l1_ok=0; fi
  if (( need_nginx == 1 && nginx_proc == 0 )); then issues+=("nginx_down"); l1_ok=0; fi
  if (( need_sub == 1 && sub_proc == 0 )); then issues+=("waga-sub_down"); l1_ok=0; fi

  # --- Level 2: Separate TCP & UDP Socket Diagnostics ---
  if (( xray_proc == 1 )); then
    local tcp_endpoints udp_ports
    tcp_endpoints=$({ ss -H -tlnp 2>/dev/null | grep -i xray || true; } | awk '{print $4}' | sort -u)
    udp_ports=$({ ss -H -ulnp 2>/dev/null | grep -i xray || true; } | awk '{print $4}' | sed -E 's/.*:([0-9]+)$/\1/' | sort -u)
    if [[ -z "$tcp_endpoints" ]]; then
      issues+=("xray_no_tcp_ports")
      l2_tcp_ok=0
    else
      local ep bind_ip p
      for ep in $tcp_endpoints; do
        p="${ep##*:}"
        bind_ip="${ep%:*}"
        bind_ip="${bind_ip#[}"
        bind_ip="${bind_ip%]}"
        [[ -z "$bind_ip" || "$bind_ip" == "0.0.0.0" || "$bind_ip" == "*" || "$bind_ip" == "::" ]] && bind_ip="127.0.0.1"
        if ! _waga_sentinel_probe_local "$p" "$bind_ip"; then
          issues+=("xray_tcp_port_${p}_unresponsive")
          l2_tcp_ok=0
        fi
      done
    fi
    if [[ "${WAGA_SENTINEL_REQUIRE_UDP:-0}" == "1" && -z "$udp_ports" ]]; then
      issues+=("xray_no_udp_ports")
      l2_udp_ok=0
    fi
  fi

  if (( sub_proc == 1 )); then
    local sub_port="${WAGA_SUB_PORT:-}"
    if [[ -z "$sub_port" && -r /etc/waga-sub/config.json ]]; then
      sub_port=$(jq -r '.port // empty' /etc/waga-sub/config.json 2>/dev/null || true)
    fi
    sub_port="${sub_port:-8843}"
    if ! _waga_sentinel_probe_local "$sub_port"; then
      issues+=("waga-sub_tcp_port_${sub_port}_unresponsive")
      l2_tcp_ok=0
    fi
  fi

  local l2_ok=1
  (( l2_tcp_ok == 1 && l2_udp_ok == 1 )) || l2_ok=0

  # --- Level 3: External Nodes & Fail-Closed TLS/SNI Probe ---
  _waga_sentinel_update_sub_nodes
  if [[ -s "${WAGA_SENTINEL_STATE_DIR}/dead_nodes.list" ]]; then
    l3_ok=0
    issues+=("l3_external_nodes_degraded")
  fi
  if [[ "${WAGA_SENTINEL_TLS_CHECK:-0}" == "1" || "${WAGA_SENTINEL_REQUIRE_TLS:-0}" == "1" ]]; then
    if [[ -z "${WAGA_TLS_PROBE_HOST:-}" ]]; then
      issues+=("external_tls_probe_unconfigured")
      l3_ok=0
    elif ! _waga_sentinel_probe_tls "${WAGA_TLS_PROBE_HOST}" "${WAGA_TLS_PROBE_PORT:-443}" "${WAGA_TLS_PROBE_SNI:-$WAGA_TLS_PROBE_HOST}"; then
      issues+=("external_tls_handshake_failed")
      l3_ok=0
    fi
  fi

  # --- Level 4: Configuration & Database Integrity ---
  local integrity_out item
  integrity_out=$(_waga_sentinel_check_integrity || true)
  if [[ -n "$integrity_out" ]]; then
    l4_ok=0
    for item in $integrity_out; do
      issues+=("$item")
    done
  fi

  local is_ok=0
  if (( ${#issues[@]} == 0 && l1_ok == 1 && l2_ok == 1 && l3_ok == 1 && l4_ok == 1 )); then
    is_ok=1
  fi

  if [[ "$mode" == "--json" ]]; then
    printf '{"ok":%s,"status":"%s","L1_procs":%d,"L2_ports":%d,"L2_tcp":%d,"L2_udp":%d,"L3_external":%d,"L4_integrity":%d,"xui":%d,"xray":%d,"nginx":%d,"waga_sub":%d,"issues":"%s"}\n' \
      "$([[ $is_ok -eq 1 ]] && echo true || echo false)" \
      "$([[ $is_ok -eq 1 ]] && echo HEALTHY || echo DEGRADED)" \
      "$l1_ok" "$l2_ok" "$l2_tcp_ok" "$l2_udp_ok" "$l3_ok" "$l4_ok" \
      "$xui_proc" "$xray_proc" "$nginx_proc" "$sub_proc" \
      "${issues[*]:-none}"
    [[ $is_ok -eq 1 ]] && return 0 || return 1
  fi

  if (( is_ok == 1 )); then
    echo "✓ Sentinel (4-Level): все службы, порты и конфигурации работают штатно."
    return 0
  fi

  echo "! Sentinel обнаружил проблемы: ${issues[*]}"
  if [[ "$mode" == "heal" ]]; then
    local issue_str=" ${issues[*]} "
    local rc=0

    if [[ "$issue_str" == *" xui_db_corrupt "* ]]; then
      blocked+=("x-ui:db_corrupt")
    elif [[ "$issue_str" == *" x-ui_down "* || "$issue_str" == *" xray_down "* || "$issue_str" == *" xray_no_tcp_ports "* || "$issue_str" == *" xray_tcp_port_"* ]]; then
      rc=0; _waga_sentinel_heal_unit "x-ui" || rc=$?
      if (( rc == 0 )); then
        healed+=("x-ui")
      elif (( rc == 2 )); then
        blocked+=("x-ui:rate_limited")
      else
        blocked+=("x-ui:restart_failed")
      fi
    fi

    if [[ "$issue_str" == *" nginx_config_invalid "* ]]; then
      blocked+=("nginx:config_invalid")
    elif [[ "$issue_str" == *" nginx_down "* ]]; then
      rc=0; _waga_sentinel_heal_unit "nginx" || rc=$?
      if (( rc == 0 )); then
        healed+=("nginx")
      elif (( rc == 2 )); then
        blocked+=("nginx:rate_limited")
      else
        blocked+=("nginx:restart_failed")
      fi
    fi

    if [[ "$issue_str" == *" waga-sub_down "* || "$issue_str" == *" waga-sub_tcp_port_"* ]]; then
      rc=0; _waga_sentinel_heal_unit "waga-sub" || rc=$?
      if (( rc == 0 )); then
        healed+=("waga-sub")
      elif (( rc == 2 )); then
        blocked+=("waga-sub:rate_limited")
      else
        blocked+=("waga-sub:restart_failed")
      fi
    fi

    if (( ${#healed[@]} > 0 )); then
      echo "↻ Sentinel выполнил контролируемый перезапуск: ${healed[*]}"
    fi

    if (( ${#blocked[@]} > 0 )); then
      echo "✗ Sentinel заблокировал или не смог завершить восстановление: ${blocked[*]}" >&2
      if declare -F waga_tg_send >/dev/null 2>&1; then
        waga_tg_send "🚨 Sentinel: сбой восстановления (${blocked[*]})! Проблемы: ${issues[*]}"
      fi
      return 1
    fi
  fi
  return 1
}
