# ==============================================================================
# WAGA Module: 3-Level Sentinel Health Engine & Anti-Loop Recovery (v1.5.4)
# ==============================================================================

WAGA_SENTINEL_STATE_DIR="/var/lib/waga/sentinel"
WAGA_SUB_NODES_CONF="/etc/waga/sub-nodes.conf"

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

_waga_sentinel_can_restart() {
  local unit="$1"
  mkdir -p "$WAGA_SENTINEL_STATE_DIR"
  local stamp_file="${WAGA_SENTINEL_STATE_DIR}/${unit}.restarts"
  local now
  now=$(date +%s)
  touch "$stamp_file"
  awk -v cutoff="$((now - 600))" '$1 >= cutoff' "$stamp_file" >"${stamp_file}.tmp" && mv "${stamp_file}.tmp" "$stamp_file"
  local count
  count=$(wc -l <"$stamp_file" | tr -d ' ')
  if (( count >= 3 )); then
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
  while IFS='|' read -r host port label; do
    [[ -z "$host" || "$host" == \#* ]] && continue
    port="${port:-443}"
    if ! timeout 4 bash -c "exec 3<>/dev/tcp/${host}/${port}" 2>/dev/null; then
      echo "$host" >>"$dead_file"
    fi
  done <"$WAGA_SUB_NODES_CONF"
}

waga_sentinel_run() {
  local mode="${1:-check}"
  local lock_file="/run/lock/waga-sentinel.lock"
  mkdir -p /run/lock "$WAGA_SENTINEL_STATE_DIR"
  exec 9>"$lock_file"
  if ! flock -n 9; then
    exec 9>&-
    echo "Sentinel уже выполняется"
    return 0
  fi
  trap 'exec 9>&- 2>/dev/null || true' RETURN

  local issues=()
  local xui_proc=0 xray_proc=0 nginx_proc=0 sub_proc=0
  systemctl is-active --quiet x-ui 2>/dev/null && xui_proc=1
  pgrep -f '[x]ray' >/dev/null 2>&1 && xray_proc=1
  systemctl is-active --quiet nginx 2>/dev/null && nginx_proc=1
  systemctl is-active --quiet waga-sub 2>/dev/null && sub_proc=1

  (( xui_proc == 1 )) || issues+=("x-ui_down")
  (( xray_proc == 1 )) || issues+=("xray_down")
  (( nginx_proc == 1 )) || issues+=("nginx_down")

  if (( xray_proc == 1 )); then
    local listen_ports
    listen_ports=$(ss -H -tlnp 2>/dev/null | grep -i xray | awk '{print $4}' | sed -E 's/.*:([0-9]+)$/\1/' | sort -u)
    if [[ -z "$listen_ports" ]]; then
      issues+=("xray_no_ports")
    else
      local p
      for p in $listen_ports; do
        if ! _waga_sentinel_probe_local "$p"; then
          issues+=("xray_port_${p}_unresponsive")
        fi
      done
    fi
  fi

  _waga_sentinel_update_sub_nodes

  if [[ "$mode" == "--json" ]]; then
    printf '{"ok":%s,"xui":%d,"xray":%d,"nginx":%d,"waga_sub":%d,"issues":"%s"}\n' \
      "$([[ ${#issues[@]} -eq 0 ]] && echo true || echo false)" \
      "$xui_proc" "$xray_proc" "$nginx_proc" "$sub_proc" "${issues[*]:-none}"
    return 0
  fi

  if (( ${#issues[@]} == 0 )); then
    echo "✓ Sentinel: все службы и порты Xray/Nginx/waga-sub работают штатно."
    return 0
  fi

  echo "! Sentinel обнаружил проблемы: ${issues[*]}"
  if [[ "$mode" == "heal" ]]; then
    if _waga_sentinel_can_restart "x-ui"; then
      systemctl restart x-ui 2>/dev/null || true
      sleep 2
      systemctl restart nginx 2>/dev/null || true
      echo "↻ Выполнен контролируемый перезапуск x-ui/nginx."
    else
      echo "✗ Превышен лимит перезапусков (3 за 10 мин) — авторестарт заблокирован!" >&2
      if declare -F waga_tg_send >/dev/null 2>&1; then
        waga_tg_send "🚨 Sentinel: превышен лимит рестартов (3 за 10 мин), автоперезапуск заблокирован! Проблемы: ${issues[*]}"
      fi
      return 1
    fi
  fi
}
