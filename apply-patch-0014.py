#!/usr/bin/env python3
import hashlib
import re
import shutil
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent
WAGA_SH = ROOT / "scripts" / "waga.sh"
INSTALL_SH = ROOT / "scripts" / "waga-install.sh"
RELEASE_YML = ROOT / ".github" / "workflows" / "release.yml"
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

WAGA_INSTALL_CONTENT = """#!/usr/bin/env bash
set -Eeuo pipefail
[[ "${1:-}" == "--source-only" ]] && { return 0 2>/dev/null || exit 0; }

WAGA_REPO="${WAGA_REPO:-lvl853137-bot/3X-UI_Waga}"
WAGA_REF="${WAGA_REF:-main}"
WAGA_RAW_BASE="${WAGA_RAW_BASE:-https://raw.githubusercontent.com/${WAGA_REPO}/${WAGA_REF}}"
WAGA_PINNED_SIGNERS_DEFAULT='waga-release@3x-ui-waga ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIIkTEyhu1783GyWx++i4Fh3/lppN4b7GtAOLEV3JdM1M'

MANDATORY_FILES=(
  "VERSION"
  "scripts/waga.sh"
  "scripts/waga-install.sh"
  "scripts/waga-sub.py"
  "tools/backup_crypto.py"
  "tools/core-compat.sh"
  "data/domains.json"
  "data/routing.json"
)

log() { printf '[waga-install] %s\\n' "$*"; }
die() { printf '[waga-install] ERROR: %s\\n' "$*" >&2; exit 1; }

waga_install_verify_stage() {
  local stage_dir="$1"
  local sums_file="${stage_dir}/SHA256SUMS"
  local sig_file="${stage_dir}/SHA256SUMS.sig"

  [[ -s "$sums_file" && -s "$sig_file" ]] || die "Отсутствуют SHA256SUMS или SHA256SUMS.sig — установка запрещена."
  command -v ssh-keygen >/dev/null 2>&1 || die "Требуется ssh-keygen (OpenSSH) для проверки подписи Ed25519."
  command -v sha256sum >/dev/null 2>&1 || die "Требуется sha256sum."

  local signers_tmp
  signers_tmp=$(mktemp /tmp/waga_install_signers.XXXXXX)
  if [[ -f /etc/waga/allowed_signers ]]; then
    cp -f /etc/waga/allowed_signers "$signers_tmp"
  else
    printf '%s\\n' "${WAGA_PINNED_SIGNERS:-$WAGA_PINNED_SIGNERS_DEFAULT}" >"$signers_tmp"
  fi
  chmod 600 "$signers_tmp"

  local signer_id="${WAGA_SIGNER_IDENTITY:-waga-release@3x-ui-waga}"
  if ! ssh-keygen -Y verify -f "$signers_tmp" -I "$signer_id" -n "waga-release" -s "$sig_file" <"$sums_file" >/dev/null 2>&1; then
    rm -f "$signers_tmp"
    die "Цифровая подпись Ed25519 SHA256SUMS.sig не прошла проверку!"
  fi
  rm -f "$signers_tmp"

  local rel
  for rel in "${MANDATORY_FILES[@]}"; do
    [[ -f "${stage_dir}/${rel}" ]] || die "Отсутствует обязательный файл релиза: ${rel}"
    grep -Eq "^[0-9a-f]{64}[[:space:]]+${rel}$" "$sums_file" || die "Файл ${rel} не зафиксирован в SHA256SUMS."
  done

  (cd "$stage_dir" && sha256sum -c "$sums_file" >/dev/null 2>&1) || die "Контрольная сумма SHA-256 не совпадает с SHA256SUMS!"
}

waga_install_init_security() {
  install -d -m 700 /etc/waga /var/backups/waga /var/lib/waga
  install -d -m 755 /usr/local/share/waga /usr/local/share/waga/tools

  if [[ ! -s /etc/waga/backup.key ]]; then
    (
      umask 077
      if command -v openssl >/dev/null 2>&1; then
        openssl rand -base64 32 >/etc/waga/backup.key
      else
        python3 -c 'import secrets; print(secrets.token_urlsafe(32))' >/etc/waga/backup.key
      fi
    )
    chown root:root /etc/waga/backup.key
    chmod 600 /etc/waga/backup.key
    log "Создан ключ шифрования резервных копий /etc/waga/backup.key (0600)."
  fi

  if [[ ! -f /etc/waga/allowed_signers ]]; then
    printf '%s\\n' "$WAGA_PINNED_SIGNERS_DEFAULT" >/etc/waga/allowed_signers
    chown root:root /etc/waga/allowed_signers
    chmod 644 /etc/waga/allowed_signers
  fi
}

waga_install_deploy_from_dir() {
  local src_dir="$1"
  waga_install_verify_stage "$src_dir"
  waga_install_init_security

  install -m 755 "${src_dir}/scripts/waga.sh" /usr/local/bin/waga
  install -m 755 "${src_dir}/scripts/waga-install.sh" /usr/local/bin/waga-install
  install -m 755 "${src_dir}/scripts/waga-sub.py" /usr/local/bin/waga-sub.py
  install -m 755 "${src_dir}/tools/backup_crypto.py" /usr/local/share/waga/tools/backup_crypto.py
  install -m 755 "${src_dir}/tools/core-compat.sh" /usr/local/share/waga/tools/core-compat.sh
  install -m 644 "${src_dir}/data/domains.json" /usr/local/share/waga/domains.json
  install -m 644 "${src_dir}/data/routing.json" /usr/local/share/waga/routing.json

  local ver
  ver=$(tr -d ' \\t\\r\\n' <"${src_dir}/VERSION")
  log "WAGA v${ver} успешно установлен и верифицирован (Ed25519 + SHA256SUMS)."
}

main() {
  if [[ "${1:-}" == "--help" || "${1:-}" == "-h" ]]; then
    cat <<'HELP'
Использование: waga-install.sh [--local-dir <dir>]
  Без аргументов скачивает подписанный релиз WAGA, проверяет Ed25519 и SHA256SUMS
  и устанавливает компоненты в /usr/local/bin и /usr/local/share/waga.
HELP
    return 0
  fi

  [[ ${EUID:-$(id -u)} -eq 0 ]] || die "Запустите установщик от имени root."

  if [[ "${1:-}" == "--local-dir" ]]; then
    [[ -n "${2:-}" && -d "${2:-}" ]] || die "Укажите существующий каталог после --local-dir"
    waga_install_deploy_from_dir "$2"
    return 0
  fi

  local stage_dir
  stage_dir=$(mktemp -d /tmp/waga-install.XXXXXX)
  trap 'rm -rf "$stage_dir"' EXIT

  mkdir -p "${stage_dir}/scripts" "${stage_dir}/tools" "${stage_dir}/data"
  curl -fsSL --retry 3 --connect-timeout 10 --max-time 30 "${WAGA_RAW_BASE}/SHA256SUMS" -o "${stage_dir}/SHA256SUMS"
  curl -fsSL --retry 3 --connect-timeout 10 --max-time 30 "${WAGA_RAW_BASE}/SHA256SUMS.sig" -o "${stage_dir}/SHA256SUMS.sig"

  local rel
  for rel in "${MANDATORY_FILES[@]}"; do
    curl -fsSL --retry 3 --connect-timeout 10 --max-time 30 "${WAGA_RAW_BASE}/${rel}" -o "${stage_dir}/${rel}"
  done

  waga_install_deploy_from_dir "$stage_dir"
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  main "$@"
fi
"""

RELEASE_YML_CONTENT = """name: Release & Sign

on:
  push:
    tags:
      - 'v*'

permissions:
  contents: write

jobs:
  build-and-release:
    runs-on: ubuntu-latest
    steps:
      - name: Checkout repository
        uses: actions/checkout@v4

      - name: Set up Python
        uses: actions/setup-python@v5
        with:
          python-version: '3.12'

      - name: Build single-file CLI & run test suite
        run: |
          bash tools/build-waga.sh
          find scripts tools -name '*.sh' -exec bash -n {} +
          pip install -q pytest cryptography pyyaml
          PYTHONDONTWRITEBYTECODE=1 pytest -q tests/

      - name: Generate SHA256SUMS
        run: |
          rm -f SHA256SUMS SHA256SUMS.sig
          {
            for f in VERSION scripts/waga.sh scripts/waga-install.sh scripts/waga-sub.py tools/backup_crypto.py tools/core-compat.sh data/domains.json data/routing.json; do
              sha256sum "$f"
            done
          } | LC_ALL=C sort -k2,2 > SHA256SUMS
          cat SHA256SUMS

      - name: Sign SHA256SUMS with OpenSSH Ed25519 (ssh-keygen -Y sign)
        env:
          WAGA_SIGNING_KEY: ${{ secrets.WAGA_SIGNING_KEY }}
        run: |
          printf '%s\\n' "$WAGA_SIGNING_KEY" | tr -d '\\r' > /tmp/waga_sign_ed25519
          chmod 600 /tmp/waga_sign_ed25519
          ssh-keygen -Y sign -f /tmp/waga_sign_ed25519 -n waga-release SHA256SUMS
          rm -f /tmp/waga_sign_ed25519

      - name: Publish GitHub Release
        uses: softprops/action-gh-release@v2
        with:
          generate_release_notes: true
          files: |
            SHA256SUMS
            SHA256SUMS.sig
            VERSION
            scripts/waga.sh
            scripts/waga-install.sh
            scripts/waga-sub.py
            tools/backup_crypto.py
            tools/core-compat.sh
            data/domains.json
            data/routing.json
"""

BACKUP_HELPERS_AND_TG = """_waga_find_backup_crypto() {
  local p
  for p in /usr/local/share/waga/tools/backup_crypto.py "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." 2>/dev/null && pwd)/tools/backup_crypto.py"; do
    [[ -f "$p" ]] && { echo "$p"; return 0; }
  done
  return 1
}

_waga_ensure_backup_key() {
  local key_file="/etc/waga/backup.key"
  install -d -m 700 /etc/waga
  if [[ ! -s "$key_file" ]]; then
    (
      umask 077
      if command -v openssl >/dev/null 2>&1; then
        openssl rand -base64 32 >"$key_file"
      else
        python3 -c 'import secrets; print(secrets.token_urlsafe(32))' >"$key_file"
      fi
    )
    chown root:root "$key_file" 2>/dev/null || true
    chmod 600 "$key_file"
  fi
  echo "$key_file"
}

_waga_create_encrypted_backup_archive() {
  local out_dir="${1:-/var/backups/waga}"
  install -d -m 700 "$out_dir"
  local key_file crypto_py
  key_file=$(_waga_ensure_backup_key)
  crypto_py=$(_waga_find_backup_crypto) || {
    echo "ERROR: Не найден tools/backup_crypto.py для AES-256-GCM шифрования." >&2
    return 1
  }

  local tmp stamp host raw_tar out_gcm
  tmp=$(mktemp -d)
  stamp=$(date +%Y%m%d-%H%M%S)
  host=$(hostname -s 2>/dev/null || echo "waga-node")
  raw_tar="${tmp}/payload.tar.gz"
  out_gcm="${out_dir}/waga-backup-${host}-${stamp}.tar.gz.gcm"

  mkdir -p "${tmp}/snap/etc/x-ui"
  if [[ -f /etc/x-ui/x-ui.db ]]; then
    if command -v sqlite3 >/dev/null 2>&1; then
      sqlite3 /etc/x-ui/x-ui.db ".backup '${tmp}/snap/etc/x-ui/x-ui.db'"
    else
      cp -a /etc/x-ui/x-ui.db "${tmp}/snap/etc/x-ui/x-ui.db"
    fi
  fi
  [[ -d /etc/waga ]] && { mkdir -p "${tmp}/snap/etc"; cp -a /etc/waga "${tmp}/snap/etc/"; }
  [[ -d /etc/waga-sub ]] && { mkdir -p "${tmp}/snap/etc"; cp -a /etc/waga-sub "${tmp}/snap/etc/"; }
  [[ -f /root/waga.txt ]] && { mkdir -p "${tmp}/snap/root"; cp -a /root/waga.txt "${tmp}/snap/root/"; }

  tar -czf "$raw_tar" -C "${tmp}/snap" .
  (
    umask 077
    python3 "$crypto_py" encrypt -i "$raw_tar" -o "$out_gcm" -k "$key_file"
  )
  python3 "$crypto_py" verify -i "$out_gcm" -k "$key_file"
  chmod 600 "$out_gcm"
  rm -rf "$tmp"
  echo "$out_gcm"
}

sec_tg_backup() { # on <bot_token> <chat_id> | now | verify [file] | off
  local cmd="${1:-now}"
  local cfg="/etc/waga/tg-backup.env"
  local bin="/usr/local/bin/waga-tg-backup.sh"
  local svc="/etc/systemd/system/waga-tg-backup.service"
  local tmr="/etc/systemd/system/waga-tg-backup.timer"
  case "$cmd" in
    on)
      local tok="${2:-}" chat="${3:-}"
      [[ "$tok" =~ ^[0-9]+:[A-Za-z0-9_-]{30,}$ ]] || die "Укажите корректный Telegram Bot Token."
      [[ "$chat" =~ ^-?[0-9]+$ ]] || die "Укажите числовой Chat ID."
      local key_file
      key_file=$(_waga_ensure_backup_key)
      install -d -m 700 /etc/waga
      cat >"$cfg" <<EOF
TG_BOT_TOKEN="$tok"
TG_CHAT_ID="$chat"
BACKUP_KEY_FILE="$key_file"
EOF
      chmod 600 "$cfg"
      cat >"$bin" <<'SCRIPT'
#!/usr/bin/env bash
set -euo pipefail
CFG="/etc/waga/tg-backup.env"
[[ -f "$CFG" ]] || exit 0
eval "$(python3 - "$CFG" <<'PY'
import re, shlex, sys
ALLOWED = {
    "TG_BOT_TOKEN": r"[0-9]+:[A-Za-z0-9_-]{30,}",
    "TG_CHAT_ID": r"-?[0-9]+",
    "BACKUP_KEY_FILE": r"/[A-Za-z0-9_./-]+",
}
for line in open(sys.argv[1], encoding="utf-8"):
    line = line.strip()
    if not line or line.startswith("#"): continue
    k, sep, v = line.partition("=")
    val = shlex.split(v, posix=True)[0]
    if k in ALLOWED and re.fullmatch(ALLOWED[k], val):
        print(f"{k}={shlex.quote(val)}")
PY
)"
KEY_FILE="${BACKUP_KEY_FILE:-/etc/waga/backup.key}"
[[ -s "$KEY_FILE" ]] || exit 1
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
stamp=$(date +%Y%m%d-%H%M)
host=$(hostname -s)
arc="$tmp/waga-backup-${host}-${stamp}.tar.gz.gcm"
mkdir -p "$tmp/snap/etc/x-ui"
if [[ -f /etc/x-ui/x-ui.db ]]; then
  if command -v sqlite3 >/dev/null 2>&1; then
    sqlite3 /etc/x-ui/x-ui.db ".backup '$tmp/snap/etc/x-ui/x-ui.db'"
  else
    cp -a /etc/x-ui/x-ui.db "$tmp/snap/etc/x-ui/x-ui.db"
  fi
fi
[[ -d /etc/waga ]] && cp -a /etc/waga "$tmp/snap/etc/"
[[ -d /etc/waga-sub ]] && cp -a /etc/waga-sub "$tmp/snap/etc/"
tar -czf "$tmp/payload.tar.gz" -C "$tmp/snap" .
python3 /usr/local/share/waga/tools/backup_crypto.py encrypt -i "$tmp/payload.tar.gz" -o "$arc" -k "$KEY_FILE"
python3 /usr/local/share/waga/tools/backup_crypto.py verify -i "$arc" -k "$KEY_FILE"
curl -fsS -F "chat_id=$TG_CHAT_ID" \
  -F "caption=🔐 WAGA AES-256-GCM Backup (${host}) · ${stamp}" \
  -F "document=@$arc" \
  "https://api.telegram.org/bot${TG_BOT_TOKEN}/sendDocument" >/dev/null
SCRIPT
      chmod 755 "$bin"
      cat >"$svc" <<EOF
[Unit]
Description=WAGA Encrypted Telegram Backup (AES-256-GCM)

[Service]
Type=oneshot
ExecStart=$bin
EOF
      cat >"$tmr" <<EOF
[Unit]
Description=Daily WAGA Backup to Telegram

[Timer]
OnCalendar=*-*-* 04:00:00
RandomizedDelaySec=900
Persistent=true

[Install]
WantedBy=timers.target
EOF
      systemctl daemon-reload
      systemctl enable --now waga-tg-backup.timer
      say "Ежедневный зашифрованный бэкап (AES-256-GCM) в Telegram настроен (04:00)."
      say "Ключ шифрования сохранён в $key_file (сделайте его резервную копию!)."
      ;;
    now)
      [[ -x "$bin" ]] || die "Сначала настройте: waga sec tg-backup on <BOT_TOKEN> <CHAT_ID>"
      "$bin" && say "Зашифрованная резервная копия (AES-256-GCM) отправлена в Telegram."
      ;;
    verify)
      _waga_tg_backup_verify "${2:-}"
      ;;
    off)
      systemctl disable --now waga-tg-backup.timer 2>/dev/null || true
      rm -f "$svc" "$tmr" "$bin"
      systemctl daemon-reload
      say "Автобэкап в Telegram отключён."
      ;;
  esac
}"""

UNIFIED_VERIFY_RELEASE_ARCHIVE = """_waga_verify_release_archive() {
  local sums_file="$1" sig_file="$2" target_dir="${3:-.}"
  [[ -s "$sums_file" && -s "$sig_file" ]] || {
    echo "ERROR: Отсутствуют SHA256SUMS или SHA256SUMS.sig" >&2
    return 1
  }
  if declare -F waga_verify_release_bundle >/dev/null 2>&1; then
    waga_verify_release_bundle "$target_dir" "${WAGA_VERSION:-}" 0
    return $?
  fi
  command -v ssh-keygen >/dev/null 2>&1 || { echo "ERROR: Требуется ssh-keygen для проверки Ed25519." >&2; return 1; }
  local tmp_pub
  tmp_pub=$(mktemp)
  if [[ -f /etc/waga/allowed_signers ]]; then
    cp -f /etc/waga/allowed_signers "$tmp_pub"
  else
    printf '%s\\n' "${WAGA_PINNED_SIGNERS:-$WAGA_PINNED_SIGNERS_DEFAULT}" >"$tmp_pub"
  fi
  chmod 600 "$tmp_pub"
  local signer_id="${WAGA_SIGNER_IDENTITY:-waga-release@3x-ui-waga}"
  if ! ssh-keygen -Y verify -f "$tmp_pub" -I "$signer_id" -n "waga-release" -s "$sig_file" <"$sums_file" >/dev/null 2>&1; then
    rm -f "$tmp_pub"
    echo "ERROR: Проверка Ed25519-подписи SHA256SUMS.sig не пройдена!" >&2
    return 1
  fi
  rm -f "$tmp_pub"
  (cd "$target_dir" && sha256sum -c --ignore-missing "$sums_file")
}"""


def backup_files(stamp: str) -> None:
    bdir = ROOT / ".waga-backups" / f"patch0014-{stamp}"
    bdir.mkdir(parents=True, exist_ok=True)
    for f in (WAGA_SH, INSTALL_SH, RELEASE_YML, SHA256_FILE, TEST_SEC):
        if f.exists():
            shutil.copy2(f, bdir / f.name)


def patch_waga_sh() -> None:
    text = WAGA_SH.read_text(encoding="utf-8").replace("\r\n", "\n")

    # 1. Унифицируем пространство имён подписи OpenSSH Ed25519 в старом загрузчике
    text = text.replace('WAGA_SIG_NS="file"', 'WAGA_SIG_NS="waga-release"')

    # 2. Заменяем legacy sec_tg_backup (aes-256-cbc) на AES-256-GCM + SQLite .backup
    tg_re = re.compile(r"^sec_tg_backup\(\)\s*\{.*?^\s*esac\s*\n\}\n", re.DOTALL | re.MULTILINE)
    text, count_tg = tg_re.subn(BACKUP_HELPERS_AND_TG + "\n", text, count=1)
    if count_tg == 0:
        raise RuntimeError("Не удалось найти sec_tg_backup() в scripts/waga.sh")

    # 3. Заменяем legacy _waga_verify_release_archive (signify + dummy keys) на единую Ed25519-верификацию
    ver_re = re.compile(
        r"^WAGA_DEFAULT_SIGNERS=\(.*?\n_waga_verify_release_archive\(\)\s*\{.*?^\}\n",
        re.DOTALL | re.MULTILINE,
    )
    text, count_ver = ver_re.subn(UNIFIED_VERIFY_RELEASE_ARCHIVE + "\n", text, count=1)
    if count_ver == 0:
        ver_only_re = re.compile(r"^_waga_verify_release_archive\(\)\s*\{.*?^\}\n", re.DOTALL | re.MULTILINE)
        text, count_ver = ver_only_re.subn(UNIFIED_VERIFY_RELEASE_ARCHIVE + "\n", text, count=1)
    if count_ver == 0:
        raise RuntimeError("Не удалось найти _waga_verify_release_archive() в scripts/waga.sh")

    # 4. Оборачиваем cmd_backup() в AES-256-GCM + SQLite .backup (с сохранением _waga_legacy_cmd_backup)
    if "_waga_legacy_cmd_backup()" not in text:
        cmd_bak_re = re.compile(r"^cmd_backup\(\)\s*\{", re.MULTILINE)
        replacement_cmd_backup = """cmd_backup() {
  if _waga_find_backup_crypto >/dev/null 2>&1; then
    local arc
    arc=$(_waga_create_encrypted_backup_archive "/var/backups/waga") || return 1
    say "Зашифрованная резервная копия (AES-256-GCM + SQLite snapshot) создана: ${arc}"
    say "Ключ расшифровки: /etc/waga/backup.key (права 0600, храните в надёжном месте)."
    return 0
  fi
  _waga_legacy_cmd_backup "$@"
}

_waga_legacy_cmd_backup() {"""
        text, count_cb = cmd_bak_re.subn(replacement_cmd_backup, text, count=1)
        if count_cb == 0:
            raise RuntimeError("Не удалось найти cmd_backup() в scripts/waga.sh")

    WAGA_SH.write_text(text, encoding="utf-8", newline="\n")
    print(f"[PATCHED] {WAGA_SH} (AES-256-GCM backups + unified OpenSSH Ed25519)")


def write_install_and_release() -> None:
    INSTALL_SH.write_text(WAGA_INSTALL_CONTENT.replace("\r\n", "\n"), encoding="utf-8", newline="\n")
    print(f"[CREATED] {INSTALL_SH}")

    RELEASE_YML.parent.mkdir(parents=True, exist_ok=True)
    RELEASE_YML.write_text(RELEASE_YML_CONTENT.replace("\r\n", "\n"), encoding="utf-8", newline="\n")
    print(f"[PATCHED] {RELEASE_YML}")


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


def update_security_tests() -> None:
    text = TEST_SEC.read_text(encoding="utf-8").replace("\r\n", "\n")
    if "def test_patch0014_supply_chain_and_gcm_backup" not in text:
        extra = """

def test_patch0014_supply_chain_and_gcm_backup():
    install_sh = ROOT / "scripts" / "waga-install.sh"
    waga_sh = ROOT / "scripts" / "waga.sh"
    release_yml = ROOT / ".github" / "workflows" / "release.yml"
    sums_file = ROOT / "SHA256SUMS"

    assert install_sh.exists(), "scripts/waga-install.sh must exist"
    install_txt = install_sh.read_text(encoding="utf-8")
    assert "--source-only" in install_txt
    assert "ssh-keygen -Y verify" in install_txt
    assert "waga-release" in install_txt

    waga_txt = waga_sh.read_text(encoding="utf-8")
    assert "aes-256-cbc" not in waga_txt, "Legacy AES-256-CBC must be completely removed"
    assert "RWQ3bWFnYS" not in waga_txt, "Dummy signify placeholder keys must be removed"
    assert "backup_crypto.py" in waga_txt
    assert ".backup '" in waga_txt

    rel_txt = release_yml.read_text(encoding="utf-8")
    assert "-n waga-release" in rel_txt
    assert "scripts/waga-install.sh" in rel_txt

    sums_txt = sums_file.read_text(encoding="utf-8")
    for req in (
        "VERSION",
        "scripts/waga.sh",
        "scripts/waga-install.sh",
        "scripts/waga-sub.py",
        "tools/backup_crypto.py",
        "tools/core-compat.sh",
        "data/domains.json",
        "data/routing.json",
    ):
        assert req in sums_txt, f"{req} missing from SHA256SUMS"
"""
        text = text.rstrip() + extra + "\n"
        TEST_SEC.write_text(text, encoding="utf-8", newline="\n")
        print(f"[UPDATED] {TEST_SEC}")


def find_bash() -> str | None:
    for candidate in (
        shutil.which("bash"),
        r"C:\Program Files\Git\bin\bash.exe",
        r"C:\Program Files\Git\usr\bin\bash.exe",
    ):
        if candidate and Path(candidate).exists() and "system32" not in candidate.lower():
            return candidate
    return None


def main() -> int:
    stamp = time.strftime("%Y%m%d-%H%M%S")
    backup_files(stamp)

    patch_waga_sh()
    write_install_and_release()
    regenerate_sha256sums()
    update_security_tests()

    bash_exe = find_bash()
    if bash_exe:
        subprocess.run([bash_exe, "-n", "scripts/waga.sh"], cwd=str(ROOT), check=True)
        subprocess.run([bash_exe, "-n", "scripts/waga-install.sh"], cwd=str(ROOT), check=True)
        print(f"[OK] bash -n passed for waga.sh and waga-install.sh")

    subprocess.run([sys.executable, "-m", "pytest", "-v", "tests/"], cwd=str(ROOT), check=True)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())