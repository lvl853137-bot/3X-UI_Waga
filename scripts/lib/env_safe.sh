#!/usr/bin/env bash
# Library: Safe .env reader/writer without shell sourcing (prevents code execution)

_waga_env_unescape() {
  local s="${1:-}"
  s="${s//\\n/$'\n'}"
  s="${s//\\r/$'\r'}"
  s="${s//\\\"/\"}"
  s="${s//\\\$/\$}"
  s="${s//\\\`/\`}"
  s="${s//\\\\/\\}"
  printf '%s' "$s"
}

_waga_env_escape() {
  local s="${1:-}"
  s="${s//\\/\\\\}"
  s="${s//\"/\\\"}"
  s="${s//\$/\\\$}"
  s="${s//\`/\\\`}"
  s="${s//$'\r'/\\r}"
  s="${s//$'\n'/\\n}"
  printf '%s' "$s"
}

_waga_env_get() {
  local env_file="${1:-}"
  local target_key="${2:-}"
  [[ -f "$env_file" && -n "$target_key" ]] || return 1

  local line key raw_val found=1 result=""
  while IFS= read -r line || [[ -n "$line" ]]; do
    [[ "$line" =~ ^[[:space:]]*# ]] && continue
    [[ "$line" != *=* ]] && continue
    key="${line%%=*}"
    key="${key//[[:space:]]/}"
    [[ "$key" == "$target_key" ]] || continue

    raw_val="${line#*=}"
    raw_val="${raw_val%$'\r'}"
    if [[ "$raw_val" =~ ^\"(.*)\"$ ]]; then
      result="$(_waga_env_unescape "${BASH_REMATCH[1]}")"
    elif [[ "$raw_val" =~ ^\'(.*)\'$ ]]; then
      result="${BASH_REMATCH[1]}"
    else
      result="$raw_val"
    fi
    found=0
  done < "$env_file"

  if (( found == 0 )); then
    printf '%s' "$result"
    return 0
  fi
  return 1
}

_waga_env_set() {
  local env_file="${1:-}"
  local key="${2:-}"
  local val="${3:-}"
  [[ -n "$env_file" && "$key" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || return 1

  local env_dir tmp_file escaped
  env_dir="$(dirname "$env_file")"
  mkdir -p "$env_dir"
  chmod 700 "$env_dir" 2>/dev/null || true

  tmp_file="$(mktemp "${env_file}.tmp.XXXXXX")"
  if [[ -f "$env_file" ]]; then
    grep -vE "^[[:space:]]*${key}=" "$env_file" > "$tmp_file" || true
  fi

  if [[ -n "$val" ]]; then
    escaped="$(_waga_env_escape "$val")"
    printf '%s="%s"\n' "$key" "$escaped" >> "$tmp_file"
  fi

  chmod 600 "$tmp_file"
  mv -f "$tmp_file" "$env_file"
  return 0
}
