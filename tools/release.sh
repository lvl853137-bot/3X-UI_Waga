#!/usr/bin/env bash
set -euo pipefail
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
KEY_PATH="${WAGA_SIGNING_KEY_FILE:-$HOME/.ssh/waga_release_ed25519}"
cd "$ROOT_DIR"
python3 -m pytest -q tests/
awk '{print $2}' SHA256SUMS | sed 's/^\*//' | xargs sha256sum > SHA256SUMS.tmp
mv SHA256SUMS.tmp SHA256SUMS
rm -f SHA256SUMS.sig
ssh-keygen -Y sign -f "$KEY_PATH" -n waga-release SHA256SUMS
echo "[OK] SHA256SUMS и SHA256SUMS.sig обновлены и подписаны"
