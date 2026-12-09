#!/usr/bin/env bash
set -Eeuo pipefail

# Безопасная проверка совместимости ядра в изолированном /tmp без остановки боевого x-ui
WORK_DIR=$(mktemp -d /tmp/waga-compat-XXXXXX)
trap 'rm -rf "$WORK_DIR"' EXIT

XRAY_BIN="${1:-}"
if [[ -z "$XRAY_BIN" ]]; then
  for cand in /usr/local/x-ui/bin/xray-linux-amd64 /usr/local/x-ui/bin/xray-linux-arm64 "$(command -v xray 2>/dev/null || true)"; do
    if [[ -n "$cand" && -x "$cand" ]]; then
      XRAY_BIN="$cand"
      break
    fi
  done
fi

if [[ -z "$XRAY_BIN" || ! -x "$XRAY_BIN" ]]; then
  echo '{"ok":false,"error":"xray_binary_not_found"}'
  exit 1
fi

TEST_PORT=0
for _ in 1 2 3 4 5; do
  cand_port=$(( 49152 + (RANDOM % 10000) ))
  if ! ss -H -tln 2>/dev/null | awk '{print $4}' | grep -qE "(:|\])${cand_port}$"; then
    TEST_PORT=$cand_port
    break
  fi
done
(( TEST_PORT > 0 )) || TEST_PORT=54321

cat >"$WORK_DIR/config.json" <<EOF
{
  "log": {"loglevel": "error"},
  "inbounds": [{
    "listen": "127.0.0.1",
    "port": ${TEST_PORT},
    "protocol": "dokodemo-door",
    "settings": {"address": "127.0.0.1", "port": 80, "network": "tcp"}
  }],
  "outbounds": [{"protocol": "freedom"}]
}
EOF

"$XRAY_BIN" run -test -config "$WORK_DIR/config.json" >/dev/null 2>&1
XRAY_VER=$("$XRAY_BIN" version | head -n1 | awk '{print $2}')
echo "{\"ok\":true,\"isolated\":true,\"port\":${TEST_PORT},\"xray\":\"${XRAY_VER}\"}"
