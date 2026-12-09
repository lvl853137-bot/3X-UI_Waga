#!/usr/bin/env python3
import hashlib
import shutil
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent
SENTINEL_SH = ROOT / "scripts" / "lib" / "sentinel.sh"
WAGA_SH = ROOT / "scripts" / "waga.sh"
BUILD_SH = ROOT / "tools" / "build-waga.sh"
CI_YML = ROOT / ".github" / "workflows" / "ci.yml"
SHA256_FILE = ROOT / "SHA256SUMS"
TEST_SEC = ROOT / "tests" / "test_security.py"

MANDATORY_FILES = [
    "VERSION",
    "scripts/waga.sh",
    "scripts/waga-install.sh",
    "scripts/waga-sub.py",
    "tools/backup_crypto.py",
    "tools/core-compat.sh",
    "data/domains.json",
    "data/routing.json",
]

SENTINEL_CONTENT = """# ==============================================================================
# WAGA Module: 4-Level Sentinel Health Engine & Anti-Loop Self-Healing (v1.6.1)
# ==============================================================================

WAGA_SENTINEL_STATE_DIR="${WAGA_SENTINEL_STATE_DIR:-/var/lib/waga/sentinel}"
WAGA_SUB_NODES_CONF="${WAGA_SUB_NODES_CONF:-/etc/waga/sub-nodes.conf}"
WAGA_SENTINEL_MAX_RESTARTS="${WAGA_SENTINEL_MAX_RESTARTS:-3}"
WAGA_SENTINEL_WINDOW_SEC="${WAGA_SENTINEL_WINDOW_SEC:-600}"

_waga_sentinel_check_port() {
  local port="$1" proto="${2:-tcp}"
  if [[ "$proto" == "udp" ]]; then
    ss -H -uln 2>/dev/null | awk '{print $4}' | grep -qE "(:|\\])${port}$"
  else
    ss -H -tln 2>/dev/null | awk '{print $4}' | grep -qE "(:|\\])${port}$"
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
  while IFS='|' read -r host port label; do
    [[ -z "$host" || "$host" == \\#* ]] && continue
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

  # --- Level 2: Local Socket & Loopback Port Probes ---
  if (( xray_proc == 1 )); then
    local listen_ports
    listen_ports=$(ss -H -tlnp 2>/dev/null | grep -i xray | awk '{print $4}' | sed -E 's/.*:([0-9]+)$/\1/' | sort -u)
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
    printf '{"ok":%s,"L1_procs":%d,"L2_ports":%d,"L3_external":%d,"L4_integrity":%d,"xui":%d,"xray":%d,"nginx":%d,"waga_sub":%d,"issues":"%s"}\n' \
      "$([[ ${#issues[@]} -eq 0 ]] && echo true || echo false)" \
      "$l1_ok" "$l2_ok" "$l3_ok" "$l4_ok" \
      "$xui_proc" "$xray_proc" "$nginx_proc" "$sub_proc" \
      "${issues[*]:-none}"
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
"""

CI_YML_CONTENT = """name: CI

on:
  push:
    branches: [ main ]
  pull_request:
    branches: [ main ]

jobs:
  lint-and-test:
    runs-on: ubuntu-24.04
    steps:
      - name: Checkout repository
        uses: actions/checkout@v4

      - name: Install dependencies
        run: |
          sudo apt-get update -qq
          sudo apt-get install -y -qq shellcheck bats openssl sqlite3 python3-pytest python3-cryptography python3-yaml

      - name: Verify bundle synchronization & SHA256SUMS
        run: |
          bash tools/build-waga.sh
          git diff --exit-code scripts/waga.sh
          sha256sum -c SHA256SUMS

      - name: Run ShellCheck
        run: |
          find scripts tools -maxdepth 2 -name '*.sh' 2>/dev/null | xargs -r shellcheck -S warning -e SC1090,SC2034,SC2211

      - name: Check Python syntax
        run: |
          python3 -m compileall -q scripts/ tools/ tests/

      - name: Run Pytest security & crypto tests
        run: |
          pytest -q tests/

      - name: Run Bats unit tests
        run: |
          bats tests/

      - name: Smoke test TUI render (60, 80, 100 cols + ASCII/NO_COLOR)
        run: |
          for cols in 60 80 100; do
            NO_COLOR=1 WAGA_ASCII=1 WAGA_BANNER=0 COLUMNS="$cols" bash -ec '
              source scripts/waga.sh --source-only
              _waga_render_main_menu 0 >/dev/null
            '
          done
"""


def find_bash() -> str | None:
    for candidate in (
        shutil.which("bash"),
        r"C:\Program Files\Git\bin\bash.exe",
        r"C:\Program Files\Git\usr\bin\bash.exe",
    ):
        if candidate and Path(candidate).exists() and "system32" not in candidate.lower():
            return candidate
    return None


def backup_files(stamp: str) -> None:
    bdir = ROOT / ".waga-backups" / f"patch0015-{stamp}"
    bdir.mkdir(parents=True, exist_ok=True)
    for f in (SENTINEL_SH, WAGA_SH, CI_YML, SHA256_FILE, TEST_SEC):
        if f.exists():
            shutil.copy2(f, bdir / f.name)


def update_files() -> None:
    SENTINEL_SH.write_text(SENTINEL_CONTENT.replace("\r\n", "\n"), encoding="utf-8", newline="\n")
    print(f"[PATCHED] {SENTINEL_SH} (4-Level Sentinel + Per-Unit Anti-Loop)")

    CI_YML.parent.mkdir(parents=True, exist_ok=True)
    CI_YML.write_text(CI_YML_CONTENT.replace("\r\n", "\n"), encoding="utf-8", newline="\n")
    print(f"[PATCHED] {CI_YML}")


def rebuild_waga(bash_exe: str | None) -> None:
    if not bash_exe:
        raise RuntimeError("Git Bash не найден для сборки scripts/waga.sh")
    subprocess.run([bash_exe, "tools/build-waga.sh"], cwd=str(ROOT), check=True)
    for sh_rel in ("scripts/lib/sentinel.sh", "scripts/waga.sh", "scripts/waga-install.sh"):
        subprocess.run([bash_exe, "-n", sh_rel], cwd=str(ROOT), check=True)
    print("[OK] Rebuilt scripts/waga.sh and verified bash -n")


def regenerate_sha256sums() -> None:
    lines = []
    for rel in sorted(MANDATORY_FILES):
        fpath = ROOT / rel
        if not fpath.exists():
            raise FileNotFoundError(f"Mandatory file missing: {fpath}")
        digest = hashlib.sha256(fpath.read_bytes()).hexdigest()
        lines.append(f"{digest}  {rel}")
    SHA256_FILE.write_text("\n".join(lines) + "\n", encoding="utf-8", newline="\n")
    print(f"[UPDATED] {SHA256_FILE} ({len(lines)} mandatory artifacts)")


def update_tests() -> None:
    text = TEST_SEC.read_text(encoding="utf-8").replace("\r\n", "\n")
    if "def test_patch0015_sentinel_antiloop_and_hashes" not in text:
        extra = """

def test_patch0015_sentinel_antiloop_and_hashes(tmp_path):
    import hashlib
    from pathlib import Path
    import shutil
    import subprocess

    # 1. Verify every SHA256SUMS entry matches actual file bytes
    sums_lines = [
        line.strip()
        for line in (ROOT / "SHA256SUMS").read_text(encoding="utf-8").splitlines()
        if line.strip()
    ]
    assert len(sums_lines) == 8
    for line in sums_lines:
        expected_hash, rel_path = line.split("  ", 1)
        actual_hash = hashlib.sha256((ROOT / rel_path).read_bytes()).hexdigest()
        assert actual_hash == expected_hash, f"Hash mismatch for {rel_path}"

    # 2. Verify Sentinel 4-level engine is bundled into scripts/waga.sh
    waga_txt = (ROOT / "scripts" / "waga.sh").read_text(encoding="utf-8")
    assert "4-Level Sentinel Health Engine" in waga_txt
    assert "_waga_sentinel_check_integrity" in waga_txt
    assert "_waga_sentinel_heal_unit" in waga_txt

    # 3. Verify CI enforces SHA256SUMS & build-waga.sh sync
    ci_txt = (ROOT / ".github" / "workflows" / "ci.yml").read_text(encoding="utf-8")
    assert "sha256sum -c SHA256SUMS" in ci_txt
    assert "git diff --exit-code scripts/waga.sh" in ci_txt

    # 4. Run live Bash test of _waga_sentinel_can_restart anti-loop rate limiter
    bash_exe = None
    for cand in (
        shutil.which("bash"),
        r"C:\\Program Files\\Git\\bin\\bash.exe",
        r"C:\\Program Files\\Git\\usr\\bin\\bash.exe",
    ):
        if cand and Path(cand).exists() and "system32" not in cand.lower():
            bash_exe = cand
            break
    if bash_exe:
        state_dir = tmp_path / "sentinel_state"
        sentinel_posix = (ROOT / "scripts" / "lib" / "sentinel.sh").as_posix()
        state_posix = state_dir.as_posix()
        script = f'''
        set -euo pipefail
        export WAGA_SENTINEL_STATE_DIR="{state_posix}"
        export WAGA_SENTINEL_MAX_RESTARTS=3
        export WAGA_SENTINEL_WINDOW_SEC=600
        source "{sentinel_posix}"
        _waga_sentinel_can_restart "x-ui"
        _waga_sentinel_can_restart "x-ui"
        _waga_sentinel_can_restart "x-ui"
        if _waga_sentinel_can_restart "x-ui"; then
          echo "UNEXPECTED_ALLOW_4TH"
          exit 1
        fi
        # Different unit bucket must remain independent
        _waga_sentinel_can_restart "nginx"
        echo "ANTILOOP_OK"
        '''
        res = subprocess.run([bash_exe, "-c", script], capture_output=True, text=True, check=True)
        assert "ANTILOOP_OK" in res.stdout
"""
        text = text.rstrip() + extra + "\n"
        TEST_SEC.write_text(text, encoding="utf-8", newline="\n")
        print(f"[UPDATED] {TEST_SEC}")


def main() -> int:
    stamp = time.strftime("%Y%m%d-%H%M%S")
    backup_files(stamp)

    bash_exe = find_bash()
    update_files()
    rebuild_waga(bash_exe)
    regenerate_sha256sums()
    update_tests()

    subprocess.run([sys.executable, "-m", "pytest", "-v", "tests/"], cwd=str(ROOT), check=True)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())