# ==============================================================================
# WAGA Module: 4-Level Sentinel Health Engine & Anti-Loop Self-Healing (v1.6.2)
# ==============================================================================

WAGA_SENTINEL_STATE_DIR="${WAGA_SENTINEL_STATE_DIR:-/var/lib/waga/sentinel}"
WAGA_SUB_NODES_CONF="${WAGA_SUB_NODES_CONF:-/etc/waga/sub-nodes.conf}"
WAGA_SENTINEL_MAX_RESTARTS="${WAGA_SENTINEL_MAX_RESTARTS:-3}"
WAGA_SENTINEL_WINDOW_SEC="${WAGA_SENTINEL_WINDOW_SEC:-600}"

_waga_sentinel_check_port() {
  local port="$1" proto="${2:-tcp}"
  if [[ "$proto" == "udp" ]]; then
    ss -H -uln 2>/dev/null | awk '{print $4}' | grep -qE "(:|\])${port}$"
  else
    ss -H -tln 2>/dev/null | awk '{print $4}' | grep -qE "(:|\])${port}$"
  fi
}

_waga_sentinel_probe_local() {
  local port="$1"
  timeout 3 bash -c "exec 3<>/dev/tcp/127.0.0.1/${port}" 2>/dev/null
}

_waga_sentinel_probe_tls() {
  local host="$1" port="${2:-443}" sni="${3:-$1}"
  command -v openssl >/dev/null 2>&1 || return 0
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
  awk -v cutoff="$cutoff" '$1 >= cutoff' "$stamp_file" >"${stamp_file}.tmp" && mv "${stamp_file}.tmp" "$stamp_file"
  count=$(wc -l <"$stamp_file" | tr -d ' ')
  if (( count >= max_restarts )); then
    return 1
  fi
  echo "$now" >>"$stamp_file"
  return 0
}

_waga_sentinel_update_sub_nodes() {
  mkdir -p "$WAGA_SENTINEL_STATE_DIR"
  local dead_file="${WAGA_SENTINEL_STATE_DIR}/dead_nodes.list"
  : >"$dead_file"
  [[ -f "$WAGA_SUB_NODES_CONF" ]] || return 0
  local host port label
  while IFS='|' read -r host port label || [[ -n "${host:-}" ]]; do
    host="${host//$''/}"
    port="${port//$''/}"
    [[ -z "$host" || "$host" == \#* ]] && continue
    port="${port:-443}"
    if ! timeout 4 bash -c "exec 3<>/dev/tcp/${host}/${port}" 2>/dev/null; then
      echo "$host" >>"$dead_file"
    fi
  done <"$WAGA_SUB_NODES_CONF"
}

_waga_sentinel_check_integrity() {
  local ok=1
  if command -v nginx >/dev/null 2>&1 && [[ -f /etc/nginx/nginx.conf ]]; then
    if ! nginx -t >/dev/null 2>&1; then
      echo "nginx_config_invalid"
      ok=0
    fi
  fi
  if command -v sqlite3 >/dev/null 2>&1 && [[ -f /etc/x-ui/x-ui.db ]]; then
    local qcheck
    qcheck=$(sqlite3 -cmd ".timeout 2000" /etc/x-ui/x-ui.db "PRAGMA quick_check;" 2>/dev/null | head -n1 || echo "err")
    if [[ "$qcheck" != "ok" ]]; then
      echo "xui_db_corrupt"
      ok=0
    fi
  fi
  (( ok == 1 ))
}

_waga_sentinel_heal_unit() {
  local unit="$1"
  if _waga_sentinel_can_restart "$unit"; then
    systemctl restart "$unit" 2>/dev/null || true
    return 0
  fi
  return 1
}

waga_sentinel_run() {
  local mode="${1:-check}"
  local lock_dir="/run/lock"
  [[ -w "$lock_dir" ]] || lock_dir="/tmp"
  local lock_file="${lock_dir}/waga-sentinel.lock"
  mkdir -p "$WAGA_SENTINEL_STATE_DIR"

  if command -v flock >/dev/null 2>&1; then
    exec 9>"$lock_file"
    if ! flock -n 9; then
      exec 9>&-
      echo "Sentinel уже выполняется"
      return 0
    fi
    trap 'exec 9>&- 2>/dev/null || true' RETURN
  fi

  local issues=()
  local healed=()
  local blocked=()
  local l1_ok=1 l2_ok=1 l3_ok=1 l4_ok=1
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

  # --- Level 2: Local Socket & Loopback Port Probes (pipefail-safe) ---
  if (( xray_proc == 1 )); then
    local listen_ports
    listen_ports=$({ ss -H -tlnp 2>/dev/null | grep -i xray || true; } | awk '{print $4}' | sed -E 's/.*:([0-9]+)$/\1/' | sort -u)
    if [[ -z "$listen_ports" ]]; then
      issues+=("xray_no_ports")
      l2_ok=0
    else
      local p
      for p in $listen_ports; do
        if ! _waga_sentinel_probe_local "$p"; then
          issues+=("xray_port_${p}_unresponsive")
          l2_ok=0
        fi
      done
    fi
  fi

  if (( sub_proc == 1 )); then
    local sub_port="${WAGA_SUB_PORT:-8843}"
    if ! _waga_sentinel_probe_local "$sub_port"; then
      issues+=("waga-sub_port_${sub_port}_unresponsive")
      l2_ok=0
    fi
  fi

  # --- Level 3: External Nodes & Optional TLS/SNI Probe ---
  _waga_sentinel_update_sub_nodes
  if [[ -s "${WAGA_SENTINEL_STATE_DIR}/dead_nodes.list" ]]; then
    l3_ok=0
  fi
  if [[ "${WAGA_SENTINEL_TLS_CHECK:-0}" == "1" && -n "${WAGA_TLS_PROBE_HOST:-}" ]]; then
    if ! _waga_sentinel_probe_tls "${WAGA_TLS_PROBE_HOST}" "${WAGA_TLS_PROBE_PORT:-443}" "${WAGA_TLS_PROBE_SNI:-$WAGA_TLS_PROBE_HOST}"; then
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

  if [[ "$mode" == "--json" ]]; then
    printf '{"ok":%s,"L1_procs":%d,"L2_ports":%d,"L3_external":%d,"L4_integrity":%d,"xui":%d,"xray":%d,"nginx":%d,"waga_sub":%d,"issues":"%s"}\n'       "$([[ ${#issues[@]} -eq 0 ]] && echo true || echo false)"       "$l1_ok" "$l2_ok" "$l3_ok" "$l4_ok"       "$xui_proc" "$xray_proc" "$nginx_proc" "$sub_proc"       "${issues[*]:-none}"
    return 0
  fi

  if (( ${#issues[@]} == 0 )); then
    echo "✓ Sentinel (4-Level): все службы, порты и конфигурации работают штатно."
    return 0
  fi

  echo "! Sentinel обнаружил проблемы: ${issues[*]}"
  if [[ "$mode" == "heal" ]]; then
    local issue_str=" ${issues[*]} "

    if [[ "$issue_str" == *" xui_db_corrupt "* ]]; then
      blocked+=("x-ui:db_corrupt")
    elif [[ "$issue_str" == *" x-ui_down "* || "$issue_str" == *" xray_down "* || "$issue_str" == *" xray_no_ports "* || "$issue_str" == *" xray_port_"* ]]; then
      if _waga_sentinel_heal_unit "x-ui"; then
        healed+=("x-ui")
        sleep 2
      else
        blocked+=("x-ui")
      fi
    fi

    if [[ "$issue_str" == *" nginx_config_invalid "* ]]; then
      blocked+=("nginx:config_invalid")
    elif [[ "$issue_str" == *" nginx_down "* ]]; then
      if _waga_sentinel_heal_unit "nginx"; then
        healed+=("nginx")
      else
        blocked+=("nginx")
      fi
    fi

    if [[ "$issue_str" == *" waga-sub_down "* || "$issue_str" == *" waga-sub_port_"* ]]; then
      if _waga_sentinel_heal_unit "waga-sub"; then
        healed+=("waga-sub")
      else
        blocked+=("waga-sub")
      fi
    fi

    if (( ${#healed[@]} > 0 )); then
      echo "↻ Sentinel выполнил контролируемый перезапуск: ${healed[*]}"
    fi

    if (( ${#blocked[@]} > 0 )); then
      echo "✗ Sentinel заблокировал авторестарт (анти-луп или ошибка целостности): ${blocked[*]}" >&2
      if declare -F waga_tg_send >/dev/null 2>&1; then
        waga_tg_send "🚨 Sentinel: автоперезапуск заблокирован (${blocked[*]})! Проблемы: ${issues[*]}"
      fi
      return 1
    fi
  fi
  return 1
}
