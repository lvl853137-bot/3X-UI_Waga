#!/usr/bin/env bash
WAGA_RELEASE_LEGACY_PUBKEY="AAAAC3NzaC1lZDI1NTE5AAAAIIkTEyhu1783GyWx++i4Fh3/lppN4b7GtAOLEV3JdM1M"
set -Eeuo pipefail
[[ "${1:-}" == "--source-only" ]] && { return 0 2>/dev/null || exit 0; }

WAGA_REPO="${WAGA_REPO:-lvl853137-bot/3X-UI_Waga}"
WAGA_RELEASE_TAG="${WAGA_RELEASE_TAG:-latest}"
if [[ -z "${WAGA_RAW_BASE:-}" ]]; then
  if [[ "$WAGA_RELEASE_TAG" == "latest" ]]; then
    WAGA_RAW_BASE="https://github.com/${WAGA_REPO}/releases/latest/download"
  else
    WAGA_RAW_BASE="https://github.com/${WAGA_REPO}/releases/download/${WAGA_RELEASE_TAG}"
  fi
fi
WAGA_PINNED_SIGNERS_DEFAULT='waga-release@3x-ui-waga ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIL6jsWEgFSMHuBif6GO/eYR1b5X3rdw7y5dPh3FQV2CV'

MANDATORY_FILES=(
  "VERSION"
  "scripts/waga.sh"
  "scripts/waga-install.sh"
  "scripts/waga-sub.py"
  "tools/backup_crypto.py"
  "tools/core-compat.sh"
  "tools/waga_bot.py"
  "data/domains.json"
  "data/routing.json"
)

log() { printf '[waga-install] %s\n' "$*"; }
die() { printf '[waga-install] ERROR: %s\n' "$*" >&2; exit 1; }

waga_install_verify_stage() {
  local stage_dir="$1"
  local sums_file="${stage_dir}/SHA256SUMS"
  local sig_file="${stage_dir}/SHA256SUMS.sig"

  [[ -s "$sums_file" && -s "$sig_file" ]] || die "Отсутствуют SHA256SUMS или SHA256SUMS.sig — установка запрещена."
  command -v ssh-keygen >/dev/null 2>&1 || die "Требуется ssh-keygen (OpenSSH) для проверки подписи Ed25519."
  command -v sha256sum >/dev/null 2>&1 || die "Требуется sha256sum."

  local clean_sums signers_tmp
  clean_sums=$(mktemp /tmp/waga_install_sums.XXXXXX)
  signers_tmp=$(mktemp /tmp/waga_install_signers.XXXXXX)
  tr -d '\r' <"$sums_file" >"$clean_sums"

  if [[ -f /etc/waga/allowed_signers ]]; then
    cp -f /etc/waga/allowed_signers "$signers_tmp"
  else
    printf '%s\n' "${WAGA_PINNED_SIGNERS:-$WAGA_PINNED_SIGNERS_DEFAULT}" >"$signers_tmp"
  fi
  chmod 600 "$signers_tmp"

  local signer_id="${WAGA_SIGNER_IDENTITY:-waga-release@3x-ui-waga}"
  if ! ssh-keygen -Y verify -f "$signers_tmp" -I "$signer_id" -n "waga-release" -s "$sig_file" <"$sums_file" >/dev/null 2>&1; then
    rm -f "$signers_tmp" "$clean_sums"
    die "Цифровая подпись Ed25519 SHA256SUMS.sig не прошла проверку!"
  fi
  rm -f "$signers_tmp"

  local rel
  for rel in "${MANDATORY_FILES[@]}"; do
    [[ -f "${stage_dir}/${rel}" ]] || { rm -f "$clean_sums"; die "Отсутствует обязательный файл релиза: ${rel}"; }
    grep -Eq "^[0-9a-f]{64}[[:space:]]+${rel}$" "$clean_sums" || { rm -f "$clean_sums"; die "Файл ${rel} не зафиксирован в SHA256SUMS."; }
  done

  if ! (cd "$stage_dir" && sha256sum -c "$clean_sums" >/dev/null 2>&1); then
    rm -f "$clean_sums"
    die "Контрольная сумма SHA-256 не совпадает с SHA256SUMS!"
  fi
  rm -f "$clean_sums"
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
    printf '%s\n' "$WAGA_PINNED_SIGNERS_DEFAULT" >/etc/waga/allowed_signers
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
  install -m 755 "${src_dir}/tools/waga_bot.py" /usr/local/share/waga/tools/waga_bot.py
  _waga_install_v166_extras "$src_dir"
  ver=$(tr -d ' \t\r\n' <"${src_dir}/VERSION")
  log "WAGA v${ver} успешно установлен и верифицирован (Ed25519 + SHA256SUMS)."
}

main() {
  if [[ "${1:-}" == "--help" || "${1:-}" == "-h" ]]; then
    cat <<'HELP'
Использование: waga-install.sh [--local-dir <dir>]
  Без аргументов скачивает подписанный релиз WAGA из GitHub Releases,
  проверяет Ed25519 и SHA256SUMS и устанавливает компоненты в /usr/local/bin и /usr/local/share/waga.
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

  local rel base_name
  for rel in "${MANDATORY_FILES[@]}"; do
    base_name="$(basename "$rel")"
    if ! curl -fsSL --retry 3 --connect-timeout 10 --max-time 30 "${WAGA_RAW_BASE}/${base_name}" -o "${stage_dir}/${rel}" 2>/dev/null; then
      curl -fsSL --retry 3 --connect-timeout 10 --max-time 30 "${WAGA_RAW_BASE}/${rel}" -o "${stage_dir}/${rel}"
    fi
  done

  waga_install_deploy_from_dir "$stage_dir"
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  main "$@"
fi
# WAGA_INSTALL_V166: подготовка каталога Sentinel dead_nodes.list и установка waga_bot.py
_waga_install_v166_extras() {
  local src_root="${1:-.}"
  install -d -m 0755 /var/lib/waga/sentinel
  if [[ ! -f /var/lib/waga/sentinel/dead_nodes.list ]]; then
    : > /var/lib/waga/sentinel/dead_nodes.list
    chmod 0644 /var/lib/waga/sentinel/dead_nodes.list
  fi
  if [[ -f "${src_root}/tools/waga_bot.py" ]]; then
    install -d -m 0755 /usr/local/share/waga/tools
    install -m 0644 "${src_root}/tools/waga_bot.py" /usr/local/share/waga/tools/waga_bot.py
  fi
}
