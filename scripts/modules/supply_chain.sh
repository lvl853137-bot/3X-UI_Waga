# ==============================================================================
# WAGA Module: Supply Chain Security (OpenSSH Ed25519 + Anti-Downgrade) v1.6.0
# ==============================================================================

# Pinned OpenSSH Ed25519 public key(s) for verifying SHA256SUMS.sig
WAGA_PINNED_SIGNERS_DEFAULT='waga-release@3x-ui-waga ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIIkTEyhu1783GyWx++i4Fh3/lppN4b7GtAOLEV3JdM1M'

WAGA_MANDATORY_RELEASE_FILES=(
  "VERSION"
  "scripts/waga.sh"
  "scripts/waga-install.sh"
  "scripts/waga-sub.py"
  "tools/backup_crypto.py"
  "tools/core-compat.sh"
  "data/domains.json"
  "data/routing.json"
)

waga_version_lt() {
  local v1="${1#v}" v2="${2#v}"
  [[ "$v1" == "$v2" ]] && return 1
  local lowest
  lowest=$(printf '%s\n%s\n' "$v1" "$v2" | sort -V | head -n1)
  [[ "$lowest" == "$v1" ]]
}

waga_check_not_downgrade() {
  local current_ver="${1#v}"
  local target_ver="${2#v}"
  local allow_downgrade="${3:-0}"
  [[ -z "$current_ver" || -z "$target_ver" ]] && return 0
  if waga_version_lt "$target_ver" "$current_ver"; then
    if [[ "$allow_downgrade" == "1" ]]; then
      echo "Внимание: принудительный откат версии ${current_ver} -> ${target_ver}." >&2
      return 0
    fi
    echo "SECURITY ERROR: Откат версии запрещён (${current_ver} -> ${target_ver})." >&2
    return 1
  fi
  return 0
}

waga_prepare_allowed_signers() {
  local out_file="$1"
  if [[ -f /etc/waga/allowed_signers ]]; then
    local owner perms
    owner=$(stat -c '%u:%g' /etc/waga/allowed_signers 2>/dev/null || echo "0:0")
    perms=$(stat -c '%a' /etc/waga/allowed_signers 2>/dev/null || echo "600")
    if [[ "$owner" == "0:0" && ( "$perms" == "600" || "$perms" == "644" ) ]]; then
      cp -f /etc/waga/allowed_signers "$out_file"
      chmod 600 "$out_file"
      return 0
    fi
  fi
  printf '%s\n' "${WAGA_PINNED_SIGNERS:-$WAGA_PINNED_SIGNERS_DEFAULT}" >"$out_file"
  chmod 600 "$out_file"
}

waga_verify_release_bundle() {
  # Args: <staging_dir> [current_version] [allow_downgrade]
  local stage_dir="$1"
  local current_ver="${2:-}"
  local allow_downgrade="${3:-0}"
  [[ -d "$stage_dir" ]] || { echo "SECURITY ERROR: Каталог проверки не найден." >&2; return 1; }
  command -v ssh-keygen >/dev/null 2>&1 || { echo "SECURITY ERROR: Требуется ssh-keygen (OpenSSH) для проверки Ed25519." >&2; return 1; }
  command -v sha256sum >/dev/null 2>&1 || { echo "SECURITY ERROR: Требуется sha256sum." >&2; return 1; }

  local sums_file="${stage_dir}/SHA256SUMS"
  local sig_file="${stage_dir}/SHA256SUMS.sig"
  [[ -s "$sums_file" && -s "$sig_file" ]] || {
    echo "SECURITY ERROR: Отсутствуют SHA256SUMS или SHA256SUMS.sig. Установка неподписанного релиза запрещена." >&2
    return 1
  }

  local signers_tmp
  signers_tmp=$(mktemp /tmp/waga_signers.XXXXXX) || return 1
  waga_prepare_allowed_signers "$signers_tmp"

  local signer_id="${WAGA_SIGNER_IDENTITY:-waga-release@3x-ui-waga}"
  if ! ssh-keygen -Y verify -f "$signers_tmp" -I "$signer_id" -n "waga-release" -s "$sig_file" <"$sums_file" >/dev/null 2>&1; then
    rm -f "$signers_tmp"
    echo "SECURITY ERROR: Цифровая подпись Ed25519 SHA256SUMS.sig не прошла проверку!" >&2
    return 1
  fi
  rm -f "$signers_tmp"

  local rel
  for rel in "${WAGA_MANDATORY_RELEASE_FILES[@]}"; do
    if [[ ! -f "${stage_dir}/${rel}" ]]; then
      echo "SECURITY ERROR: В релизе отсутствует обязательный файл: ${rel}" >&2
      return 1
    fi
    if ! grep -Eq "^[0-9a-f]{64}[[:space:]]+${rel}$" "$sums_file"; then
      echo "SECURITY ERROR: Файл ${rel} не зафиксирован в подписанном SHA256SUMS." >&2
      return 1
    fi
  done

  if ! (cd "$stage_dir" && sha256sum -c "$sums_file" >/dev/null 2>&1); then
    echo "SECURITY ERROR: Контрольная сумма SHA-256 одного из файлов не совпадает с SHA256SUMS!" >&2
    return 1
  fi

  local target_ver
  target_ver=$(tr -d ' \t\r\n' <"${stage_dir}/VERSION")
  waga_check_not_downgrade "$current_ver" "$target_ver" "$allow_downgrade" || return 1

  return 0
}

waga_download_verified_release() {
  # Args: <base_raw_or_release_url> <out_stage_dir> [current_version] [allow_downgrade]
  local base_url="${1%/}"
  local stage_dir="$2"
  local current_ver="${3:-}"
  local allow_downgrade="${4:-0}"

  mkdir -p "${stage_dir}/scripts" "${stage_dir}/tools" "${stage_dir}/data"
  curl -fsSL --retry 3 --connect-timeout 10 --max-time 30 "${base_url}/SHA256SUMS" -o "${stage_dir}/SHA256SUMS" || return 1
  curl -fsSL --retry 3 --connect-timeout 10 --max-time 30 "${base_url}/SHA256SUMS.sig" -o "${stage_dir}/SHA256SUMS.sig" || return 1

  local rel asset_name
  for rel in "${WAGA_MANDATORY_RELEASE_FILES[@]}"; do
    asset_name=$(basename "$rel")
    curl -fsSL --retry 3 --connect-timeout 10 --max-time 30 "${base_url}/${asset_name}" -o "${stage_dir}/${rel}" || return 1
  done

  waga_verify_release_bundle "$stage_dir" "$current_ver" "$allow_downgrade"
}

# Поддержка нескольких публичных ключей Ed25519 для бесшовной плановой ротации
WAGA_PINNED_SIGNERS_LIST="${WAGA_PINNED_SIGNERS:-$WAGA_PINNED_SIGNERS_DEFAULT}"
