#!/usr/bin/env bash
set -Eeuo pipefail

# Безопасная проверка совместимости ядра в изолированном /tmp без остановки боевого x-ui
WORK_DIR=$(mktemp -d /tmp/waga-compat-XXXXXX)
trap 'rm -rf "$WORK_DIR"' EXIT

TEST_PORT=$(( 49152 + (RANDOM % 10000) ))
XRAY_BIN="${1:-/usr/local/x-ui/bin/xray-linux-amd64}"

if [[ ! -x "$XRAY_BIN" ]]; then
  echo '{"ok":false,"error":"xray_binary_not_found"}'
  exit 1
fi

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
