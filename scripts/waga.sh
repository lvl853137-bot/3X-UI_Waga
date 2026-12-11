#!/usr/bin/env bash
WAGA_RELEASE_LEGACY_PUBKEY="AAAAC3NzaC1lZDI1NTE5AAAAIIkTEyhu1783GyWx++i4Fh3/lppN4b7GtAOLEV3JdM1M"
waga_ref_raw() { echo "${WAGA_REF:-main}"; }
# waga – управление сервером WAGA · Дядя Вова VPN: пользователи, обновление, резервная копия.
# https://github.com/lvl853137-bot/3X-UI_Waga
#
#   waga user add имя [--gb 50] [--days 30] [--devices 3]
#   waga user list | link имя | limit имя [--gb N] [--days N] | off имя | on имя | del имя
#   waga update [--auto | --manual] | waga backup | waga check | waga fix | waga version

# Запуск через sh (dash) ломается на непонятной ошибке синтаксиса – подскажем сразу.
[ -n "${BASH_VERSION:-}" ] || { echo "Запустите через bash, а не через sh." >&2; exit 1; }

set -Eeuo pipefail
_waga_render_main_menu() {
  local selected="${1:-0}"
  local cols="${COLUMNS:-80}"
  local ver="${WAGA_VERSION:-1.6.2}"
  local items=(
    "1) Пользователи (добавить / список / ссылки / лимиты)"
    "2) Сеть и SNI (REALITY / XHTTP / ротация SNI / порты)"
    "3) Подписки и QR (waga-sub / шаблоны / приложения)"
    "4) Безопасность и бэкапы (AES-256-GCM / Telegram / Sentinel)"
    "5) Диагностика и обновление (doctor / fix / update)"
    "0) Выход"
  )
  local width=$(( cols < 60 ? 58 : (cols > 96 ? 94 : cols - 2) ))
  local border
  printf -v border '%*s' "$width" ''
  border=${border// /-}
  printf '+%s+
' "$border"
  printf '| WAGA v%s · Main Menu (active=%s, cols=%s)
' "$ver" "$selected" "$cols"
  printf '+%s+
' "$border"
  local idx=0 item mark
  for item in "${items[@]}"; do
    mark=" "
    [[ "$idx" == "$selected" ]] && mark=">"
    printf '| %s %s
' "$mark" "$item"
    idx=$((idx + 1))
  done
  printf '+%s+
' "$border"
}

# [v1.6.3] deferred --source-only exit until EOF after all functions are loaded
export LC_ALL=C.UTF-8  # ширина колонок по символам, а не байтам

WAGA_VERSION="1.6.10"

# >>> WAGA_VERIFIED_RELEASE_V163_START >>>
WAGA_SIG_NS="waga-release"
WAGA_SIG_ID="waga-release@3x-ui-waga"
WAGA_PINNED_SIGNER_V163='waga-release@3x-ui-waga ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIL6jsWEgFSMHuBif6GO/eYR1b5X3rdw7y5dPh3FQV2CV'

_waga_ver_newer() {
  local current="${1#v}" candidate="${2#v}"
  [[ -n "$candidate" ]] || return 1
  [[ -z "$current" ]] && return 0
  [[ "$current" == "$candidate" ]] && return 1
  local first
  first=$(printf '%s
%s
' "$current" "$candidate" | sort -V | head -n1)
  [[ "$first" == "$current" ]]
}

waga_download_verified_release() {
  local out_dir="$1"
  local target_tag="${2:-latest}"
  local repo="${WAGA_REPO:-lvl853137-bot/3X-UI_Waga}"
  local base_url
  if [[ "$target_tag" == "latest" ]]; then
    base_url="https://github.com/${repo}/releases/latest/download"
  else
    base_url="https://github.com/${repo}/releases/download/${target_tag}"
  fi

  mkdir -p "${out_dir}/scripts" "${out_dir}/tools" "${out_dir}/data"
  curl -fsSL --retry 3 --connect-timeout 10 --max-time 30 "${base_url}/SHA256SUMS" -o "${out_dir}/SHA256SUMS"
  curl -fsSL --retry 3 --connect-timeout 10 --max-time 30 "${base_url}/SHA256SUMS.sig" -o "${out_dir}/SHA256SUMS.sig"

  local signers_tmp clean_sums
  signers_tmp=$(mktemp /tmp/waga_rel_signers.XXXXXX)
  clean_sums=$(mktemp /tmp/waga_rel_sums.XXXXXX)
  trap 'rm -f "$signers_tmp" "$clean_sums"' RETURN

  if [[ -f /etc/waga/allowed_signers ]]; then
    cp -f /etc/waga/allowed_signers "$signers_tmp"
  else
    printf '%s
' "${WAGA_PINNED_SIGNERS:-$WAGA_PINNED_SIGNER_V163}" >"$signers_tmp"
  fi
  chmod 600 "$signers_tmp"

  ssh-keygen -Y verify -f "$signers_tmp" -I "${WAGA_SIG_ID}" -n "${WAGA_SIG_NS}" -s "${out_dir}/SHA256SUMS.sig" <"${out_dir}/SHA256SUMS" >/dev/null 2>&1 || return 1

  tr -d '
' <"${out_dir}/SHA256SUMS" >"$clean_sums"
  local files=(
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
  local rel bname
  for rel in "${files[@]}"; do
    bname="$(basename "$rel")"
    if ! curl -fsSL --retry 3 --connect-timeout 10 --max-time 30 "${base_url}/${bname}" -o "${out_dir}/${rel}" 2>/dev/null; then
      curl -fsSL --retry 3 --connect-timeout 10 --max-time 30 "${base_url}/${rel}" -o "${out_dir}/${rel}"
    fi
    grep -Eq "^[0-9a-f]{64}[[:space:]]+${rel}$" "$clean_sums" || return 1
  done

  (cd "$out_dir" && sha256sum -c "$clean_sums" >/dev/null 2>&1) || return 1
  WAGA_VERIFIED_VERSION="$(tr -d ' 	
' <"${out_dir}/VERSION")"
  export WAGA_VERIFIED_VERSION

  local current_ver="${WAGA_VERSION:-0.0.0}"
  if [[ "${WAGA_ALLOW_DOWNGRADE:-0}" != "1" && "$WAGA_VERIFIED_VERSION" != "${current_ver#v}" ]]; then
    if ! _waga_ver_newer "$current_ver" "$WAGA_VERIFIED_VERSION"; then
      echo "ERROR: Downgrade blocked (${current_ver} -> ${WAGA_VERIFIED_VERSION})" >&2
      return 1
    fi
  fi

  if [[ -f "${out_dir}/allowed_signers.next" || -f "${out_dir}/allowed_signers.next.sig" ]]; then
    if declare -F waga_migrate_allowed_signers >/dev/null 2>&1; then
      waga_migrate_allowed_signers "$signers_tmp" "${out_dir}/allowed_signers.next" "${out_dir}/allowed_signers.next.sig" "${WAGA_ALLOWED_SIGNERS_FILE:-/etc/waga/allowed_signers}" || return 1
    fi
  fi
  return 0
}

fetch_release() {
  local dest_dir="$1"
  local tag="${2:-${WAGA_RELEASE_TAG:-latest}}"
  waga_download_verified_release "$dest_dir" "$tag"
}

_waga_rollback_deployed_assets() {
  local rb_dir="$1"
  local root_prefix="${2:-/}"
  local manifest="${rb_dir}/manifest.tsv"
  [[ -f "$manifest" ]] || return 0
  root_prefix="${root_prefix%/}"
  local status rel backup_file dst
  while IFS=$'\t' read -r status rel; do
    [[ -n "$rel" ]] || continue
    dst="${root_prefix}/${rel#/}"
    backup_file="${rb_dir}/files/${rel#/}"
    if [[ "$status" == "EXISTED" && -f "$backup_file" ]]; then
      mkdir -p "$(dirname "$dst")" 2>/dev/null || true
      cp -p "$backup_file" "${dst}.rb.$$" && mv -f "${dst}.rb.$$" "$dst"
    elif [[ "$status" == "NEW" ]]; then
      rm -f "$dst" 2>/dev/null || true
    fi
  done <"$manifest"
}

_waga_verify_deployed_assets() {
  local stage_dir="$1"
  local root_prefix="${2:-/}"
  root_prefix="${root_prefix%/}"

  local pairs=(
    "scripts/waga.sh:usr/local/bin/waga"
    "scripts/waga-install.sh:usr/local/bin/waga-install"
    "scripts/waga-sub.py:usr/local/lib/waga-sub/waga_sub.py"
    "scripts/waga-sub.py:usr/local/bin/waga-sub.py"
    "tools/backup_crypto.py:usr/local/share/waga/tools/backup_crypto.py"
    "tools/core-compat.sh:usr/local/share/waga/tools/core-compat.sh"
    "tools/waga_bot.py:usr/local/share/waga/tools/waga_bot.py"
    "data/domains.json:usr/local/share/waga/data/domains.json"
    "data/domains.json:usr/local/share/waga/domains.json"
    "data/routing.json:usr/local/share/waga/data/routing.json"
    "data/routing.json:usr/local/share/waga/routing.json"
    "VERSION:etc/waga/VERSION"
    "VERSION:usr/local/share/waga/VERSION"
  )

  local pair src_rel dst_rel src_file dst_file src_hash dst_hash
  for pair in "${pairs[@]}"; do
    src_rel="${pair%%:*}"
    dst_rel="${pair#*:}"
    src_file="${stage_dir}/${src_rel}"
    dst_file="${root_prefix}/${dst_rel}"
    [[ -f "$src_file" && -f "$dst_file" ]] || return 1
    src_hash=$(sha256sum "$src_file" | awk '{print $1}')
    dst_hash=$(sha256sum "$dst_file" | awk '{print $1}')
    [[ -n "$src_hash" && "$src_hash" == "$dst_hash" ]] || return 1
  done

  bash -n "${root_prefix}/usr/local/bin/waga" "${root_prefix}/usr/local/bin/waga-install" "${root_prefix}/usr/local/share/waga/tools/core-compat.sh" >/dev/null 2>&1 || return 1
  local py_bin=""
  if command -v python3 >/dev/null 2>&1 && python3 -c 'import sys' >/dev/null 2>&1; then
    py_bin="python3"
  elif command -v python >/dev/null 2>&1 && python -c 'import sys' >/dev/null 2>&1; then
    py_bin="python"
  fi
  if [[ -n "$py_bin" ]]; then
    "$py_bin" -m py_compile \
      "${root_prefix}/usr/local/lib/waga-sub/waga_sub.py" \
      "${root_prefix}/usr/local/share/waga/tools/backup_crypto.py" \
      "${root_prefix}/usr/local/share/waga/tools/waga_bot.py" >/dev/null 2>&1 || return 1
  fi

  local expected_ver deployed_ver
  expected_ver=$(tr -d ' \t\r\n' <"${stage_dir}/VERSION")
  deployed_ver=$(grep -m1 -E '^(readonly[[:space:]]+)?WAGA_VERSION=' "${root_prefix}/usr/local/bin/waga" | sed -E "s/^.*WAGA_VERSION=['\"]?([^'\"[:space:]]+)['\"]?.*$/\1/")
  [[ -n "$expected_ver" && "$expected_ver" == "$deployed_ver" ]] || return 1
  return 0
}

_waga_deploy_verified_assets() {
  local stage_dir="$1"
  local root_prefix="${2:-/}"
  root_prefix="${root_prefix%/}"

  local req
  for req in VERSION scripts/waga.sh scripts/waga-install.sh scripts/waga-sub.py tools/backup_crypto.py tools/core-compat.sh tools/waga_bot.py data/domains.json data/routing.json; do
    [[ -f "${stage_dir}/${req}" ]] || { echo "ERROR: Отсутствует компонент релиза: ${req}" >&2; return 1; }
  done

  bash -n "${stage_dir}/scripts/waga.sh" "${stage_dir}/scripts/waga-install.sh" "${stage_dir}/tools/core-compat.sh" >/dev/null 2>&1 || return 1
  local py_bin=""
  if command -v python3 >/dev/null 2>&1 && python3 -c 'import sys' >/dev/null 2>&1; then
    py_bin="python3"
  elif command -v python >/dev/null 2>&1 && python -c 'import sys' >/dev/null 2>&1; then
    py_bin="python"
  fi
  if [[ -n "$py_bin" ]]; then
    "$py_bin" -c 'import ast, sys; [ast.parse(open(p, encoding="utf-8").read()) for p in sys.argv[1:]]' \
      "${stage_dir}/scripts/waga-sub.py" \
      "${stage_dir}/tools/backup_crypto.py" \
      "${stage_dir}/tools/waga_bot.py" >/dev/null 2>&1 || return 1
  fi

  local rb_dir="${stage_dir}/.rollback"
  rm -rf "$rb_dir"
  mkdir -p "${rb_dir}/files"
  local manifest="${rb_dir}/manifest.tsv"
  : >"$manifest"

  local map=(
    "scripts/waga.sh:usr/local/bin/waga:0755"
    "scripts/waga-install.sh:usr/local/bin/waga-install:0755"
    "scripts/waga-sub.py:usr/local/lib/waga-sub/waga_sub.py:0644"
    "scripts/waga-sub.py:usr/local/bin/waga-sub.py:0755"
    "tools/backup_crypto.py:usr/local/share/waga/tools/backup_crypto.py:0755"
    "tools/core-compat.sh:usr/local/share/waga/tools/core-compat.sh:0755"
    "tools/waga_bot.py:usr/local/share/waga/tools/waga_bot.py:0755"
    "data/domains.json:usr/local/share/waga/data/domains.json:0644"
    "data/domains.json:usr/local/share/waga/domains.json:0644"
    "data/routing.json:usr/local/share/waga/data/routing.json:0644"
    "data/routing.json:usr/local/share/waga/routing.json:0644"
    "VERSION:etc/waga/VERSION:0644"
    "VERSION:usr/local/share/waga/VERSION:0644"
  )

  local entry src_rel dst_rel mode src_file dst_file dst_dir tmp_target
  for entry in "${map[@]}"; do
    src_rel="${entry%%:*}"
    dst_rel="${entry#*:}"
    mode="${dst_rel##*:}"
    dst_rel="${dst_rel%:*}"
    src_file="${stage_dir}/${src_rel}"
    dst_file="${root_prefix}/${dst_rel}"
    dst_dir="$(dirname "$dst_file")"

    if [[ -f "$dst_file" ]]; then
      printf 'EXISTED\t%s\n' "$dst_rel" >>"$manifest"
      mkdir -p "${rb_dir}/files/$(dirname "$dst_rel")"
      cp -p "$dst_file" "${rb_dir}/files/${dst_rel}"
    else
      printf 'NEW\t%s\n' "$dst_rel" >>"$manifest"
    fi

    mkdir -p "$dst_dir" || { _waga_rollback_deployed_assets "$rb_dir" "$root_prefix"; return 1; }
    tmp_target="${dst_file}.new.$$"
    if ! install -m "$mode" "$src_file" "$tmp_target" || ! mv -f "$tmp_target" "$dst_file"; then
      rm -f "$tmp_target"
      _waga_rollback_deployed_assets "$rb_dir" "$root_prefix"
      return 1
    fi
  done

  if ! _waga_verify_deployed_assets "$stage_dir" "$root_prefix"; then
    _waga_rollback_deployed_assets "$rb_dir" "$root_prefix"
    return 1
  fi

  return 0
}

waga_tg_send_document_safe() {
  local token="$1" chat_id="$2" doc_path="$3" caption="${4:-}"
  [[ -n "$token" && -n "$chat_id" && -f "$doc_path" ]] || return 1
  local resp
  resp=$(
    printf 'url = "https://api.telegram.org/bot%s/sendDocument"
' "$token" |
    curl -fsS --connect-timeout 15 --max-time 120 --config - \
      -F "chat_id=${chat_id}" \
      -F "caption=${caption}" \
      -F "document=@${doc_path}" 2>/dev/null
  ) || return 1
  [[ "$resp" == *'"ok":true'* || "$resp" == *'"ok": true'* ]]
}
# <<< WAGA_VERIFIED_RELEASE_V163_END <<<

WAGA_RAW="https://github.com/lvl853137-bot/3X-UI_Waga/releases/latest/download/"
# Файлы новой версии берём из её тега, а не из меняющейся ветки main.
waga_rel_dl() { echo "https://github.com/lvl853137-bot/3X-UI_Waga/releases/download/v$1"; }


XUI_ENV=/etc/x-ui/install-result.env
WAGA_ENV=/etc/waga/waga.env
WAGA_LATEST=/etc/waga/latest-version

# Проверенные версии: waga panel update ставит именно их, waga check предупреждает о других.
# Проверенные контрольные суммы SHA256 панели 3X-UI.
XUI_PIN="v3.12.0"
XRAY_PIN="v26.11.9"
declare -A XUI_TARBALL_SHA256=(
  [amd64]=d7cbe0bf6358ee0d2117c24fd2efb483502e411d38e2ea59bd0bf5e7a3e39390
  [arm64]=9a2e43c976a2e71618a30d8f38b52476b25ed363c6989599e2f625cc52f51a81
)
XUI_SH_SHA256=d28959cb5da86c8ddaf2199e5c32dd1ea5dc0a87fcc53f900dd39b133070898a

if [[ -t 1 ]]; then
  G=$'\e[32m'; Y=$'\e[33m'; R=$'\e[31m'; C=$'\e[36m'; M=$'\e[35m'; B=$'\e[1m'; D=$'\e[2m'; N=$'\e[0m'
else
  G=; Y=; R=; C=; M=; B=; D=; N=
fi
say()  { printf '%s\n' "${G}==>${N} $*"; }
warn() { spin_stop; printf '%s\n' "${Y}!${N}  $*" >&2; }
die()  { spin_stop; printf '%s\n' "${R}✗${N}  $*" >&2; exit 1; }

# --- Оформление вывода: ожидание и советы ---------------------------------------------------------
# Анимация ожидания: пока скрипт занят долгой работой без вывода (опрос соседей по подсети, установка пакетов),
# крутится индикатор и идут секунды, чтобы не казалось, что всё зависло. Без терминала (лог, pipe) – одна строка.
SPIN_PID=""
spin_start() { # текст
  spin_stop
  if [[ ! -t 2 ]]; then printf '%s…\n' "$1" >&2; return 0; fi
  local msg=$1 start=$SECONDS parent=$$
  (
    local -a fr=('|' '/' '-' '\\') i=0
    case ${LC_ALL:-${LC_CTYPE:-${LANG:-}}} in *[Uu][Tt][Ff]-8* | *[Uu][Tt][Ff]8*) fr=(⠋ ⠙ ⠹ ⠸ ⠼ ⠴ ⠦ ⠧ ⠇ ⠏) ;; esac
    while kill -0 "$parent" 2>/dev/null; do
      printf '\r      %s %s  %s с ' "${fr[i % ${#fr[@]}]}" "$msg" "$((SECONDS - start))" >&2
      i=$((i + 1)); sleep 0.1
    done
  ) &
  SPIN_PID=$!
}
spin_stop() {
  [[ -n $SPIN_PID ]] || return 0
  kill "$SPIN_PID" 2>/dev/null || true
  wait "$SPIN_PID" 2>/dev/null || true
  SPIN_PID=""
  [[ -t 2 ]] && printf '\r\033[K' >&2
  return 0
}
# Блок «Что дальше»: советы и рекомендации отделены от хода работы рамкой и нумерацией. Пункты – обычные фразы,
# без команд: пользователя ведём в меню waga.
tips() { # заголовок, затем пункты
  local title=$1 n=0 item row first
  shift
  printf '\n%s┌─%s %s%s%s\n' "$D" "$N" "$B" "$title" "$N"
  for item in "$@"; do
    n=$((n + 1)); first=yes
    while IFS= read -r row; do
      if [[ $first == yes ]]; then printf '%s│%s %s%d.%s %s\n' "$D" "$N" "$B" "$n" "$N" "$row"; first=no
      else printf '%s│%s    %s\n' "$D" "$N" "$row"; fi
    done < <(if command -v python3 >/dev/null 2>&1; then python3 -c 'import sys,textwrap; t=sys.argv[1].replace(" → ","\u00a0→\u00a0"); print("\n".join(textwrap.wrap(t, 74, break_on_hyphens=False, break_long_words=False)).replace("\u00a0"," "))' "$item"; else printf '%s\n' "$item"; fi)
  done
  printf '%s└─%s\n' "$D" "$N"
}

# A-записи домена. Сначала публичный DNS (DoH): локальный резолвер сервера может помнить «записи нет» с тех пор, как её не было,
# и waga тогда спорит с тем, что вы видите у регистратора. Нет ответа от публичного DNS – берём системный.
dns_a() { # домен → IPv4 по одному в строке
  local r
  r=$(curl -fsS -m 6 -H 'accept: application/dns-json' "https://1.1.1.1/dns-query?name=$1&type=A" 2>/dev/null \
      | grep -oE '"data":"[0-9]{1,3}(\.[0-9]{1,3}){3}"' | cut -d'"' -f4 | sort -u || true)
  [[ -n $r ]] || r=$(getent ahostsv4 "$1" 2>/dev/null | awk '{print $1}' | sort -u || true)
  printf '%s' "$r"
}

if [[ "${1:-}" != "--source-only" && "${WAGA_SOURCE_ONLY:-0}" != "1" ]]; then [[ $EUID -eq 0 ]] || die "Запустите от root: sudo -i, затем команду ещё раз."; fi
if [[ "${1:-}" != "--source-only" && "${WAGA_SOURCE_ONLY:-0}" != "1" ]]; then [[ -f $XUI_ENV && -f $WAGA_ENV ]] || die "Не найдена установка – сначала поставьте сервер скриптом waga-install.sh."; fi
# shellcheck disable=SC1090
if [[ -f "/etc/waga/waga.env" ]]; then [[ -f "$XUI_ENV" ]] && source "$XUI_ENV"; . "$WAGA_ENV" || true; fi

API=""; API_OK=no
for scheme in https http; do
  : "${XUI_PANEL_PORT:=}"
  : "${XUI_WEB_BASE_PATH:=}"
  API="$scheme://127.0.0.1:$XUI_PANEL_PORT/$XUI_WEB_BASE_PATH/panel/api"
  : "${XUI_API_TOKEN:=}"
  if curl -fsk -m 5 -o /dev/null -H @<(printf 'Authorization: Bearer %s\n' "$XUI_API_TOKEN") "$API/server/getNewUUID" 2>/dev/null; then API_OK=yes; break; fi
done
if [[ $API_OK == no && -x /usr/local/x-ui/x-ui ]]; then
  # Токен из файла не подошёл (после смены токена или переустановки панели). Токены хранятся хэшами, прочитать
  # нельзя, но команда панели выпускает отдельный токен «cli-fallback», не трогая остальные: берём его и сохраняем в файл.
  new_token=$(/usr/local/x-ui/x-ui setting -getApiToken 2>/dev/null | sed -n 's/^apiToken: *//p' | tail -1 | tr -d '[:space:]' || true)
  if [[ $new_token =~ ^[A-Za-z0-9_-]{16,128}$ ]]; then
    for scheme in https http; do
      API="$scheme://127.0.0.1:$XUI_PANEL_PORT/$XUI_WEB_BASE_PATH/panel/api"
      if curl -fsk -m 5 -o /dev/null -H @<(printf 'Authorization: Bearer %s\n' "$new_token") "$API/server/getNewUUID" 2>/dev/null; then API_OK=yes; break; fi
    done
    if [[ $API_OK == yes ]]; then
      XUI_API_TOKEN=$new_token
      env_tmp=$(mktemp); { grep -av '^XUI_API_TOKEN=' "$XUI_ENV" || true; printf 'XUI_API_TOKEN=%q\n' "$new_token"; } >"$env_tmp"
      install -m 600 "$env_tmp" "$XUI_ENV"; rm -f "$env_tmp"
      warn "Токен API панели в $XUI_ENV не подошёл – выпустил новый и сохранил (старый остаётся в панели, его можно отозвать: Настройки – API-токены)."
    fi
  fi
  unset new_token env_tmp
fi
if [[ $API_OK == no ]]; then
  # Токен не подошёл ни по https, ни по http. Схему выбираем по тому, говорит ли порт панели по TLS:
  # иначе запрос по http к TLS-порту даёт невнятное «Unsupported HTTP version in response».
  if [[ $(curl -sk -m 5 -o /dev/null -w '%{http_code}' "https://127.0.0.1:$XUI_PANEL_PORT/" 2>/dev/null || true) =~ ^[1-5] ]]; then scheme=https; else scheme=http; fi
  API="$scheme://127.0.0.1:$XUI_PANEL_PORT/$XUI_WEB_BASE_PATH/panel/api"
fi

api() { # METHOD path [json]
  local out code
  if [[ $1 == GET ]]; then
    out=$(curl -sSk -m 20 -w $'\n%{http_code}' -H @<(printf 'Authorization: Bearer %s\n' "$XUI_API_TOKEN") "$API/$2" || true)
  else
    out=$(curl -sSk -m 20 -w $'\n%{http_code}' -H @<(printf 'Authorization: Bearer %s\n' "$XUI_API_TOKEN") -H 'Content-Type: application/json' -X "$1" --data-binary @<(printf '%s' "${3:-{\}}") "$API/$2" || true)
  fi
  code=${out##*$'\n'}; out=${out%$'\n'*}
  if [[ $(jq -r '.success' <<<"$out" 2>/dev/null) != true ]]; then
    if [[ -z $out || $out != "{"* ]]; then
      die "Панель не приняла запрос (HTTP ${code:-нет ответа}). Частая причина: токен API в $XUI_ENV устарел или не подходит к этой панели. Проверьте: waga → Проверка сервера → Быстрая проверка"
    fi
    die "Панель ответила ошибкой: $(jq -r '.msg // .' <<<"$out" 2>/dev/null | head -c 300)"
  fi
  jq -c '.obj' <<<"$out"
}

# В 3X-UI 3.x у клиента одна запись и в ней одна пара ключей WireGuard и один адрес. Если
# клиент подключён к двум AmneziaWG, в подписку для обоих уходят ключ и адрес одного из них,
# и второй сервер клиента не узнаёт. Поэтому к первому AmneziaWG
# подключаем основную запись, а ко второму – запись-«двойник» «имя-awg» с подпиской «<id>-awg»
# (subId в 3X-UI обязан быть уникальным) и теми же лимитами; waga-sub подмешивает её в Clash.
awg_ids() { api GET inbounds/list | jq -r '[.[] | select(.protocol == "amneziawg") | .id] | sort | .[]'; }
non_awg_ids() { api GET inbounds/list | jq -c '[.[] | select(.protocol != "amneziawg") | .id]'; }

awg_attach() { # имя subId [лимит-байт] [срок-мс] [устройств]
  local name=$1 sid=$2 total=${3:-0} exp=${4:-0} lim=${5:-0} n=1 id email have
  have=$(api GET clients/list | jq -c 'if type == "array" then . else .clients end')
  for id in $(awg_ids); do
    local esid=$sid
    if ((n == 1)); then email=$name
    elif ((n == 2)); then email="$name-awg"; esid="$sid-awg"
    else email="$name-awg$n"; esid="$sid-awg$n"; fi
    n=$((n + 1))
    if jq -e --arg e "$email" --argjson i "$id" 'any(.[]; .email == $e and ((.inboundIds // []) | index($i)))' <<<"$have" >/dev/null; then
      continue
    elif jq -e --arg e "$email" 'any(.[]; .email == $e)' <<<"$have" >/dev/null; then
      api POST "clients/$email/attach" "$(jq -nc --argjson i "$id" '{inboundIds: [$i]}')" >/dev/null
    else
      api POST clients/add "$(jq -nc --arg e "$email" --arg s "$esid" --argjson t "$total" --argjson x "$exp" --argjson l "$lim" --argjson i "$id" \
        '{client: {email: $e, subId: $s, totalGB: $t, expiryTime: $x, limitIp: $l, enable: true, comment: "waga"}, inboundIds: [$i]}')" >/dev/null
    fi
  done
}

clients() { api GET clients/list | jq -c 'if type == "array" then . else .clients end'; }
client() { clients | jq -c --arg e "$1" 'map(select(.email == $e))[0] // empty'; }
# Все записи пользователя: основная и «двойники» для AmneziaWG («имя-awgN»).
emails_of() { clients | jq -r --arg e "$1" '.[] | select(.email == $e or ((.email | startswith($e + "-awg")) and (.email[($e | length) + 4:] | test("^[0-9]*$")))) | .email'; }
# Имя из одних точек («.», «..») не годится: оно уходит в путь запроса к панели (clients/update/имя).
valid_name() { [[ $1 =~ ^[A-Za-z0-9_.-]{1,32}$ && $1 =~ [^.] ]] || die "Имя: латиница, цифры, _ . - (до 32 символов, не только точки)."; }
rand_id() { openssl rand -base64 48 | tr -dc 'a-z0-9' | head -c 16; }

# Числа из командной строки: «08» не должно читаться как восьмеричное, а 30 цифр – переполнять счёт.
gb_bytes() { [[ ${1-} =~ ^[0-9]{1,6}$ ]] || die "--gb: целое число гигабайт (до 999999), например --gb 50"; echo $((10#$1 * 1073741824)); }
days_ms() { [[ ${1-} =~ ^[0-9]{1,5}$ ]] || die "--days: целое число дней (до 99999), например --days 30"; ((10#$1 == 0)) && { echo 0; return; }; echo $((($(date +%s) + 10#$1 * 86400) * 1000)); }
# Флаги вида --gb=50 превращаем в «--gb 50»; у флага без значения – понятная ошибка.
eq_args() { # печатает аргументы по одному
  local a
  for a in "$@"; do if [[ $a == --*=* ]]; then printf '%s\n%s\n' "${a%%=*}" "${a#*=}"; else printf '%s\n' "$a"; fi; done
}
need_val() { [[ -n ${2-} ]] || die "У параметра $1 нет значения."; }

human() { # байты → «1.2 ГБ»
  awk -v b="$1" 'BEGIN { split("Б КБ МБ ГБ ТБ", u, " "); i = 1; while (b >= 1024 && i < 5) { b /= 1024; i++ }
    printf (i == 1 ? "%d %s" : "%.1f %s"), b, u[i] }'
}

sub_url() { echo "${SUB_BASE}$1"; }

# Отдельные ссылки на протоколы – прямо из подписки 3X-UI внутри сервера (мимо waga-sub, который
# прячет от VPN-приложений vpn:// и tg://). collect_links subId фильтр – печатает подходящие строки.
collect_links() {
  local sid=$1 filter=$2 raw out="" suffix scheme
  for suffix in "" -awg; do
    raw=""
    # Внутренняя подписка отвечает по http (всё на 443) или по https (свой порт с сертификатом).
    for scheme in http https; do
      raw=$(curl -fsSk -m 10 -A "v2rayN/7" -H "Host: ${LINK_HOST:-$HOST}" "$scheme://127.0.0.1:$SUB_INTERNAL$SUB_PATH$sid$suffix" 2>/dev/null) && [[ -n $raw ]] && break
      raw=""
    done
    grep -q '://' <<<"$raw" || raw=$(base64 -d <<<"$raw" 2>/dev/null || true)
    out+=$(grep -E "$filter" <<<"$raw" || true)$'\n'
  done
  # Порт попадает в выражение sed – только если это число.
  local inner=${MTPROTO_INNER:-10445}
  [[ ${SINGLE:-no} == yes && $inner =~ ^[0-9]{1,5}$ ]] && out=$(sed "s/^\(tg:\/\/proxy?\)\(.*\)port=$inner/\1\2port=443/" <<<"$out")
  # После waga net site панель может взять в ссылку прежнее (льготное) имя сайта – ставим нынешнее.
  [[ ! -f ${SNI_GRACE_SUB:-} ]] || out=$(grace_links <<<"$out")
  grep . <<<"$out" || true
}

direct_links() { # subId фильтр
  local out
  out=$(collect_links "$1" "$2")
  echo
  if [[ -n $out ]]; then echo "$out"; else echo "Отдельных ссылок нет."; fi
}

# Панель «через SSH-туннель»: подписка слушает только 127.0.0.1, с телефона по ней не зайти.
local_only_sub() { [[ ${SUB_BASE:-} == http://127.0.0.1* || ${SUB_BASE:-} == http://localhost* ]]; }

# Ссылки «открыть в приложении»: нажатие добавляет подписку сразу с названием.
# Проверено на устройстве: Karing, Happ. Остальные собраны по документации приложений.
app_links() { # адрес подписки
  local url=$1 enc
  enc=$(python3 -c 'import sys, urllib.parse; print(urllib.parse.quote(sys.argv[1], safe=""))' "$url")
  echo "Открыть в приложении (отправьте ссылку себе или близкому в мессенджер и нажмите):"
  echo "  Karing:       karing://install-config?url=$enc&name=%D0%94%D1%8F%D0%B4%D1%8F%20%D0%92%D0%BE%D0%B2%D0%B0%20VPN"
  echo "  Happ:         happ://add/$url"
  echo "  Hiddify:      hiddify://import/$url#%D0%94%D1%8F%D0%B4%D1%8F%20%D0%92%D0%BE%D0%B2%D0%B0%20VPN"
  echo "  Clash Verge:  clash://install-config?url=$enc&name=%D0%94%D1%8F%D0%B4%D1%8F%20%D0%92%D0%BE%D0%B2%D0%B0%20VPN"
  echo "  FlClash:      flclash://install-config?url=$enc"
  echo "  Mihomo Party: mihomo://install-config?url=$enc&name=%D0%94%D1%8F%D0%B4%D1%8F%20%D0%92%D0%BE%D0%B2%D0%B0%20VPN"
  echo "  v2rayNG:      v2rayng://install-sub?url=$enc&name=%D0%94%D1%8F%D0%B4%D1%8F%20%D0%92%D0%BE%D0%B2%D0%B0%20VPN"
}

show_link() { # имя subId
  local url
  url=$(sub_url "$2")
  echo
  if local_only_sub; then
    echo "В режиме «панель через SSH-туннель» подписка открывается только на самом сервере,"
    echo "поэтому подключайтесь ссылками на протоколы ниже."
    echo
    links_block "$1" "$2"
    return 0
  fi
  echo "Подписка ${B}$1${N} – все протоколы одной ссылкой. Вставьте в Happ, Hiddify, Karing,"
  echo "v2rayN, Clash Verge или FlClash:"
  echo
  echo "$url"
  echo
  command -v qrencode >/dev/null && qrencode -t ANSIUTF8 -m 1 "$url"
  app_links "$url"
  echo
  [[ ${3:-} == all ]] || echo "${D}Отдельные ссылки на каждый протокол: waga → Пользователи → Показать ссылки${N}"
}

cmd_add() {
  local name=${1:-} gb=0 days=0 devices=0
  valid_name "$name"; shift
  mapfile -t _args < <(eq_args "$@"); set -- ${_args[@]+"${_args[@]}"}
  while [[ $# -gt 0 ]]; do
    case $1 in
      --gb) need_val "$@"; gb=$2; shift 2 ;;
      --days) need_val "$@"; days=$2; shift 2 ;;
      --devices) need_val "$@"; devices=$2; shift 2 ;;
      *) die "Неизвестный параметр: $1" ;;
    esac
  done
  [[ $devices =~ ^[0-9]{1,4}$ ]] || die "--devices: целое число"
  devices=$((10#$devices))
  [[ -z $(client "$name") ]] || die "Пользователь $name уже есть. Ссылка: waga → Пользователи → Показать ссылки"
  local ids sid body
  ids=$(non_awg_ids)
  [[ $ids != "[]" ]] || die "На сервере нет подключений."
  gb_bytes "$gb" >/dev/null; days_ms "$days" >/dev/null
  gb=$((10#$gb)); days=$((10#$days))
  sid=$(rand_id)
  body=$(jq -nc --arg e "$name" --arg s "$sid" --argjson t "$(gb_bytes "$gb")" --argjson x "$(days_ms "$days")" \
    --argjson ip "$devices" --argjson ids "$ids" '{client: {email: $e, subId: $s, totalGB: $t, expiryTime: $x,
    limitIp: $ip, enable: true, flow: "xtls-rprx-vision", comment: "waga"}, inboundIds: $ids}')
  api POST clients/add "$body" >/dev/null
  awg_attach "$name" "$sid" "$(gb_bytes "$gb")" "$(days_ms "$days")" "$devices"
  say "Пользователь $name добавлен во все протоколы ($(api GET inbounds/list | jq length))$( ((gb)) && echo ", лимит $gb ГБ")$( ((days)) && echo ", на $days дн")."
  show_link "$name" "$sid"
}

# Все ссылки на подключения одним экраном: подписка, отдельные протоколы, AmneziaWG и Telegram.
# Без имени – первый пользователь (после установки это тот, кого создал установщик).
cmd_links() { # [имя]
  [[ $# -le 1 ]] || die "waga links [имя]"
  local name=${1:-} n
  if [[ -z $name ]]; then
    name=$(clients | jq -r 'map(select(.subId != null and (.email | test("-awg[0-9]*$") | not)))[0].email // empty')
    [[ -n $name ]] || die "Пользователей нет. Добавьте: waga → Пользователи → Добавить"
    n=$(clients | jq -r '[.[] | select(.subId != null and (.email | test("-awg[0-9]*$") | not))] | length')
    ((n > 1)) && echo "${D}Показан пользователь $name. Ссылки других: waga → Пользователи → Показать ссылки${N}"
  fi
  cmd_link "$name" --all
}

cmd_link() {
  local name=${1:-} flag=${2:-} c sid out
  valid_name "$name"
  c=$(client "$name"); [[ -n $c ]] || die "Нет пользователя $name"
  sid=$(jq -r '.subId' <<<"$c")
  case $flag in
    --amnezia)
      out=$(collect_links "$sid" '^vpn://')
      [[ -n $out ]] || die "Ссылок AmneziaVPN нет: AmneziaWG на этом сервере не установлен."
      echo
      echo "AmneziaVPN: в приложении «Добавить подключение», вставьте ссылку целиком."
      echo "Первая – классический AmneziaWG, вторая (если есть) – версия 3.1."
      echo
      echo "$out" ;;
    --telegram)
      out=$(collect_links "$sid" '^tg://')
      [[ -n $out ]] || die "Ссылки для Telegram нет: MTProto на этом сервере не установлен."
      echo
      echo "Telegram: откройте ссылку на телефоне или наведите камеру на QR-код, Telegram предложит добавить прокси."
      echo
      echo "$out"
      echo
      [[ ${SINGLE:-no} == yes ]] && { echo "${D}Порт 443 – верный (в панели ссылка такая же). ${MTPROTO_INNER:-10445} – внутренний порт сервера, снаружи он закрыт:"; echo "если увидите его в старой ссылке, берите ссылку отсюда.${N}"; echo; }
      command -v qrencode >/dev/null && qrencode -t ANSIUTF8 -m 1 "$(head -1 <<<"$out")"
      return 0 ;;
    "" | --all)
      show_link "$name" "$sid" "${flag#--}"
      # В режиме «только на сервере» показ уже содержит все ссылки.
      if [[ $flag == --all ]] && ! local_only_sub; then echo; links_block "$name" "$sid"; fi ;;
    *) die "waga user link имя [--all | --amnezia | --telegram]" ;;
  esac
}

cmd_list() {
  local now
  now=$(($(date +%s) * 1000))
  clients | jq -r --argjson now "$now" '
    map(select(.subId != null)) | group_by(.subId | sub("-awg[0-9]*$"; "")) | map(sort_by(.email | length) as $g | $g[0] + {used: ([$g[] | (.traffic.up // 0) + (.traffic.down // 0)] | add),
      seen: ([$g[] | .traffic.lastOnline // 0] | max)}) | sort_by(.email)[]
    | [.email, .used, (.totalGB // 0), (.expiryTime // 0), .enable, .seen] | @tsv' |
  {
    printf "${B}%-18s %-22s %-14s %-10s %s${N}\n" "Пользователь" "Трафик" "До" "Статус" "Был в сети"
    while IFS=$'\t' read -r email used total exp en last; do
      local tr till st seen
      tr="$(human "$used")"; ((total > 0)) && tr="$tr / $(human "$total")"
      if ((exp > 0)); then till=$(date -d "@$((exp / 1000))" +%d.%m.%Y); else till="бессрочно"; fi
      if [[ $en != true ]]; then st="${R}выключен${N}"
      elif ((exp > 0 && exp < $(date +%s) * 1000)); then st="${Y}истёк${N}"
      elif ((total > 0 && used >= total)); then st="${Y}лимит${N}"
      else st="${G}активен${N}"; fi
      if ((last > 0)); then seen=$(date -d "@$((last / 1000))" '+%d.%m %H:%M'); else seen="–"; fi
      printf "%-18s %-22s %-14s %-19s %s\n" "$email" "$tr" "$till" "$st" "$seen"
    done
  }
}

# Меняет все записи пользователя (основную и «двойников» AmneziaWG), каждую – от её собственных данных.
update_user() { # имя jq-фильтр [аргументы jq...]
  local name=$1 filter=$2 e rec body
  shift 2
  for e in $(emails_of "$name"); do
    rec=$(client "$e")
    body=$(jq -c "$@" "{email, subId, totalGB, expiryTime, limitIp, enable, comment} | $filter" <<<"$rec")
    api POST "clients/update/$e" "$body" >/dev/null
  done
}

cmd_limit() {
  local name=${1:-} f="." gb="" days="" dev=""
  valid_name "$name"; shift
  [[ -n $(client "$name") ]] || die "Нет пользователя $name"
  mapfile -t _args < <(eq_args "$@"); set -- ${_args[@]+"${_args[@]}"}
  while [[ $# -gt 0 ]]; do
    case $1 in
      --gb) need_val "$@"; gb=$(gb_bytes "$2"); f+=" | .totalGB = \$gb"; shift 2 ;;
      --days) need_val "$@"; days=$(days_ms "$2"); f+=" | .expiryTime = \$days"; shift 2 ;;
      --devices) need_val "$@"; [[ $2 =~ ^[0-9]{1,4}$ ]] || die "--devices: целое число"; dev=$((10#$2)); f+=" | .limitIp = \$dev"; shift 2 ;;
      *) die "Неизвестный параметр: $1" ;;
    esac
  done
  update_user "$name" "$f" --argjson gb "${gb:-0}" --argjson days "${days:-0}" --argjson dev "${dev:-0}"
  cmd_enforce --quiet
  say "Лимиты $name обновлены (0 – без ограничений)."
}

# Общий лимит трафика. У пользователя несколько записей в панели (основная и «двойник» AmneziaWG),
# и панель считает трафик каждой записи отдельно. Раз в 5 минут складываем трафик всех записей и,
# если сумма дошла до лимита основной записи, отключаем их все. Когда счётчики сброшены, лимит
# поднят или трафик ушёл ниже лимита, включаем обратно только те записи, которые отключили сами
# (в комментарии записи «waga:limit»), чтобы не перебить ваше ручное «waga user off».
cmd_enforce() {
  local dry=no quiet=no a list plan line e act used lim rec body
  for a in "$@"; do
    case $a in
      --dry-run) dry=yes ;;
      --quiet) quiet=yes ;;
      *) die "waga user enforce [--dry-run]" ;;
    esac
  done
  list=$(clients)
  plan=$(jq -c --argjson now "$(($(date +%s) * 1000))" '
    map(select((.subId // "") != ""))
    | group_by(.subId | sub("-awg[0-9]*$"; ""))
    | .[]
    | (sort_by(.email | length)) as $g
    | ($g[0].totalGB // 0) as $lim
    | ([$g[] | (.traffic.up // 0) + (.traffic.down // 0)] | add) as $used
    | $g[]
    | if $lim > 0 and $used >= $lim and .enable == true then {email, act: "off", used: $used, lim: $lim}
      elif ($lim == 0 or $used < $lim) and .enable == false and .comment == "waga:limit"
           and ((.expiryTime // 0) == 0 or .expiryTime > $now) then {email, act: "on", used: $used, lim: $lim}
      else empty end' <<<"$list")
  while IFS= read -r line; do
    [[ -n $line ]] || continue
    e=$(jq -r '.email' <<<"$line"); act=$(jq -r '.act' <<<"$line")
    used=$(jq -r '.used' <<<"$line"); lim=$(jq -r '.lim' <<<"$line")
    if [[ $dry == yes ]]; then
      echo "$e: $([[ $act == off ]] && echo отключить || echo включить) (трафик $(human "$used") из $(human "$lim"))"
      continue
    fi
    rec=$(jq -c --arg e "$e" 'map(select(.email == $e))[0]' <<<"$list")
    if [[ $act == off ]]; then
      body=$(jq -c '{email, subId, totalGB, expiryTime, limitIp, enable, comment} | .enable = false | .comment = "waga:limit"' <<<"$rec")
    else
      body=$(jq -c '{email, subId, totalGB, expiryTime, limitIp, enable, comment} | .enable = true | .comment = "waga"' <<<"$rec")
    fi
    api POST "clients/update/$e" "$body" >/dev/null
    if [[ $quiet == no || $act == off ]]; then
      if [[ $act == off ]]; then echo "$e: отключён, общий лимит исчерпан ($(human "$used") из $(human "$lim"))"
      elif ((lim == 0)); then echo "$e: включён обратно, лимит снят"
      else echo "$e: включён обратно, трафик ниже лимита ($(human "$used") из $(human "$lim"))"; fi
    fi
  done <<<"$plan"
  return 0
}

# Проверка общего лимита раз в 5 минут (systemd-таймер).
limit_timer_on() {
  cat >/etc/systemd/system/waga-limit.service <<'UNIT'
[Unit]
Description=WAGA · Дядя Вова VPN: общий лимит трафика пользователей (сумма по всем записям)
After=x-ui.service

[Service]
Type=oneshot
ExecStart=/usr/local/bin/waga user enforce --quiet
TimeoutStartSec=120
UNIT
  cat >/etc/systemd/system/waga-limit.timer <<'UNIT'
[Unit]
Description=WAGA · Дядя Вова VPN: проверка общего лимита трафика раз в 5 минут

[Timer]
OnBootSec=2min
OnUnitActiveSec=5min
AccuracySec=30s

[Install]
WantedBy=timers.target
UNIT
  systemctl daemon-reload
  systemctl enable --now waga-limit.timer >/dev/null 2>&1
}
limit_timer_enabled() { systemctl is-enabled -q waga-limit.timer 2>/dev/null; }

# xtls-rprx-vision для REALITY. Панель сама ставит flow только там, где он допустим (REALITY по TCP), на XHTTP, WS и др. его нет.
# Клиент без Vision не подключится к серверу, где у пользователя Vision включён, поэтому у существующих пользователей
# включаем только по команде: ссылки в подписке обновятся сами, а вручную сохранённые ссылки на REALITY придётся заменить.
cmd_vision() { # имя|--all [off]
  local target=${1:-} flow="xtls-rprx-vision" e rec body n=0
  [[ -n $target ]] || die "waga user vision имя|--all [off]"
  [[ ${2:-} == off ]] && flow=""
  if [[ $target == --all ]]; then
    mapfile -t _emails < <(clients | jq -r '.[] | select(.email | test("-awg[0-9]*$") | not) | .email')
  else
    valid_name "$target"; [[ -n $(client "$target") ]] || die "Нет пользователя $target"
    _emails=("$target")
  fi
  for e in "${_emails[@]}"; do
    rec=$(client "$e")
    body=$(jq -c --arg f "$flow" '{email, subId, totalGB, expiryTime, limitIp, enable, comment} + {flow: $f}' <<<"$rec")
    api POST "clients/update/$e" "$body" >/dev/null
    n=$((n + 1))
  done
  if [[ -n $flow ]]; then say "Vision включён у $n польз.: ссылка REALITY в подписке теперь с flow=xtls-rprx-vision (приложения подхватят при обновлении подписки)."
  else say "Vision выключен у $n польз."; fi
}

cmd_toggle() { # имя true|false
  valid_name "$1"
  [[ -n $(client "$1") ]] || die "Нет пользователя $1"
  update_user "$1" ".enable = \$v | .comment = \"waga\"" --argjson v "$2"
  if [[ $2 == true ]]; then say "Пользователь $1 включён."; else say "Пользователь $1 выключен – подписка и подключения не работают."; fi
}


cmd_import() { # /путь/к/old.db
  local dbfile=${1:-}
  [[ -n $dbfile ]] || die "Укажите путь к базе 3X-UI: waga user import /root/old-x-ui.db"
  [[ -f $dbfile && -r $dbfile ]] || die "Файл не найден или недоступен: $dbfile"
  command -v python3 >/dev/null || die "Нужен python3."
  say "Импортирую только пользователей из $dbfile (настройки панели, порты и nginx не трогаю)..."
  python3 - "$dbfile" "$XUI_ENV" <<'PY' || die "Импорт завершился с ошибкой."
import json, re, sqlite3, ssl, sys, urllib.request

old_db, env_file = sys.argv[1], sys.argv[2]
env = {}
for line in open(env_file, encoding="utf-8"):
    if "=" in line:
        k, v = line.strip().split("=", 1)
        env[k] = v.strip("'\"")

port = env["XUI_PANEL_PORT"]
base = env["XUI_WEB_BASE_PATH"].strip("/")
token = env["XUI_API_TOKEN"]
ctx = ssl._create_unverified_context()

def api(method, path, payload=None):
    last_err = None
    for scheme in ("https", "http"):
        url = f"{scheme}://127.0.0.1:{port}/{base}/panel/api/{path}"
        data = json.dumps(payload).encode() if payload is not None else None
        headers = {"Authorization": f"Bearer {token}"}
        if data is not None:
            headers["Content-Type"] = "application/json"
        req = urllib.request.Request(url, data=data, headers=headers, method=method)
        try:
            with urllib.request.urlopen(req, context=ctx, timeout=15) as r:
                res = json.loads(r.read().decode())
                if not res.get("success"):
                    raise RuntimeError(res.get("msg") or str(res))
                return res.get("obj")
        except Exception as e:
            last_err = e
    raise last_err

inbounds = api("GET", "inbounds/list")
non_awg = [i["id"] for i in inbounds if i["protocol"] != "amneziawg"]
awg = sorted(i["id"] for i in inbounds if i["protocol"] == "amneziawg")
main_ids = non_awg + awg[:1]
if not main_ids:
    raise SystemExit("На сервере нет подключений.")

existing_raw = api("GET", "clients/list")
existing_list = existing_raw if isinstance(existing_raw, list) else existing_raw.get("clients", [])
existing_emails = {c["email"].lower() for c in existing_list}

db = sqlite3.connect(f"file:{old_db}?mode=ro", uri=True)
db.row_factory = sqlite3.Row
tables = {r[0] for r in db.execute("SELECT name FROM sqlite_master WHERE type='table'")}
rows = []
if "clients" in tables:
    cols = {r[1] for r in db.execute("PRAGMA table_info(clients)")}
    want = [c for c in ("email", "sub_id", "uuid", "password", "auth", "limit_ip", "total_gb", "expiry_time", "enable") if c in cols]
    for r in db.execute("SELECT " + ",".join(want) + " FROM clients"):
        d = dict(r)
        rows.append({
            "email": d.get("email") or "",
            "subId": d.get("sub_id") or "",
            "id": d.get("uuid") or "",
            "password": d.get("password") or "",
            "auth": d.get("auth") or "",
            "limitIp": int(d.get("limit_ip") or 0),
            "totalGB": int(d.get("total_gb") or 0),
            "expiryTime": int(d.get("expiry_time") or 0),
            "enable": bool(d.get("enable", True)),
        })
elif "inbounds" in tables:
    seen = {}
    for (raw_s,) in db.execute("SELECT settings FROM inbounds"):
        try:
            cls = json.loads(raw_s or "{}").get("clients") or []
        except Exception:
            continue
        for c in cls:
            em = (c.get("email") or "").strip()
            if em and em.lower() not in seen:
                seen[em.lower()] = {
                    "email": em,
                    "subId": c.get("subId") or "",
                    "id": c.get("id") or "",
                    "password": c.get("password") or "",
                    "auth": c.get("auth") or "",
                    "limitIp": int(c.get("limitIp") or 0),
                    "totalGB": int(c.get("totalGB") or 0),
                    "expiryTime": int(c.get("expiryTime") or 0),
                    "enable": bool(c.get("enable", True)),
                }
    rows = list(seen.values())
db.close()

added = skipped = 0
for r in rows:
    email = re.sub(r"\s+", "_", r["email"].strip())
    if not email or email.lower() in existing_emails or re.search(r"-awg[0-9]*$", email):
        skipped += 1
        continue
    client = {
        "email": email,
        "subId": r["subId"],
        "id": r["id"],
        "password": r["password"],
        "auth": r["auth"],
        "limitIp": r["limitIp"],
        "totalGB": r["totalGB"],
        "expiryTime": r["expiryTime"],
        "enable": r["enable"],
        "flow": "xtls-rprx-vision",
        "comment": "waga",
    }
    api("POST", "clients/add", {"client": client, "inboundIds": main_ids})
    if len(awg) > 1 and client["subId"]:
        awg2 = {
            "email": f"{email}-awg",
            "subId": f"{client['subId']}-awg",
            "limitIp": client["limitIp"],
            "totalGB": client["totalGB"],
            "expiryTime": client["expiryTime"],
            "enable": client["enable"],
            "comment": "waga",
        }
        try:
            api("POST", "clients/add", {"client": awg2, "inboundIds": [awg[1]]})
        except Exception as e:
            print(f"  ! AWG 3.1 для {email}: {e}")
    existing_emails.add(email.lower())
    added += 1
    print(f"  ✅ {email} (subId={client['subId'] or 'новый'}, limitIp={client['limitIp']})")
print(f"\nГотово: перенесено {added}, пропущено {skipped}.")
PY
}

cmd_del() {
  local name=${1:-} ans=""
  valid_name "$name"
  [[ -n $(client "$name") ]] || die "Нет пользователя $name"
  if [[ ${2:-} != -y && -t 0 ]]; then
    read -rp "Удалить $name со всех протоколов? [y/N] " ans
    [[ $ans =~ ^[yYдД]$ ]] || { echo "Отменено."; return; }
  fi
  local e
  for e in $(emails_of "$name"); do api POST "clients/del/$e" >/dev/null; done
  say "Пользователь $name удалён, его подписка больше не работает."
}

# ---------- версия и обновление ----------

# Открытый SSH-ключ (ssh-ed25519) для проверки подписанных релизов WAGA.
# Оставьте пустым, если обновления не используются, или впишите свой ключ:
WAGA_SIG_NS="waga-release"
WAGA_SIG_ID="waga-release@3x-ui-waga"
WAGA_MANUAL=/etc/waga/manual-update
WAGA_UPDATE_LOG=/var/log/waga-update.log

xray_version() {
  local b
  for b in /usr/local/x-ui/bin/xray-linux-*; do [[ -x $b ]] && "$b" version 2>/dev/null | awk 'NR==1 {print "v" $2}'; return; done
}
remote_version() { curl -fsS -m "${1:-5}" "$WAGA_RAW/VERSION" 2>/dev/null | tr -d '[:space:]'; }
newer() { [[ $1 != "$2" && $(printf '%s\n%s\n' "$1" "$2" | sort -V | tail -1) == "$1" ]]; }  # $1 новее $2?
auto_enabled() { systemctl is-enabled -q waga-update.timer 2>/dev/null; }

# Раз в сутки узнаём последнюю версию (не дольше 3 секунд) и подсказываем обновиться.
update_hint() {
  local latest=""
  if [[ ! -f $WAGA_LATEST ]] || (($(date +%s) - $(stat -c %Y "$WAGA_LATEST") > 86400)); then
    latest=$(remote_version 3) || true
    [[ $latest =~ ^[0-9]+(\.[0-9]+)+$ ]] && echo "$latest" >"$WAGA_LATEST" || touch "$WAGA_LATEST"
  fi
  latest=$(cat "$WAGA_LATEST" 2>/dev/null || true)
  if [[ -n $latest ]] && newer "$latest" "$WAGA_VERSION"; then
    echo
    if auto_enabled; then
      echo "${Y}↑ Вышла версия $latest${N} (у вас $WAGA_VERSION). Встанет сама этой ночью или сейчас: ${B}waga → Обновить waga и подписку${N}"
    else
      echo "${Y}↑ Доступна версия $latest${N} (у вас $WAGA_VERSION). Обновить: ${B}waga → Обновить waga и подписку${N}"
    fi
  fi
}

cmd_version() {
  echo "WAGA · Дядя Вова VPN $WAGA_VERSION"
  echo "${D}панель 3X-UI $(/usr/local/x-ui/x-ui -v 2>/dev/null | head -1 || echo '?'), ядро Xray $(xray_version)${N}"
  if auto_enabled; then echo "${D}автообновление: включено (только подписанные релизы), журнал $WAGA_UPDATE_LOG${N}"
  else echo "${D}автообновление: выключено, включить: waga → Автообновление${N}"; fi
  update_hint
}

# Что нового в версии $1 – из CHANGELOG.md, без разметки.
changelog_of() {
  curl -fsS -m 5 "$WAGA_RAW/CHANGELOG.md" 2>/dev/null | awk -v v="## v$1" '
    index($0, v) == 1 { on = 1; t = substr($0, length(v) + 1); sub(/^[: ]+/, "", t); if (t != "") print t; next } on && /^## / { exit } on' | sed -E 's/ ?Спасибо .*$//; s/\[([^]]*)\]\([^)]*\)/\1/g; s/\*\*//g; s/`//g' | grep -v '^[[:space:]]*$' | head -40 || true
}

# Скачивает релиз $1 в каталог $2 и проверяет: подпись SHA256SUMS нашим ключом, версию
# внутри подписанного файла и SHA256 каждого файла. Любое несовпадение – отказ.

# Юнит waga-sub: без root (DynamicUser), конфиг и сертификат – через LoadCredential.
# Сертификат Let's Encrypt на IP продлевается раз в несколько дней, поэтому при отдельном
# порте waga-sub перезапускается раз в сутки и берёт свежий.
waga_sub_unit() { # путь-к-сертификату путь-к-ключу (пусто – за nginx)
  cat <<UNIT
[Unit]
Description=waga-sub: подписка с учётом приложения (WAGA · Дядя Вова VPN)
After=network-online.target x-ui.service
Wants=network-online.target

[Service]
ExecStart=/usr/bin/python3 /usr/local/lib/waga-sub/waga_sub.py
Restart=on-failure
RestartSec=5
DynamicUser=yes
LoadCredential=config.json:/etc/waga-sub/config.json
${1:+LoadCredential=cert.pem:$1}
${2:+LoadCredential=key.pem:$2}
NoNewPrivileges=true
ProtectSystem=strict
ProtectHome=yes
PrivateTmp=true
PrivateDevices=true
ProtectProc=invisible
ProtectKernelTunables=true
ProtectKernelModules=true
ProtectControlGroups=true
RestrictAddressFamilies=AF_INET AF_INET6 AF_UNIX
CapabilityBoundingSet=CAP_NET_BIND_SERVICE
AmbientCapabilities=CAP_NET_BIND_SERVICE
MemoryMax=128M
TasksMax=64
LockPersonality=yes
RestrictSUIDSGID=yes
ProtectClock=yes
UMask=0077

[Install]
WantedBy=multi-user.target
UNIT
}

# Хвост журнала waga-sub для сообщения об откате: без адресов и пути подписки (ссылки и строка «слушает …»).
# Пустой журнал или все строки отфильтрованы – не ошибка: под set -e и pipefail откат иначе оборвался бы.
sub_journal() {
  { journalctl -u waga-sub -n 5 --no-pager -o cat 2>/dev/null || true; } | { grep -v -e 'https\?://' -e 'слушает' || true; } \
    | tail -n 2 | tr '\n' ' ' | cut -c1-200
}

# Подписка отвечает? Берём настоящего пользователя и спрашиваем waga-sub изнутри сервера.
# Код ответа последней попытки остаётся в SUB_LAST_CODE (000 – соединения не было). С аргументом alive
# проверяем только, что служба жива и слушает порт (когда подписка не отвечала ещё до обновления).
SUB_LAST_CODE=""
sub_ok() {
  local cfg=/etc/waga-sub/config.json port path scheme=http sid i code
  port=$(jq -r '.port' "$cfg"); path=$(jq -r '.path' "$cfg")
  [[ -n $(jq -r '.cert // empty' "$cfg") ]] && scheme=https
  sid=$(clients 2>/dev/null | jq -r '[.[] | .subId // empty | select(. != "")][0] // empty' 2>/dev/null || true)
  [[ ${1:-} == alive ]] && sid=""
  SUB_LAST_CODE=""
  for i in $(seq 1 10); do
    if [[ -n $sid ]]; then
      code=$(curl -sSk -m 5 -o /dev/null -w '%{http_code}' -A "Happ/1.0" "$scheme://127.0.0.1:$port$path$sid" 2>/dev/null || true)
      SUB_LAST_CODE=${code:-000}
      [[ $SUB_LAST_CODE =~ ^[23][0-9][0-9]$ ]] && return 0
    else
      # Пользователей нет – достаточно, что служба жива и слушает порт.
      systemctl is-active -q waga-sub && ss -Hltn "sport = :$port" | grep -q . && return 0
    fi
    sleep 1
  done
  return 1
}

# Проверка необходимости обновления конфигурации служб WAGA.
needs_migration() {
  [[ -f /etc/cron.d/waga-xui-menu ]] && return 0
  [[ -f /etc/systemd/system/waga-sub.service ]] && ! grep -q '^DynamicUser=yes' /etc/systemd/system/waga-sub.service && return 0
  [[ ! -f $WAGA_MANUAL ]] && ! auto_enabled && return 0
  limit_timer_enabled || return 0
  mt_needs && return 0
  [[ -f /etc/waga-sub/config.json ]] && ! jq -e 'has("extra_paths")' /etc/waga-sub/config.json >/dev/null 2>&1 && return 0
  return 1
}

# Автообновление: раз в сутки ночью со случайной задержкой, чтобы тысячи серверов не шли
# на GitHub в одну минуту. Ставит только подписанные релизы и только waga и waga-sub.
auto_on() {
  cat >/etc/systemd/system/waga-update.service <<UNIT
[Unit]
Description=WAGA · Дядя Вова VPN: автообновление waga и waga-sub (только подписанные релизы)
After=network-online.target
Wants=network-online.target

[Service]
Type=oneshot
ExecStart=/usr/local/bin/waga update --unattended
StandardOutput=append:$WAGA_UPDATE_LOG
StandardError=append:$WAGA_UPDATE_LOG
UNIT
  cat >/etc/systemd/system/waga-update.timer <<'UNIT'
[Unit]
Description=WAGA · Дядя Вова VPN: проверка обновлений раз в сутки

[Timer]
OnCalendar=*-*-* 03:00:00
RandomizedDelaySec=3h
Persistent=true

[Install]
WantedBy=timers.target
UNIT
  rm -f "$WAGA_MANUAL"
  systemctl daemon-reload
  systemctl enable --now waga-update.timer >/dev/null 2>&1
}

auto_off() {
  systemctl disable --now waga-update.timer >/dev/null 2>&1 || true
  install -d -m 700 /etc/waga
  touch "$WAGA_MANUAL"
}

cmd_update() {
  local force="" unattended=no latest tmp panel=no
  while [[ $# -gt 0 ]]; do
    case $1 in
      --force) force=yes ;;
      --panel) panel=yes ;;
      --auto) auto_on; say "Автообновление включено: раз в сутки ночью, только подписанные релизы. Журнал: $WAGA_UPDATE_LOG"; return ;;
      --manual) auto_off; say "Автообновление выключено. Обновлять вручную: waga → Обновить waga и подписку. Включить снова: waga → Автообновление"; return ;;
      --unattended) unattended=yes ;;
      *) die "Неизвестный параметр: $1 (waga update [--panel | --force | --auto | --manual])" ;;
    esac
    shift
  done
  [[ $panel == no ]] || { panel_update ${force:+--force}; return; }
  # Ночной запуск и ручной не должны встретиться.
  exec 9>/run/waga-update.lock
  flock -n 9 || die "Обновление уже идёт."
  [[ $unattended == yes ]] && echo "--- $(date '+%F %T') waga $WAGA_VERSION: проверяю обновления"
  # Ночной запуск убирает прежние имена сайта, у которых закончился льготный срок (waga net site).
  (grace_cleanup) || true

  latest=$(remote_version) || true
  [[ $latest =~ ^[0-9]+(\.[0-9]+)+$ ]] || die "Не удалось узнать последнюю версию: GitHub недоступен с сервера. Попробуйте позже."
  echo "$latest" >"$WAGA_LATEST"
  # Откатить на старую версию нельзя даже с подписью: только вперёд или та же.
  newer "$WAGA_VERSION" "$latest" && die "На GitHub версия $latest старше вашей $WAGA_VERSION – ничего не делаю."
  if ! newer "$latest" "$WAGA_VERSION" && [[ $force != yes ]] && ! needs_migration; then
    say "У вас последняя версия: $WAGA_VERSION."
    [[ $unattended == yes ]] || echo "${D}Переустановить файлы waga той же версии: waga → Обновить waga и подписку${N}"
    return
  fi
  if [[ $latest == "$WAGA_VERSION" ]]; then say "Применяю исправления версии $latest"; else say "WAGA · Дядя Вова VPN $WAGA_VERSION → $latest"; fi
  tmp=$(mktemp -d)
  # shellcheck disable=SC2064 # путь подставляем сразу: при выходе локальной переменной уже нет
  trap "rm -rf -- '$tmp'" EXIT
  spin_start "Скачиваю релиз и проверяю подпись"
  fetch_release "$tmp" "v${latest#v}" || { spin_stop; die "Сервер не тронут."; }
  spin_stop
  bash -n "$tmp/scripts/waga.sh" "$tmp/scripts/waga-install.sh" "$tmp/tools/core-compat.sh" \
    && python3 -c 'import ast,sys; [ast.parse(open(p, encoding="utf-8").read()) for p in sys.argv[1:]]' \
      "$tmp/scripts/waga-sub.py" "$tmp/tools/backup_crypto.py" "$tmp/tools/waga_bot.py" \
    || die "Файлы релиза не прошли проверку синтаксиса – сервер не тронут."

  # Подписка waga-sub: ставим новую, проверяем, что отвечает, иначе возвращаем старую.
  if [[ -f /usr/local/lib/waga-sub/waga_sub.py ]]; then
    # Отвечала ли подписка ДО замены: если нет (например, у встроенной подписки панели включён TLS), откат ничего не даст.
    local old_ok=yes sub_fail=no
    sub_ok || old_ok=no
    cp /usr/local/lib/waga-sub/waga_sub.py "$tmp/waga_sub.old"
    cp /etc/systemd/system/waga-sub.service "$tmp/waga-sub.service.old"
    install -m 644 "$tmp/scripts/waga-sub.py" /usr/local/lib/waga-sub/waga_sub.py
    # Юнит waga-sub работает без root: DynamicUser и LoadCredential.
    local c k
    c=$(jq -r '.cert // empty' /etc/waga-sub/config.json); k=$(jq -r '.key // empty' /etc/waga-sub/config.json)
    local sysv
    sysv=$(systemctl --version 2>/dev/null | awk 'NR == 1 {print $2}')
    if [[ $sysv =~ ^[0-9]+$ ]] && ((sysv < 247)); then
      # LoadCredential появился в systemd 247: на более старой юнит без root не запустится, оставляем прежний.
      warn "systemd $sysv старше 247: юнит waga-sub не меняю (подписка работает как раньше). Лучше перейти на Ubuntu 22.04+ или Debian 11+."
    else
      waga_sub_unit "$c" "$k" >/etc/systemd/system/waga-sub.service
      [[ -n $c ]] && echo '19 4 * * * root systemctl restart waga-sub >/dev/null 2>&1' >/etc/cron.d/waga-sub-cert
    fi
    systemctl daemon-reload
    if [[ $old_ok == no ]]; then
      warn "Подписка не отвечала и до обновления (код ${SUB_LAST_CODE:-нет ответа}). Что с сервером: waga → Проверка сервера, там же «Исправить безопасное»"
      if systemctl restart waga-sub && sleep 2 && sub_ok alive; then
        say "Подписка waga-sub обновлена и запущена (отвечать она начнёт после исправления: waga → Проверка сервера → Исправить безопасное)"
      else
        sub_fail=yes
      fi
    elif systemctl restart waga-sub && sleep 2 && sub_ok; then
      say "Подписка waga-sub обновлена и отвечает"
    else
      sub_fail=yes
    fi
    if [[ $sub_fail == yes ]]; then
      local why="код ${SUB_LAST_CODE:-нет ответа}"
      why+="; журнал: $(sub_journal)"
      warn "Причина: $why"
      install -m 644 "$tmp/waga_sub.old" /usr/local/lib/waga-sub/waga_sub.py
      install -m 644 "$tmp/waga-sub.service.old" /etc/systemd/system/waga-sub.service
      grep -q '^LoadCredential=cert.pem' "$tmp/waga-sub.service.old" || rm -f /etc/cron.d/waga-sub-cert
      systemctl daemon-reload
      systemctl restart waga-sub || true
      die "Новая подписка не ответила – вернул прежнюю, waga остался версии $WAGA_VERSION. Лог: journalctl -u waga-sub -n 30"
    fi
  fi

  # Синхронизация URL подписки в панели.
  local all uri
  all=$(api POST setting/all)
  uri=${SUB_BASE:-}
  if [[ $uri == https://* && $(jq -r '.subURI // ""' <<<"$all") != "$uri" ]]; then
    api POST setting/update "$(jq -c --arg u "$uri" '.subURI = $u' <<<"$all")" >/dev/null
    say "Ссылка подписки в панели: $uri…"
  fi
  # Убираем устаревший cron при наличии.
  rm -f /etc/cron.d/waga-xui-menu
  # Автообновление включено по умолчанию, пока его не выключили командой waga update --manual.
  [[ -f $WAGA_MANUAL ]] || auto_enabled || { auto_on; say "Включил автообновление: waga → Автообновление, чтобы выключить"; }

  # Общий лимит трафика: проверка раз в 5 минут.
  limit_timer_enabled || { limit_timer_on; say "Включил проверку общего лимита трафика (раз в 5 минут)"; }

  # Атомарная установка всех 9 проверенных компонентов релиза с контрольной точкой и проверкой версий.
  _waga_deploy_verified_assets "$tmp" "/" || die "Ошибка развёртывания файлов релиза — выполнен откат."
  if command -v systemctl >/dev/null 2>&1 && systemctl is-active --quiet waga-bot.service 2>/dev/null; then
    systemctl restart waga-bot.service >/dev/null 2>&1 || warn "Не удалось перезапустить waga-bot.service после обновления."
  fi
  # Новые пути подписки (Clash и JSON) подключает уже новая версия waga.
  /usr/local/bin/waga __subextra >/dev/null 2>&1 || warn "Дополнительные пути подписки не подключились: waga update --force"
  echo
  echo "${G}✓ Готово: WAGA · Дядя Вова VPN $latest.${N} Пользователи, ссылки и подписки не менялись."
  [[ $unattended == yes ]] && return
  local news
  news=$(changelog_of "$latest")
  if [[ -n $news ]]; then echo; echo "${B}Что нового в $latest${N}"; echo "$news"; fi
}

# ---------- проверка и починка ----------

# waga check только читает и показывает, что с сервером. waga fix чинит безопасное: перезапускает
# упавшие службы, возвращает права на файлы, включает автообновление, перечитывает сертификат.
CHECK_BAD=0; CHECK_WARN=0; CHECK_FIX=(); CHECK_QUIET=no; CHECK_DEEP=no
c_ok()   { [[ $CHECK_QUIET == yes ]] || printf '%s\n' "${G}✅${N} $*"; }
c_info() { [[ $CHECK_QUIET == yes ]] || printf '%s\n' "${D}ℹ  $*${N}"; }
c_warn() { printf '%s\n' "${Y}⚠${N}  $*"; CHECK_WARN=$((CHECK_WARN + 1)); }
c_bad()  { printf '%s\n' "${R}❌${N} ${*:2}"; CHECK_BAD=$((CHECK_BAD + 1)); [[ -z $1 ]] || CHECK_FIX+=("$1"); } # код-починки сообщение

# Сайт маскировки отвечает по TLS 1.3 и HTTP/2 (как требует REALITY)? Проверка с самого сервера.
sni_alive() { echo | timeout 8 openssl s_client -connect "$1:443" -servername "$1" -tls1_3 -alpn h2 2>/dev/null | grep -q 'ALPN protocol: h2'; }

# Порт подключения открыт? TCP и UDP смотрим отдельно: на 443/tcp сидит nginx, на 443/udp – Hysteria2.
inbound_listens() { # порт tcp|udp|both
  [[ $1 =~ ^[0-9]+$ ]] || return 1
  case $2 in
    tcp) ss -Hltn "sport = :$1" 2>/dev/null | grep -q . ;;
    udp) ss -Hlun "sport = :$1" 2>/dev/null | grep -q . ;;
    *) inbound_listens "$1" tcp && inbound_listens "$1" udp ;;
  esac
}

inbounds_down() { # [список-json] → «имя<TAB>порт<TAB>сеть» включённых подключений, чей порт никто не слушает
  local list=${1:-} name port proto net
  [[ -n $list ]] || list=$(api GET inbounds/list)
  while IFS=$'\t' read -r name port proto; do
    [[ -n $name ]] || continue
    net=$(port_net "$proto")
    inbound_listens "$port" "$net" || printf '%s\t%s\t%s\n' "$name" "$port" "${net/both/tcp+udp}"
  done < <(jq -r '.[] | select(.enable == true) | [.remark, .port, .protocol] | @tsv' <<<"$list")
}

xray_restart_core() { # только ядро, панель не трогаем; если API не ответил – вся служба
  if ! (api POST server/restartXrayService >/dev/null) 2>/dev/null; then
    systemctl restart x-ui; panel_healthy || true
  fi
  sleep 3
}

# Панель 3.9.0 меняет подключение на ходу через API ядра: старое удаляет, а новое с маскировкой Hysteria2
# ядро 26.6.27 не принимает (форматы настроек у панели и ядра разошлись), и порт закрывается. Сама панель
# ядро не перезапускает: config.json уже верный. Поэтому после правки сверяем порты и при нужде перезапускаем ядро.
xray_heal() { # «было-не-слушало» (вывод inbounds_down до правки)
  local before=${1:-} down new
  sleep 1
  down=$(inbounds_down 2>/dev/null) || return 0
  new=$(grep -vxF -f <(printf '%s\n' "$before") <<<"$down" || true)
  [[ -n $new ]] || return 0
  say "Ядро Xray не применило изменение на ходу ($(cut -f1 <<<"$new" | paste -sd, - | sed 's/,/, /g')) – перезапускаю ядро, подключения прервутся на пару секунд."
  xray_restart_core
  down=$(inbounds_down 2>/dev/null) || return 0
  new=$(grep -vxF -f <(printf '%s\n' "$before") <<<"$down" || true)
  [[ -z $new ]] || warn "После перезапуска ядра не слушают: $(cut -f1,2 <<<"$new" | tr '\t' ':' | paste -sd' ' -). Журнал: tail -n 30 /var/log/x-ui/3xui.log"
}

# Ядро Xray запущено и каждое включённое подключение слушает свой порт (при --deep – построчно).
check_xray() {
  local pid list name port proto net total=0 bad=0
  systemctl is-active -q x-ui || return 0 # про службу сказано выше
  pid=$(systemctl show -p MainPID --value x-ui 2>/dev/null || true)
  if [[ $pid =~ ^[1-9][0-9]*$ ]] && pgrep -P "$pid" '^xray-linux-' >/dev/null 2>&1; then c_ok "ядро Xray запущено"
  else c_bad xray "ядро Xray не запущено (причина в журнале: tail -n 30 /var/log/x-ui/3xui.log)"; fi
  list=$(api GET inbounds/list 2>/dev/null) || return 0
  while IFS=$'\t' read -r name port proto; do
    [[ -n $name ]] || continue
    net=$(port_net "$proto"); net=${net/both/tcp+udp}; total=$((total + 1))
    if inbound_listens "$port" "${net/tcp+udp/both}"; then [[ $CHECK_DEEP != yes ]] || c_ok "$name: порт $port/$net слушает"
    else bad=1; c_bad xray "$name: порт $port/$net не слушает (подключение включено, но порт никто не открыл)"; fi
  done < <(jq -r '.[] | select(.enable == true) | [.remark, .port, .protocol] | @tsv' <<<"$list")
  ((bad)) || [[ $CHECK_DEEP == yes ]] || c_ok "все включённые подключения слушают свои порты ($total)"
}

# Подключения за nginx (слушают localhost): карта имён nginx должна совпадать с сайтами в подключениях
# (serverNames у REALITY и XHTTP, fakeTlsDomain у MTProto), а 443/tcp – кто-то слушать.
route_rows() { # «имя<TAB>порт» подключений за nginx
  api GET inbounds/list 2>/dev/null | jq -r '.[] | select(.listen == "127.0.0.1")
    | (.streamSettings | if type == "string" then fromjson else . end) as $st | (.settings | if type == "string" then fromjson else . end) as $se
    | (if .remark == "REALITY" or .remark == "XHTTP" then $st.realitySettings.serverNames[0] elif .protocol == "mtproto" then $se.fakeTlsDomain else null end) as $n
    | select($n != null) | [$n, .port] | @tsv' 2>/dev/null
}

check_routes() {
  local conf=/etc/nginx/waga-stream.conf rows name port bad=0 seen=" " q
  rows=$(route_rows) || return 0
  [[ -n $rows ]] || return 0 # режим с отдельными портами
  if [[ ! -f $conf ]]; then
    c_bad "" "подключения ждут nginx, а его конфига нет (waga-stream.conf): запустите установщик ещё раз: bash waga-install.sh"; return 0
  fi
  while IFS=$'\t' read -r name port; do
    [[ $name =~ $SNI_RE && $port =~ ^[0-9]+$ ]] || continue
    # Два подключения с одним именем в карте идут одной строкой (первого из них).
    if [[ $seen == *" $name "* ]]; then q=""; else q="127.0.0.1:$port;"; fi
    seen+="$name "
    if ! awk -v n="$name" -v p="$q" '$1 == n && (p == "" || $2 == p) {f = 1} END {exit !f}' "$conf"; then
      bad=1; c_bad route "карта nginx не знает сайт $name (порт $port): клиенты уйдут на заглушку"
    fi
  done <<<"$rows"
  # Старый процесс nginx работает и со сломанным конфигом, но первая же перезагрузка (или reload) его уронит.
  if ! nginx -t >/dev/null 2>&1; then
    bad=1; c_bad route "конфиг nginx не проходит проверку (nginx -t): сейчас работает прежний, но после перезагрузки nginx не поднимется"
  fi
  if ! inbound_listens 443 tcp; then bad=1; c_bad svc:nginx "порт 443/tcp никто не слушает: подключения за nginx недоступны"; fi
  ((bad)) || c_ok "карта nginx совпадает с сайтами подключений"
}

check_services() {
  local pid u
  if systemctl is-active -q x-ui; then c_ok "служба x-ui работает"; else c_bad svc:x-ui "служба x-ui не работает (journalctl -u x-ui -n 50)"; fi
  if [[ ${SINGLE:-no} == yes ]]; then
    if systemctl is-active -q nginx; then c_ok "nginx работает"; else c_bad svc:nginx "nginx не работает (journalctl -u nginx -n 50)"; fi
  fi
  if [[ -f /usr/local/lib/waga-sub/waga_sub.py ]]; then
    if systemctl is-active -q waga-sub; then
      c_ok "служба waga-sub работает"
      pid=$(systemctl show -p MainPID --value waga-sub 2>/dev/null || true)
      u=$(ps -o user= -p "$pid" 2>/dev/null | tr -d ' ' || true)
      if [[ -n $u && $u != root ]]; then c_ok "waga-sub работает не от root (пользователь $u)"; else c_bad "" "waga-sub работает от root – это небезопасно, обновите waga: waga → Обновить waga и подписку"; fi
    else
      c_bad svc:waga-sub "служба waga-sub не работает (journalctl -u waga-sub -n 50)"
    fi
  fi
  if auto_enabled; then c_ok "автообновление включено"
  elif [[ -f $WAGA_MANUAL ]]; then c_info "автообновление выключено вами (включить: waga → Автообновление)"
  else c_bad timer "автообновление не включено"; fi
  local novis
  novis=$(api GET inbounds/list 2>/dev/null | jq -r '[.[] | select(.remark == "REALITY") | (.settings | if type == "string" then fromjson else . end).clients[]? | select((.flow // "") == "")] | length' 2>/dev/null || echo 0)
  if [[ ${novis:-0} =~ ^[0-9]+$ ]] && ((novis > 0)); then c_info "у $novis польз. в REALITY не включён xtls-rprx-vision (включить: waga → Протоколы, порты и маскировка → Поток vision у REALITY)"; fi
  if limit_timer_enabled; then c_ok "проверка общего лимита трафика включена"
  else c_bad limit "проверка общего лимита трафика не включена (лимит у AmneziaWG считался бы отдельно)"; fi
}

check_versions() {
  local xv pv; xv=$(xray_version || true); pv=$(/usr/local/x-ui/x-ui -v 2>/dev/null | head -1 || true)
  c_info "waga $WAGA_VERSION, панель 3X-UI ${pv:-?}, ядро Xray ${xv:-?}"
  if [[ -n $xv ]] && newer "$xv" "$XRAY_PIN"; then
    c_warn "ядро Xray $xv новее проверенного (${XRAY_PIN#v}): клиенты на Mihomo и sing-box могут не подключаться к REALITY (waga → Проверка сервера → Исправить безопасное вернёт проверенное)"
    CHECK_FIX+=(core)
  fi
  if [[ -n $pv ]] && newer "v${pv#v}" "$XUI_PIN"; then
    c_warn "панель 3X-UI $pv новее проверенной (${XUI_PIN#v}): часть команд waga может работать иначе"
  elif [[ -n $pv && v${pv#v} != "$XUI_PIN" ]]; then
    c_info "панель 3X-UI $pv, проверена ${XUI_PIN#v}: обновить: waga → Обновить панель 3X-UI"
  fi
  if [[ -s $WAGA_LATEST ]] && newer "$(cat "$WAGA_LATEST")" "$WAGA_VERSION"; then
    c_info "вышла версия $(cat "$WAGA_LATEST"): waga → Обновить waga и подписку"
  fi
}

check_cert() {
  local cert end left
  cert=$(awk '$1 == "ssl_certificate" {sub(/;$/, "", $2); print $2; exit}' /etc/nginx/conf.d/waga.conf 2>/dev/null || true)
  [[ -n $cert ]] || cert=$(jq -r '.cert // empty' /etc/waga-sub/config.json 2>/dev/null || true)
  [[ -n $cert ]] || { c_info "сертификат не настроен (режим без TLS)"; return 0; }
  [[ -f $cert ]] || { c_bad cert "файл сертификата $cert из настроек не найден"; return 0; }
  if ! openssl x509 -in "$cert" -noout -checkend 0 >/dev/null 2>&1; then
    c_bad cert "сертификат $cert просрочен"
  else
    end=$(openssl x509 -in "$cert" -noout -enddate 2>/dev/null | cut -d= -f2)
    left=$((($(date -d "$end" +%s) - $(date +%s)) / 86400))
    if openssl x509 -in "$cert" -noout -checkend 86400 >/dev/null 2>&1; then c_ok "сертификат действителен ещё ~$left дн."
    else c_warn "сертификат истекает меньше чем через сутки: проверьте продление (acme.sh --cron)"; fi
  fi
}

check_exposure() {
  local bind f m bad=0
  # Панель наружу не торчит: за nginx или в режиме «только SSH-туннель».
  if [[ ${SINGLE:-no} == yes || ! -f /usr/local/lib/waga-sub/waga_sub.py ]]; then
    bind=$(ss -ltnH "sport = :$XUI_PANEL_PORT" 2>/dev/null | awk '{print $4}' || true)
    if [[ -z $bind ]]; then c_bad "" "панель не слушает порт $XUI_PANEL_PORT"
    elif grep -qv '^127\.0\.0\.1:' <<<"$bind"; then c_bad "" "панель слушает наружу ($(tr '\n' ' ' <<<"$bind")): в настройках 3X-UI укажите адрес 127.0.0.1"
    else c_ok "панель слушает только localhost"; fi
  fi
  if [[ ${SINGLE:-no} == yes ]]; then
    if ss -ltnH 'sport = :443' 2>/dev/null | grep -q .; then c_ok "порт 443/tcp слушается (nginx)"; else c_bad svc:nginx "порт 443/tcp никто не слушает"; fi
    if command -v ufw >/dev/null && ufw status 2>/dev/null | grep -q '^Status: active'; then
      if ufw status | grep -Eq '^443/tcp +ALLOW'; then c_ok "ufw пропускает 443/tcp"; else c_bad "" "ufw не пропускает 443/tcp: ufw allow 443/tcp"; fi
    fi
  fi
  for f in /etc/x-ui/install-result.env /etc/waga/waga.env /etc/waga/ddns.env /etc/waga-sub/config.json /root/waga.txt /root/cert/*/privkey.pem; do
    [[ -f $f ]] || continue
    m=$(stat -c %a "$f")
    [[ $m == 600 ]] || { c_bad perms "права на $f: $m (нужно 600)"; bad=1; }
  done
  ((bad)) || c_ok "файлы с паролями и ключами доступны только root"
}

# Ответ подписки похож на подписку: для Clash есть proxies, для остальных – ссылки (текстом или в base64).
sub_body_ok() { # файл приложение
  case $2 in
    clash*) grep -q '^proxies:' "$1" ;;
    *) grep -q '://' "$1" || base64 -d "$1" 2>/dev/null | grep -q '://' ;;
  esac
}

check_subscription() {
  local cfg=/etc/waga-sub/config.json port path scheme=http sid ua code size body up sub_cert
  [[ -f $cfg ]] || { c_info "подписка не установлена (режим без сертификата: используйте отдельные ссылки из /root/waga.txt)"; return 0; }
  port=$(jq -r '.port' "$cfg"); path=$(jq -r '.path' "$cfg")
  # Частая поломка: команда «x-ui cert» или меню панели включает TLS у встроенной подписки 3X-UI,
  # а waga-sub ходит к ней по http – подписка перестаёт отвечать.
  up=$(jq -r '.upstream // empty' "$cfg")
  sub_cert=$(api POST setting/all '{}' 2>/dev/null | jq -r '.subCertFile // empty' 2>/dev/null || true)
  if [[ $up == http://* && -n $sub_cert ]]; then
    c_bad subtls "у встроенной подписки 3X-UI включён TLS (сертификат $sub_cert), а waga-sub ходит к ней по http – подписка не отвечает"
  fi
  body=$(mktemp)
  [[ -n $(jq -r '.cert // empty' "$cfg") ]] && scheme=https
  sid=$(clients 2>/dev/null | jq -r '[.[] | .subId // empty | select(. != "")][0] // empty' 2>/dev/null || true)
  [[ -n $sid ]] || { c_info "пользователей нет, подписку проверить нечем"; return 0; }
  for ua in "Happ/1.0" "HiddifyNext/2.0" "v2rayN/7.0" "clash-verge/v2"; do
    : >"$body"
    code=$(curl -sgk -m 10 -A "$ua" -o "$body" -w '%{http_code}' "$scheme://127.0.0.1:$port$path$sid" 2>/dev/null || true)
    size=$(wc -c <"$body" | tr -d ' ')
    if [[ $code == 200 && ${size:-0} -gt 0 ]] && sub_body_ok "$body" "$ua"; then c_ok "подписка отвечает для $ua ($size байт)"
    elif [[ $code == 200 ]]; then c_bad svc:waga-sub "подписка для $ua: ответ 200, но в нём нет ссылок на подключения"
    else c_bad svc:waga-sub "подписка для $ua: HTTP ${code:-нет ответа}"; fi
  done
  rm -f "$body"
  if [[ ${SINGLE:-no} == yes ]]; then
    body=$(mktemp)
    code=$(curl -sk -m 10 -A "Happ/1.0" -o "$body" -w '%{http_code}' "https://127.0.0.1$path$sid" 2>/dev/null || true)
    if [[ $code == 200 ]] && sub_body_ok "$body" "Happ/1.0"; then c_ok "подписка отвечает и через nginx (443)"; else c_bad svc:nginx "подписка через nginx: HTTP ${code:-нет ответа} или ответ без ссылок (ищите причину выше)"; fi
    rm -f "$body"
  fi
}

check_masking() {
  local list line sni target host ips
  list=$(api GET inbounds/list 2>/dev/null) || { c_bad "" "не удалось получить подключения из панели (панель не отвечает?)"; return 0; }
  while IFS=$'\t' read -r name sni target; do
    [[ -n $sni ]] || continue
    if [[ $target == 127.0.0.1:* ]]; then
      ips=$(dns_a "$sni"); host=${HOST:-}
      if [[ -n $ips ]] && grep -qx "$host" <<<"$ips"; then c_ok "$name: свой домен $sni указывает на этот сервер"
      else c_bad "" "$name: свой домен $sni не указывает на этот сервер (A-запись: ${ips:-нет}, нужен $host)"; fi
    elif sni_alive "$sni"; then
      c_ok "$name: сайт маскировки $sni отвечает по TLS 1.3 и HTTP/2"
    else
      c_bad "" "$name: сайт маскировки $sni не отвечает по TLS 1.3 и HTTP/2 – смените его в панели 3X-UI"
    fi
  done < <(jq -r '.[] | select(.protocol == "vless") | (.streamSettings | if type == "string" then fromjson else . end) as $s
    | select($s.security == "reality") | [.remark, ($s.realitySettings.serverNames[0] // ""), ($s.realitySettings.target // "")] | @tsv' <<<"$list" 2>/dev/null || true)
  c_info "Проверка идёт с самого сервера: доступность из вашей сети она не покажет."
}

check_system() {
  local used
  if command -v timedatectl >/dev/null; then
    if [[ $(timedatectl show -p NTPSynchronized --value 2>/dev/null || true) == yes ]]; then c_ok "время синхронизировано"
    else c_warn "время не синхронизировано: при сильном сдвиге TLS и REALITY не работают (waga → Проверка сервера → Исправить безопасное включит синхронизацию)"; CHECK_FIX+=(ntp); fi
  fi
  used=$(df -P / | awk 'NR==2 {gsub("%", "", $5); print $5}')
  if ((${used:-0} >= 95)); then c_warn "диск заполнен на ${used}%"; else c_ok "место на диске: занято ${used:-?}%"; fi
}

# Маскировка: известный сайт на чужом IP и запасные порты, которые на посторонний запрос отвечают пустой страницей.
check_stealth() {
  local id kind remark sni names list
  while IFS=$'\t' read -r id kind remark sni; do
    [[ $kind == reality && -n $sni && $sni =~ $SNI_BRAND_RE ]] || continue
    same_net "$sni" || c_warn "$remark: $sni – известный сайт на чужом IP не годится для маскировки. Лучше сосед по подсети: waga → Протоколы, порты и маскировка → Сменить сайт маскировки"
  done < <(sni_targets 2>/dev/null || true)
  list=$(api GET inbounds/list 2>/dev/null) || return 0
  if jq -e 'any(.[]; .protocol == "hysteria" and .enable == true)' <<<"$list" >/dev/null && [[ -z $(hy_masq_state) ]]; then
    c_warn "Hysteria2 на посторонний HTTP/3-запрос отвечает не как сайт. Включить: waga → Протоколы, порты и маскировка → Hysteria2: ответ чужим запросам"
  fi
  if [[ -z $(jq -r '.subJsonDns // ""' <<<"$(api POST setting/all '{}' 2>/dev/null)" 2>/dev/null) ]]; then
    c_warn "DNS в подписке Xray JSON обычный (UDP 8.8.8.8). Включить DoH через прокси: waga → Протоколы, порты и маскировка → DNS в подписках (против утечек)"
  fi
  names=$(jq -r '[.[] | select(.enable == true and .listen != "127.0.0.1" and (.remark == "VLESS-WS" or .remark == "Trojan-gRPC" or .remark == "VMess-WS")) | .remark] | join(", ")' <<<"$list")
  [[ -z $names ]] || c_warn "$names открыты на своих портах и на посторонний запрос отвечают пустой страницей. Не нужны? waga → Протоколы, порты и маскировка → Выключить или включить протокол (режим «всё на 443» прячет их за сайтом)"
}


# ---------- GEMINI + AmneziaWG + Happ ----------
gemini_status_py() {
  python3 - "$1" <<'PY'
import json, sys
need = [
    "geosite:google-gemini", "domain:gemini.google.com", "domain:aistudio.google.com",
    "domain:generativelanguage.googleapis.com", "domain:alkalimining-pa.googleapis.com",
    "domain:proactivebackend-pa.googleapis.com",
]
try:
    cfg = json.loads(sys.argv[1]) if sys.argv[1] else {}
except Exception:
    print("0\tnone"); sys.exit(0)
found, tag = set(), "none"
for r in cfg.get("routing", {}).get("rules", []):
    doms = r.get("domain") or []
    hits = [d for d in need if d in doms]
    if hits:
        found.update(hits)
        if r.get("outboundTag"): tag = r["outboundTag"]
mode = tag
for o in cfg.get("outbounds", []):
    if o.get("tag") == tag:
        p = o.get("protocol", "")
        if p == "socks":
            s = (o.get("settings", {}).get("servers") or [{}])[0]
            mode = f"warp ({s.get('address','127.0.0.1')}:{s.get('port',40000)})"
        elif p == "freedom":
            mode = "ipv4 (UseIPv4)" if o.get("settings", {}).get("domainStrategy") == "UseIPv4" else "direct"
print(f"{len(found)}\t{mode}")
PY
}

gemini_patch_py() {
  python3 - "$1" "$2" "$3" <<'PY'
import json, sys
raw, mode, proxy = sys.argv[1], sys.argv[2], sys.argv[3]
doms = [
    "geosite:google-gemini", "domain:gemini.google.com", "domain:aistudio.google.com",
    "domain:generativelanguage.googleapis.com", "domain:alkalimining-pa.googleapis.com",
    "domain:proactivebackend-pa.googleapis.com",
]
cfg = json.loads(raw) if raw else {
    "log": {"access": "none", "dnsLog": False, "error": "", "loglevel": "warning"},
    "api": {"tag": "api", "services": ["HandlerService", "LoggerService", "StatsService", "RoutingService"]},
    "inbounds": [{"tag": "api", "listen": "127.0.0.1", "port": 62789, "protocol": "tunnel", "settings": {"rewriteAddress": "127.0.0.1"}}],
    "outbounds": [
        {"tag": "direct", "protocol": "freedom", "settings": {"domainStrategy": "AsIs"}},
        {"tag": "blocked", "protocol": "blackhole", "settings": {}},
    ],
    "routing": {"domainStrategy": "AsIs", "rules": [
        {"type": "field", "inboundTag": ["api"], "outboundTag": "api"},
        {"type": "field", "ip": ["geoip:private"], "outboundTag": "blocked"},
        {"type": "field", "protocol": ["bittorrent"], "outboundTag": "blocked"},
    ]},
    "stats": {},
}
outs = [o for o in cfg.get("outbounds", []) if o.get("tag") != "gemini-out"]
if mode == "warp":
    h, _, p = proxy.partition(":")
    outs.append({"tag": "gemini-out", "protocol": "socks", "settings": {"servers": [{"address": h or "127.0.0.1", "port": int(p or 40000)}]}})
elif mode == "direct":
    outs.append({"tag": "gemini-out", "protocol": "freedom", "settings": {}})
else:
    outs.append({"tag": "gemini-out", "protocol": "freedom", "settings": {"domainStrategy": "UseIPv4"}})
cfg["outbounds"] = outs
rt = cfg.setdefault("routing", {"domainStrategy": "AsIs", "rules": []})
rules = [r for r in rt.get("rules", []) if r.get("outboundTag") != "gemini-out"]
idx = 1 if (rules and rules[0].get("outboundTag") == "api") else 0
rules.insert(idx, {"type": "field", "domain": doms, "outboundTag": "gemini-out"})
rt["rules"] = rules
print(json.dumps(cfg, ensure_ascii=False, indent=2))
PY
}


# ---------- Автоустановка Cloudflare WARP (SOCKS5 127.0.0.1:40000) ----------

warp_status() {
  local trace ip warp_st
  if command -v warp-cli >/dev/null 2>&1 && systemctl is-active -q warp-svc 2>/dev/null; then
    trace=$(curl -4 -fsS -m 8 --socks5-hostname 127.0.0.1:40000 https://www.cloudflare.com/cdn-cgi/trace 2>/dev/null || true)
    if grep -q '^warp=on' <<<"$trace"; then
      ip=$(awk -F= '$1=="ip"{print $2}' <<<"$trace")
      printf '%s\n' "${G}✅${N} Cloudflare WARP (SOCKS5 127.0.0.1:40000): работает (IP: ${ip:-?})"
    else
      printf '%s\n' "${Y}⚠ ${N} Cloudflare WARP установлен, но прокси 127.0.0.1:40000 не отвечает"
    fi
  else
    printf '%s\n' "${D}ℹ ${N} Cloudflare WARP (127.0.0.1:40000): не установлен"
  fi
}

warp_install() {
  local os_id codename
  os_id=$(. /etc/os-release && echo "${ID:-ubuntu}")
  codename=$(. /etc/os-release && echo "${VERSION_CODENAME:-noble}")
  say "Устанавливаю Cloudflare WARP в режиме локального SOCKS5 (127.0.0.1:40000, без изменения маршрутов ОС)..."
  DEBIAN_FRONTEND=noninteractive apt-get -o DPkg::Lock::Timeout=180 update -qq >/dev/null 2>&1 || true
  DEBIAN_FRONTEND=noninteractive apt-get -o DPkg::Lock::Timeout=180 install -y -qq gnupg lsb-release curl >/dev/null 2>&1 || true
  curl -4fsSL https://pkg.cloudflareclient.com/pubkey.gpg | gpg --yes --dearmor -o /usr/share/keyrings/cloudflare-warp-archive-keyring.gpg \
    || die "Не удалось скачать ключ репозитория Cloudflare WARP."
  echo "deb [signed-by=/usr/share/keyrings/cloudflare-warp-archive-keyring.gpg] https://pkg.cloudflareclient.com/ ${codename} main" \
    >/etc/apt/sources.list.d/cloudflare-client.list
  DEBIAN_FRONTEND=noninteractive apt-get -o DPkg::Lock::Timeout=180 update -qq >/dev/null 2>&1 || true
  DEBIAN_FRONTEND=noninteractive apt-get -o DPkg::Lock::Timeout=180 install -y -qq cloudflare-warp >/dev/null \
    || die "Не удалось установить пакет cloudflare-warp (проверьте поддержку ${os_id}/${codename})."
  systemctl enable --now warp-svc >/dev/null 2>&1 || true
  sleep 2
  warp-cli --accept-tos registration new >/dev/null 2>&1 || true
  warp-cli --accept-tos mode proxy >/dev/null 2>&1 || die "Не удалось перевести WARP в режим proxy."
  warp-cli --accept-tos proxy port 40000 >/dev/null 2>&1 || die "Не удалось задать порт 40000 для WARP."
  warp-cli --accept-tos connect >/dev/null 2>&1 || die "Не удалось подключить WARP."
  sleep 3
  warp_status
}

warp_remove() {
  if command -v warp-cli >/dev/null 2>&1; then
    warp-cli --accept-tos disconnect >/dev/null 2>&1 || true
  fi
  systemctl disable --now warp-svc >/dev/null 2>&1 || true
  DEBIAN_FRONTEND=noninteractive apt-get -o DPkg::Lock::Timeout=180 purge -y -qq cloudflare-warp >/dev/null 2>&1 || true
  rm -f /etc/apt/sources.list.d/cloudflare-client.list /usr/share/keyrings/cloudflare-warp-archive-keyring.gpg
  say "Cloudflare WARP удалён."
}

# ---------- Режим совместимости старого пути подписки (/sub/) ----------

net_sub_legacy_status() {
  if [[ -f $SEC_NGX_DIR/30-sub-legacy.conf ]]; then
    printf '%s\n' "${G}✅${N} Совместимость старого пути /sub/: включена (клиенты со старыми ссылками /sub/<subId> работают)"
  else
    printf '%s\n' "${D}ℹ ${N} Совместимость старого пути /sub/: выключена"
  fi
}

net_sub_legacy() { # on|off|status
  local act=${1:-status} bak=""
  case ${act,,} in
    "" | status) net_sub_legacy_status ;;
    on)
      [[ ${SINGLE:-no} == yes && -f $PANEL_CONF ]] || die "Работает в режиме «всё на 443» с nginx."
      sec_nginx_ensure_hooks
      [[ -f $SEC_NGX_DIR/30-sub-legacy.conf ]] && { bak=$(mktemp); cp -p "$SEC_NGX_DIR/30-sub-legacy.conf" "$bak"; }
      cat >"$SEC_NGX_DIR/30-sub-legacy.conf" <<EOF
# WAGA: алиас старого пути /sub/<subId> на waga-sub (${SUB_PATH})
location ~ ^/sub/(.+)$ {
    include /etc/nginx/waga-limit.d/*.conf;
    proxy_pass http://127.0.0.1:$(jq -r ".port // 10460" /etc/waga-sub/config.json 2>/dev/null || echo 10460)${SUB_PATH}\$1;
    proxy_set_header Host \$host;
}
EOF
      sec_nginx_reload_or_rollback "$SEC_NGX_DIR/30-sub-legacy.conf" "$bak" || die "nginx не принял алиас /sub/."
      say "Совместимость /sub/ включена: старые ссылки https://${LINK_HOST:-$HOST}/sub/<subId> теперь работают." ;;
    off)
      rm -f "$SEC_NGX_DIR/30-sub-legacy.conf"
      command -v nginx >/dev/null 2>&1 && nginx -t >/dev/null 2>&1 && systemctl reload nginx >/dev/null 2>&1 || true
      say "Совместимость старого пути /sub/ выключена." ;;
    *) die "waga net sub-legacy [on|off|status]" ;;
  esac
}

net_gemini() {
  local act=${1:-show} addr=${2:-127.0.0.1:40000} all cur patched st cnt mode
  all=$(api POST setting/all '{}'); cur=$(jq -r '.xrayTemplateConfig // ""' <<<"$all")
  case ${act,,} in
    "" | show | status)
      st=$(gemini_status_py "$cur"); cnt=${st%%$'\t'*}; mode=${st#*$'\t'}
      echo "Маршрутизация GEMINI в панели 3X-UI: ${cnt}/6 доменов · выход: ${mode}"
      echo "  Домены: geosite:google-gemini, gemini.google.com, aistudio.google.com,"
      echo "          generativelanguage.googleapis.com, alkalimining-pa.googleapis.com, proactivebackend-pa.googleapis.com" ;;
    ipv4 | warp | direct)
      patched=$(gemini_patch_py "$cur" "${act,,}" "$addr") || die "Ошибка сборки конфига GEMINI."
      api POST setting/update "$(jq -c --arg t "$patched" '.xrayTemplateConfig = $t' <<<"$all")" >/dev/null || die "Панель не приняла конфиг GEMINI."
      xray_restart_core
      say "Домены GEMINI (6/6) прописаны в панели 3X-UI → outbound 'gemini-out' (${act,,})." ;;
    *) die "waga net gemini [show | ipv4 | warp [127.0.0.1:40000] | direct]" ;;
  esac
}

check_gemini() {
  local cur st cnt mode
  cur=$(api POST setting/all '{}' 2>/dev/null | jq -r '.xrayTemplateConfig // ""' 2>/dev/null || true)
  [[ -n $cur ]] || return 0
  st=$(gemini_status_py "$cur"); cnt=${st%%$'\t'*}; mode=${st#*$'\t'}
  if [[ $cnt == 6 ]]; then c_ok "панель 3X-UI: правило GEMINI активно (6/6 доменов → $mode)"
  else c_bad gemini "панель 3X-UI: правило GEMINI неполное (${cnt}/6) — исправить: waga net gemini ipv4"; fi
}

net_awg_obf() {
  local mode=${1:-} id=${2:-} list obf jmin s1 s2
  [[ $mode == classic || $mode == mid || $mode == full ]] || die "waga net awg classic|mid|full [id]"
  list=$(api GET inbounds/list)
  [[ -n $id ]] || id=$(jq -r '[.[] | select(.protocol == "amneziawg")][0].id // empty' <<<"$list")
  [[ -n $id ]] || die "На сервере нет AmneziaWG."
  r_rnd() { shuf -i "$1-$2" -n 1; }
  jmin=$(r_rnd 40 89); s1=$(r_rnd 15 150); s2=$(r_rnd 15 150)
  while ((s1 + 56 == s2)); do s2=$(r_rnd 15 150); done
  obf=$(jq -nc --argjson jc "$(r_rnd 3 6)" --argjson jmin "$jmin" --argjson jmax "$((jmin + $(r_rnd 50 250)))" --argjson s1 "$s1" --argjson s2 "$s2" \
    --arg h1 "$(r_rnd 5 536870911)" --arg h2 "$(r_rnd 536870912 1073741823)" --arg h3 "$(r_rnd 1073741824 1610612735)" --arg h4 "$(r_rnd 1610612736 2147483647)" \
    '{jc:$jc,jmin:$jmin,jmax:$jmax,s1:$s1,s2:$s2,h1:$h1,h2:$h2,h3:$h3,h4:$h4}')
  if [[ $mode == mid ]]; then
    obf=$(jq -c --argjson s3 "$(r_rnd 12 55)" --argjson s4 "$(r_rnd 12 27)" --arg i1 "<r $(r_rnd 32 256)>" '. + {s3:$s3,s4:$s4,i1:$i1}' <<<"$obf")
  elif [[ $mode == full ]]; then
    obf=$(jq -c --argjson s3 "$(r_rnd 12 55)" --argjson s4 "$(r_rnd 12 27)" --arg i1 "<r $(r_rnd 32 256)>" --arg hp "$(openssl rand -base64 32)" \
      '. + {h1:"1",h2:"2",h3:"3",h4:"4",s3:$s3,s4:$s4,i1:$i1,headerProtectionKey:$hp,contentPaddingAddition:"12-40",rekeyAfterTime:"110-140",rejectAfterTime:"180-250",rekeyTimeout:"4-7",keepaliveTimeout:"10-16",maxHandshakeAttempts:"20-40"}' <<<"$obf")
  fi
  inbound_patch "$id" '.settings |= ((if type == "string" then fromjson else . end) | .server |= (del(.s3,.s4,.i1,.i2,.i3,.i4,.i5,.headerProtectionKey,.contentPaddingAddition,.rekeyAfterTime,.rejectAfterTime,.rekeyTimeout,.keepaliveTimeout,.maxHandshakeAttempts) + $o))' --argjson o "$obf" \
    || die "Панель не приняла параметры AmneziaWG."
  say "Обфускация AmneziaWG (ID $id) → ${B}$mode${N}."
}

DEFAULT_HAPP_ROUTING="happ://routing/add/eyJEb21lc3RpY0ROU0RvbWFpbiI6Imh0dHBzOlwvXC83Ny44OC44LjhcL2Rucy1xdWVyeSIsIlJlbW90ZUROU0lwIjoiOC44LjguOCIsIlJlbW90ZUROU1R5cGUiOiJEb0giLCJHZW9zaXRlVXJsIjoiaHR0cHM6XC9cL2Nkbi5qc2RlbGl2ci5uZXRcL2doXC9oeWRyYXBvbmlxdWVcL3Jvc2NvbXZwbi1nZW9zaXRlQDIwMjYwNDE1MjIzNVwvcmVsZWFzZVwvZ2Vvc2l0ZS5kYXQiLCJHZW9pcFVybCI6Imh0dHBzOlwvXC9jZG4uanNkZWxpdnIubmV0XC9naFwvaHlkcmFwb25pcXVlXC9yb3Njb212cG4tZ2VvaXBAMjAyNjA0MTYwNTM3XC9yZWxlYXNlXC9nZW9pcC5kYXQiLCJEaXJlY3RTaXRlcyI6WyJnZW9zaXRlOnByaXZhdGUiLCJnZW9zaXRlOmNhdGVnb3J5LXJ1IiwiZ2Vvc2l0ZTp3aGl0ZWxpc3QiLCJnZW9zaXRlOm1pY3Jvc29mdCIsImdlb3NpdGU6YXBwbGUiLCJnZW9zaXRlOmVwaWNnYW1lcyIsImdlb3NpdGU6cmlvdCIsImdlb3NpdGU6ZXNjYXBlZnJvbXRhcmtvdiIsImdlb3NpdGU6c3RlYW0iLCJnZW9zaXRlOnR3aXRjaCIsImdlb3NpdGU6cGludGVyZXN0IiwiZ2Vvc2l0ZTpmYWNlaXQiXSwiR2xvYmFsUHJveHkiOnRydWUsIlJlbW90ZUROU0RvbWFpbiI6Imh0dHBzOlwvXC84LjguOC44XC9kbnMtcXVlcnkiLCJQcm94eVNpdGVzIjpbImdlb3NpdGU6Z29vZ2xlLXBsYXkiLCJnZW9zaXRlOmdpdGh1YiIsImdlb3NpdGU6dHdpdGNoLWFkcyIsImdlb3NpdGU6eW91dHViZSIsImdlb3NpdGU6dGVsZWdyYW0iXSwiUHJveHlJcCI6W10sIkRvbWVzdGljRE5TVHlwZSI6IkRvSCIsIkRvbWVzdGljRE5TSXAiOiI3Ny44OC44LjgiLCJEbnNIb3N0cyI6eyJsa2ZsMi5uYWxvZy5ydSI6IjIxMy4yNC42NC4xNzUiLCJsa25wZC5uYWxvZy5ydSI6IjIxMy4yNC42NC4xODEifSwiQmxvY2tTaXRlcyI6WyJnZW9zaXRlOndpbi1zcHkiLCJnZW9zaXRlOnRvcnJlbnQiLCJnZW9zaXRlOmNhdGVnb3J5LWFkcyJdLCJCbG9ja0lwIjpbXSwiTGFzdFVwZGF0ZWQiOjAsIkZha2VEbnMiOmZhbHNlLCJOYW1lIjoiUm9zY29tVlBOIiwiRGlyZWN0SXAiOlsiZ2VvaXA6cHJpdmF0ZSIsImdlb2lwOmRpcmVjdCJdLCJEb21haW5TdHJhdGVneSI6IklQSWZOb25NYXRjaCIsIlJvdXRlT3JkZXIiOiJibG9jay1wcm94eS1kaXJlY3QiLCJVc2VDaHVua0ZpbGVzIjp0cnVlfQ=="

net_happ() {
  install -d -m 755 /etc/waga-sub
  touch /etc/waga-sub/announce.txt /etc/waga-sub/extra_nodes.txt
  chmod 644 /etc/waga-sub/announce.txt /etc/waga-sub/extra_nodes.txt
  local rt_state="по умолчанию (RoscomVPN)"
  if [[ -f /etc/waga-sub/happ_routing.txt ]]; then
    local cur; cur=$(tr -d '\r\n' </etc/waga-sub/happ_routing.txt 2>/dev/null || true)
    case "${cur,,}" in
      ""|off|none|disabled|0) rt_state="выключена (off)" ;;
      *) rt_state="включена (/etc/waga-sub/happ_routing.txt)" ;;
    esac
  fi
  echo "1. Баннер Happ: /etc/waga-sub/announce.txt"
  echo "2. Внешние VPS: /etc/waga-sub/extra_nodes.txt"
  echo "3. Маршрутизация Happ / Incy: ${B}${rt_state}${N}"
  ask_num "1 – баннер, 2 – внешние ноды, 3 – маршрутизация Happ/Incy, Enter – назад: "
  case $REPLY in
    1) ${EDITOR:-nano} /etc/waga-sub/announce.txt; chmod 644 /etc/waga-sub/announce.txt ;;
    2) ${EDITOR:-nano} /etc/waga-sub/extra_nodes.txt; chmod 644 /etc/waga-sub/extra_nodes.txt ;;
    3)
      echo
      echo "  1. Включить профиль по умолчанию (RoscomVPN: РФ direct, YT/TG/GitHub proxy)"
      echo "  2. Вставить свою ссылку happ://routing/..."
      echo "  3. Отключить маршрутизацию по умолчанию (off)"
      ask_num "Выбор [1-3]: "
      case $REPLY in
        1)
          printf '%s\n' "$DEFAULT_HAPP_ROUTING" >/etc/waga-sub/happ_routing.txt
          chmod 644 /etc/waga-sub/happ_routing.txt
          say "Маршрутизация Happ/Incy по умолчанию (RoscomVPN) включена."
          ;;
        2)
          ask_tty "Вставьте ссылку happ://routing/... : "
          [[ -n $REPLY ]] || die "Пустая строка."
          printf '%s\n' "$REPLY" >/etc/waga-sub/happ_routing.txt
          chmod 644 /etc/waga-sub/happ_routing.txt
          say "Своя маршрутизация Happ/Incy сохранена."
          ;;
        3)
          printf 'off\n' >/etc/waga-sub/happ_routing.txt
          chmod 644 /etc/waga-sub/happ_routing.txt
          say "Маршрутизация Happ/Incy по умолчанию отключена."
          ;;
      esac
      ;;
  esac
}


check_dns() {
  if getent ahostsv4 raw.githubusercontent.com >/dev/null 2>&1 || getent ahostsv4 github.com >/dev/null 2>&1; then
    c_ok "DNS на сервере работает"
  else
    c_bad dns "DNS на сервере не разрешает имена (waga fix пропишет 1.1.1.1 и 8.8.8.8)"
  fi
}

fix_dns() {
  say "Настраиваю рабочие DNS (1.1.1.1 и 8.8.8.8)"
  if systemctl is-active --quiet systemd-resolved 2>/dev/null; then
    mkdir -p /etc/systemd/resolved.conf.d
    printf '[Resolve]\nDNS=1.1.1.1 8.8.8.8\nFallbackDNS=9.9.9.9\n' >/etc/systemd/resolved.conf.d/waga-dns.conf
    systemctl restart systemd-resolved >/dev/null 2>&1 || true
    sleep 1
  else
    rm -f /etc/resolv.conf 2>/dev/null || true
    printf 'nameserver 1.1.1.1\nnameserver 8.8.8.8\n' >/etc/resolv.conf
  fi
}

run_checks() {
  CHECK_BAD=0; CHECK_WARN=0; CHECK_FIX=()
  check_services; check_xray; check_routes; check_grace; check_mtproto; check_versions; check_cert; check_exposure; check_subscription; check_masking; check_stealth; check_dns; check_gemini; check_system
}

# waga check --deep: подключения проверяются так, как это делает клиент, – с самого сервера.
# Порты (каждое включённое подключение должно слушать) – в check_xray, построчно. Сами подключения: настоящий клиент Xray
# ходит через REALITY (TCP и XHTTP) и Hysteria2 на публичный адрес сервера и открывает страницу через него.

# Отпечаток сертификата Hysteria2 из самого подключения: в ссылке его может не быть (сертификат Let's Encrypt или свой).
deep_hy_pin() {
  local f
  f=$(api GET inbounds/list 2>/dev/null | jq -r '[.[] | select(.protocol == "hysteria")][0] | (.streamSettings | if type == "string" then fromjson else . end).tlsSettings.certificates[0].certificateFile // empty' 2>/dev/null || true)
  [[ -r $f ]] && openssl x509 -in "$f" -noout -fingerprint -sha256 2>/dev/null | cut -d= -f2 | tr -d ':' | tr 'A-F' 'a-f'
  return 0
}

deep_client_config() { # ссылка порт-socks [отпечаток] → конфиг клиента Xray (печатает JSON); не 0 – проверять нечем
  python3 - "$1" "$2" "${3:-}" <<'PY'
import json, sys
from urllib.parse import urlparse, parse_qs, unquote
u = urlparse(sys.argv[1]); q = {k: v[0] for k, v in parse_qs(u.query).items()}
if u.scheme == "hysteria2":
    tls = {"serverName": q.get("sni", ""), "alpn": ["h3"], "fingerprint": q.get("fp", "chrome")}
    pin = q.get("pinSHA256") or (sys.argv[3] if len(sys.argv) > 3 else "")
    if not pin:
        sys.exit(1)
    tls["pinnedPeerCertSha256"] = pin
    print(json.dumps({"log": {"loglevel": "none"},
        "inbounds": [{"listen": "127.0.0.1", "port": int(sys.argv[2]), "protocol": "socks", "settings": {"udp": False}}],
        "outbounds": [{"protocol": "hysteria", "settings": {"version": 2, "address": u.hostname, "port": u.port},
            "streamSettings": {"network": "hysteria", "security": "tls", "tlsSettings": tls,
                               "hysteriaSettings": {"version": 2, "auth": u.username}}}]}))
    sys.exit(0)
if u.scheme != "vless" or q.get("security") != "reality":
    sys.exit(1)
net = q.get("type", "tcp")
st = {"network": net, "security": "reality", "realitySettings": {
    "serverName": q.get("sni", ""), "fingerprint": q.get("fp", "chrome"), "publicKey": q.get("pbk", ""),
    "shortId": q.get("sid", ""), "spiderX": unquote(q.get("spx", "/"))}}
if net == "xhttp":
    st["xhttpSettings"] = {"path": unquote(q.get("path", "/")), "mode": q.get("mode", "auto")}
user = {"id": u.username, "encryption": "none"}
if q.get("flow"):
    user["flow"] = q["flow"]
print(json.dumps({"log": {"loglevel": "none"},
    "inbounds": [{"listen": "127.0.0.1", "port": int(sys.argv[2]), "protocol": "socks", "settings": {"udp": False}}],
    "outbounds": [{"protocol": "vless", "settings": {"vnext": [{"address": u.hostname, "port": u.port, "users": [user]}]}, "streamSettings": st}]}))
PY
}

# Подключения клиентом, только итог (для проверки до и после обновления панели): 0 – всё подключается.
deep_probe() {
  CHECK_BAD=0; CHECK_WARN=0; CHECK_QUIET=yes
  deep_clients >/dev/null 2>&1 || true
  CHECK_QUIET=no
  ((CHECK_BAD == 0))
}

deep_clients() {
  local xray sid link name cfg port=18080 pid ok tmp hypin
  hypin=$(deep_hy_pin)
  xray=$(ls /usr/local/x-ui/bin/xray-linux-* 2>/dev/null | head -1)
  [[ -x $xray ]] || { c_warn "не нашёл Xray панели – подключения не проверил"; return 0; }
  command -v python3 >/dev/null || { c_warn "нет python3 – подключения не проверил"; return 0; }
  sid=$(clients 2>/dev/null | jq -r '[.[] | select(.enable == true and .subId != "") | .subId][0] // empty')
  [[ -n $sid ]] || { c_info "нет включённых пользователей – проверять подключения нечем (waga → Пользователи → Добавить)"; return 0; }
  tmp=$(mktemp -d)
  while IFS= read -r link; do
    name=${link#*@}; name=${name%%\?*}; name=${name##*:}
    if [[ $link == hysteria2://* ]]; then name="Hysteria2 (порт $name/udp)"; elif [[ $link == *type=xhttp* ]]; then name="XHTTP (порт $name)"; else name="REALITY (порт $name)"; fi
    port=$((port + 1)); cfg=$tmp/$port.json
    deep_client_config "$link" "$port" "$hypin" >"$cfg" 2>/dev/null || continue
    "$xray" run -c "$cfg" >/dev/null 2>&1 & pid=$!
    sleep 2; ok=no
    # Ядро панели после смены настроек перезапускается несколько секунд: даём до трёх попыток.
    for _ in 1 2 3; do
      curl -fsS -m 15 --socks5-hostname "127.0.0.1:$port" -o /dev/null https://www.cloudflare.com/cdn-cgi/trace 2>/dev/null && { ok=yes; break; }
      sleep 3
    done
    kill "$pid" 2>/dev/null; wait "$pid" 2>/dev/null || true
    if [[ $ok == yes ]]; then c_ok "$name: клиент подключился к серверу и открыл страницу"
    else c_bad "" "$name: клиент не смог подключиться и открыть страницу (проверьте waga → Протоколы, порты и маскировка → Сменить сайт маскировки, журнал: journalctl -u x-ui -n 30)"; fi
  done < <(collect_links "$sid" '^(vless://.*security=reality|hysteria2://)')
  rm -rf "$tmp"
  c_info "Проверка идёт с самого сервера: доступность из вашей сети она не покажет. Остальные протоколы проверены только по открытому порту."
}

# После успешной waga check --deep: сервер исправен, но проверка шла с него самого. Чем отличить сеть от клиента.
# Страницу по https отдаёт: «всё на 443» – nginx (сайт-заглушка), отдельные порты – waga-sub на порту подписки
# (на корень отвечает «404 Not Found», тоже ответ сервера). Без сертификата веб-страницы нет – проверяем SSH.
deep_hint() {
  local addr=${LINK_HOST:-$HOST} url="" page="страница сайта" port
  if [[ ${SINGLE:-no} == yes ]]; then
    url="https://$addr/"
  else
    port=$(jq -r 'select((.cert // "") != "") | .port // empty' /etc/waga-sub/config.json 2>/dev/null || true)
    [[ $port =~ ^[0-9]{1,5}$ ]] && { url="https://$addr:$port/"; page="страница «404 Not Found» (это ответ сервера, так и задумано)"; }
  fi
  echo
  echo "Сервер в порядке, но эта проверка идёт с самого сервера и доступность из вашей сети не показывает."
  if [[ -n $url ]]; then
    echo "Проверьте с устройства, где не подключается: откройте в браузере ${B}$url${N} (предупреждение о сертификате можно пропустить)."
    echo "  Открылась $page – сервер доступен, смотрите клиент: точное время на телефоне, Hysteria2 вместо TCP-протокола, другое приложение."
    echo "  Не открылась – трафик из этой сети до сервера не доходит: попробуйте другую сеть или другой адрес сервера."
  else
    echo "Проверьте из той сети, где не подключается: ${B}ssh root@$addr${N}."
    echo "  Подключилось – сервер доступен, смотрите клиент: точное время на телефоне, Hysteria2 вместо TCP-протокола, другое приложение."
    echo "  Не подключилось – трафик из этой сети до сервера не доходит: попробуйте другую сеть или другой адрес сервера."
  fi
}


# ---------- Мониторинг и самочувствие сервера (v1.3.0) ----------

cmd_speedtest() {
  echo "${B}⚡ Тест скорости канала VPS${N}"
  echo
  if command -v speedtest >/dev/null 2>&1; then
    speedtest --accept-license --accept-gdpr 2>/dev/null || speedtest
    return 0
  fi
  if command -v speedtest-cli >/dev/null 2>&1; then
    speedtest-cli --simple
    return 0
  fi
  say "Утилита speedtest не найдена — выполняю быстрый замер через Cloudflare (без установки лишних пакетов)..."
  local ping_ms dl_bps ul_bps dl_mb ul_mb
  ping_ms=$(curl -4 -o /dev/null -s -w '%{time_connect}' -m 8 https://speed.cloudflare.com/__down?bytes=1 2>/dev/null \
    | awk '{printf "%.1f", $1 * 1000}' || echo "?")
  spin_start "Замеряю скорость скачивания (25 МБ)..."
  dl_bps=$(curl -4 -o /dev/null -s -w '%{speed_download}' -m 25 "https://speed.cloudflare.com/__down?bytes=25000000" 2>/dev/null || echo 0)
  spin_stop
  spin_start "Замеряю скорость отдачи (10 МБ)..."
  ul_bps=$(dd if=/dev/zero bs=1M count=10 2>/dev/null | curl -4 -o /dev/null -s -w '%{speed_upload}' -m 25 --data-binary @- "https://speed.cloudflare.com/__up" 2>/dev/null || echo 0)
  spin_stop
  dl_mb=$(awk -v s="${dl_bps:-0}" 'BEGIN{printf "%.1f", (s*8)/1000000}')
  ul_mb=$(awk -v s="${ul_bps:-0}" 'BEGIN{printf "%.1f", (s*8)/1000000}')
  echo "  Пинг (TCP):   ${B}${ping_ms} мс${N}"
  echo "  Скачивание:   ${G}${B}${dl_mb} Мбит/с${N}"
  echo "  Отдача:       ${C}${B}${ul_mb} Мбит/с${N}"
  echo "  ${D}(Для официального Ookla Speedtest: apt install speedtest-cli)${N}"
}

cmd_resources() {
  echo "${B}📊 Потребление ресурсов сервера${N}"
  echo
  local up load mem_used mem_tot mem_pct disk_info disk_pct
  up=$(uptime -p 2>/dev/null || uptime | awk -F'up ' '{print $2}' | cut -d',' -f1)
  load=$(awk '{print $1, $2, $3}' /proc/loadavg 2>/dev/null || echo "?")
  read -r mem_used mem_tot mem_pct < <(free -m | awk '/^Mem:/ {printf "%d %d %.0f", $3, $2, ($3/$2)*100}')
  disk_info=$(df -h / | awk 'NR==2 {printf "%s / %s (%s)", $3, $2, $5}')
  disk_pct=$(df -P / | awk 'NR==2 {gsub("%","",$5); print $5}')
  echo "  Аптайм:       ${B}${up}${N}"
  echo "  Нагрузка CPU: ${B}${load}${N}  (ядер: $(nproc 2>/dev/null || echo '?'))"
  echo "  Память RAM:   ${B}${mem_used} / ${mem_tot} МБ (${mem_pct}%)${N}"
  if ((${disk_pct:-0} >= 85)); then
    echo "  Диск (/):     ${R}${B}${disk_info} — ВНИМАНИЕ: мало места!${N}"
  else
    echo "  Диск (/):     ${G}${disk_info}${N}"
  fi
  echo
  echo "${B}Процессы VPN-стека (CPU% / RAM% / RSS):${N}"
  ps -eo comm,%cpu,%mem,rss --sort=-%mem 2>/dev/null | awk '
    /^(xray-linux|x-ui|nginx|python3|mtg-linux)/ {
      printf "  %-18s CPU: %5s%%   RAM: %5s%%   (%5.1f МБ)\n", $1, $2, $3, $4/1024
      found=1
    }
    END { if (!found) print "  (процессы не найдены)" }
  ' | head -n 12
}

cmd_online() {
  echo "${B}📡 Живые подключения и онлайн-клиенты${N}"
  echo
  local onlines cnt tcp_est udp_cnt
  onlines=$(api POST "inbounds/onlines" '{}' 2>/dev/null || echo "[]")
  cnt=$(jq 'if type=="array" then length else 0 end' <<<"$onlines" 2>/dev/null || echo 0)
  echo "  Клиентов онлайн (по данным Xray): ${G}${B}${cnt}${N}"
  if ((cnt > 0)); then
    jq -r '.[]' <<<"$onlines" | sed 's/^/    • /'
  fi
  echo
  tcp_est=$(ss -Htn state established '( sport = :443 )' 2>/dev/null | wc -l | tr -d ' ')
  udp_cnt=$(ss -Hun '( sport = :443 or sport = :51821 or sport = :51822 )' 2>/dev/null | wc -l | tr -d ' ')
  echo "  Активных TCP-сессий на :443:      ${B}${tcp_est:-0}${N}"
  echo "  Активных UDP-сокетов (HY2/AWG):   ${B}${udp_cnt:-0}${N}"
  echo
  echo "${B}Топ-5 клиентов по общему трафику:${N}"
  clients 2>/dev/null | jq -r '
    map(select(.subId != null and (.email | test("-awg[0-9]*$") | not)))
    | map({email, used: ((.traffic.up // 0) + (.traffic.down // 0))})
    | sort_by(-.used) | .[:5][] | [.email, .used] | @tsv' 2>/dev/null | while IFS=$'\t' read -r em us; do
      [[ -n $em ]] && printf '  • %-20s %s\n' "$em" "$(human "${us:-0}")"
    done
}

# ---------- Брендирование подписки и заглушки (v1.3.0) ----------

net_brand_show() {
  local all title sup
  all=$(api POST setting/all '{}')
  title=$(jq -r '.subTitle // ""' <<<"$all")
  sup=$(jq -r '.subSupportUrl // ""' <<<"$all")
  echo "${B}🎨 Брендирование подписки и сайта-заглушки${N}"
  echo "  1. Название подписки (в клиентах): ${G}${title:-не задано}${N}"
  echo "  2. Контакты поддержки (Telegram):  ${C}${sup:-не задано}${N}"
  echo "  3. HTML-заглушка главного сайта:   /var/www/waga/index.html ($(wc -c </var/www/waga/index.html 2>/dev/null || echo 0) байт)"
}

net_brand() { # [title ТЕКСТ | support URL | stub-edit | stub-file ПУТЬ]
  local sub=${1:-} all
  case ${sub,,} in
    "" | show) net_brand_show ;;
    title)
      shift; local t="$*"
      [[ -n $t ]] || die "waga net brand title \"Новое название\""
      all=$(api POST setting/all '{}')
      api POST setting/update "$(jq -c --arg v "$t" '.subTitle = $v' <<<"$all")" >/dev/null || die "Панель не приняла название."
      say "Название подписки изменено на: ${B}$t${N}" ;;
    support)
      shift; local u="${1:-}"
      all=$(api POST setting/all '{}')
      api POST setting/update "$(jq -c --arg v "$u" '.subSupportUrl = $v' <<<"$all")" >/dev/null || die "Панель не приняла ссылку поддержки."
      if [[ -n $u ]]; then say "Ссылка поддержки установлена: ${B}$u${N}"; else say "Ссылка поддержки очищена."; fi ;;
    stub-edit)
      install -d -m 755 /var/www/waga
      ${EDITOR:-nano} /var/www/waga/index.html
      chmod 644 /var/www/waga/index.html
      [[ -n $(hy_masq_state) ]] && hy_masq on >/dev/null 2>&1 || true
      say "HTML-заглушка обновлена (и синхронизирована с Hysteria2)." ;;
    hide-email)
      all=$(api POST setting/all '{}')
      api POST setting/update "$(jq -c '.subEmailInRemark = false | .remarkModel = "-i" | .remarkTemplate = "{{INBOUND}}"' <<<"$all")" >/dev/null || die "Не удалось обновить формат имён."
      say "Имя пользователя убрано из названий подключений (оставлено только название сервера)." ;;
    stub-file)
      local f=${2:-}
      [[ -f $f && -r $f ]] || die "Файл не найден: $f"
      install -d -m 755 /var/www/waga
      install -m 644 "$f" /var/www/waga/index.html
      [[ -n $(hy_masq_state) ]] && hy_masq on >/dev/null 2>&1 || true
      say "HTML-заглушка заменена из файла $f." ;;
    *) die "waga net brand [show | title ТЕКСТ | support URL | stub-edit | stub-file ПУТЬ]" ;;
  esac
}

n_brand() {
  net_brand_show
  echo
  echo "  1. Изменить название подписки ${D}(отображается в Happ/v2rayN/NekoBox)${N}"
  echo "  2. Указать контакты поддержки ${D}(ссылка на Telegram, напр. https://t.me/user)${N}"
  echo "  3. Редактировать HTML-заглушку ${D}(/var/www/waga/index.html в nano)${N}"
  echo "  4. Загрузить свою HTML-заглушку из файла ${D}(указать путь к .html)${N}"
  echo "  5. Убрать имя клиента из названий подключений ${D}(Швеция вместо Швеция-admin)${N}"
  echo "  0. Назад"
  ask_num "Выбор [0-5]: "
  case $REPLY in
    1) ask_tty "Новое название подписки: "; [[ -n $REPLY ]] && net_brand title "$REPLY" ;;
    2) ask_tty "Ссылка на поддержку (пусто – убрать): "; net_brand support "${REPLY//[[:space:]]/}" ;;
    3) net_brand stub-edit ;;
    4) ask_tty "Путь к HTML-файлу: "; [[ -n ${REPLY//[[:space:]]/} ]] && net_brand stub-file "${REPLY//[[:space:]]/}" ;;
    5) net_brand hide-email ;;
  esac
}

cmd_check() {
  local deep=no
  [[ ${1:-} != --fix ]] || { shift; cmd_fix "$@"; return; }
  [[ ${1:-} != --deep ]] || deep=yes
  [[ -z ${1:-} || $deep == yes ]] || die "Команда: waga check [--deep | --fix]"
  echo "${B}waga check${N} – проверка сервера (ничего не меняет)"
  echo
  CHECK_DEEP=$deep
  # Прежние имена сайта с истёкшим льготным сроком (после waga net site) – единственное, что waga check убирает сам.
  (grace_cleanup) || true
  run_checks
  if [[ $deep == yes ]]; then echo; echo "${B}Подключения${N}"; deep_clients; fi
  echo
  if ((CHECK_BAD == 0)); then
    echo "${G}${B}Всё в порядке.${N}$( ((CHECK_WARN)) && echo " Предупреждений: $CHECK_WARN." || true)"
    [[ $deep == no ]] || deep_hint
  else
    echo "${R}${B}Проблем: $CHECK_BAD.${N} Безопасные исправления: ${B}waga → Проверка сервера → Исправить безопасное${N}."
    return 1
  fi
}

fix_action() { # код
  case $1 in
    svc:x-ui) say "Перезапускаю x-ui"; systemctl restart x-ui; sleep 3 ;;
    svc:nginx)
      if nginx -t >/dev/null 2>&1; then say "Перезапускаю nginx"; systemctl restart nginx
      else warn "Конфиг nginx не проходит проверку (nginx -t) – не трогаю, чтобы не сломать сервер."; fi ;;
    svc:waga-sub) say "Перезапускаю waga-sub"; systemctl restart waga-sub; sleep 2 ;;
    xray) say "Перезапускаю ядро Xray"; xray_restart_core ;;
    subtls)
      say "Убираю сертификат у встроенной подписки 3X-UI (TLS снимает nginx, waga-sub ходит по http)"
      local all upd
      all=$(api POST setting/all '{}')
      upd=$(jq -c '.subCertFile = "" | .subKeyFile = ""' <<<"$all")
      api POST setting/update "$upd" >/dev/null
      systemctl restart x-ui; sleep 4 ;;
    timer) say "Включаю автообновление"; auto_on ;;
    limit) say "Включаю проверку общего лимита трафика"; limit_timer_on ;;
    core) say "Возвращаю проверенное ядро Xray ${XRAY_PIN#v}"; pin_core || true ;;
    perms)
      say "Возвращаю права 600 на файлы с паролями и ключами"
      local f
      for f in /etc/x-ui/install-result.env /etc/waga/waga.env /etc/waga/ddns.env /etc/waga-sub/config.json /root/waga.txt /root/cert/*/privkey.pem; do
        if [[ -f $f ]]; then chmod 600 "$f"; fi
      done ;;
    cert)
      if nginx -t >/dev/null 2>&1; then say "Перечитываю сертификат в nginx"; systemctl reload nginx
      else warn "Конфиг nginx не проходит проверку – сертификат не перечитываю."; fi
      warn "Если сертификат всё ещё просрочен, запустите продление: ~/.acme.sh/acme.sh --cron" ;;
    dns) fix_dns ;;
    ntp) fix_ntp ;;
    route) fix_route ;;
    gemini) say "Восстанавливаю домены GEMINI в панели"; net_gemini ipv4 || true ;;
    mtproto) say "Чиню ссылку и секреты MTProto"; (mt_sync) || warn "Панель не приняла правку MTProto: ссылку берите из waga → Пользователи → Показать ссылки → Telegram" ;;
  esac
}

# Имена в карте nginx – по подключениям (строки ищем по внутреннему порту), с проверкой и откатом.
fix_route() {
  local conf=/etc/nginx/waga-stream.conf name port cbak g
  [[ -f $conf ]] || { warn "Нет $conf – запустите установщик ещё раз."; return 0; }
  # Строки льготных имён (прежний сайт после waga net site) ведут на тот же порт – их не переименовываем.
  g=" $(grace_rows | awk -F'\t' '{printf "%s ", $1}')"
  cbak=$(mktemp); cp -p "$conf" "$cbak"
  grep -q '^[[:space:]]*map_hash_bucket_size' "$conf" || { awk '{print} /^stream \{/ && !d {print "    map_hash_bucket_size 512;"; d=1}' "$conf" >"$conf.n" && cat "$conf.n" >"$conf"; rm -f "$conf.n"; }
  while IFS=$'\t' read -r name port; do
    [[ $name =~ $SNI_RE && $port =~ ^[0-9]+$ ]] || continue
    awk -v n="$name" -v p="127.0.0.1:$port;" -v g="$g" '$2 == p && $1 != "default" && !index(g, " " $1 " ") {printf "        %s %s\n", n, p; next} {print}' "$conf" >"$conf.n" && cat "$conf.n" >"$conf"; rm -f "$conf.n"
  done < <(route_rows)
  say "Сверяю карту nginx с сайтами подключений"
  if nginx -t >/dev/null 2>&1 && systemctl reload nginx; then rm -f "$cbak"
  else cat "$cbak" >"$conf"; rm -f "$cbak"; nginx -t >/dev/null 2>&1 && systemctl reload nginx || true; warn "nginx не принял новую карту – вернул прежнюю."; fi
}

# На минимальном Debian 13 нет клиента NTP, и «timedatectl set-ntp» отвечает «NTP not supported».
# Ставим systemd-timesyncd, но только если нет другого.
fix_ntp() {
  say "Включаю синхронизацию времени"
  timedatectl set-ntp true 2>/dev/null && return 0
  if other_ntp_installed; then
    warn "Время синхронизирует другой NTP-клиент (chrony или ntp) – проверьте, что его служба запущена."
    return 0
  fi
  say "Ставлю systemd-timesyncd"
  # timedatectl после установки ещё не видит новую службу, поэтому включаем её напрямую.
  if DEBIAN_FRONTEND=noninteractive apt-get -o DPkg::Lock::Timeout=120 install -y -qq systemd-timesyncd >/dev/null 2>&1 \
      && systemctl enable --now systemd-timesyncd >/dev/null 2>&1; then
    return 0
  fi
  warn "Не удалось включить синхронизацию времени. Поставьте клиент вручную: apt install systemd-timesyncd"
}

other_ntp_installed() {
  local p
  for p in chrony ntp ntpsec openntpd; do
    [[ $(dpkg-query -W -f='${Status}' "$p" 2>/dev/null) == "install ok installed" ]] && return 0
  done
  return 1
}

# Что чинить сейчас: если найдена причина (TLS у подписки), перезапуски waga-sub и nginx – лишь
# следствия: сначала лечим причину, потом проверяем заново.
fix_plan() {
  local c
  while IFS= read -r c; do
    if [[ $c == svc:waga-sub || $c == svc:nginx ]] && printf '%s\n' "${CHECK_FIX[@]}" | grep -qx subtls; then continue; fi
    echo "$c"
  done < <(printf '%s\n' "${CHECK_FIX[@]}" | sort -u)
}

cmd_fix() {
  local dry=no c pass plan
  case ${1:-} in --dry-run) dry=yes ;; "") ;; *) die "waga fix [--dry-run]" ;; esac
  echo "${B}waga fix${N} – безопасные исправления (службы, права, автообновление, сертификат, время)"
  echo
  CHECK_QUIET=yes; run_checks; CHECK_QUIET=no
  if ((${#CHECK_FIX[@]} == 0)); then
    if ((CHECK_BAD == 0)); then echo "${G}Чинить нечего: всё в порядке.${N}"; return 0; fi
    echo; echo "${Y}Auto-fix is not available for these items; see details above.${N}"; return 1
  # Автоматически эти проблемы не исправить, они описаны выше. Подробности: waga → Проверка сервера → Быстрая проверка${N}"; return 1
  fi
  if [[ $dry == yes ]]; then
    while IFS= read -r c; do echo "  будет сделано: $c"; done < <(fix_plan)
    return 0
  fi
  for pass in 1 2; do
    plan=$(fix_plan)
    [[ -n $plan ]] || break
    while IFS= read -r c; do fix_action "$c"; done <<<"$plan"
    CHECK_QUIET=yes; run_checks; CHECK_QUIET=no
    ((${#CHECK_FIX[@]})) || break
  done
  echo; echo "${B}Повторная проверка${N}"; echo
  run_checks
  echo
  if ((CHECK_BAD == 0)); then echo "${G}${B}Готово: всё в порядке.${N}"; else echo "${R}Осталось проблем: $CHECK_BAD.${N} Часть из них нужно решать вручную (см. выше)."; return 1; fi
}

# ---------- резервная копия ----------

# Что входит в копию: база панели (пользователи,
# ключи, подключения), настройки waga и waga-sub, nginx, сайт-заглушка, свои сертификаты.
# Сертификаты Let's Encrypt (на IP и на свой домен) не берём: на новом сервере он выпускается заново.
BACKUP_PATHS=(/etc/x-ui/install-result.env /etc/waga/waga.env /etc/waga-sub/config.json /etc/waga-sub/rules.yaml /etc/waga-sub/announce.txt /etc/waga-sub/extra_nodes.txt
  /etc/nginx/waga-stream.conf /etc/nginx/conf.d/waga.conf /var/www/waga /root/cert/self /root/cert/custom /root/waga.txt)

# Вернуть проверенное ядро Xray (панель 3.9 иногда отвечает ошибкой GitHub API, хотя ядро заменено, поэтому смотрим на версию).
pin_core() {
  local cur="" i
  (api POST "server/installXray/$XRAY_PIN" '{}' >/dev/null) 2>/dev/null || true
  for i in $(seq 1 30); do
    cur=$(xray_version || true)
    [[ $cur == "$XRAY_PIN" ]] && return 0
    sleep 2
  done
  warn "Не удалось вернуть ядро Xray $XRAY_PIN (сейчас ${cur:-?})."
  return 1
}

panel_healthy() { # ждём ответа панели до 60 секунд
  local i
  for i in $(seq 1 30); do
    curl -fsk -m 5 -o /dev/null -H @<(printf 'Authorization: Bearer %s\n' "$XUI_API_TOKEN") "$API/server/getNewUUID" 2>/dev/null && return 0
    sleep 2
  done
  return 1
}

# Обновление панели до проверенной версии. Делает только безопасную часть официального обновления:
# проверенный архив, замена файлов панели, миграция базы. Не трогает ядро Xray, сертификаты и настройки
# (официальный update.sh при отсутствии сертификата сам выпускает его и включает TLS, меняет ядро и ставит fail2ban).
panel_update() {
  local force=no a arch cur target=${XUI_PIN#v} tmp ts bak got want os_id keep_core
  for a in "$@"; do
    case $a in
      --force) force=yes ;;
      *) die "waga panel update [--force]" ;;
    esac
  done
  case "$(uname -m)" in x86_64 | amd64) arch=amd64 ;; aarch64 | arm64) arch=arm64 ;; *) die "Обновление панели умеет только amd64 и arm64." ;; esac
  cur=$(/usr/local/x-ui/x-ui -v 2>/dev/null | head -1 || true)
  [[ -n $cur ]] || die "Не удалось узнать версию панели."
  cur=${cur#v}
  if [[ $cur == "$target" && $force == no ]]; then
    say "Панель уже $target: это проверенная версия."
    return 0
  fi
  if newer "v$cur" "$XUI_PIN" && [[ $force == no ]]; then
    die "У вас панель $cur новее проверенной $target. Откат не поддерживается; если что-то не работает, пришлите вывод waga → Проверка сервера → Быстрая проверка."
  fi
  say "Обновляю панель 3X-UI $cur → $target (настройки, пользователи и ядро Xray сохраняются)"
  tmp=$(mktemp -d)
  # shellcheck disable=SC2064 # путь подставляем сразу
  trap "rm -rf -- '$tmp'" EXIT

  # 1. Архив и скрипт меню – только с совпавшей зашитой суммой.
  spin_start "Скачиваю панель 3X-UI"
  curl -fL --retry 3 -m 600 -o "$tmp/x-ui.tar.gz" "https://github.com/MHSanaei/3x-ui/releases/download/$XUI_PIN/x-ui-linux-$arch.tar.gz" 2>/dev/null \
    || die "Не удалось скачать панель с GitHub. Сервер не тронут."
  spin_stop
  got=$(sha256sum "$tmp/x-ui.tar.gz" | awk '{print $1}'); want=${XUI_TARBALL_SHA256[$arch]}
  [[ $got == "$want" ]] || die "Архив панели не совпал с проверенным (SHA256) – не ставлю. Сервер не тронут."
  curl -fsSL --retry 3 -m 60 -o "$tmp/x-ui.sh" "https://raw.githubusercontent.com/MHSanaei/3x-ui/$XUI_PIN/x-ui.sh" \
    || die "Не удалось скачать x-ui.sh. Сервер не тронут."
  [[ $(sha256sum "$tmp/x-ui.sh" | awk '{print $1}') == "$XUI_SH_SHA256" ]] || die "Скрипт меню x-ui не совпал с проверенным (SHA256) – не ставлю. Сервер не тронут."
  tar tzf "$tmp/x-ui.tar.gz" | grep -qE '^/|(^|/)\.\.(/|$)' && die "В архиве панели странные пути – не ставлю."
  tar xzf "$tmp/x-ui.tar.gz" -C "$tmp"
  [[ -s $tmp/x-ui/x-ui ]] || die "В архиве панели нет x-ui. Сервер не тронут."

  # Подключения клиентом до обновления: если они работали, после обновления должны работать так же, иначе вернём прежнюю панель.
  local pre=no
  deep_probe && pre=ok
  # 2. Копия на случай отката (база снимается средствами SQLite).
  ts=$(date +%Y%m%d-%H%M); bak=/root/x-ui-before-update-$ts
  install -d -m 700 "$bak/etc-x-ui"
  cp -a /usr/local/x-ui "$bak/usr-local-x-ui"
  cp -a /etc/x-ui/. "$bak/etc-x-ui/"
  cp -a /etc/systemd/system/x-ui.service "$bak/x-ui.service" 2>/dev/null || true
  cp -a /usr/bin/x-ui "$bak/x-ui.sh" 2>/dev/null || true
  python3 - /etc/x-ui/x-ui.db "$bak/x-ui.db" <<'PY' || die "Не удалось сохранить копию базы. Сервер не тронут."
import sqlite3, sys
src = sqlite3.connect("file:%s?mode=ro" % sys.argv[1], uri=True)
dst = sqlite3.connect(sys.argv[2]); src.backup(dst); dst.close(); src.close()
PY
  say "Копия прежней панели: $bak"

  # 3. Замена файлов. Ядро Xray (проверенное) оставляем: берём его из прежней установки.
  keep_core=$tmp/xray.keep
  cp -a "/usr/local/x-ui/bin/xray-linux-$arch" "$keep_core"
  systemctl stop x-ui
  pkill -f 'mtg-linux-[^ ]* run ' >/dev/null 2>&1 || true
  install -m 755 "$tmp/x-ui/x-ui" /usr/local/x-ui/x-ui.new && mv -f /usr/local/x-ui/x-ui.new /usr/local/x-ui/x-ui
  for f in "$tmp"/x-ui/bin/*; do
    case ${f##*/} in xray-linux-*) continue ;; esac
    cp -af "$f" /usr/local/x-ui/bin/
  done
  install -m 755 "$keep_core" "/usr/local/x-ui/bin/xray-linux-$arch"
  chmod +x "/usr/local/x-ui/bin/mtg-linux-$arch" 2>/dev/null || true
  rm -rf /usr/local/x-ui/bin/tuic-server /usr/local/x-ui/bin/tuic   # TUIC теперь встроен в панель
  install -m 755 "$tmp/x-ui.sh" /usr/local/x-ui/x-ui.sh
  install -m 755 "$tmp/x-ui.sh" /usr/bin/x-ui.new && mv -f /usr/bin/x-ui.new /usr/bin/x-ui
  os_id=$(. /etc/os-release && echo "${ID:-}")
  case $os_id in
    ubuntu | debian) [[ -f $tmp/x-ui/x-ui.service.debian ]] && install -m 644 "$tmp/x-ui/x-ui.service.debian" /etc/systemd/system/x-ui.service ;;
    *) warn "Файл службы не менял (система $os_id): оставил прежний." ;;
  esac
  chown -R root:root /usr/local/x-ui
  [[ -f /usr/local/x-ui/bin/config.json ]] && chmod 640 /usr/local/x-ui/bin/config.json
  systemctl daemon-reload
  /usr/local/x-ui/x-ui migrate >/dev/null 2>&1 || true
  systemctl enable x-ui >/dev/null 2>&1 || true
  systemctl start x-ui

  # 4. Проверка и откат при провале.
  if panel_healthy && [[ $(/usr/local/x-ui/x-ui -v 2>/dev/null | head -1) == "$target" ]] && { [[ $pre != ok ]] || { sleep 5; deep_probe; }; }; then
    systemctl is-active -q x-ui || true
    say "Панель обновлена до $target, ядро Xray ${XRAY_PIN#v} осталось."
    [[ $pre == ok ]] && say "Подключения клиентом после обновления работают (REALITY, XHTTP, Hysteria2)."
    echo "Копию прежней панели можно удалить, когда убедитесь, что всё работает: rm -rf $bak"
    echo "Проверить сервер: ${B}waga → Проверка сервера → Быстрая проверка${N}"
    return 0
  fi
  warn "Панель после обновления не отвечает или подключения клиентом не работают – возвращаю прежнюю."
  systemctl stop x-ui || true
  rm -rf /usr/local/x-ui && cp -a "$bak/usr-local-x-ui" /usr/local/x-ui
  cp -a "$bak/etc-x-ui/." /etc/x-ui/
  [[ -f $bak/x-ui.service ]] && cp -a "$bak/x-ui.service" /etc/systemd/system/x-ui.service
  [[ -f $bak/x-ui.sh ]] && install -m 755 "$bak/x-ui.sh" /usr/bin/x-ui
  systemctl daemon-reload; systemctl start x-ui || true
  die "Обновление не удалось, прежняя панель восстановлена ($cur). Копия: $bak. Лог: journalctl -u x-ui -n 50"
}

cmd_backup() {
  if _waga_find_backup_crypto >/dev/null 2>&1; then
    local arc
    arc=$(_waga_create_encrypted_backup_archive "/var/backups/waga") || return 1
    say "Зашифрованная резервная копия (AES-256-GCM + SQLite snapshot) создана: ${arc}"
    say "Ключ расшифровки: /etc/waga/backup.key (права 0600, храните в надёжном месте)."
    return 0
  fi
  _waga_legacy_cmd_backup "$@"
}

_waga_legacy_cmd_backup() {
  local out tmp p ssl=none c
  out=/root/waga-backup-$(date +%Y%m%d-%H%M).tar.gz
  tmp=$(mktemp -d)
  # shellcheck disable=SC2064 # путь подставляем сразу: при выходе локальной переменной уже нет
  trap "rm -rf -- '$tmp'" EXIT
  install -d -m 700 "$tmp/etc/x-ui"
  # Снимок базы средствами SQLite: панель продолжает работать, копия целая.
  python3 - /etc/x-ui/x-ui.db "$tmp/etc/x-ui/x-ui.db" <<'PY' || die "Не удалось скопировать базу панели."
import sqlite3, sys
src = sqlite3.connect("file:%s?mode=ro" % sys.argv[1], uri=True)
dst = sqlite3.connect(sys.argv[2])
src.backup(dst)
dst.close(); src.close()
PY
  # Льготные имена сайта (после waga net site) в копию не берём: на новом сервере карта nginx собирается без них.
  local -a gargs=()
  mapfile -t gargs < <(grace_rows | awk -F'\t' '{print $2 ":" $1}')
  if ((${#gargs[@]})); then
    python3 - "$tmp/etc/x-ui/x-ui.db" "${gargs[@]}" <<'PY' || warn "Не удалось убрать из копии прежние имена сайта. Лучше так: waga → Протоколы, порты и маскировка → Убрать прежние имена сайта, затем waga → Резервная копия ещё раз."
import json, sqlite3, sys
db = sqlite3.connect(sys.argv[1])
for a in sys.argv[2:]:
    i, n = a.split(":", 1)
    row = db.execute("SELECT stream_settings FROM inbounds WHERE id = ?", (int(i),)).fetchone()
    try:
        s = json.loads(row[0])
        names = s["realitySettings"]["serverNames"]
    except Exception:
        continue
    if isinstance(names, list) and n in names[1:]:
        s["realitySettings"]["serverNames"] = names[:1] + [x for x in names[1:] if x != n]
        db.execute("UPDATE inbounds SET stream_settings = ? WHERE id = ?", (json.dumps(s, ensure_ascii=False, indent=2), int(i)))
db.commit(); db.close()
PY
  fi
  # cp --parents с абсолютным путём падает («No such file»), если команду запустили не из «/» (например, из /root): копируем из корня.
  for p in "${BACKUP_PATHS[@]}"; do if [[ -e $p ]]; then (cd / && cp -a --parents "${p#/}" "$tmp"); fi; done
  # Какой сертификат был у панели и подписки – новый сервер должен получить такой же.
  c=$(jq -r '.cert // empty' /etc/waga-sub/config.json 2>/dev/null || true)
  [[ -z $c && -f /etc/nginx/conf.d/waga.conf ]] && c=$(awk '$1 == "ssl_certificate" {sub(/;$/, "", $2); print $2; exit}' /etc/nginx/conf.d/waga.conf)
  case $c in
    /root/cert/ip/*) ssl=ip ;;
    /root/cert/custom/*) ssl=custom ;;
  esac
  {
    printf 'BACKUP_WAGA_VERSION=%q\n' "$WAGA_VERSION"
    printf 'BACKUP_HOST=%q\n' "$HOST"
    printf 'BACKUP_SSL=%q\n' "$ssl"
    printf 'BACKUP_DATE=%q\n' "$(date +%F)"
  } >"$tmp/waga-backup.env"
  (umask 077; tar -czf "$out" -C "$tmp" .)
  chmod 600 "$out"
  say "Резервная копия: ${B}$out${N} ($(du -h "$out" | cut -f1))"
  echo
  echo "В ней ключи и пароли от сервера, храните её как пароль. Скачать к себе (на компьютере):"
  echo "  ${B}scp root@$HOST:$out .${N}"
  echo
}

# ---------- сайт маскировки: waga sni ----------

SNI_POOL=(dl.google.com www.amazon.com www.samsung.com www.yahoo.com www.microsoft.com www.cloudflare.com)

# --- поиск сайта-прикрытия среди соседей по подсети (общий код waga и установщика) ---

SNI_RE='^[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?)+$'

# Бесплатные и динамические имена (sslip.io, work.gd и т. п.) часто используют чужие прокси-серверы: под них маскироваться не стоит.
SNI_DYN_RE='(^|\.)(sslip\.io|nip\.io|xip\.io|traefik\.me|work\.gd|duckdns\.org|ddns\.net|hopto\.org|zapto\.org|myftp\.biz|dynu\.net|freeddns\.org|no-ip\.(org|biz|info)|nom\.za|tk|ml|ga|cf|gq)$'
# Известные сайты на чужом IP не подходят: сайт для маскировки должен быть «своим» для подсети сервера.
SNI_BRAND_RE='(^|\.)(google|googleapis|gstatic|youtube|microsoft|windows|apple|icloud|amazon|amazonaws|samsung|yahoo|cloudflare|facebook|instagram|netflix|github|telegram)\.[a-z.]+$'

# Имена с «сомнительными» словами не берём: брать такой сайт для маскировки неприятно и небезопасно для вас.
SNI_BAD_RE='(probiv|porn|xxx|sex|adult|casino|bet|vpn|proxy|torrent|crack|hack|warez|drug|weapon|leak|escort|gambl|poker)'

# У сайта настоящий сертификат: цепочка проходит проверку, имя совпадает.
sni_trusted() {
  echo | timeout 8 openssl s_client -connect "$1:443" -servername "$1" -verify_hostname "$1" -verify_return_error 2>/dev/null | grep -q 'Verification: OK'
}

# На «/» отвечает страница (2xx) или переход на этот же сайт; не за Cloudflare, не переход на чужой сайт.
sni_quality() {
  local out code loc
  out=$(curl -sS -m 10 -o /dev/null -D- "https://$1/" 2>/dev/null | tr -d '\r') || return 1
  code=$(awk 'NR == 1 {print $2}' <<<"$out")
  grep -qiE '^(server: cloudflare|cf-ray:)' <<<"$out" && return 1
  case $code in
    2??) return 0 ;;
    3??) loc=$(awk 'tolower($1) == "location:" {print $2; exit}' <<<"$out"); [[ $loc == /* || $loc =~ ^https?://(www\.)?${1#www.}(/|:|$) ]] ;;
    *) return 1 ;;
  esac
}

host_ip() { # IPv4 сервера
  local h=${HOST:-}
  if [[ $h =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]]; then echo "$h"; else getent ahostsv4 "$h" 2>/dev/null | awk 'NR == 1 {print $1}'; fi
}

# Тот же блок /23 (две соседние /24), что и у сервера.
same_net() { # имя
  local me ip a b c x y z
  me=$(host_ip); [[ -n $me ]] || return 1
  IFS=. read -r a b c _ <<<"$me"
  while read -r ip; do
    [[ -n $ip ]] || continue
    IFS=. read -r x y z _ <<<"$ip"
    [[ $x == "$a" && $y == "$b" && $((z >> 1)) == $((c >> 1)) ]] && return 0
  done < <(getent ahostsv4 "$1" 2>/dev/null | awk '{print $1}' | sort -u)
  return 1
}

# Имена из сертификатов соседних адресов /24: заходим на 443 без имени и читаем subjectAltName.
nearby_scan() { # основа "a.b.c"
  local me; me=$(host_ip)
  seq 1 254 | xargs -P 8 -I{} bash -c '
      ip=$1; [ "$ip" = "$2" ] && exit 0
      echo | timeout 4 openssl s_client -connect "$ip:443" -tls1_3 -alpn h2 2>/dev/null | openssl x509 -noout -ext subjectAltName 2>/dev/null \
        | tr "," "\n" | sed -n "s/^ *DNS://p"' _ "$1.{}" "$me" 2>/dev/null | sort -u | grep -E "$SNI_RE" | head -40 || true
}

# Подходящие сайты: сначала в /24 сервера, если пусто – во втором /24 того же /23. До 8 имён.
nearby_sites() {
  local me a b c base n names found=0
  set +e; trap - ERR   # выполняется в подпроцессе: сбой одной проверки не должен обрывать поиск
  me=$(host_ip)
  [[ $me =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]] || return 0
  IFS=. read -r a b c _ <<<"$me"
  for base in "$a.$b.$c" "$a.$b.$((c ^ 1))"; do
    names=$(nearby_scan "$base")
    for n in $names; do
      [[ $n == "$me" || $n =~ $SNI_DYN_RE || $n =~ $SNI_BRAND_RE || $n =~ $SNI_BAD_RE ]] && continue
      if same_net "$n" && sni_alive "$n" && sni_trusted "$n" && sni_quality "$n"; then echo "$n"; found=$((found + 1)); ((found >= 8)) && return 0; fi
    done
    ((found > 0)) && return 0
  done
  return 0
}

# Подключения, у которых есть сайт маскировки: id, вид (reality, mtproto, self – свой домен), название, сайт.
sni_targets() {
  api GET inbounds/list | jq -r '.[] | (.streamSettings | if type == "string" then fromjson else . end) as $s
    | (.settings | if type == "string" then fromjson else . end) as $c
    | if .protocol == "vless" and $s.security == "reality" then
        [.id, (if (($s.realitySettings.target // "") | startswith("127.0.0.1:")) then "self" else "reality" end), .remark, ($s.realitySettings.serverNames[0] // "")]
      elif .protocol == "mtproto" then [.id, "mtproto", .remark, ($c.fakeTlsDomain // "")]
      else empty end | @tsv'
}

sni_body() { # id вид новый-сайт [льготные имена, JSON-массив] → тело для inbounds/update
  api GET inbounds/list | jq -c --argjson id "$1" --arg k "$2" --arg n "$3" --argjson g "${4:-[]}" '.[] | select(.id == $id)
    | (.streamSettings | if type == "string" then fromjson else . end) as $s
    | (.settings | if type == "string" then fromjson else . end) as $c
    | (if $k == "reality" then ($s | .realitySettings.serverNames = ([$n] + ($g - [$n])) | .realitySettings.target = ($n + ":443")) else $s end) as $s2
    | (if $k == "mtproto" then ($c | .fakeTlsDomain = $n) else $c end) as $c2
    | {id, remark, enable, listen, port, protocol, expiryTime, total, settings: ($c2 | tojson), streamSettings: ($s2 | tojson),
       sniffing: (.sniffing | if type == "string" then . else tojson end)}'
}

# --- льготный срок для прежнего сайта (REALITY, XHTTP, REALITY-2) ---
# После waga net site у приложений ещё старая подписка с прежним именем сайта. Прежнее имя SNI_GRACE_DAYS дней остаётся
# в serverNames подключения и в карте nginx (на тот же внутренний порт), потом waga убирает его сам. MTProto – без льгот.
# Состояние – SNI_GRACE (только root). Панель берёт имя для ссылки случайно из serverNames, поэтому waga-sub получает
# карту «прежнее имя → нынешнее» (SNI_GRACE_SUB, только имена сайтов) и в подписку отдаёт нынешнее.
SNI_GRACE=/etc/waga/sni-grace.json
SNI_GRACE_SUB=/etc/waga-sub/sni-grace.json
SNI_GRACE_DAYS=7
SNI_GRACE_MAX=3

grace_rows() { # → «имя<TAB>id<TAB>до» из файла состояния, только строки, прошедшие проверку
  local name id until
  [[ -f $SNI_GRACE ]] || return 0
  while IFS=$'\t' read -r name id until; do
    [[ ${#name} -le 253 && $name =~ $SNI_RE && $id =~ ^[0-9]{1,9}$ && $until =~ ^[0-9]{1,12}$ ]] && printf '%s\t%s\t%s\n' "$name" "$id" "$until"
  done < <(jq -r '.[]? | select(type == "object") | [(.name // "" | tostring), (.inbound_id // "" | tostring), (.until // "" | tostring)] | @tsv' "$SNI_GRACE" 2>/dev/null || true)
  return 0
}

# Строки на входе → без истёкших, чужих подключений и исключённых имён, без дублей, не больше SNI_GRACE_MAX на подключение (новые важнее).
grace_merge() { # сейчас «id id…» «имя имя…»
  awk -F'\t' -v now="$1" -v ids=" $2 " -v skip=" $3 " 'NF == 3 && $3 + 0 > now + 0 && index(ids, " " $2 " ") && !index(skip, " " $1 " ") {
      k = $1 "\t" $2; if (!(k in u) || $3 + 0 > u[k] + 0) u[k] = $3 }
    END {for (k in u) print k "\t" u[k]}' | sort -t$'\t' -k2,2n -k3,3nr | awk -F'\t' -v max="$SNI_GRACE_MAX" '++c[$2] <= max'
}

grace_json() { # id < строки → JSON-массив льготных имён подключения
  awk -F'\t' -v id="$1" '$2 == id {print $1}' | jq -R . | jq -sc .
}

grace_gone() { # «было» «стало» «имя имя…» → имена из «было», которых нет в «стало» и в списке (для карты nginx)
  awk -F'\t' -v skip=" $3 " 'NR == FNR {if (NF == 3) k[$1] = 1; next} NF == 3 && !($1 in k) && !index(skip, " " $1 " ") && !s[$1]++ {print $1}' \
    <(printf '%s\n' "$2") <(printf '%s\n' "$1")
}

map_drop() { # файл имя… – убирает из карты nginx строки с этими именами
  local f=$1 t
  shift
  (($#)) || return 0
  t=$(mktemp)
  awk -v d=" $* " '$2 ~ /^127\.0\.0\.1:[0-9]+;$/ && index(d, " " $1 " ") {next} {print}' "$f" >"$t" && cat "$t" >"$f"
  rm -f "$t"
}

# Запись атомарно (tmp + mv): состояние – 600, карта для waga-sub (имена сайтов, не секрет) – 644. Пустой список – файлы убираются.
grace_save() { # < строки
  local rows tmp map
  rows=$(awk -F'\t' 'NF == 3')
  if [[ -z $rows ]]; then rm -f "$SNI_GRACE" "$SNI_GRACE_SUB"; return 0; fi
  install -d -m 700 "${SNI_GRACE%/*}"
  tmp=$(mktemp "${SNI_GRACE%/*}/.sni-grace.XXXXXX")
  jq -R -s -c 'split("\n") | map(select(length > 0) | split("\t") | {name: .[0], inbound_id: (.[1] | tonumber), until: (.[2] | tonumber)})' <<<"$rows" >"$tmp" \
    && chmod 600 "$tmp" && mv -f "$tmp" "$SNI_GRACE" || { rm -f "$tmp"; return 1; }
  [[ -d ${SNI_GRACE_SUB%/*} ]] || return 0
  map=$(api GET inbounds/list | jq -c --argjson r "$(grace_to_json <<<"$rows")" '
    [.[] | {id, p: ((.streamSettings | if type == "string" then (try fromjson catch {}) else . end).realitySettings.serverNames[0]? // "")}] as $ps
    | reduce $r[] as $e ({}; (($ps | map(select(.id == $e.inbound_id))[0].p) // "") as $p
        | if ($p | test("\\A[A-Za-z0-9.-]{1,253}\\z")) and $p != $e.name and (has($e.name) | not) then .[$e.name] = $p else . end)') || return 1
  tmp=$(mktemp "${SNI_GRACE_SUB%/*}/.sni-grace.XXXXXX")
  printf '%s\n' "$map" >"$tmp" && chmod 644 "$tmp" && mv -f "$tmp" "$SNI_GRACE_SUB" || { rm -f "$tmp"; return 1; }
}
grace_to_json() { jq -R -s -c 'split("\n") | map(select(length > 0) | split("\t") | {name: .[0], inbound_id: (.[1] | tonumber)})'; }

# Ссылки на входе: у REALITY льготное имя сайта → нынешнее (панель выбирает имя для ссылки случайно).
grace_links() {
  local o n m=" "
  while IFS=$'\t' read -r o n; do
    [[ $o =~ $SNI_RE && $n =~ $SNI_RE ]] && m+="$o=$n "
  done < <(jq -r 'to_entries[]? | [.key, .value] | @tsv' "$SNI_GRACE_SUB" 2>/dev/null || true)
  awk -v m="$m" 'BEGIN {c = split(m, a, " "); for (i = 1; i <= c; i++) {split(a[i], p, "="); g[p[1]] = p[2]}}
    /^vless:\/\// && /security=reality/ && match($0, /[?&]sni=[^&#]*/) {
      s = substr($0, RSTART + 5, RLENGTH - 5); if (s in g) $0 = substr($0, 1, RSTART + 4) g[s] substr($0, RSTART + RLENGTH) }
    {print}'
}

# Убирает льготные имена с истёкшим сроком (all – все сразу): из подключений, затем из карты nginx (nginx -t, откат при ошибке).
grace_cleanup() { # [all]
  [[ -f $SNI_GRACE ]] || return 0
  local now rows keep id kind remark sni ids="" prim="" d conf=/etc/nginx/waga-stream.conf cbak gone_names
  local -a pids=() pnames=() ngx=()
  now=$(date +%s); [[ ${1:-} != all ]] || now=999999999999
  rows=$(grace_rows)
  while IFS=$'\t' read -r id kind remark sni; do
    [[ $kind == reality && $id =~ ^[0-9]+$ ]] && ids+="$id "
    [[ -z $sni ]] || prim+="$sni "
  done < <(sni_targets)
  keep=$(grace_merge "$now" "$ids" "$prim" <<<"$rows")
  # Что уходит: по подключениям (для serverNames) и именами (для карты nginx).
  for id in $ids; do
    d=$(awk -F'\t' 'NR == FNR {k[$1 "\t" $2] = 1; next} NF == 3 && !(($1 "\t" $2) in k) {print}' <(printf '%s\n' "$keep") <(printf '%s\n' "$rows") | grace_json "$id")
    [[ $d != '[]' ]] || continue
    pids+=("$id"); pnames+=("$d")
  done
  while IFS= read -r d; do [[ -z $d ]] || ngx+=("$d"); done < <(grace_gone "$rows" "$keep" "$prim")
  if ((${#pids[@]} == 0 && ${#ngx[@]} == 0)); then
    [[ ${1:-} != all ]] || { grace_save <<<"$keep"; say "Прежних имён сайта нет – убирать нечего."; }
    return 0
  fi
  grace_unpatch() { # вернуть имена в подключения, уже изменённые до сбоя
    local j
    for ((j = 0; j < $1; j++)); do
      inbound_patch "${pids[$j]}" '.streamSettings |= ((if type == "string" then fromjson else . end) | .realitySettings.serverNames |= (. + ($d - .)))' --argjson d "${pnames[$j]}" \
        || warn "Не удалось вернуть прежнее имя в подключение ${pids[$j]}."
    done
  }
  local i
  for ((i = 0; i < ${#pids[@]}; i++)); do
    if ! inbound_patch "${pids[$i]}" '.streamSettings |= ((if type == "string" then fromjson else . end) | .realitySettings.serverNames |= (.[0:1] + (.[1:] - $d)))' --argjson d "${pnames[$i]}"; then
      grace_unpatch "$i"; warn "Панель не приняла правку – прежние имена сайта пока остаются."; return 1
    fi
  done
  if [[ ${SINGLE:-no} == yes && -f $conf ]] && ((${#ngx[@]})); then
    cbak=$(mktemp); cp -p "$conf" "$cbak"
    map_drop "$conf" "${ngx[@]}"
    if ! nginx -t >/dev/null 2>&1 || ! systemctl reload nginx; then
      cat "$cbak" >"$conf"; rm -f "$cbak"; nginx -t >/dev/null 2>&1 && systemctl reload nginx || true
      grace_unpatch "${#pids[@]}"
      warn "nginx не принял карту без прежних имён – всё оставил как было."; return 1
    fi
    rm -f "$cbak"
  fi
  grace_save <<<"$keep" || warn "Не удалось записать $SNI_GRACE."
  gone_names=$(awk -F'\t' 'NR == FNR {k[$1] = 1; next} NF == 3 && !($1 in k) && !s[$1]++ {printf "%s%s", (n++ ? ", " : ""), $1}' <(printf '%s\n' "$keep") <(printf '%s\n' "$rows"))
  [[ -z $gone_names ]] || say "Убрал прежние имена сайта маскировки: $gone_names"
}

check_grace() {
  local name id until
  while IFS=$'\t' read -r name id until; do
    c_info "прежнее имя сайта $name ещё работает до $(date -d "@$until" '+%d.%m %H:%M' 2>/dev/null || echo "$until") (после waga → Протоколы, порты и маскировка → Сменить сайт маскировки, потом уберу сам; сейчас: waga → Протоколы, порты и маскировка → Убрать прежние имена сайта)"
  done < <(grace_rows | sort -t$'\t' -k1,1 -u)
}

sni_show() {
  local id kind remark sni mark
  say "Сайты маскировки (сервер: ${HOST:-?})"
  while IFS=$'\t' read -r id kind remark sni; do
    [[ -n $sni ]] || continue
    if [[ $kind == self ]]; then mark="свой домен"
    elif same_net "$sni"; then mark="из подсети сервера"
    else mark="чужая подсеть"; fi
    printf '  %-10s %-28s %s\n' "$remark" "$sni" "$mark"
  done < <(sni_targets)
  echo
  echo "Сменить сайт (подберётся сам или укажите свой): ${B}waga → Протоколы, порты и маскировка → Сменить сайт маскировки${N}"
}

sni_rotate() { # [--nearby] [--dry-run] [сайт]
  local nearby=no dry=no site="" a
  while (($#)); do
    case $1 in
      --nearby) nearby=yes ;;
      --dry-run) dry=yes ;;
      -*) die "Неизвестный параметр $1. Команда: waga sni rotate [--nearby] [--dry-run] [сайт]" ;;
      *) site=${1,,}; [[ $site =~ $SNI_RE ]] || die "Нужно имя сайта, например dl.google.com (без https://)." ;;
    esac
    shift
  done
  local -a ids=() kinds=() remarks=() olds=() news=() pool=()
  local id kind remark sni until
  # Занятые имена и чьи они: сайты всех подключений (и свой домен REALITY), льготные имена, строки карты nginx.
  # Новое имя не должно совпасть ни с одним: дубль ключа nginx не примет, а общий ключ увёл бы чужое подключение.
  local -A owner=() graceid=()
  while IFS=$'\t' read -r id kind remark sni; do
    [[ -n $sni ]] || continue
    [[ $kind == self ]] && owner[$sni]=${owner[$sni]:-"$remark (свой домен)"}
    [[ $kind == self ]] && continue
    owner[$sni]=${owner[$sni]:-$remark}
    ids+=("$id"); kinds+=("$kind"); remarks+=("$remark"); olds+=("$sni")
  done < <(sni_targets)
  ((${#ids[@]})) || die "Нет подключений, у которых можно сменить сайт маскировки (при своём домене маскировка уже под ваш сайт)."
  while IFS=$'\t' read -r sni id until; do
    ((until > $(date +%s))) || continue
    [[ -n ${owner[$sni]:-} ]] || { owner[$sni]="прежнее имя сайта (льготный срок)"; graceid[$sni]=$id; }
  done < <(grace_rows)
  if [[ ${SINGLE:-no} == yes && -f /etc/nginx/waga-stream.conf ]]; then
    while read -r sni; do
      [[ $sni =~ $SNI_RE ]] && owner[$sni]=${owner[$sni]:-"другое подключение (карта nginx)"}
    done < <(awk '$2 ~ /^127\.0\.0\.1:[0-9]+;$/ && $1 != "default" {print $1}' /etc/nginx/waga-stream.conf)
  fi
  sni_taken() { # имя индекс-подключения → 0, если имя занято (своё льготное имя подключения – свободно)
    local a
    for a in "${news[@]}"; do [[ $a == "$1" ]] && return 0; done
    [[ -n ${owner[$1]:-} ]] || return 1
    [[ ${graceid[$1]:-} != "${ids[$2]}" ]]
  }
  if [[ -n $site ]] && sni_taken "$site" 0; then
    if [[ ${owner[$site]} == *"(свой домен)" ]]; then
      die "Это имя уже использует ${owner[$site]}. XHTTP и MTProto нужны отдельные сайты: оставьте автоподбор (waga → Протоколы, порты и маскировка → Сменить сайт маскировки) или укажите другой."
    fi
    die "Это имя уже использует ${owner[$site]}. Каждому подключению нужен отдельный сайт: оставьте автоподбор (waga → Протоколы, порты и маскировка → Сменить сайт маскировки) или укажите другой."
  fi

  [[ -z $site ]] || { pool+=("$site"); }
  if [[ $nearby == yes ]]; then
    say "Ищу сайты в подсети сервера (около 250 коротких подключений к порту 443 соседних адресов)"
    spin_start "Опрашиваю соседние адреса"
    while read -r a; do [[ -n $a ]] && pool+=("$a"); done < <(nearby_sites)
    spin_stop
    if ((${#pool[@]} == 0)); then
      warn "В подсети подходящего сайта не нашёл. Известный сайт на чужом IP подходит хуже остальных."
      echo "  Лучший выход – свой домен (установка с --domain) или другой сайт: waga → Протоколы, порты и маскировка → Сменить сайт маскировки"
      if [[ -t 0 ]]; then
        ask_tty "  Взять запасной сайт из списка? [y/N] "
        [[ $REPLY =~ ^[yYдД]$ ]] || { echo "Отменено."; return 0; }
      fi
    fi
  fi
  pool+=("${SNI_POOL[@]}")

  local c i
  for i in "${!ids[@]}"; do
    for c in "${pool[@]}"; do
      ! sni_taken "$c" "$i" || continue
      if sni_alive "$c"; then news+=("$c"); break; fi
      [[ $c == "$site" ]] && die "$c не отвечает по TLS 1.3 + HTTP/2 – REALITY с ним работать не будет."
    done
    [[ -n ${news[$i]:-} ]] || die "Не нашёл свободный сайт для ${remarks[$i]}: все из списка заняты или не отвечают по TLS 1.3 + HTTP/2. Укажите свой: waga → Протоколы, порты и маскировка → Сменить сайт маскировки"
  done

  echo "${B}Было → станет:${N}"
  for i in "${!ids[@]}"; do
    printf '  %-10s %-28s → %s%s\n' "${remarks[$i]}" "${olds[$i]}" "${news[$i]}" "$(same_net "${news[$i]}" && echo '  (из подсети сервера)')"
  done
  for i in "${!ids[@]}"; do
    if [[ ${news[$i]} =~ $SNI_BRAND_RE ]] && ! same_net "${news[$i]}"; then
      warn "Для ${remarks[$i]} в подсети не хватило сайтов – взят известный сайт из общего списка, он подходит хуже соседа. Лучше другой сайт: waga → Протоколы, порты и маскировка → Сменить сайт маскировки"
      break
    fi
  done
  [[ $dry == no ]] || { echo "${D}(--dry-run: ничего не менял)${N}"; return 0; }
  if [[ -t 0 ]]; then
    ask_tty "Применить? [Y/n] "
    [[ ! $REPLY =~ ^[nNнН]$ ]] || { echo "Отменено."; return 0; }
  fi

  # Заодно убираем прежние имена, у которых закончился льготный срок.
  (grace_cleanup) || true
  local bak
  bak=/root/x-ui-before-sni-$(date +%Y%m%d-%H%M%S).db
  install -m 600 /dev/null "$bak"
  python3 - /etc/x-ui/x-ui.db "$bak" <<'PY' || die "Не удалось сохранить копию базы панели. Ничего не менял."
import sqlite3, sys
src = sqlite3.connect("file:%s?mode=ro" % sys.argv[1], uri=True)
dst = sqlite3.connect(sys.argv[2])
src.backup(dst)
dst.close(); src.close()
PY
  # Храним три последние копии: в них ключи сервера.
  ls -1t /root/x-ui-before-sni-*.db 2>/dev/null | tail -n +4 | while read -r old; do rm -f -- "$old"; done
  say "Копия базы панели: $bak"

  # Льготный срок: прежнее имя REALITY и XHTTP сервер ещё SNI_GRACE_DAYS дней принимает рядом с новым.
  local now gb ga rids="" gadd="" j
  now=$(date +%s)
  gb=$(grace_rows)
  for i in "${!ids[@]}"; do
    [[ ${kinds[$i]} == reality ]] || continue
    rids+="${ids[$i]} "
    [[ ${olds[$i]} =~ $SNI_RE ]] && gadd+="${olds[$i]}"$'\t'"${ids[$i]}"$'\t'"$((now + SNI_GRACE_DAYS * 86400))"$'\n'
  done
  ga=$(printf '%s\n%s' "$gb" "$gadd" | grace_merge "$now" "$rids" "${news[*]}")

  local -a done_i=()
  sni_revert() {
    local j
    warn "Возвращаю прежние сайты."
    for j in "${done_i[@]}"; do
      (api POST "inbounds/update/${ids[$j]}" "$(sni_body "${ids[$j]}" "${kinds[$j]}" "${olds[$j]}" "$(grace_json "${ids[$j]}" <<<"$gb")")" >/dev/null) 2>/dev/null || warn "Не удалось вернуть ${remarks[$j]}: восстановите из $bak"
    done
  }
  local body
  for i in "${!ids[@]}"; do
    body=$(sni_body "${ids[$i]}" "${kinds[$i]}" "${news[$i]}" "$(grace_json "${ids[$i]}" <<<"$ga")")
    [[ -n $body ]] || { sni_revert; die "Не нашёл подключение ${remarks[$i]} в панели."; }
    if ! (api POST "inbounds/update/${ids[$i]}" "$body" >/dev/null); then sni_revert; die "Панель не приняла новый сайт для ${remarks[$i]}. Ничего не изменилось."; fi
    done_i+=("$i")
  done
  # MTProto: секреты клиентов – под новый сайт, иначе Telegram придёт со старым именем и попадёт на заглушку.
  local mt_changed=no MT_QUIET=yes
  for i in "${!ids[@]}"; do [[ ${kinds[$i]} == mtproto ]] && mt_changed=yes; done
  if [[ $mt_changed == yes ]] && ! (mt_rekey); then
    sni_revert; (mt_rekey) >/dev/null 2>&1 || true
    die "Панель не приняла новые секреты MTProto. Всё возвращено как было."
  fi

  # Режим «всё на 443»: nginx различает подключения по имени сайта, обновляем его таблицу.
  local conf=/etc/nginx/waga-stream.conf
  if [[ ${SINGLE:-no} == yes && -f $conf ]]; then
    local cbak tmp dup keep_old
    cbak=$(mktemp); cp -p "$conf" "$cbak"; tmp=$(mktemp)
    cp "$conf" "$tmp"
    # Увеличиваем размер хеш-таблицы map для длинных имён сайтов маскировки.
    if ! grep -q '^[[:space:]]*map_hash_bucket_size' "$tmp"; then
      awk '{print} /^stream \{/ && !d {print "    map_hash_bucket_size 512;"; d=1}' "$tmp" >"$tmp.n" && mv "$tmp.n" "$tmp"
    fi
    for i in "${!ids[@]}"; do
      # Новое имя уже есть в карте (осталось от прошлых правок или льготное)? Убираем его строку: дубль ключа nginx не примет.
      # REALITY и XHTTP: строка прежнего имени остаётся рядом с новой (льготный срок, тот же порт); MTProto – без неё.
      # Прежнее имя у двух подключений сразу: его строку уже обработали, вторую не трогаем.
      dup=no; for ((j = 0; j < i; j++)); do [[ ${olds[$j]} == "${olds[$i]}" ]] && dup=yes; done
      [[ $dup == no ]] || continue
      keep_old=""; [[ ${kinds[$i]:-} == reality ]] && keep_old=1
      awk -v o="${olds[$i]}" -v n="${news[$i]}" -v k="$keep_old" 'NR == FNR {if ($1 == o && $2 ~ /^127\.0\.0\.1:[0-9]+;$/) h = 1; next}
        h && $1 == n && $2 ~ /^127\.0\.0\.1:[0-9]+;$/ {next}
        $1 == o && $2 ~ /^127\.0\.0\.1:[0-9]+;$/ {printf "        %s %s\n", n, $2; if (k) print; next} {print}' "$tmp" "$tmp" >"$tmp.n" && mv "$tmp.n" "$tmp"
    done
    # Льготные имена, которые больше не нужны (срок, лимит, стали новыми), – из карты.
    local -a gdrop=()
    mapfile -t gdrop < <(grace_gone "$gb" "$ga" "${news[*]}")
    map_drop "$tmp" "${gdrop[@]}"
    cat "$tmp" >"$conf"; rm -f "$tmp"
    local why=""
    if ! why=$(nginx -t 2>&1) || ! why=$(systemctl reload nginx 2>&1); then
      cat "$cbak" >"$conf"; rm -f "$cbak"
      sni_revert; (mt_rekey) >/dev/null 2>&1 || true; nginx -t >/dev/null 2>&1 && systemctl reload nginx || true
      # Причина – последние две строки ответа nginx (только печатные знаки): видно, дубль имени это или что-то другое.
      warn "Ответ nginx: $(tail -n 2 <<<"$why" | tr -cd '[:print:]\n' | tr '\n' ' ' | cut -c1-300)"
      die "nginx не принял новые имена. Всё возвращено как было."
    fi
    rm -f "$cbak"
  fi

  (grace_save <<<"$ga") || warn "Не удалось записать $SNI_GRACE: прежние имена уберите сами: waga → Протоколы, порты и маскировка → Убрать прежние имена сайта"

  sleep 2
  systemctl is-active -q x-ui || warn "Панель не отвечает – проверьте: systemctl status x-ui"
  say "Готово. Сайт маскировки сменён."
  local -a tp=()
  if [[ -n $rids ]]; then
    tp+=("Обновите подписку в приложениях (Happ, Karing, v2rayN, Hiddify, Nekobox): в них пока старое имя сайта. Старое имя работает $SNI_GRACE_DAYS дней, потом уберётся само. Убрать сразу: waga → Протоколы, порты и маскировка → Убрать прежние имена сайта.")
  else
    tp+=("Подписка у клиентов обновится сама при следующем обновлении в приложении.")
  fi
  tp+=("Ссылки REALITY, XHTTP и MTProto, сохранённые вручную, замените на новые: waga → Пользователи → Показать ссылки.")
  if [[ ${mt_changed:-no} == yes && ${SINGLE:-no} == yes ]]; then
    tp+=("Telegram: в ссылке MTProto зашит сайт, поэтому прежние ссылки tg:// перестали работать у всех. Разошлите новые: waga → Пользователи → Показать ссылки → Telegram.")
  fi
  [[ $nearby == no ]] || tp+=("Это чужие сайты из вашей подсети: откройте их в браузере и убедитесь, что на них нет ничего неприятного. Не подошли – подберите другой: waga → Протоколы, порты и маскировка → Сменить сайт маскировки.")
  tips "Что дальше" "${tp[@]}"
}

# ---------- MTProto (прокси для Telegram) ----------

# Секрет FakeTLS: «ee» + 16 байт ключа + имя сайта в hex. Telegram шлёт это имя в SNI, nginx по нему выбирает
# маршрут, а mtg сверяет его с секретом (проверено: чужое имя при верном ключе mtg не принимает). Поэтому имя
# в секрете каждого клиента должно совпадать с сайтом подключения, иначе ссылка уходит на заглушку.
mt_row() { jq -c '[.[] | select(.protocol == "mtproto")][0] // empty' <<<"$1"; } # список подключений → MTProto
mt_hex() { printf %s "$1" | od -An -v -tx1 | tr -d ' \n'; }
mt_stale() { # строка MTProto → «email<TAB>секрет» клиентов, у которых в секрете другой сайт
  local dom want email sec
  dom=$(jq -r '(.settings | if type == "string" then fromjson else . end).fakeTlsDomain // empty' <<<"$1")
  [[ $dom =~ $SNI_RE ]] || return 0
  want=$(mt_hex "$dom")
  while IFS=$'\t' read -r email sec; do
    [[ $email =~ ^[A-Za-z0-9_.@-]{1,64}$ && $email =~ [^.] && $sec =~ ^ee[0-9a-f]{32}([0-9a-f]{2})+$ && ${sec:34} != "$want" ]] && printf '%s\t%s\n' "$email" "$sec"
  done < <(jq -r '(.settings | if type == "string" then fromjson else . end).clients[]? | [.email // "", .secret // ""] | @tsv' <<<"$1")
  return 0
}
mt_host_ok() { # группы hosts подключения (JSON) → 0, если ссылка ведёт на адрес сервера и порт 443
  jq -e --arg a "${LINK_HOST:-$HOST}:443" 'type == "array" and any(.[]; any(.hosts[]?; . == $a))' <<<"$1" >/dev/null 2>&1
}

# Секреты клиентов – под нынешний сайт подключения (ключ прежний). Только «всё на 443»: с отдельным портом
# nginx имя не выбирает, и прежние ссылки продолжают работать.
mt_rekey() {
  local row email sec rec n=0 dom
  [[ ${SINGLE:-no} == yes ]] || return 0
  row=$(mt_row "$(api GET inbounds/list)"); [[ -n $row && $(jq -r '.listen' <<<"$row") == 127.0.0.1 ]] || return 0
  dom=$(jq -r '(.settings | if type == "string" then fromjson else . end).fakeTlsDomain' <<<"$row")
  while IFS=$'\t' read -r email sec; do
    [[ -n $email ]] || continue
    rec=$(client "$email"); [[ -n $rec ]] || continue
    api POST "clients/update/$email" "$(jq -c --arg s "${sec:0:34}$(mt_hex "$dom")" '{email, subId, totalGB, expiryTime, limitIp, enable, comment, secret: $s}' <<<"$rec")" >/dev/null
    n=$((n + 1))
  done < <(mt_stale "$row")
  ((n == 0)) || say "MTProto: у $n польз. секрет выпущен под сайт $dom (ключ прежний)"
  ((n == 0)) || [[ ${MT_QUIET:-no} == yes ]] || echo "      Прежние ссылки tg:// больше не подойдут – новые: waga → Пользователи → Показать ссылки → Telegram"
}

# Ссылка MTProto в панели (всё на 443). Панель 3.9 externalProxy у mtproto не хранит, адрес и порт ссылки берёт
# из таблицы hosts: без строки там ссылка ведёт на localhost:10445. Добавляем адрес сервера с портом 443 через API.
# restore – из копии: группы hosts MTProto с чужим адресом или портом удаляем, адрес из архива не берём.
mt_sync() { # [restore]
  local mode=${1:-} row id addr groups g
  [[ ${SINGLE:-no} == yes ]] || return 0
  row=$(mt_row "$(api GET inbounds/list)"); [[ -n $row && $(jq -r '.listen' <<<"$row") == 127.0.0.1 ]] || return 0
  id=$(jq -r '.id' <<<"$row"); addr=${LINK_HOST:-$HOST}
  [[ $id =~ ^[0-9]+$ && $addr =~ ^[A-Za-z0-9.-]{1,253}$ ]] || return 1
  groups=$(api GET "hosts/byInbound/$id")
  if [[ $mode == restore ]]; then
    for g in $(jq -r --arg a "$addr:443" --arg h "${HOST:-}:443" '.[]? | select(.port != 443 or any(.hosts[]?; . != $a and . != $h)) | .groupId' <<<"$groups"); do
      [[ $g =~ ^[A-Za-z0-9_-]{1,64}$ ]] && api POST "hosts/del/$g" >/dev/null
    done
    groups=$(api GET "hosts/byInbound/$id")
  fi
  if ! mt_host_ok "$groups"; then
    api POST hosts/add "$(jq -nc --argjson i "$id" --arg h "$addr:443" '{inboundIds: [$i], hosts: [$h], remark: "waga", security: "same", port: 443}')" >/dev/null
    say "MTProto: ссылка в панели ведёт на $addr:443"
  fi
  mt_rekey
}

# Нужна ли правка MTProto (для needs_migration): одно-два обращения к API панели; ошибка – «не нужна».
mt_needs() {
  [[ ${SINGLE:-no} == yes ]] || return 1
  (
    row=$(mt_row "$(api GET inbounds/list)"); [[ -n $row && $(jq -r '.listen' <<<"$row") == 127.0.0.1 ]] || exit 1
    [[ -z $(mt_stale "$row") ]] || exit 0
    groups=$(api GET "hosts/byInbound/$(jq -r '.id' <<<"$row")")
    ! mt_host_ok "$groups"
  ) 2>/dev/null
}

telegram_reachable() {
  local ip
  for ip in 149.154.167.51 149.154.175.50 91.108.56.130; do
    timeout 5 bash -c "</dev/tcp/$ip/443" 2>/dev/null && return 0
  done
  return 1
}

# Рукопожатие FakeTLS, как у Telegram: ClientHello с подписью ключом секрета и сайтом из секрета в SNI.
# mtg подписывает ServerHello тем же ключом, сайт-заглушка – нет. Секрет – только через stdin (аргументы видно в ps).
# Код: 0 – ответил mtg, 2 – ответил кто-то другой, 3 – нет ответа, 4 – секрет не FakeTLS.
mt_shake() { # адрес порт <<< секрет
  local script
  IFS= read -r -d '' script <<'PY' || true
import hashlib, hmac, os, socket, struct, sys, time
host, port = sys.argv[1], int(sys.argv[2])
try:
    raw = bytes.fromhex(sys.stdin.readline().strip())
    assert raw[0] == 0xEE and len(raw) > 17
    key, domain = raw[1:17], raw[17:].decode("ascii")
except Exception:
    sys.exit(4)
def ext(t, d): return struct.pack(">HH", t, len(d)) + d
d = domain.encode()
exts = (ext(0, struct.pack(">HBH", len(d) + 3, 0, len(d)) + d) + ext(23, b"") + ext(65281, b"\x00")
        + ext(10, bytes.fromhex("0006001d00170018")) + ext(11, b"\x01\x00") + ext(35, b"")
        + ext(16, b"\x00\x0c\x02h2\x08http/1.1") + ext(13, bytes.fromhex("0012040308040401050308050501080606010201"))
        + ext(51, struct.pack(">HHH", 36, 0x1d, 32) + os.urandom(32)) + ext(45, b"\x01\x01") + ext(43, b"\x04\x03\x04\x03\x03"))
ciphers = bytes.fromhex("130113021303c02bc02fc02cc030cca9cca8c013c014009c009d002f0035")
body = b"\x03\x03" + b"\x00" * 32 + b"\x20" + os.urandom(32) + struct.pack(">H", len(ciphers)) + ciphers + b"\x01\x00"
pad = 517 - (5 + 4 + len(body) + 2 + len(exts)) - 4
if pad >= 0:
    exts += ext(21, b"\x00" * pad)
body += struct.pack(">H", len(exts)) + exts
hs = b"\x01" + struct.pack(">I", len(body))[1:] + body
hello = bytearray(b"\x16\x03\x01" + struct.pack(">H", len(hs)) + hs)
dig = bytearray(hmac.new(key, bytes(hello), hashlib.sha256).digest())
for i, b in enumerate(struct.pack("<I", int(time.time()))):
    dig[28 + i] ^= b
hello[11:43] = dig
def recv(s, n):
    b = b""
    while len(b) < n:
        c = s.recv(n - len(b))
        if not c:
            raise EOFError
        b += c
    return b
recs = []
try:
    s = socket.create_connection((host, port), timeout=8)
    s.sendall(bytes(hello))
    for _ in range(3):
        h = recv(s, 5)
        recs.append((h[0], recv(s, struct.unpack(">H", h[3:5])[0])))
        if recs[0][0] != 0x16:
            break
    s.close()
except (OSError, EOFError):
    sys.exit(2 if recs else 3)
if len(recs) < 3 or recs[0][0] != 0x16 or len(recs[0][1]) < 38:
    sys.exit(2)
resp = bytearray(b"".join(bytes([t]) + b"\x03\x03" + struct.pack(">H", len(p)) + p for t, p in recs))
got = bytes(resp[11:43]); resp[11:43] = b"\x00" * 32
sys.exit(0 if hmac.compare_digest(got, hmac.new(key, bytes(dig) + bytes(resp), hashlib.sha256).digest()) else 2)
PY
  python3 -c "$script" "$1" "$2"
}

# MTProto: процесс mtg, ссылка в панели и сайт в секретах (всё на 443), доступ к Telegram; --deep – рукопожатие.
check_mtproto() {
  local list row pid groups stale port dom sec rc
  systemctl is-active -q x-ui || return 0 # про службу сказано выше
  list=$(api GET inbounds/list 2>/dev/null) || return 0
  row=$(mt_row "$list"); [[ -n $row ]] || return 0
  [[ $(jq -r '.enable' <<<"$row") == true ]] || { c_info "MTProto выключен: waga → Протоколы, порты и маскировка → Выключить или включить протокол"; return 0; }
  pid=$(systemctl show -p MainPID --value x-ui 2>/dev/null || true)
  if [[ $pid =~ ^[1-9][0-9]*$ ]] && pgrep -P "$pid" '^mtg-linux-' >/dev/null 2>&1; then c_ok "MTProto: процесс mtg запущен"
  else c_bad svc:x-ui "MTProto: процесс mtg не запущен (панель обычно поднимает его сама за полминуты; журнал: tail -n 30 /var/log/x-ui/3xui.log)"; fi
  port=$(jq -r '.port' <<<"$row")
  if [[ ${SINGLE:-no} == yes && $(jq -r '.listen' <<<"$row") == 127.0.0.1 ]]; then
    port=443
    if groups=$( (api GET "hosts/byInbound/$(jq -r '.id' <<<"$row")") 2>/dev/null); then
      if mt_host_ok "$groups"; then c_ok "MTProto: ссылка в панели ведёт на порт 443"
      else c_bad mtproto "MTProto: ссылка в панели ведёт не на ${LINK_HOST:-$HOST}:443, а на внутренний порт ${MTPROTO_INNER:-10445} или чужой адрес (waga → Проверка сервера → Исправить безопасное добавит верный)"; fi
    fi
    stale=$(mt_stale "$row" | grep -c . || true)
    if ((stale > 0)); then c_bad mtproto "MTProto: у $stale польз. в секрете прежний сайт маскировки – nginx его не знает, ссылки tg:// не работают (waga → Проверка сервера → Исправить безопасное выпустит секреты под нынешний сайт)"; fi
  fi
  telegram_reachable || c_warn "MTProto: с сервера не видно серверов Telegram – прокси для Telegram работать не будет (уточните у хостера)"
  [[ $CHECK_DEEP == yes && $port =~ ^[0-9]+$ ]] || return 0
  command -v python3 >/dev/null || return 0
  # По одному включённому клиенту на каждый сайт в секретах.
  while IFS=$'\t' read -r dom sec; do
    [[ $dom =~ ^[0-9a-f]+$ ]] || continue
    dom=$(printf '%s' "$dom" | sed 's/../\\x&/g'); dom=$(printf '%b' "$dom")
    [[ $dom =~ $SNI_RE ]] || continue
    rc=0; mt_shake 127.0.0.1 "$port" <<<"$sec" || rc=$?
    case $rc in
      0) c_ok "MTProto (сайт $dom): mtg ответил на рукопожатие FakeTLS, как Telegram-клиенту" ;;
      2) c_bad "" "MTProto (сайт $dom): на рукопожатие ответил не mtg, а сайт-заглушка – ссылки с этим сайтом не работают" ;;
      3) c_bad "" "MTProto (сайт $dom): порт $port не ответил на рукопожатие" ;;
      *) c_warn "MTProto (сайт $dom): рукопожатие проверить не удалось" ;;
    esac
  done < <(jq -r '[(.settings | if type == "string" then fromjson else . end).clients[]? | select(.enable != false) | (.secret // "")
    | select(test("^ee[0-9a-f]{34,}$")) | {d: .[34:], s: .}] | unique_by(.d) | .[] | [.d, .s] | @tsv' <<<"$row")
}

# ---------- порты подключений: waga port ----------

port_net() { # protocol → tcp|udp|both
  case $1 in
    hysteria | hysteria2 | tuic | wireguard | amneziawg) echo udp ;;
    shadowsocks) echo both ;;
    *) echo tcp ;;
  esac
}

port_show() {
  local list
  list=$(api GET inbounds/list)
  say "Порты подключений"
  jq -r '.[] | [.remark, .port, .protocol, .listen] | @tsv' <<<"$list" | while IFS=$'\t' read -r name port proto listen; do
    if [[ $listen == 127.0.0.1 ]]; then printf '  %-14s %-6s %s\n' "$name" "$port" "внутренний (за nginx на 443)"
    else printf '  %-14s %-6s %s\n' "$name" "$port" "$(port_net "$proto")"; fi
  done
  echo
  echo "Сменить порт: ${B}waga → Протоколы, порты и маскировка → Сменить порт протокола${N}"
}

port_set() { # имя порт
  local name=${1:-} new=${2:-} list row id old proto listen net body
  [[ -n $name && $new =~ ^[0-9]{1,5}$ ]] || die "waga port set имя порт, например: waga port set REALITY 8443"
  new=$((10#$new)); ((new >= 1 && new <= 65535)) || die "Порт: число от 1 до 65535."
  list=$(api GET inbounds/list)
  row=$(jq -c --arg n "${name,,}" '[.[] | select((.remark | ascii_downcase) == $n)][0] // empty' <<<"$list")
  [[ -n $row ]] || die "Нет подключения «$name». Список: waga → Протоколы, порты и маскировка → Показать протоколы и порты"
  id=$(jq -r '.id' <<<"$row"); old=$(jq -r '.port' <<<"$row"); proto=$(jq -r '.protocol' <<<"$row"); listen=$(jq -r '.listen' <<<"$row")
  [[ $listen != 127.0.0.1 ]] || die "$name работает за nginx на внутреннем порту, снаружи это 443: менять нечего (режим «всё на 443»)."
  [[ $new != "$old" ]] || die "$name уже на порту $new."
  case $new in 22 | 80) die "Порт $new занят под SSH или проверку сертификата – выберите другой." ;; esac
  [[ $new != "${XUI_PANEL_PORT:-}" ]] || die "Порт $new – это панель."
  net=$(port_net "$proto")
  # TCP и UDP на одном номере не конфликтуют (REALITY по tcp и Hysteria2 по udp делят 443).
  local on op opr oid
  while IFS=$'\t' read -r oid op opr; do
    [[ $oid != "$id" && $op == "$new" ]] || continue
    on=$(port_net "$opr")
    [[ $on == both || $net == both || $on == "$net" ]] && die "Порт $new/$on уже занят другим подключением."
  done < <(jq -r '.[] | [.id, .port, .protocol] | @tsv' <<<"$list")
  case $net in
    tcp) ss -Hltn "sport = :$new" | grep -q . && die "Порт $new/tcp занят другой программой." ;;
    udp) ss -Hlun "sport = :$new" | grep -q . && die "Порт $new/udp занят другой программой." ;;
    both) { ss -Hltn "sport = :$new"; ss -Hlun "sport = :$new"; } | grep -q . && die "Порт $new занят другой программой." ;;
  esac
  body=$(jq -c --argjson p "$new" '{id, remark, enable, listen, port: $p, protocol, expiryTime, total, settings: (.settings | if type == "string" then . else tojson end),
    streamSettings: (.streamSettings | if type == "string" then . else tojson end), sniffing: (.sniffing | if type == "string" then . else tojson end)}' <<<"$row")
  local ufw_on=no
  command -v ufw >/dev/null && ufw status 2>/dev/null | grep -q '^Status: active' && ufw_on=yes
  [[ $ufw_on == no ]] || port_ufw allow "$new" "$net"
  local before; before=$(inbounds_down "$list")
  if ! (api POST "inbounds/update/$id" "$body" >/dev/null); then
    [[ $ufw_on == no ]] || port_ufw delete "$new" "$net"
    die "Панель не приняла новый порт. Ничего не изменилось."
  fi
  [[ $ufw_on == no ]] || port_ufw delete "$old" "$net"
  xray_heal "$before"
  if inbound_listens "$new" "$net"; then say "$name теперь на порту ${B}$new${N} (был $old)."
  else warn "$name переведён на порт $new, но он пока не слушает: проверьте waga → Проверка сервера → Глубокая."; fi
  echo "Подписка обновит ссылки сама. Сохранённые вручную ссылки на $name нужно заменить: ${B}waga → Пользователи → Показать ссылки${N}"
  echo "Если у хостера есть свой межсетевой экран (в личном кабинете), откройте в нём порт $new ($net) и закройте $old."
}

port_ufw() { # allow|delete порт tcp|udp|both
  local act=$1 p=$2 n=$3
  if [[ $n == both ]]; then
    if [[ $act == allow ]]; then ufw allow "$p/tcp" >/dev/null; ufw allow "$p/udp" >/dev/null
    else ufw delete allow "$p/tcp" >/dev/null 2>&1 || true; ufw delete allow "$p/udp" >/dev/null 2>&1 || true; fi
  elif [[ $act == allow ]]; then ufw allow "$p/$n" >/dev/null
  else ufw delete allow "$p/$n" >/dev/null 2>&1 || true; fi
}

# ---------- второй REALITY на высоком порту: waga reality add ----------

reality_add() { # [порт]
  local want=${1:-} list base id port="" keys sid settings stream body c n=0 tries bid
  [[ -z $want || $want =~ ^[0-9]{1,5}$ ]] || die "waga reality add [порт], например: waga reality add 24443"
  list=$(api GET inbounds/list)
  jq -e 'any(.[]; .remark == "REALITY-2")' <<<"$list" >/dev/null && die "REALITY-2 уже есть. Порт: waga → Протоколы, порты и маскировка → Показать протоколы и порты, смена: → Сменить порт протокола"
  base=$(jq -c '[.[] | select(.remark == "REALITY")][0] // empty' <<<"$list")
  [[ -n $base ]] || die "На сервере нет подключения REALITY, на которое можно опереться."
  if [[ -n $want ]]; then
    port=$((10#$want)); ((port >= 1024 && port <= 65535)) || die "Порт: число от 1024 до 65535."
  else
    for tries in $(seq 1 50); do
      port=$(shuf -i 20000-60000 -n 1)
      jq -e --argjson p "$port" 'any(.[]; .port == $p)' <<<"$list" >/dev/null && { port=""; continue; }
      ss -Hlntu "sport = :$port" | grep -q . || break
      port=""
    done
    [[ -n $port ]] || die "Не нашёл свободный порт."
  fi
  jq -e --argjson p "$port" 'any(.[]; .port == $p)' <<<"$list" >/dev/null && die "Порт $port уже занят другим подключением."
  ss -Hlntu "sport = :$port" | grep -q . && die "Порт $port занят другой программой."
  [[ $port != "${XUI_PANEL_PORT:-}" ]] || die "Порт $port – это панель."

  keys=$(api GET server/getNewX25519Cert)
  sid=$(openssl rand -hex 8)
  settings=$(jq -nc '{clients: [], decryption: "none", fallbacks: []}')
  # Сайт маскировки (или свой домен) – как у основного REALITY, ключи и shortId – свои.
  stream=$(jq -c --argjson k "$keys" --arg sid "$sid" '(.streamSettings | if type == "string" then fromjson else . end)
    | .externalProxy = [] | .tcpSettings.acceptProxyProtocol = false
    | .realitySettings.privateKey = $k.privateKey | .realitySettings.shortIds = [$sid]
    | .realitySettings.settings.publicKey = $k.publicKey | del(.sockopt)' <<<"$base")
  body=$(jq -nc --argjson port "$port" --arg s "$settings" --arg st "$stream" '{remark: "REALITY-2", enable: true, listen: "", port: $port, protocol: "vless",
    settings: $s, streamSettings: $st, sniffing: "{\"enabled\":true,\"destOverride\":[\"http\",\"tls\",\"quic\"],\"metadataOnly\":false,\"routeOnly\":false}", expiryTime: 0, total: 0}')
  api POST inbounds/add "$body" >/dev/null
  if command -v ufw >/dev/null && ufw status 2>/dev/null | grep -q '^Status: active'; then ufw allow "$port/tcp" >/dev/null; fi
  id=$(api GET inbounds/list | jq -r '[.[] | select(.remark == "REALITY-2")][0].id')
  [[ $id =~ ^[0-9]+$ ]] || die "Панель не создала REALITY-2."
  # Тем же пользователям, что есть на основном REALITY (двойники AmneziaWG и Telegram не подключаются к нему).
  bid=$(jq -r '.id' <<<"$base")
  while read -r c; do
    [[ -n $c ]] || continue
    api POST "clients/$c/attach" "$(jq -nc --argjson i "$id" '{inboundIds: [$i]}')" >/dev/null && n=$((n + 1))
  done < <(clients | jq -r --argjson b "$bid" '.[] | select((.inboundIds // []) | index($b)) | .email')
  say "REALITY-2 создан на порту ${B}$port${N}, подключено пользователей: $n. Подписка у клиентов обновится сама."
  echo "Если у хостера есть свой межсетевой экран (в личном кабинете), откройте в нём порт $port (tcp)."
  echo "Проверить: ${B}waga → Проверка сервера → Глубокая${N}. Ссылки: ${B}waga → Пользователи → Показать ссылки${N}"
}

# ---------- вид: блок ссылок, waga net, меню ----------

# Блок ссылок: основные и запасные по группам, у каждой название, порт и сама ссылка. Печатает и итог установки, и waga user link.
links_block() { # имя subId
  local name=$1 sid=$2 raw
  raw=$(collect_links "$sid" '^[a-z0-9]+://')
  [[ -n $raw ]] || { echo "Отдельных ссылок нет."; return 0; }
  local script
  IFS= read -r -d '' script <<'PY' || true
import base64, json, os, re, subprocess, shutil, sys
from urllib.parse import urlparse, parse_qs, unquote
name = sys.argv[1]
MAIN = ["REALITY", "XHTTP", "Hysteria2"]
items, vpn = [], 0
for line in sys.stdin.read().split():
    sch = line.split("://", 1)[0]
    label, port, net, hint = "", "", "tcp", ""
    try:
        if sch == "vmess":
            d = json.loads(base64.b64decode(line[8:] + "=" * (-len(line[8:]) % 4)))
            label, port = d.get("ps", "VMess"), str(d.get("port", ""))
        elif sch == "vpn":
            vpn += 1
            label, net, hint = ("AmneziaWG" if vpn == 1 else "AmneziaWG 3.1"), "udp", "вставьте в AmneziaVPN"
        elif sch == "tg":
            label, port, hint = "MTProto", parse_qs(urlparse(line).query).get("port", [""])[0], "для Telegram"
        else:
            u = urlparse(line)
            label, port = unquote(u.fragment), str(u.port or "")
            if sch in ("hysteria2", "tuic"):
                net = "udp"
            if sch == "tuic":
                hint = "если приложение ругается на сертификат, включите «Разрешить небезопасный»"
    except Exception:
        continue
    label = re.sub(r"-" + re.escape(name) + r"$", "", label) or sch
    items.append((label, port, net, hint, line))
def show(label, port, net, hint, line):
    where = (port + "/" + net) if port and sch_net_ok(label, net) else (port or net)
    print("  %s  ·  %s%s" % (label, where, ("   → " + hint) if hint else ""))
    print("  " + line)
    print()
def sch_net_ok(label, net):
    return label not in ("Shadowsocks",)
print("ПОДКЛЮЧЕНИЕ  ·  %s" % name)
print()
ORDER = ["REALITY", "XHTTP", "Hysteria2", "REALITY-2", "VLESS-WS", "Trojan-gRPC", "VMess-WS", "Shadowsocks", "TUIC", "AmneziaWG", "AmneziaWG 3.1", "MTProto"]
items.sort(key=lambda i: ORDER.index(i[0]) if i[0] in ORDER else len(ORDER))
qr_done = False
for it in items:
    show(*it)
    if not qr_done and it[0] == "REALITY" and shutil.which("qrencode") and not os.environ.get("WAGA_NO_QR"):
        sys.stdout.flush()
        subprocess.run(["qrencode", "-t", "ANSIUTF8", "-m", "1", it[4]])
        print()
        qr_done = True
PY
  python3 -c "$script" "$name" <<<"$raw"
}

# ---------- Hysteria2: ответ сайтом на чужой HTTP/3-запрос (masquerade) ----------

hy_masq_state() { api GET inbounds/list 2>/dev/null | jq -r '[.[] | select(.protocol == "hysteria")][0] | (.streamSettings | if type == "string" then fromjson else . end).hysteriaSettings.masquerade.type // empty' 2>/dev/null || true; }

hy_masq() { # on|off
  local act=${1:-} id page
  [[ $act == on || $act == off ]] || die "waga net masq on|off"
  id=$(api GET inbounds/list | jq -r '[.[] | select(.protocol == "hysteria")][0].id // empty')
  [[ -n $id ]] || die "На сервере нет Hysteria2."
  if [[ $act == on ]]; then
    # Байт в байт как у nginx (с последним переводом строки).
    page=$(cat /var/www/waga/index.html 2>/dev/null && printf x || true); page=${page%x}
    # Если заглушки на диске нет (режим отдельных портов) – отдаём базовую страницу.
    [[ -n $page ]] || page='<!DOCTYPE html><html lang="en"><head><meta charset="utf-8"><title>Welcome</title></head><body style="font-family:sans-serif;text-align:center;margin-top:20vh"><h1>Welcome</h1><p>This site is being updated. Please check back soon.</p></body></html>'
    inbound_patch "$id" '.streamSettings |= ((if type == "string" then fromjson else . end) | .hysteriaSettings.masquerade = {type: "string", content: $c, statusCode: 200, headers: {"content-type": "text/html; charset=utf-8"}})' --arg c "$page" \
      || die "Панель не приняла изменение. Ничего не изменилось."
    say "Hysteria2 теперь отвечает на посторонний HTTP/3-запрос страницей сайта."
  else
    inbound_patch "$id" '.streamSettings |= ((if type == "string" then fromjson else . end) | del(.hysteriaSettings.masquerade))' || die "Панель не приняла изменение."
    say "Маскировка Hysteria2 выключена."
  fi
}

# ---------- DNS в подписках ----------
# Clash/Mihomo: безопасный dns добавляет waga-sub. Xray JSON: dns берётся из настройки панели subJsonDns (по умолчанию – обычный
# UDP на 8.8.8.8), ставим DoH. Запросы идут по правилам клиента, то есть через прокси.
DNS_XRAY='{"servers":[{"address":"https://1.1.1.1/dns-query","skipFallback":false},{"address":"https://8.8.8.8/dns-query","skipFallback":true}],"queryStrategy":"UseIP","tag":"dns_out"}'

net_dns() { # [on|off]
  local act=${1:-} all cur
  all=$(api POST setting/all '{}')
  cur=$(jq -r '.subJsonDns // ""' <<<"$all")
  case $act in
    "")
      if [[ -n $cur ]]; then echo "DNS в подписках: DoH через прокси (Clash – от waga-sub, Xray JSON – настройка панели)$(mh ". Выключить: waga → Протоколы, порты и маскировка → DNS в подписках (против утечек)")"
      else echo "DNS в подписке Xray JSON: обычный UDP 8.8.8.8 (по умолчанию панели)$(mh ". Включить DoH: waga → Протоколы, порты и маскировка → DNS в подписках (против утечек)")"; fi ;;
    on)
      [[ -z $cur ]] || { say "DNS уже настроен (DoH)."; return 0; }
      api POST setting/update "$(jq -c --arg d "$DNS_XRAY" '.subJsonDns = $d' <<<"$all")" >/dev/null || die "Панель не приняла настройку."
      systemctl restart x-ui; panel_healthy || warn "Панель не ответила после перезапуска: проверьте waga → Проверка сервера → Быстрая проверка."
      say "DNS в подписках: DoH через прокси. Клиенты подхватят при обновлении подписки." ;;
    off)
      api POST setting/update "$(jq -c '.subJsonDns = ""' <<<"$all")" >/dev/null || die "Панель не приняла настройку."
      systemctl restart x-ui; panel_healthy || true
      say "Вернул DNS панели по умолчанию." ;;
    *) die "waga net dns [on|off]" ;;
  esac
}

# ---------- раздельная маршрутизация в подписке ----------
# Необязательно: /etc/waga-sub/rules.yaml. Через VPN идёт только перечисленное, остальное (в том числе местные приложения)
# напрямую. Работает для приложений на Mihomo (Clash Verge, FlClash, Mihomo Party): правила приезжают с подпиской, на телефонах
# ничего настраивать не нужно. DNS при этом не течёт: имена из списка у клиента не разрешаются, а запросы про них идут по DoH
# через VPN (подробности – в waga-sub.py). Нет файла – подписка как обычно, весь трафик через VPN.
SPLIT_FILE=/etc/waga-sub/rules.yaml

split_template() {
  cat <<'YAML'
# Раздельная маршрутизация подписки (приложения на Mihomo: Clash Verge, FlClash, Mihomo Party).
# Через VPN идёт ТОЛЬКО перечисленное ниже (сервисы, которым VPN нужен), всё остальное – напрямую.
# Правка вступает в силу, когда приложение обновит подписку; перезапуск не нужен.
# Проверить файл: waga net split check. Выключить: waga net split off.
#
# Правила (по одному в строке): ТИП,ЗНАЧЕНИЕ
#   GEOSITE,youtube              – готовая категория сервиса (список: github.com/MetaCubeX/meta-rules-dat, geo/geosite)
#   DOMAIN-SUFFIX,example.org    – домен и все его поддомены
#   DOMAIN,api.example.org       – ровно этот домен
#   DOMAIN-KEYWORD,example       – домен, в котором есть слово
#   IP-CIDR,203.0.113.0/24       – подсеть
# GEOSITE и GEOIP: приложение один раз скачивает базу категорий с GitHub.

via_vpn:
  # Нейросети (Google Gemini и другие)
  - GEOSITE,google-gemini
  - DOMAIN-SUFFIX,gemini.google.com
  - DOMAIN-SUFFIX,aistudio.google.com
  - DOMAIN-SUFFIX,generativelanguage.googleapis.com
  - DOMAIN-SUFFIX,alkalimining-pa.googleapis.com
  - DOMAIN-SUFFIX,proactivebackend-pa.googleapis.com
  - GEOSITE,category-ai-!cn
  - GEOSITE,openai
  - GEOSITE,anthropic
  - GEOSITE,perplexity
  - GEOSITE,huggingface
  # Видео и музыка
  - GEOSITE,youtube
  - GEOSITE,netflix
  - GEOSITE,spotify
  - GEOSITE,twitch
  - GEOSITE,disney
  - GEOSITE,hbo
  - GEOSITE,primevideo
  - GEOSITE,soundcloud
  - GEOSITE,vimeo
  - GEOSITE,tiktok
  # Соцсети и мессенджеры
  - GEOSITE,telegram
  - GEOIP,telegram               # Telegram подключается по IP-адресам, без имён
  - GEOSITE,meta                 # Instagram, Facebook, WhatsApp
  - GEOSITE,twitter              # X (Twitter)
  - GEOSITE,discord
  - GEOSITE,reddit
  - GEOSITE,linkedin
  - GEOSITE,pinterest
  - GEOSITE,tumblr
  - GEOSITE,quora
  - GEOSITE,medium
  - GEOSITE,signal
  - GEOSITE,viber
  # Работа и разработка
  - GEOSITE,google               # все сервисы Google
  - GEOSITE,github
  - GEOSITE,gitlab
  - GEOSITE,docker
  - GEOSITE,npmjs
  - GEOSITE,jetbrains
  - GEOSITE,atlassian
  - GEOSITE,slack
  - GEOSITE,notion
  - GEOSITE,figma
  - GEOSITE,canva
  - GEOSITE,adobe
  - GEOSITE,zoom
  - GEOSITE,trello
  - GEOSITE,dropbox
  - GEOSITE,protonmail
  - GEOSITE,mega
  - GEOSITE,imgur
  - GEOSITE,duckduckgo
  - GEOSITE,wikimedia
  # Иностранные СМИ
  - GEOSITE,bbc
  - GEOSITE,cnn
  - GEOSITE,nytimes
  - GEOSITE,reuters
  - GEOSITE,bloomberg
  # Раскомментируйте, если нужно (уберите «# » в начале строки). Это тяжёлый трафик или сервисы с привязкой к региону:
  # - GEOSITE,microsoft
  # - GEOSITE,apple
  # - GEOSITE,steam
  # - GEOSITE,epicgames
  # - GEOSITE,playstation
  # - GEOSITE,xbox
  # - GEOSITE,nintendo
  # - GEOSITE,cloudflare
  # - GEOSITE,paypal
  # - DOMAIN-SUFFIX,example.org

# Необязательно: DNS для всего остального (по умолчанию – системный DNS приложения). Только адреса https://…
# direct_dns:
#   - https://dns.example.net/dns-query
YAML
}

# Приложениям на Xray правила раздаёт сама панель (3X-UI 3.9+): заголовок Routing для Happ и правила JSON-подписки.
# Собираем их из того же rules.yaml. Чужой профиль, уже стоящий в панели, не трогаем.
split_panel_ours() { # наш профиль: JSON или ссылка happ://routing/onadd/<base64> с Name "Дядя Вова VPN"
  local v=$1
  [[ $v == happ://routing/onadd/* ]] && v=$(printf '%s' "${v#happ://routing/onadd/}" | base64 -d 2>/dev/null || true)
  grep -q '"Name":"Дядя Вова VPN"' <<<"$v"
}

split_panel_sync() { # on|off
  local all cur_h cur_j h j out
  all=$(api POST setting/all '{}') || return 1
  cur_h=$(jq -r '.subRoutingRules // ""' <<<"$all"); cur_j=$(jq -r '.subJsonRoutingRules // ""' <<<"$all")
  if [[ $1 == on ]]; then
    if { [[ -n $cur_h ]] && ! split_panel_ours "$cur_h"; } || { [[ -n $cur_j ]] && ! split_panel_ours "$cur_j"; }; then
      warn "В панели уже настроена своя маршрутизация подписки (Happ или JSON) – не меняю. Приложения на Mihomo получат список как обычно."
      return 0
    fi
    h=$(python3 /usr/local/lib/waga-sub/waga_sub.py --routing-payload happ 2>/dev/null) && j=$(python3 /usr/local/lib/waga-sub/waga_sub.py --routing-payload json 2>/dev/null) \
      || { warn "Список не разобран – для Happ и Xray ничего не менял (waga → Протоколы, порты и маскировка → Раздельная маршрутизация)."; return 1; }
    out=$(jq -c --arg h "$h" --arg j "$j" '.subEnableRouting = true | .subRoutingRules = $h | .subJsonRoutingRules = $j' <<<"$all")
  else
    [[ -n $cur_h || -n $cur_j ]] || return 0
    if { [[ -n $cur_h ]] && ! split_panel_ours "$cur_h"; } || { [[ -n $cur_j ]] && ! split_panel_ours "$cur_j"; }; then return 0; fi
    out=$(jq -c '.subEnableRouting = false | .subRoutingRules = "" | .subJsonRoutingRules = ""' <<<"$all")
  fi
  api POST setting/update "$out" >/dev/null || { warn "Панель не приняла маршрутизацию для Happ и Xray."; return 1; }
  systemctl restart x-ui; panel_healthy || warn "Панель не ответила после перезапуска: проверьте waga → Проверка сервера → Быстрая проверка."
}

# waga-sub работает без root и читает файл сам: если права закрыты (после правки редактором, копирования), список молча не применится.
split_perms() {
  [[ -f $SPLIT_FILE ]] || return 0
  if ! [[ $(stat -c %a "$SPLIT_FILE") =~ ^[0-7][0-7][4-7]$ && $(stat -c %a /etc/waga-sub) =~ ^[0-7][0-7][1357]$ ]]; then
    chmod 644 "$SPLIT_FILE"; chmod 755 /etc/waga-sub
    warn "Права на $SPLIT_FILE были закрыты для подписки (waga-sub работает не от root) – исправил."
  fi
}

net_split() { # [on|off|check]
  local act=${1:-} n
  split_perms
  case $act in
    "")
      if [[ -f $SPLIT_FILE ]]; then
        n=$(python3 /usr/local/lib/waga-sub/waga_sub.py --check-rules 2>&1 | grep -a '^Правил через VPN' || true)
        echo "Раздельная маршрутизация включена: $n"
        echo "Файл: $SPLIT_FILE$(mh ". Включить, выключить и проверить: waga → Протоколы, порты и маскировка → Раздельная маршрутизация")"
        echo "Mihomo-приложения берут список из подписки сами; Happ и JSON-подписка Xray – из панели (после правки файла примените список: waga → Протоколы, порты и маскировка → Раздельная маршрутизация)."
      else
        echo "Раздельная маршрутизация выключена: через VPN идёт весь трафик$(mh ". Включить: waga → Протоколы, порты и маскировка → Раздельная маршрутизация")"
      fi ;;
    on)
      [[ -f /usr/local/lib/waga-sub/waga_sub.py ]] || die "Нужна подписка waga-sub (обновите waga: waga → Обновить waga и подписку)."
      if [[ -f $SPLIT_FILE ]]; then say "Уже включено: $SPLIT_FILE"; return 0; fi
      if [[ -f $SPLIT_FILE.off ]]; then install -m 644 "$SPLIT_FILE.off" "$SPLIT_FILE"; else split_template >"$SPLIT_FILE"; fi
      chmod 755 /etc/waga-sub; chmod 644 "$SPLIT_FILE"
      say "Включил: $SPLIT_FILE"
      split_panel_sync on || true
      echo "Сейчас через VPN идут только перечисленные сервисы (популярные иностранные сервисы: YouTube, ChatGPT, Telegram и другие), остальное напрямую."
      echo "Список правится в файле $SPLIT_FILE; проверить его: waga → Протоколы, порты и маскировка → Раздельная маршрутизация."
      echo "Приложения на Mihomo подхватят при обновлении подписки; после правки списка для Happ и Xray: waga → Протоколы, порты и маскировка → Раздельная маршрутизация." ;;
    off)
      [[ -f $SPLIT_FILE ]] || { say "Уже выключено."; return 0; }
      mv "$SPLIT_FILE" "$SPLIT_FILE.off"
      split_panel_sync off || true
      say "Выключил: подписка снова отдаёт весь трафик через VPN (список сохранён: $SPLIT_FILE.off)." ;;
    check)
      [[ -f $SPLIT_FILE ]] || die "Файла нет: $SPLIT_FILE (включить: waga → Протоколы, порты и маскировка → Раздельная маршрутизация)"
      python3 /usr/local/lib/waga-sub/waga_sub.py --check-rules && return 0
      case $? in
        2) die "Исправьте список: с неизвестной категорией приложения на Mihomo не смогут запустить конфиг." ;;
        *) die "Список не применится – подписка останется без раздельной маршрутизации." ;;
      esac ;;
    apply)
      [[ -f $SPLIT_FILE ]] || die "Файла нет: $SPLIT_FILE (включить: waga → Протоколы, порты и маскировка → Раздельная маршрутизация)"
      python3 /usr/local/lib/waga-sub/waga_sub.py --check-rules >/dev/null 2>&1 || die "Список не применится: сначала waga → Протоколы, порты и маскировка → Раздельная маршрутизация."
      split_panel_sync on && say "Списки для Happ и Xray в панели обновлены (приложения на Mihomo подхватывают файл сами)." ;;
    *) die "waga net split [on|off|check|apply]" ;;
  esac
}

# ---------- панель и подписка: по IP или по домену ----------
# Со своим доменом (режим «всё на 443») заход по имени домена попадает к сайту-прикрытию. Панель и подписка по
# умолчанию открываются по IP; `waga net panel domain` добавляет их и в блок домена (сертификат Let's Encrypt домена),
# `waga net panel ip` возвращает как было. Пути у них секретные, как и на IP.

PANEL_CONF=/etc/nginx/conf.d/waga.conf

# Разбор и пересборка блока домена в конфиге nginx. info – домен, сертификат, ключ; render – новый текст конфига.
panel_conf_py() {
  python3 - "$@" <<'PY'
import re, sys
op, conf = sys.argv[1], sys.argv[2]
text = open(conf).read()

def match_brace(t, start):
    depth = 0
    for j in range(start, len(t)):
        if t[j] == "{":
            depth += 1
        elif t[j] == "}":
            depth -= 1
            if depth == 0:
                return j + 1
    return -1

def servers(t):
    out, i = [], 0
    while True:
        m = re.search(r"^server\s*\{", t[i:], re.M)
        if not m:
            return out
        a = i + m.start()
        b = match_brace(t, a)
        out.append((a, b))
        i = b

blocks = servers(text)
web = next((b for b in blocks if "server_name _;" in text[b[0]:b[1]]), None)
steal = next((b for b in blocks if "server_name _;" not in text[b[0]:b[1]] and re.search(r"server_name\s+\S+;", text[b[0]:b[1]])), None)
def location(t, path):
    m = re.search(r"^[ \t]*location\s+" + re.escape(path) + r"\s*\{", t, re.M)
    if not m:
        return ""
    b = match_brace(t, m.end() - 1)
    return t[m.start():b]
if op == "addloc":
    # addloc конфиг путь-подписки доп.пути…: в блок сайта по IP добавляются места для доп. путей (копия места подписки)
    if web is None:
        sys.exit(2)
    wt = text[web[0]:web[1]]
    base = location(wt, sys.argv[3])
    if not base:
        sys.exit(3)
    new_wt = wt
    for e in sys.argv[4:]:
        if location(new_wt, e):
            continue
        copy = base.replace(sys.argv[3], e, 1)
        new_wt = new_wt.replace(base, base + "\n" + copy, 1)
    sys.stdout.write(text[:web[0]] + new_wt + text[web[1]:])
    sys.exit(0)
if steal is None:
    sys.exit(2)
sb = text[steal[0]:steal[1]]
domain = re.search(r"server_name\s+(\S+);", sb).group(1)
cert = re.search(r"ssl_certificate\s+(\S+);", sb).group(1)
key = re.search(r"ssl_certificate_key\s+(\S+);", sb).group(1)
port = re.search(r"listen\s+127\.0\.0\.1:(\d+)", sb).group(1)
if op == "info":
    print(domain, cert, key)
    sys.exit(0)
mode, sub_path, panel_path = sys.argv[3], sys.argv[4], sys.argv[5]
extras = sys.argv[6:]
if mode == "domain":
    wb = text[web[0]:web[1]] if web else ""
    locs = "\n".join(x for x in [location(wb, sub_path), location(wb, panel_path)] + [location(wb, e) for e in extras] if x)
    if not locs:
        sys.exit(3)
    new = f"""server {{
    listen 127.0.0.1:{port} ssl http2 proxy_protocol;
    server_name {domain};
    ssl_certificate {cert};
    ssl_certificate_key {key};
    ssl_protocols TLSv1.2 TLSv1.3;
    set_real_ip_from 127.0.0.1;
    real_ip_header proxy_protocol;
    server_tokens off;
    absolute_redirect off;
    access_log off;
    include /etc/nginx/waga-sec.d/*.conf;
    # waga:panel-on-domain
{locs}
    location / {{
        root /var/www/waga;
        index index.html;
    }}
}}"""
else:
    new = f"""server {{
    listen 127.0.0.1:{port} ssl http2;
    server_name {domain};
    ssl_certificate {cert};
    ssl_certificate_key {key};
    ssl_protocols TLSv1.2 TLSv1.3;
    server_tokens off;
    access_log off;
    include /etc/nginx/waga-sec.d/*.conf;
    location / {{
        root /var/www/waga;
        index index.html;
    }}
}}"""
sys.stdout.write(text[:steal[0]] + new + text[steal[1]:])
PY
}

# Путь панели (install-result.env) и подписки (waga.env) идут в конфиг nginx: только буквы, цифры, _ и -.
panel_web_path() {
  [[ ${XUI_WEB_BASE_PATH:-} =~ ^/?[A-Za-z0-9_-]{1,64}/?$ && ${SUB_PATH:-} =~ ^/[A-Za-z0-9_-]{1,64}/$ ]] || return 1
  local p=/${XUI_WEB_BASE_PATH#/}
  echo "${p%/}/"
}

waga_env_set() { # ключ значение: меняет или добавляет строку в /etc/waga/waga.env
  python3 - "$WAGA_ENV" "$1" "$2" <<'PY'
import re, shlex, sys
p, k, v = sys.argv[1:4]
lines = open(p).read().splitlines()
new = f"{k}={shlex.quote(v)}"
for i, l in enumerate(lines):
    if l.startswith(k + "="):
        lines[i] = new
        break
else:
    lines.append(new)
open(p, "w").write("\n".join(lines) + "\n")
PY
}

# Страница подписки в браузере показывает ещё два адреса (Clash и JSON) с отдельными секретными путями. Пропускаем их через
# waga-sub (те же «Авто» и DNS) и через nginx. Повторный запуск безопасен.
sub_extra_sync() {
  local cfg=/etc/waga-sub/config.json all jp cp extras tmp bak panel_path
  [[ -f $cfg ]] || return 0
  all=$(api POST setting/all '{}')
  jp=$(jq -r '.subJsonPath // ""' <<<"$all"); cp=$(jq -r '.subClashPath // ""' <<<"$all")
  extras=$(jq -nc --arg a "$jp" --arg b "$cp" --arg s "${SUB_PATH:-}" '[$a, $b] | map(select(. != "" and . != "/")) | map("/" + (ltrimstr("/") | rtrimstr("/")) + "/")
    | map(select(test("^/[A-Za-z0-9_-]+/$") and . != $s)) | unique')
  tmp=$(mktemp)
  jq --argjson e "$extras" '.extra_paths = $e' "$cfg" >"$tmp" && install -m 600 "$tmp" "$cfg"
  rm -f "$tmp"
  if [[ ${SINGLE:-no} == yes && -f $PANEL_CONF ]]; then
    local -a ex=()
    mapfile -t ex < <(jq -r '.[]' <<<"$extras")
    tmp=$(mktemp); bak=$(mktemp); cp -p "$PANEL_CONF" "$bak"
    if panel_conf_py addloc "$PANEL_CONF" "$SUB_PATH" "${ex[@]}" >"$tmp" && [[ -s $tmp ]]; then
      cat "$tmp" >"$PANEL_CONF"
      if [[ ${PANEL_ON:-ip} == domain ]] && panel_path=$(panel_web_path); then
        panel_conf_py render "$PANEL_CONF" domain "$SUB_PATH" "$panel_path" "${ex[@]}" >"$tmp" && [[ -s $tmp ]] && cat "$tmp" >"$PANEL_CONF"
      fi
      if nginx -t >/dev/null 2>&1; then systemctl reload nginx
      else cat "$bak" >"$PANEL_CONF"; warn "nginx не принял новые пути подписки – оставил прежние настройки."; fi
    fi
    rm -f "$tmp" "$bak"
  fi
  systemctl restart waga-sub
}

net_panel() { # [domain|ip]
  local want=${1:-} info domain cert key cur new tmp bak rid panel_path old_host new_host all
  [[ ${SINGLE:-no} == yes && -f $PANEL_CONF ]] || die "Работает в режиме «всё на 443» со своим доменом (--domain при установке)."
  info=$(panel_conf_py info "$PANEL_CONF") || die "В настройках nginx нет блока своего домена: панель по домену доступна только при установке с --domain."
  read -r domain cert key <<<"$info"
  cur=${PANEL_ON:-ip}
  if [[ -z $want ]]; then
    if [[ $cur == domain ]]; then echo "Панель и подписка открываются по домену $domain$(mh " (вернуть на IP: waga → Протоколы, порты и маскировка → Панель и подписка: по IP или по домену)")"
    else echo "Панель и подписка открываются по IP ${HOST:-?}; домен $domain – сайт для маскировки$(mh " (открывать и по домену: waga → Протоколы, порты и маскировка → Панель и подписка: по IP или по домену)")"; fi
    return 0
  fi
  [[ $want == domain || $want == ip ]] || die "waga net panel [domain|ip]"
  [[ $want != "$cur" ]] || { say "Уже так: панель и подписка по $([[ $want == domain ]] && echo "домену $domain" || echo "IP")."; return 0; }
  panel_path=$(panel_web_path) || die "Странный путь панели или подписки в $XUI_ENV или $WAGA_ENV – не трогаю nginx."
  if [[ $want == domain ]]; then
    dns_a "$domain" | grep -qx "$(host_ip)" || die "Домен $domain не указывает на этот сервер ($(host_ip)). Исправьте A-запись и повторите."
    [[ -s $cert && -s $key ]] || die "Нет сертификата домена ($cert) – не трогаю nginx."
  fi
  install -d -m 755 /etc/nginx/waga-sec.d /etc/nginx/waga-limit.d
  tmp=$(mktemp); bak=$(mktemp); cp -p "$PANEL_CONF" "$bak"
  local -a ex=()
  mapfile -t ex < <(jq -r '.extra_paths[]?' /etc/waga-sub/config.json 2>/dev/null || true)
  panel_conf_py render "$PANEL_CONF" "$want" "$SUB_PATH" "$panel_path" "${ex[@]}" >"$tmp" || { rm -f "$tmp" "$bak"; die "Не удалось собрать настройки nginx. Ничего не изменилось."; }
  local -a rids=()
  mapfile -t rids < <(sni_targets | awk -F'\t' '$2 == "self" {print $1}')
  ((${#rids[@]})) || { rm -f "$tmp" "$bak"; die "Не нашёл REALITY со своим доменом."; }
  panel_xver() { # 0|1 – у всех REALITY, чей сайт – блок домена (в том числе REALITY-2)
    local r
    for r in "${rids[@]}"; do
      inbound_patch "$r" '.streamSettings |= ((if type == "string" then fromjson else . end) | .realitySettings.xver = $x)' --argjson x "$1" || return 1
    done
  }
  # Передача настоящего IP клиента сайту домена (PROXY protocol) нужна, чтобы панель видела, кто заходит.
  local xv=0; [[ $want == domain ]] && xv=1
  panel_revert() { cat "$bak" >"$PANEL_CONF"; panel_xver "$((1 - xv))" || true; nginx -t >/dev/null 2>&1 && systemctl reload nginx || true; }
  if [[ $want == domain ]]; then
    cat "$tmp" >"$PANEL_CONF"
    nginx -t >/dev/null 2>&1 || { cat "$bak" >"$PANEL_CONF"; rm -f "$tmp" "$bak"; die "nginx не принял настройки. Ничего не изменилось."; }
    panel_xver 1 || { cat "$bak" >"$PANEL_CONF"; rm -f "$tmp" "$bak"; die "Панель не приняла изменение. Ничего не изменилось."; }
    systemctl reload nginx || { panel_revert; rm -f "$tmp" "$bak"; die "nginx не перезагрузился. Всё возвращено."; }
  else
    panel_xver 0 || { rm -f "$tmp" "$bak"; die "Панель не приняла изменение. Ничего не изменилось."; }
    cat "$tmp" >"$PANEL_CONF"
    if ! nginx -t >/dev/null 2>&1 || ! systemctl reload nginx; then panel_revert; rm -f "$tmp" "$bak"; die "nginx не принял настройки. Всё возвращено."; fi
  fi
  rm -f "$tmp" "$bak"
  # Ссылки: адрес подписки в waga, панели и файле с данными входа.
  old_host=${HOST}; new_host=$domain
  if [[ $want == ip ]]; then old_host=$domain; new_host=${HOST}; fi
  waga_env_set PANEL_ON "$want"
  waga_env_set SUB_BASE "https://$([[ $want == domain ]] && echo "$domain" || echo "$HOST")${SUB_PATH}"
  all=$(api POST setting/all '{}')
  api POST setting/update "$(jq -c --arg u "https://$([[ $want == domain ]] && echo "$domain" || echo "$HOST")${SUB_PATH}" '.subURI = $u' <<<"$all")" >/dev/null || warn "Не обновил адрес подписки в панели."
  [[ -f /root/waga.txt ]] && python3 - /root/waga.txt "https://$old_host" "https://$new_host" <<'PY'
import sys
p, a, b = sys.argv[1:4]
s = open(p).read()
open(p, "w").write(s.replace(a + "/", b + "/").replace(a + ":", b + ":"))
PY
  if [[ $want == domain ]]; then
    say "Панель и подписка теперь открываются и по домену $domain."
    echo "Панель:   https://$domain$panel_path"
    echo "Подписка: https://$domain${SUB_PATH}ПОДПИСКА_ПОЛЬЗОВАТЕЛЯ  (ссылки: waga → Пользователи → Показать ссылки)"
    echo "По IP они тоже работают$(mh ". Вернуть как было: waga → Протоколы, порты и маскировка → Панель и подписка: по IP или по домену")"
  else
    say "Панель и подписка снова только по IP ${HOST}."
    echo "Панель:   https://${HOST}$panel_path"
  fi
}

# ---------- waga net: протоколы, порты, сайт маскировки, отпечаток ----------

net_main_name() { case $1 in REALITY | XHTTP | Hysteria2) return 0 ;; *) return 1 ;; esac; }

net_resolve() { # короткое имя → название подключения
  case ${1,,} in
    reality) echo REALITY ;; reality2 | reality-2) echo REALITY-2 ;; xhttp) echo XHTTP ;; hy2 | hysteria2 | hysteria) echo Hysteria2 ;;
    ws | vless-ws) echo VLESS-WS ;; grpc | trojan | trojan-grpc) echo Trojan-gRPC ;; vmess | vmess-ws) echo VMess-WS ;;
    ss | shadowsocks) echo Shadowsocks ;; tuic) echo TUIC ;; wg | wireguard) echo WireGuard ;;
    awg | amneziawg) echo AmneziaWG ;; awg3 | amneziawg-3.1) echo AmneziaWG-3.1 ;; mtproto) echo MTProto ;;
    *) echo "$1" ;;
  esac
}

inbound_body_of() { # строка подключения (json) → тело для inbounds/update
  jq -c '{id, remark, enable, listen, port, protocol, expiryTime, total,
    settings: (.settings | if type == "string" then . else tojson end),
    streamSettings: (.streamSettings | if type == "string" then . else tojson end),
    sniffing: (.sniffing | if type == "string" then . else tojson end)}' <<<"$1"
}

inbound_patch() { # id фильтр-jq [аргументы jq...]: меняет подключение, ошибка – код возврата, не выход
  local id=$1 filter=$2 row new list before
  shift 2
  list=$(api GET inbounds/list)
  row=$(jq -c --argjson id "$id" '.[] | select(.id == $id)' <<<"$list")
  [[ -n $row ]] || return 1
  new=$(jq -c "$@" "$filter" <<<"$row") || return 1
  before=$(inbounds_down "$list")
  (api POST "inbounds/update/$id" "$(inbound_body_of "$new")" >/dev/null) || return 1
  xray_heal "$before"
}

net_show() {
  local list name port proto listen en sni fp shown_reality2=no mark note fpl=""
  list=$(api GET inbounds/list)
  printf '%s %s %s %s\n' "$(padr Протоколы 22)" "$(padr Порт 12)" "$(padr Статус 8)" "Заметка"
  {
    while IFS='|' read -r name port proto listen en sni fp; do
      [[ -n $name ]] || continue
      [[ $name == REALITY-2 ]] && shown_reality2=yes
      if [[ $listen == 127.0.0.1 ]]; then mark="443/tcp"; else mark="$port/$(port_net "$proto")"; fi
      [[ $(port_net "$proto") == both ]] && mark=$port
      note=""
      [[ -z $sni ]] || note="сайт: $sni"
      [[ -n $fp && -z $fpl ]] && fpl=$fp
      printf '  %s %s %s %s\n' "$(padr "$name" 20)" "$(padr "$mark" 12)" "$(padr "$([[ $en == true ]] && echo вкл || echo выкл)" 8)" "$note"
    done < <(jq -r '.[] | (.streamSettings | if type == "string" then fromjson else . end) as $s
      | [.remark, .port, .protocol, .listen, .enable, ($s.realitySettings.serverNames[0] // ""),
         ($s.realitySettings.settings.fingerprint // $s.tlsSettings.settings.fingerprint // "")] | map(tostring) | join("|")' <<<"$list")
  }
  [[ $shown_reality2 == yes ]] || printf '  %s %s %s %s\n' "$(padr REALITY-2 20)" "$(padr – 12)" "$(padr выкл 8)" "$(mh "включить: waga → Протоколы, порты и маскировка → Второй REALITY на высоком порту")"
  echo
  echo "Отпечаток клиента: ${fpl:-?}$(mh " (сменить: waga → Протоколы, порты и маскировка → Сменить отпечаток клиента)")"
  if [[ ${SINGLE:-no} == yes && -f $PANEL_CONF ]] && panel_conf_py info "$PANEL_CONF" >/dev/null 2>&1; then
    net_panel
  fi
  if jq -e 'any(.[]; .protocol == "hysteria")' <<<"$list" >/dev/null; then
    if [[ -n $(hy_masq_state) ]]; then echo "Hysteria2 отвечает на посторонний запрос страницей сайта$(mh " (выключить: waga → Протоколы, порты и маскировка → Hysteria2: ответ чужим запросам)")"
    else echo "Hysteria2 без маскировки под сайт$(mh " (включить: waga → Протоколы, порты и маскировка → Hysteria2: ответ чужим запросам)")"; fi
  fi
}

net_toggle() { # on|off имя [-y]
  local act=$1 name row id en listen proto port net yes=no
  shift
  [[ -n ${1:-} ]] || die "waga net $act имя (например: waga net $act vmess-ws). Список: waga net"
  name=$(net_resolve "$1"); [[ ${2:-} == -y || ${2:-} == --yes ]] && yes=yes
  row=$(api GET inbounds/list | jq -c --arg n "${name,,}" '[.[] | select((.remark | ascii_downcase) == $n)][0] // empty')
  if [[ -z $row ]]; then
    if [[ $name == REALITY-2 && $act == on ]]; then reality_add; return; fi
    die "Нет подключения «$name». Список: waga → Протоколы, порты и маскировка → Показать протоколы и порты"
  fi
  id=$(jq -r '.id' <<<"$row"); en=$(jq -r '.enable' <<<"$row"); listen=$(jq -r '.listen' <<<"$row")
  proto=$(jq -r '.protocol' <<<"$row"); port=$(jq -r '.port' <<<"$row"); net=$(port_net "$proto")
  if [[ $act == off ]]; then
    [[ $en == true ]] || { say "$name уже выключен."; return 0; }
    if net_main_name "$name" && [[ $yes == no ]]; then
      if [[ -t 0 ]]; then
        local ans; read -r -p "$name – основной протокол. Выключить? [y/N] " ans
        [[ $ans =~ ^[yYдД]$ ]] || { echo "Отменено."; return 0; }
      else die "$name – основной протокол. Выключить: waga → Протоколы, порты и маскировка → Выключить или включить протокол"; fi
    fi
    (api POST "inbounds/setEnable/$id" '{"enable":false}' >/dev/null) || die "Панель не приняла изменение. Ничего не изменилось."
    if [[ $listen != 127.0.0.1 ]] && command -v ufw >/dev/null && ufw status 2>/dev/null | grep -q '^Status: active'; then port_ufw delete "$port" "$net"; fi
    if [[ $listen != 127.0.0.1 ]]; then say "$name выключен, порт $port/$net закрыт$(mh ". Вернуть: waga → Протоколы, порты и маскировка → Выключить или включить протокол")"; else say "$name выключен. Вернуть: waga → Протоколы, порты и маскировка → Выключить или включить протокол"; fi
    echo "Из подписки пропадёт при её обновлении в приложении."
  else
    [[ $en == true ]] && { say "$name уже включён."; return 0; }
    if [[ $listen != 127.0.0.1 ]] && command -v ufw >/dev/null && ufw status 2>/dev/null | grep -q '^Status: active'; then port_ufw allow "$port" "$net"; fi
    local before; before=$(inbounds_down)
    (api POST "inbounds/setEnable/$id" '{"enable":true}' >/dev/null) || die "Панель не приняла изменение. Ничего не изменилось."
    xray_heal "$before"
    say "$name включён."
  fi
}

net_fp() { # отпечаток
  local f=${1:-} n=0 id old
  [[ -n $f ]] || die "waga net fp отпечаток (chrome, firefox, safari, edge, ios, android, qq, 360, random, randomized)"
  f=${f,,}
  [[ $f =~ ^(chrome|firefox|safari|edge|ios|android|qq|360|random|randomized)$ ]] || die "Неизвестный отпечаток «$f». Доступны: chrome, firefox, safari, edge, ios, android, qq, 360, random, randomized."
  old=$(api GET inbounds/list | jq -r '[.[] | (.streamSettings | if type == "string" then fromjson else . end) | (.realitySettings.settings.fingerprint // .tlsSettings.settings.fingerprint // empty)][0] // "?"')
  while read -r id; do
    inbound_patch "$id" '.streamSettings |= ((if type == "string" then fromjson else . end)
      | (if .realitySettings.settings then .realitySettings.settings.fingerprint = $f else . end)
      | (if .tlsSettings.settings then .tlsSettings.settings.fingerprint = $f else . end)
      | (if .externalProxy then .externalProxy |= map(if has("fingerprint") then .fingerprint = $f else . end) else . end))' --arg f "$f" \
      && n=$((n + 1))
  done < <(api GET inbounds/list | jq -r '.[] | select((.streamSettings | if type == "string" then fromjson else . end) | (.security == "reality" or .security == "tls")) | .id')
  say "Отпечаток $old → ${B}$f${N}, обновлено подключений: $n."
  echo "Подписка обновится сама; вручную сохранённые ссылки замените (waga → Пользователи → Показать ссылки)."
  [[ ${WAGA_IN_MENU:-} == 1 ]] || echo "Вернуть прежний: waga → Протоколы, порты и маскировка → Сменить отпечаток клиента."
}

cmd_net() {
  local sub=${1:-}
  [[ -z $sub ]] || shift
  case ${sub,,} in
    "") net_show ;;
    site)
      if [[ ${1:-} == cleanup ]]; then
        [[ -f $SNI_GRACE ]] || { say "Прежних имён сайта нет – убирать нечего."; return 0; }
        grace_cleanup all; return $?
      fi
      [[ $# -gt 0 ]] || set -- --nearby; sni_rotate "$@" ;;
    port) port_set "$@" ;;
    off | on) net_toggle "${sub,,}" "$@" ;;
    fp) net_fp "$@" ;;
    masq) hy_masq "$@" ;;
    dns) net_dns "$@" ;;
    panel) net_panel "$@" ;;
    split) net_split "$@" ;;
    vision) case ${1:-} in on) cmd_vision --all ;; off) cmd_vision --all off ;; *) die "waga net vision on|off" ;; esac ;;
    gemini) net_gemini "$@" ;;
    awg) net_awg_obf "$@" ;;
    happ) net_happ ;;
    sub-legacy) net_sub_legacy "$@" ;;
    brand) net_brand "$@" ;;
    warp) case ${1:-status} in install|on) warp_install ;; remove|off) warp_remove ;; *) warp_status ;; esac ;;
    *) die "waga net [site [cleanup] | port имя порт | off имя | on имя | fp отпечаток | masq on|off | dns on|off | panel domain|ip | split on|off|check|apply | vision on|off]" ;;
  esac
}

# ---------- меню (как у x-ui) ----------

BOX_W=74
strip_ansi() { sed -E $'s/\x1b\\[[0-9;]*[a-zA-Z]//g' <<<"$1"; }
box_rule() { local i; for ((i = 0; i < BOX_W; i++)); do printf '═'; done; }
box_thin() { local i; for ((i = 0; i < BOX_W; i++)); do printf '─'; done; }
box_top() { printf '%s╔' "$C"; box_rule; printf '╗%s\n' "$N"; }
box_bot() { printf '%s╚' "$C"; box_rule; printf '╝%s\n' "$N"; }
box_sep() { printf '%s╟' "$C"; box_thin; printf '╢%s\n' "$N"; }
padr() {
  local plain n
  plain=$(strip_ansi "$1")
  n=$(($2 - ${#plain}))
  ((n < 0)) && n=0
  printf '%s%*s' "$1" "$n" ''
}
box_line() { printf '%s║%s  %s%s║%s\n' "$C" "$N" "$(padr "$1" $((BOX_W - 2)))" "$C" "$N"; }
box() { # заголовок, затем пункты; пустой пункт – разделитель
  local t=$1 l; shift
  box_top
  box_line "${B}${C}${t}${N}"
  box_sep
  for l in "$@"; do
    if [[ -z $l ]]; then box_sep
    else box_line "$l"; fi
  done
  box_bot
}
waga_logo() {
  printf '%s' "$C"
  cat <<'ART'
   ██╗    ██╗ █████╗  ██████╗  █████╗     ██╗   ██╗██████╗ ███╗   ██╗
   ██║    ██║██╔══██╗██╔════╝ ██╔══██╗    ██║   ██║██╔══██╗████╗  ██║
   ██║ █╗ ██║███████║██║  ███╗███████║    ██║   ██║██████╔╝██╔██╗ ██║
   ██║███╗██║██╔══██║██║   ██║██╔══██║    ╚██╗ ██╔╝██╔═══╝ ██║╚██╗██║
   ╚███╔███╔╝██║  ██║╚██████╔╝██║  ██║     ╚████╔╝ ██║     ██║ ╚████║
    ╚══╝╚══╝ ╚═╝  ╚═╝ ╚═════╝ ╚═╝  ╚═╝      ╚═══╝  ╚═╝     ╚═╝  ╚═══╝
ART
  printf '%s' "$N"
}
ask_tty() { read -r -p "$1" REPLY </dev/tty || exit 0; }
ask_num() { ask_tty "$1"; REPLY=${REPLY//[[:space:]]/}; }
pause() { read -r -p "${D}Enter – в меню${N} " _ </dev/tty || exit 0; }
# Подсказка «как сделать через меню» нужна в командной строке, но лишняя, когда человек уже в меню.
mh() { [[ ${WAGA_IN_MENU:-} == 1 ]] || printf '%s' "$*"; }
run_action() { ( export WAGA_IN_MENU=1; "$@" ) || true; }

menu_status() {
  local sni users st auto ram disk
  sni=$(sni_targets 2>/dev/null | awk -F'\t' '$2 == "reality" || $2 == "self" {print $4; exit}' || true)
  users=$(clients 2>/dev/null | jq '[.[] | select(.email | test("-awg[0-9]*$") | not)] | length' 2>/dev/null || echo "?")
  if systemctl is-active -q x-ui; then st="${G}● работает${N}"; else st="${R}● ОСТАНОВЛЕНА${N}"; fi
  if auto_enabled; then auto="${G}вкл${N}"; else auto="${D}выкл${N}"; fi
  ram=$(free -m 2>/dev/null | awk '/^Mem:/ {printf "%d/%dМБ", $3, $2}' || echo "?")
  disk=$(df -P / 2>/dev/null | awk 'NR==2 {print $5}' || echo "?")
  echo "  ${B}Сервер:${N} ${C}${HOST:-?}${N}  │  ${B}Маскировка:${N} ${sni:--}  │  ${B}Панель:${N} $st"
  echo "  ${B}Xray:${N} $(xray_version 2>/dev/null || echo '?')  │  ${B}Клиенты:${N} ${G}${users}${N}  │  ${B}RAM:${N} $ram  │  ${B}Диск:${N} $disk  │  ${B}Авто:${N} $auto"
}

pick_user() {
  cmd_list
  ask_tty "Имя пользователя: "
  PICK=${REPLY//[[:space:]]/}
  [[ -n $PICK ]] || return 1
  valid_name "$PICK"
}

u_add() {
  local name gb days dev a=()
  ask_tty "Имя пользователя: "; name=${REPLY//[[:space:]]/}
  ask_tty "Лимит трафика, ГБ (Enter – без лимита): "; gb=${REPLY//[[:space:]]/}
  ask_tty "Срок, дней (Enter – без срока): "; days=${REPLY//[[:space:]]/}
  ask_tty "Устройств (Enter – без ограничения): "; dev=${REPLY//[[:space:]]/}
  [[ -z $gb ]] || a+=(--gb "$gb"); [[ -z $days ]] || a+=(--days "$days"); [[ -z $dev ]] || a+=(--devices "$dev")
  cmd_add "$name" "${a[@]}"
}
u_link() {
  pick_user || return 0
  ask_num "1 – ссылки, 2 – AmneziaVPN, 3 – Telegram [1]: "
  case ${REPLY:-1} in 2) cmd_link "$PICK" --amnezia ;; 3) cmd_link "$PICK" --telegram ;; *) cmd_link "$PICK" ;; esac
}
u_limit() {
  local gb days dev a=()
  pick_user || return 0
  echo "Enter – не менять, 0 – без ограничения."
  ask_tty "Лимит трафика, ГБ: "; gb=${REPLY//[[:space:]]/}
  ask_tty "Срок, дней: "; days=${REPLY//[[:space:]]/}
  ask_tty "Устройств: "; dev=${REPLY//[[:space:]]/}
  [[ -z $gb ]] || a+=(--gb "$gb"); [[ -z $days ]] || a+=(--days "$days"); [[ -z $dev ]] || a+=(--devices "$dev")
  ((${#a[@]})) || { echo "Ничего не изменено."; return 0; }
  cmd_limit "$PICK" "${a[@]}"
}
u_toggle() {
  pick_user || return 0
  ask_num "1 – выключить, 2 – включить: "
  case $REPLY in 1) cmd_toggle "$PICK" false ;; 2) cmd_toggle "$PICK" true ;; *) echo "Отменено." ;; esac
}
u_del() { pick_user || return 0; cmd_del "$PICK"; }
u_import() { ask_tty "Путь к старой базе 3X-UI (напр. /root/old-x-ui.db): "; [[ -n ${REPLY//[[:space:]]/} ]] && cmd_import "${REPLY//[[:space:]]/}"; }

menu_users() {
  local c
  while :; do
    echo
    box "👥 Пользователи" \
      "${B}1.${N} Список клиентов ${D}(трафик, срок действия, статус)${N}" \
      "${B}2.${N} Добавить клиента ${D}(создать подписку и ключи)${N}" \
      "${B}3.${N} Показать ссылки ${D}(подписка, QR-код, Amnezia, TG)${N}" \
      "${B}4.${N} Изменить лимит ${D}(ГБ, дни, лимит устройств)${N}" \
      "${B}5.${N} Вкл / Выкл клиента ${D}(временная блокировка доступа)${N}" \
      "${B}6.${N} Удалить клиента ${D}(убрать со всех протоколов)${N}" \
      "${B}7.${N} Импорт из старой БД ${D}(перенос клиентов без поломки)${N}" "" \
      "${B}0.${N} Назад"
    ask_num "Выбор [0-7]: "; c=$REPLY
    case $c in
      1) run_action cmd_list; pause ;;
      2) run_action u_add; pause ;;
      3) run_action u_link; pause ;;
      4) run_action u_limit; pause ;;
      5) run_action u_toggle; pause ;;
      6) run_action u_del; pause ;;
      7) run_action u_import; pause ;;
      0 | "") return 0 ;;
      *) echo "Нет такого пункта." ;;
    esac
  done
}

pick_proto() { # PICK = название подключения (в том числе ещё не созданный REALITY-2)
  local -a names=(); local i n en
  mapfile -t names < <(api GET inbounds/list | jq -r '.[] | [.remark, (if .enable then "вкл" else "выкл" end)] | @tsv')
  names+=("REALITY-2"$'\t'"создать")
  i=0
  for n in "${names[@]}"; do
    i=$((i + 1))
    if [[ $n == REALITY-2$'\t'* ]] && api GET inbounds/list | jq -e 'any(.[]; .remark == "REALITY-2")' >/dev/null; then names[i-1]=""; i=$((i)); continue; fi
    printf '  %2d  %-16s %s\n' "$i" "${n%%$'\t'*}" "${n#*$'\t'}"
  done
  ask_num "Номер: "
  [[ $REPLY =~ ^[0-9]+$ ]] && ((REPLY >= 1 && REPLY <= ${#names[@]})) && [[ -n ${names[REPLY-1]} ]] || { echo "Отменено."; return 1; }
  PICK=${names[REPLY-1]%%$'\t'*}
}

n_site() {
  ask_num "1 – подобрать автоматически (сначала соседи по подсети), 2 – другой сайт, адрес введёте сами [1]: "
  if [[ ${REPLY:-1} == 2 ]]; then
    ask_tty "Адрес сайта (например example.com): "
    [[ -n ${REPLY//[[:space:]]/} ]] || { echo "Отменено."; return 0; }
    sni_rotate "${REPLY//[[:space:]]/}"
  else
    sni_rotate --nearby
  fi
}
n_port() { local p; pick_proto || return 0; p=$PICK; ask_num "Новый порт: "; port_set "$p" "$REPLY"; }
n_toggle() {
  local en
  pick_proto || return 0
  en=$(api GET inbounds/list | jq -r --arg n "$PICK" '[.[] | select(.remark == $n)][0].enable // "none"')
  case $en in
    true) net_toggle off "$PICK" ;;
    false) net_toggle on "$PICK" ;;
    *) net_toggle on "$PICK" ;;
  esac
}
n_panel() {
  net_panel
  ask_num "1 – открывать по домену, 2 – только по IP, Enter – оставить: "
  case $REPLY in 1) net_panel domain ;; 2) net_panel ip ;; esac
}
n_fp() {
  local -a fps=(chrome firefox safari edge ios android qq 360 random randomized); local i
  for i in "${!fps[@]}"; do printf '  %2d  %s\n' "$((i + 1))" "${fps[$i]}"; done
  ask_num "Номер: "
  [[ $REPLY =~ ^[0-9]+$ ]] && ((REPLY >= 1 && REPLY <= ${#fps[@]})) || { echo "Отменено."; return 0; }
  net_fp "${fps[REPLY-1]}"
}

# Пункты меню «Протоколы, порты и маскировка»: вопросы вместо аргументов команд.
n_split() {
  net_split
  echo
  ask_num "1 – включить, 2 – выключить, 3 – проверить список, 4 – применить правки списка, Enter – назад: "
  case $REPLY in 1) net_split on ;; 2) net_split off ;; 3) net_split check ;; 4) net_split apply ;; esac
}
n_dns() {
  net_dns
  echo
  ask_num "1 – включить, 2 – выключить, Enter – оставить как есть: "
  case $REPLY in 1) net_dns on ;; 2) net_dns off ;; esac
}
n_masq() {
  echo "Hysteria2 может отвечать на чужие запросы страницей обычного сайта, а не ошибкой."
  ask_num "1 – включить, 2 – выключить, Enter – оставить как есть: "
  case $REPLY in 1) hy_masq on ;; 2) hy_masq off ;; esac
}
n_cleanup() {
  [[ -f $SNI_GRACE ]] || { say "Прежних имён сайта нет – убирать нечего."; return 0; }
  grace_cleanup all
}

n_vision() {
  echo "Поток xtls-rprx-vision ускоряет REALITY и нужен большинству клиентов."
  ask_num "1 – включить у всех пользователей, 2 – выключить, Enter – оставить: "
  case $REPLY in 1) cmd_vision --all ;; 2) cmd_vision --all off ;; esac
}

n_gemini() {
  net_gemini show
  warp_status
  echo
  echo "  1. Маршрут GEMINI → IPv4 сервера (UseIPv4)"
  echo "  2. Маршрут GEMINI → WARP (127.0.0.1:40000)"
  echo "  3. Маршрут GEMINI → свой SOCKS5 (IP:PORT)"
  echo "  4. Маршрут GEMINI → обычный direct"
  echo "  5. Установить Cloudflare WARP (127.0.0.1:40000) в один клик"
  echo "  6. Удалить Cloudflare WARP"
  echo "  0. Назад"
  ask_num "Выбор [0-6]: "
  case $REPLY in
    1) net_gemini ipv4 ;;
    2) net_gemini warp 127.0.0.1:40000 ;;
    3) ask_tty "SOCKS5 (IP:PORT): "; [[ -n ${REPLY//[[:space:]]/} ]] && net_gemini warp "${REPLY//[[:space:]]/}" ;;
    4) net_gemini direct ;;
    5) warp_install ;;
    6) warp_remove ;;
  esac
}
n_sub_legacy() {
  net_sub_legacy_status
  echo
  ask_num "1 – включить (/sub/<subId> → waga-sub), 2 – выключить, Enter – назад: "
  case $REPLY in 1) net_sub_legacy on ;; 2) net_sub_legacy off ;; esac
}
n_awg_obf() { ask_num "Обфускация AWG: 1 – classic, 2 – mid, 3 – full (3.1), Enter – назад: "; case $REPLY in 1) net_awg_obf classic ;; 2) net_awg_obf mid ;; 3) net_awg_obf full ;; esac; }
menu_net() {
  local c
  while :; do
    echo
    box "🌐 Протоколы, порты и маскировка" \
      "${B} 1.${N} Протоколы и порты ${D}(статус всех подключений)${N}" \
      "${B} 2.${N} Сменить сайт маскировки ${D}(подбор нового SNI)${N}" \
      "${B} 3.${N} Сменить порт протокола ${D}(с автоправкой UFW)${N}" \
      "${B} 4.${N} Вкл / Выкл протокол ${D}(управление инбаундами)${N}" \
      "${B} 5.${N} Сменить отпечаток TLS ${D}(chrome, firefox, safari)${N}" \
      "${B} 6.${N} Второй REALITY ${D}(запасной на высоком порту)${N}" \
      "${B} 7.${N} Панель: IP или домен ${D}(смена адреса входа)${N}" \
      "${B} 8.${N} Раздельная маршрутизация ${D}(список сайтов через VPN)${N}" \
      "${B} 9.${N} DNS в подписках ${D}(DoH против утечек DNS)${N}" \
      "${B}10.${N} Маскировка Hysteria2 ${D}(ответ сайтом на HTTP/3)${N}" \
      "${B}11.${N} Убрать старые SNI ${D}(очистка льготных имён)${N}" \
      "${B}12.${N} Поток vision у REALITY ${D}(ускорение и совместимость)${N}" \
      "${B}13.${N} Маршрутизация GEMINI / WARP ${D}(6 доменов AI + WARP)${N}" \
      "${B}14.${N} Обфускация AmneziaWG ${D}(classic / mid / full 3.1)${N}" \
      "${B}15.${N} Happ: баннер и VPS-ноды ${D}(announce и доп. серверы)${N}" \
      "${B}16.${N} Совместимость /sub/ ${D}(работа старых подписок)${N}" \
      "${B}17.${N} Брендирование подписки ${D}(название, TG, HTML-заглушка)${N}" "" \
      "${B} 0.${N} Назад"
    ask_num "Выбор [0-17]: "; c=$REPLY
    case $c in
      1) run_action net_show; pause ;;
      2) run_action n_site; pause ;;
      3) run_action n_port; pause ;;
      4) run_action n_toggle; pause ;;
      5) run_action n_fp; pause ;;
      6) run_action net_toggle on reality2; pause ;;
      7) run_action n_panel; pause ;;
      8) run_action n_split; pause ;;
      9) run_action n_dns; pause ;;
      10) run_action n_masq; pause ;;
      11) run_action n_cleanup; pause ;;
      12) run_action n_vision; pause ;;
      13) run_action n_gemini; pause ;;
      14) run_action n_awg_obf; pause ;;
      15) run_action net_happ; pause ;;
      16) run_action n_sub_legacy; pause ;;
      17) run_action n_brand; pause ;;
      0 | "") return 0 ;;
      *) echo "Нет такого пункта." ;;
    esac
  done
}

menu_check() {
  local c
  while :; do
    echo
    box "🩺 Проверка и мониторинг сервера" \
      "${B}1.${N} Быстрая проверка ${D}(службы, порты, TLS, DNS, Gemini)${N}" \
      "${B}2.${N} Глубокая проверка ${D}(тест подключения реальным клиентом)${N}" \
      "${B}3.${N} Исправить безопасное ${D}(автопочинка служб, прав и DNS)${N}" "" \
      "${B}4.${N} Тест скорости канала ${D}(замер down/up и пинга VPS)${N}" \
      "${B}5.${N} Ресурсы сервера ${D}(CPU, RAM, диск, процессы Xray/Nginx)${N}" \
      "${B}6.${N} Живые подключения ${D}(онлайн-клиенты, сессии и топ трафика)${N}" "" \
      "${B}0.${N} Назад"
    ask_num "Выбор [0-6]: "; c=$REPLY
    case $c in
      1) run_action cmd_check; pause ;;
      2) run_action cmd_check --deep; pause ;;
      3) run_action cmd_fix; pause ;;
      4) run_action cmd_speedtest; pause ;;
      5) run_action cmd_resources; pause ;;
      6) run_action cmd_online; pause ;;
      0 | "") return 0 ;;
      *) echo "Нет такого пункта." ;;
    esac
  done
}

menu_auto() {
  local ans
  if auto_enabled; then
    ask_tty "Автообновление сейчас включено (ночью, только подписанные релизы). Выключить? [y/N] "
    [[ $REPLY =~ ^[yYдД]$ ]] && auto_off && say "Автообновление выключено. Обновляться вручную: пункт 5."
  else
    ask_tty "Автообновление сейчас выключено. Включить? [y/N] "
    [[ $REPLY =~ ^[yYдД]$ ]] && auto_on && say "Автообновление включено."
  fi
  return 0
}


# ---------- защита и оптимизация сервера (ручная установка из меню waga) ----------

SEC_SYSCTL_FILE=/etc/sysctl.d/99-waga-security.conf
SEC_APT_AUTO=/etc/apt/apt.conf.d/20auto-upgrades
SEC_APT_CONF=/etc/apt/apt.conf.d/51waga-security-upgrades
SEC_F2B_JAIL=/etc/fail2ban/jail.d/waga.local
SEC_F2B_SCAN=/etc/fail2ban/filter.d/waga-nginx-scan.conf
SEC_F2B_LIM=/etc/fail2ban/filter.d/waga-nginx-limit.conf
SEC_DDNS_ENV=/etc/waga/ddns.env
SEC_DDNS_BIN=/usr/local/lib/waga/ddns-update.sh
SEC_NGX_ZONES=/etc/nginx/conf.d/00-waga-sec-zones.conf
SEC_NGX_DIR=/etc/nginx/waga-sec.d
SEC_NGX_LIM_DIR=/etc/nginx/waga-limit.d
SEC_NGX_LOG=/var/log/nginx/waga-sec.log

sec_ssh_ports() {
  { sshd -T 2>/dev/null | awk '$1 == "port" {print $2}'
    ss -H -ltnp 2>/dev/null | awk '/"sshd"/ {n = split($4, a, ":"); print a[n]}'
    awk '{print $4}' <<<"${SSH_CONNECTION:-}"
  } | grep -E '^[0-9]{1,5}$' | sort -un | paste -sd, - || echo "22"
}

sec_nginx_ensure_hooks() {
  local conf=$PANEL_CONF ppath spath bak tmp
  local -a paths=()
  [[ -f $conf ]] || die "Конфиг nginx $conf не найден (функция доступна в режиме «всё на 443»)."
  install -d -m 755 "$SEC_NGX_DIR" "$SEC_NGX_LIM_DIR"
  spath=${SUB_PATH:-}
  ppath=$(panel_web_path 2>/dev/null || true)
  [[ -n $spath ]] && paths+=("$spath")
  [[ -n $ppath ]] && paths+=("$ppath")
  if [[ -f /etc/waga-sub/config.json ]]; then
    local ex
    while IFS= read -r ex; do [[ -n $ex ]] && paths+=("$ex"); done < <(jq -r '.extra_paths[]?' /etc/waga-sub/config.json 2>/dev/null || true)
  fi
  bak=$(mktemp); tmp=$(mktemp)
  cp -p "$conf" "$bak"
  if ! python3 - "$conf" "${paths[@]}" >"$tmp" <<'PY'
import re, sys

conf = sys.argv[1]
target_paths = [p for p in sys.argv[2:] if p]
text = open(conf, encoding="utf-8").read()

sec_inc = "    include /etc/nginx/waga-sec.d/*.conf;"
lim_inc = "        include /etc/nginx/waga-limit.d/*.conf;"

def match_brace(t, start):
    depth = 0
    for j in range(start, len(t)):
        if t[j] == "{":
            depth += 1
        elif t[j] == "}":
            depth -= 1
            if depth == 0:
                return j + 1
    return -1

def patch_server(blk):
    if "waga-sec.d/*.conf" not in blk:
        m = re.search(r"^[ \t]*access_log[ \t]+[^;]+;\s*$", blk, re.M)
        if m:
            blk = blk[:m.end()] + "\n" + sec_inc + blk[m.end():]
        else:
            m2 = re.search(r"^[ \t]*location[ \t]+", blk, re.M)
            if m2:
                blk = blk[:m2.start()] + sec_inc + "\n" + blk[m2.start():]
    for path in target_paths:
        pat = re.compile(r"(^[ \t]*location[ \t]+" + re.escape(path) + r"[ \t]*\{)", re.M)
        pos = 0
        while True:
            m = pat.search(blk, pos)
            if not m:
                break
            end = match_brace(blk, m.end() - 1)
            if end == -1:
                break
            loc_blk = blk[m.start():end]
            if "waga-limit.d/*.conf" not in loc_blk:
                ins = m.end()
                blk = blk[:ins] + "\n" + lim_inc + blk[ins:]
                pos = end + len(lim_inc) + 1
            else:
                pos = end
    return blk

out = []
i = 0
while True:
    m = re.search(r"^server\s*\{", text[i:], re.M)
    if not m:
        out.append(text[i:])
        break
    a = i + m.start()
    b = match_brace(text, a)
    if b == -1:
        out.append(text[i:])
        break
    out.append(text[i:a])
    out.append(patch_server(text[a:b]))
    i = b

sys.stdout.write("".join(out))
PY
  then
    rm -f "$bak" "$tmp"
    die "Не удалось подготовить конфиг nginx $conf."
  fi
  cat "$tmp" >"$conf"
  if ! nginx -t >/dev/null 2>&1; then
    cat "$bak" >"$conf"
    rm -f "$bak" "$tmp"
    die "nginx не принял обновлённый конфиг – всё возвращено как было."
  fi
  rm -f "$bak" "$tmp"
}

sec_nginx_reload_or_rollback() { # файл-конфига бэкап-или-пусто
  local target=$1 bak=${2:-} err=""
  if err=$(nginx -t 2>&1) && systemctl reload nginx; then
    [[ -n $bak ]] && rm -f "$bak"
    return 0
  fi
  if [[ -n $bak && -f $bak ]]; then
    cat "$bak" >"$target"
    rm -f "$bak"
  else
    rm -f "$target"
  fi
  nginx -t >/dev/null 2>&1 && systemctl reload nginx || true
  warn "nginx отклонил конфигурацию: $(tail -n 2 <<<"$err" | tr '\n' ' ')"
  return 1
}

# --- 1. Сетевой тюнинг ядра (sysctl) ---

sec_sysctl_status() {
  local cc qd rmem wmem syn rp redir
  cc=$(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null || echo "?")
  qd=$(sysctl -n net.core.default_qdisc 2>/dev/null || echo "?")
  rmem=$(sysctl -n net.core.rmem_max 2>/dev/null || echo "?")
  wmem=$(sysctl -n net.core.wmem_max 2>/dev/null || echo "?")
  syn=$(sysctl -n net.ipv4.tcp_syncookies 2>/dev/null || echo "?")
  rp=$(sysctl -n net.ipv4.conf.all.rp_filter 2>/dev/null || echo "?")
  redir=$(sysctl -n net.ipv4.conf.all.accept_redirects 2>/dev/null || echo "?")
  if [[ -f $SEC_SYSCTL_FILE ]]; then
    printf '%s\n' "${G}✅${N} Тюнинг ядра sysctl: включён ($SEC_SYSCTL_FILE)"
  else
    printf '%s\n' "${D}ℹ ${N} Тюнинг ядра sysctl: не установлен"
  fi
  echo "   TCP: $cc / $qd · UDP-буферы: rmem=$rmem wmem=$wmem · syncookies=$syn · rp_filter=$rp · accept_redirects=$redir"
}

sec_sysctl_on() {
  modprobe tcp_bbr 2>/dev/null || true
  cat >"$SEC_SYSCTL_FILE" <<'EOF'
# WAGA: сетевой тюнинг (BBR + UDP-буферы для Hysteria2/AmneziaWG) и защита стека TCP/IP
net.core.default_qdisc = fq
net.ipv4.tcp_congestion_control = bbr
net.core.rmem_max = 16777216
net.core.wmem_max = 16777216
net.core.rmem_default = 1048576
net.core.wmem_default = 1048576
net.ipv4.tcp_syncookies = 1
net.ipv4.conf.all.rp_filter = 1
net.ipv4.conf.default.rp_filter = 1
net.ipv4.conf.all.accept_redirects = 0
net.ipv4.conf.default.accept_redirects = 0
net.ipv6.conf.all.accept_redirects = 0
net.ipv6.conf.default.accept_redirects = 0
net.ipv4.conf.all.send_redirects = 0
net.ipv4.conf.default.send_redirects = 0
net.ipv4.conf.all.accept_source_route = 0
net.ipv4.conf.default.accept_source_route = 0
EOF
  sysctl -e -p "$SEC_SYSCTL_FILE" >/dev/null 2>&1 || sysctl --system >/dev/null 2>&1 || true
  say "Тюнинг ядра sysctl применён."
  sec_sysctl_status
}

sec_sysctl_off() {
  if [[ ! -f $SEC_SYSCTL_FILE ]]; then
    say "Файл $SEC_SYSCTL_FILE не установлен."
    return 0
  fi
  rm -f "$SEC_SYSCTL_FILE"
  sysctl --system >/dev/null 2>&1 || true
  say "Тюнинг ядра sysctl от WAGA удалён (значения по умолчанию вернутся после перезагрузки или sysctl)."
}

# --- 2. Автообновления безопасности ОС (unattended-upgrades) ---

sec_updates_status() {
  if [[ -f $SEC_APT_CONF ]] && grep -q 'Unattended-Upgrade "1"' "$SEC_APT_AUTO" 2>/dev/null; then
    printf '%s\n' "${G}✅${N} Автообновления безопасности ОС: включены (только security, без автоперезагрузки, x-ui/xray не трогаются)"
  else
    printf '%s\n' "${D}ℹ ${N} Автообновления безопасности ОС: не настроены"
  fi
}

sec_updates_on() {
  if ! dpkg-query -W -f='${Status}' unattended-upgrades 2>/dev/null | grep -q "install ok installed"; then
    say "Устанавливаю пакет unattended-upgrades..."
    DEBIAN_FRONTEND=noninteractive apt-get -o DPkg::Lock::Timeout=180 update -qq >/dev/null 2>&1 || true
    DEBIAN_FRONTEND=noninteractive apt-get -o DPkg::Lock::Timeout=180 install -y -qq unattended-upgrades >/dev/null \
      || die "Не удалось установить unattended-upgrades."
  fi
  cat >"$SEC_APT_AUTO" <<'EOF'
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Unattended-Upgrade "1";
APT::Periodic::AutocleanInterval "7";
EOF
  cat >"$SEC_APT_CONF" <<'EOF'
// WAGA: только обновления безопасности ОС, без перезагрузок и без сторонних пакетов
Unattended-Upgrade::Allowed-Origins {
    "${distro_id}:${distro_codename}-security";
    "${distro_id}ESMApps:${distro_codename}-apps-security";
    "${distro_id}ESM:${distro_codename}-infra-security";
    "origin=Debian,codename=${distro_codename}-security,label=Debian-Security";
};
Unattended-Upgrade::Package-Blacklist {
    "x-ui";
    "xray";
};
Unattended-Upgrade::Automatic-Reboot "false";
Unattended-Upgrade::Remove-Unused-Dependencies "true";
EOF
  systemctl enable --now apt-daily.timer apt-daily-upgrade.timer >/dev/null 2>&1 || true
  say "Автообновления безопасности ОС включены (только security-патчи, без перезагрузок)."
}

sec_updates_off() {
  rm -f "$SEC_APT_CONF"
  if [[ -f $SEC_APT_AUTO ]]; then
    sed -i 's/Unattended-Upgrade "1"/Unattended-Upgrade "0"/' "$SEC_APT_AUTO"
  fi
  say "Автообновления безопасности ОС от WAGA выключены."
}

# --- 3. Fail2ban (sshd + nginx + ignoreip) ---

sec_f2b_get_ignoreip() {
  if [[ -f $SEC_F2B_JAIL ]]; then
    awk -F= '/^[[:space:]]*ignoreip[[:space:]]*=/ {sub(/^[[:space:]]+/, "", $2); print $2; exit}' "$SEC_F2B_JAIL"
  else
    echo "127.0.0.1/8 ::1"
  fi
}

sec_f2b_status() {
  local ig banned="" j
  if [[ -f $SEC_F2B_JAIL ]] && systemctl is-active -q fail2ban 2>/dev/null; then
    ig=$(sec_f2b_get_ignoreip)
    printf '%s\n' "${G}✅${N} Fail2ban (WAGA): активен"
    echo "   Белый список (ignoreip): $ig"
    for j in sshd waga-nginx-scan waga-nginx-limit; do
      if fail2ban-client status "$j" >/dev/null 2>&1; then
        banned=$(fail2ban-client status "$j" 2>/dev/null | awk -F: '/Currently banned/ {gsub(/ /,"",$2); print $2}')
        echo "   Джейл $j: активен (в бане: ${banned:-0})"
      fi
    done
  else
    printf '%s\n' "${D}ℹ ${N} Fail2ban (WAGA): не настроен"
  fi
}

sec_f2b_validate_ip() { # ip-или-cidr
  python3 - "$1" <<'PY' >/dev/null 2>&1
import ipaddress, sys
ipaddress.ip_network(sys.argv[1], strict=False)
PY
}

sec_f2b_write_jail() { # строка-ignoreip
  local ig=$1 sshp
  sshp=$(sec_ssh_ports)
  install -d -m 755 /etc/fail2ban/jail.d /etc/fail2ban/filter.d
  cat >"$SEC_F2B_SCAN" <<'EOF'
[Definition]
failregex = ^<HOST> - \S+ \[.*?\] "(?:GET|POST|HEAD|PUT|DELETE|OPTIONS|PATCH) .*? HTTP/\S+" (?:400|401|403|444) \d+
            ^<HOST> - \S+ \[.*?\] "[^"]*" 444 0
ignoreregex = /favicon\.ico|/robots\.txt
EOF
  cat >"$SEC_F2B_LIM" <<'EOF'
[Definition]
failregex = limiting requests, excess: .* by zone "waga_req", client: <HOST>,
            limiting connections by zone "waga_conn", client: <HOST>,
ignoreregex =
EOF
  {
    echo "# WAGA: защита SSH и Nginx с белым списком ignoreip"
    echo "[DEFAULT]"
    echo "ignoreip = $ig"
    echo "bantime = 1h"
    echo "findtime = 10m"
    echo "maxretry = 5"
    echo ""
    echo "[sshd]"
    echo "enabled = true"
    echo "port = ${sshp:-22}"
    echo "backend = systemd"
    echo "maxretry = 5"
    echo "bantime = 1h"
    if [[ ${SINGLE:-no} == yes && -f $PANEL_CONF ]]; then
      echo ""
      echo "[waga-nginx-scan]"
      echo "enabled = true"
      echo "port = http,https"
      echo "filter = waga-nginx-scan"
      echo "logpath = $SEC_NGX_LOG"
      echo "maxretry = 12"
      echo "findtime = 2m"
      echo "bantime = 1h"
      echo ""
      echo "[waga-nginx-limit]"
      echo "enabled = true"
      echo "port = http,https"
      echo "filter = waga-nginx-limit"
      echo "logpath = /var/log/nginx/error.log"
      echo "maxretry = 6"
      echo "findtime = 2m"
      echo "bantime = 1h"
    fi
  } >"$SEC_F2B_JAIL"
}

sec_f2b_on() { # [extra_ignoreip]
  local extra=${1:-} cur_ip="" ig
  if ! command -v fail2ban-client >/dev/null 2>&1; then
    say "Устанавливаю Fail2ban..."
    DEBIAN_FRONTEND=noninteractive apt-get -o DPkg::Lock::Timeout=180 update -qq >/dev/null 2>&1 || true
    DEBIAN_FRONTEND=noninteractive apt-get -o DPkg::Lock::Timeout=180 install -y -qq fail2ban >/dev/null \
      || die "Не удалось установить fail2ban."
  fi
  ig=$(sec_f2b_get_ignoreip)
  cur_ip=${SSH_CONNECTION%% *}
  if [[ -n $cur_ip ]] && sec_f2b_validate_ip "$cur_ip" && [[ " $ig " != *" $cur_ip "* ]]; then
    if [[ -z $extra && -t 0 && -t 1 ]]; then
      ask_tty "Добавить ваш текущий IP ($cur_ip) в белый список ignoreip от самобана? [Y/n] "
      [[ ${REPLY,,} == n* || ${REPLY,,} == н* ]] || ig="$ig $cur_ip"
    else
      ig="$ig $cur_ip"
    fi
  fi
  if [[ -n $extra ]]; then
    local tok
    for tok in $extra; do
      sec_f2b_validate_ip "$tok" || die "Неверный IP или подсеть: $tok"
      [[ " $ig " == *" $tok "* ]] || ig="$ig $tok"
    done
  fi
  if [[ ${SINGLE:-no} == yes && -f $PANEL_CONF ]]; then
    sec_nginx_ensure_hooks
    touch "$SEC_NGX_LOG" /var/log/nginx/error.log
    chown www-data:adm "$SEC_NGX_LOG" 2>/dev/null || true
    cat >"$SEC_NGX_DIR/10-log.conf" <<EOF
# WAGA: журнал доступа для Fail2ban (перебор путей панели и массовые 404/444)
access_log $SEC_NGX_LOG combined;
EOF
    cat >/etc/logrotate.d/waga-nginx <<EOF
$SEC_NGX_LOG {
    daily
    missingok
    rotate 7
    compress
    delaycompress
    notifempty
    create 0640 www-data adm
    sharedscripts
    postrotate
        systemctl reload nginx >/dev/null 2>&1 || true
    endscript
}
EOF
    sec_nginx_reload_or_rollback "$SEC_NGX_DIR/10-log.conf" "" || die "Не удалось включить журнал nginx для Fail2ban."
  fi
  sec_f2b_write_jail "$ig"
  systemctl enable fail2ban >/dev/null 2>&1 || true
  systemctl restart fail2ban || die "Fail2ban не запустился – проверьте: journalctl -u fail2ban -n 30"
  say "Fail2ban настроен и запущен."
  sec_f2b_status
}

sec_f2b_ignoreip_add() {
  local raw=${1:-} ig tok changed=no
  [[ -f $SEC_F2B_JAIL ]] || die "Сначала включите Fail2ban (пункт 1)."
  [[ -n $raw ]] || die "Укажите IP или подсеть (например 109.252.0.0/16)."
  ig=$(sec_f2b_get_ignoreip)
  for tok in $raw; do
    sec_f2b_validate_ip "$tok" || die "Неверный IP или подсеть: $tok"
    if [[ " $ig " != *" $tok "* ]]; then
      ig="$ig $tok"
      changed=yes
    fi
  done
  if [[ $changed == yes ]]; then
    sec_f2b_write_jail "$ig"
    systemctl reload fail2ban 2>/dev/null || systemctl restart fail2ban
    say "Обновлён белый список ignoreip: $ig"
  else
    say "Эти адреса уже в белом списке: $ig"
  fi
}

sec_f2b_ignoreip_del() {
  local target=${1:-} ig new="" tok
  [[ -f $SEC_F2B_JAIL ]] || die "Fail2ban (WAGA) не настроен."
  [[ -n $target ]] || die "Укажите IP или подсеть для удаления."
  [[ $target == 127.0.0.1/8 || $target == ::1 ]] && die "Локальный адрес $target удалять нельзя."
  ig=$(sec_f2b_get_ignoreip)
  for tok in $ig; do
    [[ $tok == "$target" ]] || new+="${new:+ }$tok"
  done
  sec_f2b_write_jail "$new"
  systemctl reload fail2ban 2>/dev/null || systemctl restart fail2ban
  say "Удалено из ignoreip. Текущий список: $new"
}

sec_f2b_unban() {
  local target=${1:---all}
  command -v fail2ban-client >/dev/null 2>&1 || die "Fail2ban не установлен."
  if [[ $target == --all || $target == all ]]; then
    fail2ban-client unban --all >/dev/null 2>&1 || true
    say "Все временные баны Fail2ban сняты."
  else
    sec_f2b_validate_ip "$target" || die "Неверный IP: $target"
    fail2ban-client unban "$target" >/dev/null 2>&1 || true
    say "Адрес $target разбанен."
  fi
}

sec_f2b_off() {
  rm -f "$SEC_F2B_JAIL" "$SEC_F2B_SCAN" "$SEC_F2B_LIM" "$SEC_NGX_DIR/10-log.conf" /etc/logrotate.d/waga-nginx
  if command -v nginx >/dev/null 2>&1 && nginx -t >/dev/null 2>&1; then
    systemctl reload nginx >/dev/null 2>&1 || true
  fi
  if systemctl is-active -q fail2ban 2>/dev/null; then
    fail2ban-client reload >/dev/null 2>&1 || systemctl restart fail2ban >/dev/null 2>&1 || true
  fi
  say "Правила Fail2ban от WAGA выключены и удалены."
}

# --- 4. Автообновление домена (DDNS + TLS-сертификат) ---

sec_domain_status() {
  local cert="" end left
  if systemctl is-enabled -q waga-ddns.timer 2>/dev/null && [[ -f $SEC_DDNS_ENV ]]; then
    local mode dom
    mode=$(awk -F= '/^DDNS_MODE=/ {gsub(/"/, "", $2); print $2}' "$SEC_DDNS_ENV" 2>/dev/null || echo "?")
    dom=$(awk -F= '/^DDNS_DOMAIN=/ {gsub(/"/, "", $2); print $2}' "$SEC_DDNS_ENV" 2>/dev/null || echo "")
    printf '%s\n' "${G}✅${N} Автообновление домена (DDNS): активно ($mode${dom:+, $dom.duckdns.org}, каждые 5 мин)"
  else
    printf '%s\n' "${D}ℹ ${N} Автообновление домена (DDNS): выключено"
  fi
  for cert in /root/cert/domain/fullchain.pem /root/cert/ip/fullchain.pem; do
    [[ -f $cert ]] || continue
    end=$(openssl x509 -in "$cert" -noout -enddate 2>/dev/null | cut -d= -f2 || true)
    [[ -n $end ]] || continue
    left=$((($(date -d "$end" +%s) - $(date +%s)) / 86400))
    echo "   TLS ($cert): действителен ещё ~${left} дн."
  done
}

sec_ddns_install_units() {
  install -d -m 755 /usr/local/lib/waga
  cat >"$SEC_DDNS_BIN" <<'SCRIPT'
#!/usr/bin/env bash
set -euo pipefail
ENV_FILE=/etc/waga/ddns.env
[[ -f $ENV_FILE ]] || exit 0
# Файл читаем не через source (исполнение от root), а белым списком ключей и значений.
ddns_vars=$(python3 - "$ENV_FILE" <<'PY'
import re, shlex, sys
ALLOWED = {
    "DDNS_MODE": r"(duckdns|url)",
    "DDNS_DOMAIN": r"[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?",
    "DDNS_TOKEN": r"[A-Za-z0-9-]{8,128}",
    "DDNS_URL": r"https://[^\s\"'`$\\]{1,1000}",
}
try:
    for raw in open(sys.argv[1], encoding="utf-8"):
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        k, sep, v = line.partition("=")
        if not sep or k not in ALLOWED:
            raise ValueError("недопустимая строка: " + k)
        parts = shlex.split(v, posix=True)
        if len(parts) != 1 or not re.fullmatch(ALLOWED[k], parts[0]):
            raise ValueError("недопустимое значение " + k)
        print(k + "=" + shlex.quote(parts[0]))
except Exception as e:
    sys.stderr.write("WAGA DDNS: ddns.env отклонён: %s\n" % e)
    sys.exit(1)
PY
) || exit 1
eval "$ddns_vars"

ip=""
for u in https://api.ipify.org https://ipv4.icanhazip.com https://ifconfig.me/ip; do
  ip=$(curl -4 -fsS -m 8 "$u" 2>/dev/null | tr -d '[:space:]') || true
  [[ $ip =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]] && break
  ip=""
done
[[ -n $ip ]] || { echo "WAGA DDNS: не удалось определить IPv4" >&2; exit 1; }

if [[ ${DDNS_MODE:-} == duckdns ]]; then
  resp=$(printf 'url = "https://www.duckdns.org/update?domains=%s&token=%s&ip=%s"\n' "$DDNS_DOMAIN" "$DDNS_TOKEN" "$ip" \
    | curl -4 -fsS -m 15 -K - 2>/dev/null || true)
  if [[ $resp == OK ]]; then
    echo "WAGA DDNS: ${DDNS_DOMAIN}.duckdns.org -> $ip (OK)"
  else
    echo "WAGA DDNS: ошибка обновления ${DDNS_DOMAIN}.duckdns.org (ответ: ${resp:-пусто})" >&2
    exit 1
  fi
elif [[ ${DDNS_MODE:-} == url && -n ${DDNS_URL:-} ]]; then
  final_url=${DDNS_URL//\{IP\}/$ip}
  printf 'url = "%s"\n' "$final_url" | curl -4 -fsS -m 15 -K - >/dev/null
  echo "WAGA DDNS: webhook выполнен (IP=$ip)"
fi
SCRIPT
  chmod 700 "$SEC_DDNS_BIN"
  cat >/etc/systemd/system/waga-ddns.service <<UNIT
[Unit]
Description=WAGA: автообновление A-записи домена (DDNS)
After=network-online.target
Wants=network-online.target

[Service]
Type=oneshot
ExecStart=$SEC_DDNS_BIN
UNIT
  cat >/etc/systemd/system/waga-ddns.timer <<'UNIT'
[Unit]
Description=WAGA: проверка и обновление домена (DDNS) каждые 5 минут

[Timer]
OnBootSec=1min
OnUnitActiveSec=5min
AccuracySec=30s

[Install]
WantedBy=timers.target
UNIT
  systemctl daemon-reload
  systemctl enable --now waga-ddns.timer >/dev/null 2>&1
}

sec_ddns_duckdns() { # домен токен
  local dom=${1:-} tok=${2:-}
  dom=${dom,,}; dom=${dom%.duckdns.org}; dom=${dom// /}
  tok=${tok// /}
  [[ $dom =~ ^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$ ]] || die "Неверное имя поддомена DuckDNS: $dom"
  [[ $tok =~ ^[A-Za-z0-9-]{8,128}$ ]] || die "Неверный формат токена DuckDNS."
  install -d -m 700 /etc/waga
  (umask 077; printf 'DDNS_MODE="duckdns"\nDDNS_DOMAIN=%q\nDDNS_TOKEN=%q\n' "$dom" "$tok" >"$SEC_DDNS_ENV")
  chmod 600 "$SEC_DDNS_ENV"
  sec_ddns_install_units
  if "$SEC_DDNS_BIN"; then
    say "Автообновление DuckDNS (${dom}.duckdns.org) включено и проверено (таймер каждые 5 мин)."
  else
    sec_ddns_off >/dev/null 2>&1 || true
    die "DuckDNS вернул ошибку (проверьте имя домена и токен). Таймер не активирован."
  fi
}

sec_ddns_url() { # https://...
  local url=${1:-}
  [[ $url == https://* && $url != *'"'* && $url != *$'\n'* ]] || die "Нужна корректная HTTPS-ссылка (можно использовать {IP} для подстановки IPv4)."
  install -d -m 700 /etc/waga
  (umask 077; printf 'DDNS_MODE="url"\nDDNS_URL=%q\n' "$url" >"$SEC_DDNS_ENV")
  chmod 600 "$SEC_DDNS_ENV"
  sec_ddns_install_units
  "$SEC_DDNS_BIN" && say "Автообновление домена по DDNS URL включено (таймер каждые 5 мин)."
}

sec_ddns_off() {
  systemctl disable --now waga-ddns.timer waga-ddns.service >/dev/null 2>&1 || true
  rm -f /etc/systemd/system/waga-ddns.timer /etc/systemd/system/waga-ddns.service "$SEC_DDNS_ENV" "$SEC_DDNS_BIN"
  systemctl daemon-reload >/dev/null 2>&1 || true
  say "Автообновление домена (DDNS) выключено."
}

sec_domain_tls_renew() {
  if [[ -x /root/.acme.sh/acme.sh ]]; then
    say "Запускаю проверку продления TLS-сертификатов (acme.sh --cron)..."
    /root/.acme.sh/acme.sh --cron --home /root/.acme.sh || warn "acme.sh завершился с предупреждением (возможно, срок продления ещё не наступил)."
    echo '17 4 * * * root systemctl reload nginx >/dev/null 2>&1' >/etc/cron.d/waga-nginx-reload
    nginx -t >/dev/null 2>&1 && systemctl reload nginx || true
    say "Автопродление TLS и перечитывание сертификата nginx проверены."
  else
    warn "acme.sh не найден в /root/.acme.sh/acme.sh."
  fi
  sec_domain_status
}

# --- 5. Rate limiting в Nginx (панель и waga-sub) ---

sec_ratelimit_status() {
  if [[ -f $SEC_NGX_ZONES && -f $SEC_NGX_LIM_DIR/10-limit.conf ]]; then
    local rate burst conn
    rate=$(sed -n 's/.*rate=\([^; ]*\).*/\1/p' "$SEC_NGX_ZONES" | head -1)
    burst=$(sed -n 's/.*burst=\([0-9]*\).*/\1/p' "$SEC_NGX_LIM_DIR/10-limit.conf" | head -1)
    conn=$(awk '$1 == "limit_conn" {sub(/;/,"",$3); print $3; exit}' "$SEC_NGX_LIM_DIR/10-limit.conf")
    printf '%s\n' "${G}✅${N} Rate limiting в Nginx: включён (rate=${rate:-20r/s}, burst=${burst:-10}, limit_conn=${conn:-20})"
  else
    printf '%s\n' "${D}ℹ ${N} Rate limiting в Nginx: выключен"
  fi
}

sec_ratelimit_on() { # [rate] [burst] [conn]
  local rate=${1:-20r/s} burst=${2:-40} conn=${3:-60} bak_z="" bak_l=""
  [[ ${SINGLE:-no} == yes && -f $PANEL_CONF ]] || die "Rate limiting Nginx работает в режиме «всё на 443»."
  [[ $rate =~ ^[0-9]+r/[sm]$ ]] || die "Неверный формат rate (пример: 20r/s или 30r/m)."
  [[ $burst =~ ^[0-9]{1,3}$ && $conn =~ ^[0-9]{1,3}$ ]] || die "burst и limit_conn должны быть целыми числами."
  sec_nginx_ensure_hooks
  [[ -f $SEC_NGX_ZONES ]] && { bak_z=$(mktemp); cp -p "$SEC_NGX_ZONES" "$bak_z"; }
  [[ -f $SEC_NGX_LIM_DIR/10-limit.conf ]] && { bak_l=$(mktemp); cp -p "$SEC_NGX_LIM_DIR/10-limit.conf" "$bak_l"; }
  cat >"$SEC_NGX_ZONES" <<EOF
# WAGA: зоны ограничения частоты запросов и одновременных соединений (127.0.0.1 исключён для waga check)
geo \$waga_limit_exempt {
    default 0;
    127.0.0.1/32 1;
    ::1/128 1;
}
map \$waga_limit_exempt \$waga_limit_key {
    0 \$binary_remote_addr;
    1 "";
}
limit_req_zone \$waga_limit_key zone=waga_req:10m rate=${rate};
limit_conn_zone \$waga_limit_key zone=waga_conn:10m;
limit_req_status 429;
limit_conn_status 429;
EOF
  cat >"$SEC_NGX_LIM_DIR/10-limit.conf" <<EOF
# WAGA: защита панели 3X-UI и подписки waga-sub от брутфорса и флуда
limit_req zone=waga_req burst=${burst} nodelay;
limit_conn waga_conn ${conn};
EOF
  if nginx -t >/dev/null 2>&1 && systemctl reload nginx; then
    [[ -n $bak_z ]] && rm -f "$bak_z"; [[ -n $bak_l ]] && rm -f "$bak_l"
    say "Rate limiting в Nginx включён (rate=${rate}, burst=${burst}, limit_conn=${conn})."
  else
    [[ -n $bak_z ]] && cat "$bak_z" >"$SEC_NGX_ZONES" || rm -f "$SEC_NGX_ZONES"
    [[ -n $bak_l ]] && cat "$bak_l" >"$SEC_NGX_LIM_DIR/10-limit.conf" || rm -f "$SEC_NGX_LIM_DIR/10-limit.conf"
    [[ -n $bak_z ]] && rm -f "$bak_z"; [[ -n $bak_l ]] && rm -f "$bak_l"
    nginx -t >/dev/null 2>&1 && systemctl reload nginx || true
    die "nginx не принял конфигурацию rate limiting – всё возвращено как было."
  fi
}

sec_ratelimit_off() {
  rm -f "$SEC_NGX_ZONES" "$SEC_NGX_LIM_DIR/10-limit.conf"
  if command -v nginx >/dev/null 2>&1 && nginx -t >/dev/null 2>&1; then
    systemctl reload nginx >/dev/null 2>&1 || true
  fi
  say "Rate limiting в Nginx выключен."
}

# --- 6. 2FA (TOTP) в панели 3X-UI ---

sec_2fa_status() {
  local en
  en=$(api POST setting/all '{}' 2>/dev/null | jq -r '.twoFactorEnable // false' 2>/dev/null || echo "?")
  if [[ $en == true ]]; then
    printf '%s\n' "${G}✅${N} 2FA (TOTP) в панели 3X-UI: включена"
  else
    printf '%s\n' "${D}ℹ ${N} 2FA (TOTP) в панели 3X-UI: выключена"
  fi
}

sec_totp_verify() { # secret code
  python3 - "$1" "$2" <<'PY'
import base64, hashlib, hmac, struct, sys, time
secret = sys.argv[1].strip().upper()
code = sys.argv[2].strip()
if not (len(code) == 6 and code.isdigit()):
    sys.exit(1)
pad = "=" * (-len(secret) % 8)
key = base64.b32decode(secret + pad)
now = int(time.time()) // 30
for step in (now - 1, now, now + 1):
    msg = struct.pack(">Q", step)
    dig = hmac.new(key, msg, hashlib.sha1).digest()
    off = dig[-1] & 0x0F
    val = (struct.unpack(">I", dig[off:off+4])[0] & 0x7FFFFFFF) % 1000000
    if f"{val:06d}" == code:
        sys.exit(0)
sys.exit(1)
PY
}

sec_2fa_on() {
  local all en secret uri enc_user code
  all=$(api POST setting/all '{}')
  en=$(jq -r '.twoFactorEnable // false' <<<"$all")
  if [[ $en == true ]]; then
    say "2FA (TOTP) уже включена в панели 3X-UI."
    return 0
  fi
  secret=$(python3 -c 'import base64, secrets; print(base64.b32encode(secrets.token_bytes(20)).decode().rstrip("="))')
  enc_user=$(python3 -c 'import sys, urllib.parse; print(urllib.parse.quote(sys.argv[1], safe=""))' "${XUI_USERNAME:-admin}")
  uri="otpauth://totp/WAGA:${enc_user}?secret=${secret}&issuer=WAGA-VPN&algorithm=SHA1&digits=6&period=30"
  echo
  echo "${B}Настройка 2FA (TOTP) для панели 3X-UI${N}"
  echo "Отсканируйте QR-код в Google Authenticator / Bitwarden / 2FAS или введите ключ вручную:"
  echo
  echo "  Секретный ключ (Base32): ${B}${secret}${N}"
  echo
  command -v qrencode >/dev/null && qrencode -t ANSIUTF8 -m 1 "$uri"
  echo
  if [[ -t 0 && -t 1 ]]; then
    while :; do
      ask_tty "Введите 6-значный код из приложения для проверки (или 'q' – отмена): "
      code=${REPLY//[[:space:]]/}
      [[ ${code,,} == q || ${code,,} == й ]] && { echo "Отменено, 2FA не включена."; return 0; }
      if sec_totp_verify "$secret" "$code"; then
        break
      fi
      warn "Код не совпал. Проверьте точное время на телефоне/сервере и введите текущий код ещё раз."
    done
  fi
  api POST setting/update "$(jq -c --arg t "$secret" '.twoFactorEnable = true | .twoFactorToken = $t' <<<"$all")" >/dev/null \
    || die "Панель не приняла настройку 2FA."
  say "2FA (TOTP) включена в панели 3X-UI! Сохраните ключ ${B}${secret}${N} в надёжном месте."
  echo "  Аварийное отключение (если потеряли телефон): waga → Защита и оптимизация сервера → 2FA → Выключить."
}

sec_2fa_off() {
  local all
  all=$(api POST setting/all '{}')
  api POST setting/update "$(jq -c '.twoFactorEnable = false | .twoFactorToken = ""' <<<"$all")" >/dev/null \
    || die "Не удалось выключить 2FA в панели."
  say "2FA (TOTP) в панели 3X-UI выключена."
}

# --- 7. Жёсткие заголовки и сброс 444 в Nginx ---

sec_headers_status() {
  if [[ -f $SEC_NGX_DIR/20-hardening.conf ]]; then
    local hosts
    hosts=$(sed -n 's/.*\$host = "\([^"]*\)".*/\1/p' "$SEC_NGX_DIR/20-hardening.conf" | paste -sd, -)
    printf '%s\n' "${G}✅${N} Жёсткие заголовки и сброс 444 в Nginx: включены (разрешены методы GET/POST/HEAD; Host: ${hosts:-любой})"
  else
    printf '%s\n' "${D}ℹ ${N} Жёсткие заголовки и сброс 444 в Nginx: выключены"
  fi
}

sec_headers_on() { # [strict|ip-ok]
  local mode=${1:-auto} domain="" bak=""
  local -a allowed=()
  [[ ${SINGLE:-no} == yes && -f $PANEL_CONF ]] || die "Эта настройка работает в режиме «всё на 443» с nginx."
  sec_nginx_ensure_hooks
  domain=$(panel_conf_py info "$PANEL_CONF" 2>/dev/null | awk '{print $1}' || true)
  if [[ $mode == auto ]]; then
    if [[ ${PANEL_ON:-ip} == domain && -n $domain ]]; then
      mode=strict
    else
      mode=ip-ok
    fi
  fi
  if [[ $mode == strict && -n $domain ]]; then
    allowed+=("$domain")
  else
    [[ -n $domain ]] && allowed+=("$domain")
    [[ -n ${HOST:-} ]] && allowed+=("$HOST")
  fi
  [[ -f $SEC_NGX_DIR/20-hardening.conf ]] && { bak=$(mktemp); cp -p "$SEC_NGX_DIR/20-hardening.conf" "$bak"; }
  {
    echo "# WAGA: жёсткие заголовки безопасности, запрет лишних HTTP-методов и тихий сброс 444"
    echo 'add_header X-Content-Type-Options "nosniff" always;'
    echo 'add_header X-Frame-Options "SAMEORIGIN" always;'
    echo 'add_header Referrer-Policy "no-referrer" always;'
    echo 'add_header Permissions-Policy "geolocation=(), microphone=(), camera=()" always;'
    echo ""
    echo "# Тихий сброс (444) для любых методов кроме GET, POST, HEAD"
    echo 'if ($request_method !~ ^(GET|POST|HEAD)$) {'
    echo "    return 444;"
    echo "}"
    if ((${#allowed[@]})); then
      echo ""
      echo "# Тихий сброс (444) при прямом заходе по IP / чужом Host (локальные проверки 127.0.0.1 разрешены)"
      echo 'set $waga_host_ok 0;'
      echo 'if ($remote_addr = 127.0.0.1) { set $waga_host_ok 1; }'
      echo 'if ($remote_addr = ::1) { set $waga_host_ok 1; }'
      local h
      for h in "${allowed[@]}"; do
        echo "if (\$host = \"$h\") { set \$waga_host_ok 1; }"
      done
      echo 'if ($waga_host_ok = 0) {'
      echo "    return 444;"
      echo "}"
    fi
  } >"$SEC_NGX_DIR/20-hardening.conf"
  sec_nginx_reload_or_rollback "$SEC_NGX_DIR/20-hardening.conf" "$bak" || die "Не удалось применить заголовки и сброс 444 в nginx."
  say "Жёсткие заголовки, запрет лишних методов и сброс 444 включены."
  echo "   Разрешённые Host: ${allowed[*]:-не ограничены} (прямые запросы с другим Host/IP получают 444)."
  if [[ $mode != strict && -z $domain ]]; then
    echo "   ${D}Подсказка: сервер работает без своего домена, поэтому доступ по IP ${HOST:-?} оставлен разрешённым, чтобы не заблокировать панель.${N}"
  fi
}

sec_headers_off() {
  rm -f "$SEC_NGX_DIR/20-hardening.conf"
  if command -v nginx >/dev/null 2>&1 && nginx -t >/dev/null 2>&1; then
    systemctl reload nginx >/dev/null 2>&1 || true
  fi
  say "Жёсткие заголовки и сброс 444 в Nginx выключены."
}


# --- 8. SSH-туннель между двумя VPS со сменой портов (без VPN / tun) ---

SEC_TUN_DIR=/etc/waga/tunnels

sec_tun_list() {
  local f name mode lp rip rport st
  echo "${B}Активные SSH-туннели WAGA (без VPN/tun):${N}"
  if [[ ! -d $SEC_TUN_DIR ]] || ! ls "$SEC_TUN_DIR"/*.env >/dev/null 2>&1; then
    echo "  (туннелей нет)"
    return 0
  fi
  for f in "$SEC_TUN_DIR"/*.env; do
    name=$(basename "$f" .env)
    mode=$(awk -F= '/^TUN_MODE=/{gsub(/"/,"",$2);print $2}' "$f")
    lp=$(awk -F= '/^TUN_LOCAL_PORT=/{gsub(/"/,"",$2);print $2}' "$f")
    rip=$(awk -F= '/^TUN_REMOTE_HOST=/{gsub(/"/,"",$2);print $2}' "$f")
    rport=$(awk -F= '/^TUN_REMOTE_PORT=/{gsub(/"/,"",$2);print $2}' "$f")
    if systemctl is-active -q "waga-tun-${name}.service" 2>/dev/null; then st="${G}работает${N}"; else st="${R}остановлен${N}"; fi
    if [[ $mode == relay ]]; then
      echo -e "  • ${B}$name${N} [TCP-проброс] :${lp} → ${rip}:${rport}  ($st)"
      echo "    Подключение с ПК без VPN: ssh -p ${lp} root@${HOST:-IP_ЭТОГО_VPS}"
    else
      echo -e "  • ${B}$name${N} [Обратный SSH] этот VPS:${lp} ← ${rip}:${rport}  ($st)"
      echo "    Подключение с ПК без VPN: ssh -p ${rport} root@${rip}"
    fi
  done
}

sec_tun_add_relay() { # имя лок_порт целевой_ip целевой_ssh_порт
  local name=${1:-} lp=${2:-} rip=${3:-} rport=${4:-22}
  [[ $name =~ ^[A-Za-z0-9_-]{1,32}$ ]] || die "Имя туннеля: латиница, цифры, _ и -."
  [[ $lp =~ ^[0-9]{1,5}$ && $rport =~ ^[0-9]{1,5}$ ]] || die "Порты должны быть числами (1024-65535)."
  ((10#$lp >= 1024 && 10#$lp <= 65535)) || die "Локальный порт должен быть от 1024 до 65535."
  [[ $rip =~ ^[A-Za-z0-9.:-]+$ ]] || die "Неверный IP или домен целевого VPS: $rip"
  command -v socat >/dev/null 2>&1 || { DEBIAN_FRONTEND=noninteractive apt-get -o DPkg::Lock::Timeout=180 install -y -qq socat >/dev/null || die "Не удалось установить socat."; }
  install -d -m 700 "$SEC_TUN_DIR"
  cat >"$SEC_TUN_DIR/${name}.env" <<EOF
TUN_MODE="relay"
TUN_LOCAL_PORT="${lp}"
TUN_REMOTE_HOST="${rip}"
TUN_REMOTE_PORT="${rport}"
EOF
  chmod 600 "$SEC_TUN_DIR/${name}.env"
  cat >"/etc/systemd/system/waga-tun-${name}.service" <<UNIT
[Unit]
Description=WAGA SSH TCP Relay ($name: :$lp -> $rip:$rport)
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
ExecStart=/usr/bin/socat TCP-LISTEN:${lp},fork,reuseaddr TCP:${rip}:${rport}
Restart=always
RestartSec=3

[Install]
WantedBy=multi-user.target
UNIT
  systemctl daemon-reload
  systemctl enable --now "waga-tun-${name}.service" || die "Не удалось запустить waga-tun-${name}.service"
  if command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -q '^Status: active'; then
    ufw limit "${lp}/tcp" >/dev/null 2>&1 || ufw allow "${lp}/tcp" >/dev/null 2>&1 || true
  fi
  say "TCP-проброс «$name» запущен: порт ${lp}/tcp на этом VPS → ${rip}:${rport}."
  echo "  Вход на целевой VPS с ПК без VPN: ${B}ssh -p ${lp} root@${HOST:-IP_ЭТОГО_VPS}${N}"
}

sec_tun_add_reverse() { # имя удалённый_vps удалённый_ssh_порт удалённый_порт_входа лок_ssh_порт
  local name=${1:-} rip=${2:-} rssh=${3:-22} rport=${4:-2222} lport=${5:-22} key=/root/.ssh/waga_tun_ed25519
  [[ $name =~ ^[A-Za-z0-9_-]{1,32}$ ]] || die "Имя туннеля: латиница, цифры, _ и -."
  [[ $rip =~ ^[A-Za-z0-9.:-]+$ ]] || die "Неверный IP или домен второго VPS."
  [[ $rssh =~ ^[0-9]{1,5}$ && $rport =~ ^[0-9]{1,5}$ && $lport =~ ^[0-9]{1,5}$ ]] || die "Порты должны быть числами."
  install -d -m 700 /root/.ssh "$SEC_TUN_DIR"
  if [[ ! -f $key ]]; then
    ssh-keygen -t ed25519 -N "" -f "$key" -C "waga-tunnel" >/dev/null
  fi
  echo
  echo "${B}Шаг 1 (выполните ОДИН раз на втором VPS ${rip}):${N}"
  echo "  1) Добавьте этот ключ в /root/.ssh/authorized_keys на ${rip}:"
  echo "     ${G}$(cat "${key}.pub")${N}"
  echo "  2) Разрешите внешний порт в /etc/ssh/sshd_config на ${rip} и откройте порт ${rport}:"
  echo "     ${D}grep -q '^GatewayPorts yes' /etc/ssh/sshd_config || echo 'GatewayPorts yes' >> /etc/ssh/sshd_config && systemctl reload ssh || systemctl reload sshd${N}"
  echo "     ${D}ufw limit ${rport}/tcp${N}"
  echo
  if [[ -t 0 && -t 1 ]]; then
    ask_tty "Готово на втором VPS? Enter – запустить туннель (или 'q' – отмена): "
    [[ ${REPLY,,} == q || ${REPLY,,} == й ]] && { echo "Отменено."; return 0; }
  fi
  cat >"$SEC_TUN_DIR/${name}.env" <<EOF
TUN_MODE="reverse"
TUN_LOCAL_PORT="${lport}"
TUN_REMOTE_HOST="${rip}"
TUN_REMOTE_PORT="${rport}"
TUN_REMOTE_SSH="${rssh}"
EOF
  chmod 600 "$SEC_TUN_DIR/${name}.env"
  cat >"/etc/systemd/system/waga-tun-${name}.service" <<UNIT
[Unit]
Description=WAGA Reverse SSH Tunnel ($name: $rip:$rport -> 127.0.0.1:$lport)
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
ExecStart=/usr/bin/ssh -NT -i ${key} -p ${rssh} -o StrictHostKeyChecking=accept-new -o ServerAliveInterval=30 -o ServerAliveCountMax=3 -o ExitOnForwardFailure=yes -R 0.0.0.0:${rport}:127.0.0.1:${lport} root@${rip}
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
UNIT
  systemctl daemon-reload
  systemctl enable --now "waga-tun-${name}.service" || die "Не удалось запустить waga-tun-${name}.service"
  say "Обратный SSH-туннель «$name» запущен."
  echo "  Вход на ЭТОТ сервер через второй VPS без VPN: ${B}ssh -p ${rport} root@${rip}${N}"
}

sec_tun_del() { # имя
  local name=${1:-} lp="" mode=""
  [[ $name =~ ^[A-Za-z0-9_-]{1,32}$ ]] || die "Укажите имя туннеля."
  if [[ -f $SEC_TUN_DIR/${name}.env ]]; then
    mode=$(awk -F= '/^TUN_MODE=/{gsub(/"/,"",$2);print $2}' "$SEC_TUN_DIR/${name}.env")
    lp=$(awk -F= '/^TUN_LOCAL_PORT=/{gsub(/"/,"",$2);print $2}' "$SEC_TUN_DIR/${name}.env")
  fi
  systemctl disable --now "waga-tun-${name}.service" >/dev/null 2>&1 || true
  rm -f "/etc/systemd/system/waga-tun-${name}.service" "$SEC_TUN_DIR/${name}.env"
  systemctl daemon-reload >/dev/null 2>&1 || true
  if [[ $mode == relay && -n $lp ]] && command -v ufw >/dev/null 2>&1; then
    ufw delete limit "${lp}/tcp" >/dev/null 2>&1 || true
    ufw delete allow "${lp}/tcp" >/dev/null 2>&1 || true
  fi
  say "Туннель «$name» удалён."
}

s_tunnel() {
  sec_tun_list
  echo
  echo "  1. Создать TCP-проброс SSH на другой VPS (Relay: порт этого VPS → IP:порт второго VPS)"
  echo "  2. Создать обратный SSH-туннель через другой VPS (Reverse: этот VPS → второй VPS)"
  echo "  3. Удалить туннель"
  echo "  0. Назад"
  ask_num "Выбор [0-3]: "
  case $REPLY in
    1)
      local nm lp rip rp
      ask_tty "Имя туннеля (напр. vps2): "; nm=${REPLY//[[:space:]]/}
      ask_tty "Порт на ЭТОМ VPS (напр. 2222): "; lp=${REPLY//[[:space:]]/}
      ask_tty "IP или домен второго VPS: "; rip=${REPLY//[[:space:]]/}
      ask_tty "SSH-порт второго VPS [22]: "; rp=${REPLY:-22}
      sec_tun_add_relay "$nm" "$lp" "$rip" "$rp" ;;
    2)
      local nm rip rssh rport lport
      ask_tty "Имя туннеля (напр. via-vps1): "; nm=${REPLY//[[:space:]]/}
      ask_tty "IP или домен доступного VPS: "; rip=${REPLY//[[:space:]]/}
      ask_tty "SSH-порт доступного VPS [22]: "; rssh=${REPLY:-22}
      ask_tty "Порт входа на доступном VPS [2222]: "; rport=${REPLY:-2222}
      ask_tty "Локальный SSH-порт ЭТОГО VPS [22]: "; lport=${REPLY:-22}
      sec_tun_add_reverse "$nm" "$rip" "$rssh" "$rport" "$lport" ;;
    3)
      ask_tty "Имя туннеля для удаления: "
      [[ -n ${REPLY//[[:space:]]/} ]] && sec_tun_del "${REPLY//[[:space:]]/}" ;;
  esac
}


# --- 9. Блокировка спам-портов SMTP (25, 465, 587) в Xray ---

sec_smtp_status() {
  local cur has
  cur=$(api POST setting/all '{}' 2>/dev/null | jq -r '.xrayTemplateConfig // ""' 2>/dev/null || true)
  has=$(python3 - "$cur" <<'PY' 2>/dev/null || echo 0
import json, sys
try:
    cfg = json.loads(sys.argv[1]) if sys.argv[1] else {}
except Exception:
    print(0); sys.exit(0)
for r in cfg.get("routing", {}).get("rules", []):
    if r.get("outboundTag") == "blocked" and "25" in str(r.get("port", "")):
        print(1); sys.exit(0)
print(0)
PY
)
  if [[ $has == 1 ]]; then
    printf '%s\n' "${G}✅${N} Блокировка SMTP (25, 465, 587): включена в Xray (защита от спам-абуз)"
  else
    printf '%s\n' "${D}ℹ ${N} Блокировка SMTP (25, 465, 587): выключена"
  fi
}

sec_smtp_toggle() { # on|off
  local act=${1:-on} all cur patched
  all=$(api POST setting/all '{}'); cur=$(jq -r '.xrayTemplateConfig // ""' <<<"$all")
  patched=$(python3 - "$cur" "$act" <<'PY'
import json, sys
raw, act = sys.argv[1], sys.argv[2]
cfg = json.loads(raw) if raw else {"outbounds": [{"tag": "direct", "protocol": "freedom"}, {"tag": "blocked", "protocol": "blackhole"}], "routing": {"domainStrategy": "AsIs", "rules": []}}
rt = cfg.setdefault("routing", {"domainStrategy": "AsIs", "rules": []})
rules = [r for r in rt.get("rules", []) if not (r.get("outboundTag") == "blocked" and str(r.get("port", "")) == "25,465,587")]
if act == "on":
    rules.append({"type": "field", "port": "25,465,587", "outboundTag": "blocked"})
rt["rules"] = rules
print(json.dumps(cfg, ensure_ascii=False, indent=2))
PY
) || die "Не удалось обновить шаблон Xray."
  api POST setting/update "$(jq -c --arg t "$patched" '.xrayTemplateConfig = $t' <<<"$all")" >/dev/null || die "Панель не приняла правило SMTP."
  xray_restart_core
  if [[ $act == on ]]; then say "Исходящие SMTP-порты (25, 465, 587) заблокированы в Xray."; else say "Блокировка SMTP в Xray выключена."; fi
}

# --- 10. Автоматическая ротация SNI (таймер systemd) ---

sec_sni_auto_status() {
  if systemctl is-enabled -q waga-sni-rotate.timer 2>/dev/null; then
    local cal
    cal=$(awk -F= '/^OnCalendar=/{print $2}' /etc/systemd/system/waga-sni-rotate.timer 2>/dev/null || echo "weekly")
    printf '%s\n' "${G}✅${N} Авторотация SNI маскировки: включена ($cal)"
  else
    printf '%s\n' "${D}ℹ ${N} Авторотация SNI маскировки: выключена"
  fi
}

sec_sni_auto_on() { # weekly|monthly
  local period=${1:-weekly}
  [[ $period == weekly || $period == monthly ]] || die "Период: weekly или monthly."
  cat >/etc/systemd/system/waga-sni-rotate.service <<'UNIT'
[Unit]
Description=WAGA: автоматическая смена сайта маскировки (SNI)
After=network-online.target x-ui.service

[Service]
Type=oneshot
ExecStart=/usr/local/bin/waga net site --nearby
UNIT
  cat >/etc/systemd/system/waga-sni-rotate.timer <<UNIT
[Unit]
Description=WAGA: авторотация SNI ($period)

[Timer]
OnCalendar=$period
RandomizedDelaySec=2h
Persistent=true

[Install]
WantedBy=timers.target
UNIT
  systemctl daemon-reload
  systemctl enable --now waga-sni-rotate.timer >/dev/null 2>&1
  say "Авторотация SNI включена ($period). Прежнее имя работает ещё 7 дней, чтобы клиенты успели обновить подписку."
}

sec_sni_auto_off() {
  systemctl disable --now waga-sni-rotate.timer waga-sni-rotate.service >/dev/null 2>&1 || true
  rm -f /etc/systemd/system/waga-sni-rotate.timer /etc/systemd/system/waga-sni-rotate.service
  systemctl daemon-reload >/dev/null 2>&1 || true
  say "Авторотация SNI выключена."
}

# --- 11. Проверка чистоты IP и блокировок (DNSBL / геолокация) ---

sec_ip_check() {
  local ip rev bl res listed=0
  ip=$(host_ip)
  [[ -n $ip ]] || die "Не удалось определить IPv4 сервера."
  echo "${B}🔐 Проверка чистоты IP-адреса сервера (${ip})${N}"
  echo
  local info
  info=$(curl -4 -fsS -m 8 "https://ipinfo.io/${ip}/json" 2>/dev/null || true)
  if [[ -n $info ]]; then
    echo "  Страна / Город: $(jq -r '[.country, .city] | map(select(. != null)) | join(", ")' <<<"$info" 2>/dev/null)"
    echo "  Провайдер ASN:  $(jq -r '.org // "?"' <<<"$info" 2>/dev/null)"
  fi
  echo
  echo "  Проверка публичных блэклистов (DNSBL):"
  IFS=. read -r a b c d <<<"$ip"
  rev="${d}.${c}.${b}.${a}"
  for bl in zen.spamhaus.org bl.spamcop.net b.barracudacentral.org dnsbl.sorbs.net; do
    res=$(getent ahostsv4 "${rev}.${bl}" 2>/dev/null | awk 'NR==1{print $1}' || true)
    if [[ -n $res && $res != 127.255.* ]]; then
      echo "    ${R}❌${N} ${bl}: найден в списке ($res)"
      listed=$((listed + 1))
    else
      echo "    ${G}✅${N} ${bl}: чисто"
    fi
  done
  echo
  if ((listed == 0)); then
    echo "  ${G}Итог: IP чист по проверенным базам спама.${N}"
  else
    echo "  ${Y}Итог: IP найден в ${listed} базах — рекомендуется включить блокировку SMTP и WARP для AI-сервисов.${N}"
  fi
}

s_smtp() {
  sec_smtp_status
  echo
  ask_num "1 – включить блокировку SMTP (25,465,587), 2 – выключить, Enter – назад: "
  case $REPLY in 1) sec_smtp_toggle on ;; 2) sec_smtp_toggle off ;; esac
}

s_sni_auto() {
  sec_sni_auto_status
  echo
  ask_num "1 – включить (раз в неделю), 2 – включить (раз в месяц), 3 – выключить, Enter – назад: "
  case $REPLY in 1) sec_sni_auto_on weekly ;; 2) sec_sni_auto_on monthly ;; 3) sec_sni_auto_off ;; esac
}

# --- Общий статус и интерактивные подменю защиты ---

sec_status() {
  echo "${B}Статус модулей защиты и оптимизации WAGA${N}"
  echo
  sec_f2b_status
  sec_sysctl_status
  sec_updates_status
  sec_domain_status
  sec_ratelimit_status
  sec_2fa_status
  sec_headers_status
  sec_smtp_status
  sec_sni_auto_status
}

s_fail2ban() {
  sec_f2b_status
  echo
  echo "  1. Установить / включить Fail2ban (sshd + nginx + защита от самобана)"
  echo "  2. Добавить IP или подсеть в белый список (ignoreip)"
  echo "  3. Удалить IP или подсеть из белого списка (ignoreip)"
  echo "  4. Разбанить IP (или снять все баны)"
  echo "  5. Выключить правила Fail2ban от WAGA"
  echo "  0. Назад"
  ask_num "Выбор [0-5]: "
  case $REPLY in
    1) sec_f2b_on ;;
    2) ask_tty "IP или подсеть (напр. 109.252.0.0/16, можно через пробел): "; [[ -n ${REPLY//[[:space:]]/} ]] && sec_f2b_ignoreip_add "$REPLY" ;;
    3) ask_tty "IP или подсеть для удаления: "; [[ -n ${REPLY//[[:space:]]/} ]] && sec_f2b_ignoreip_del "${REPLY//[[:space:]]/}" ;;
    4) ask_tty "IP для разбана (Enter – разбанить всех): "; sec_f2b_unban "${REPLY//[[:space:]]/}" ;;
    5) sec_f2b_off ;;
  esac
}

s_sysctl() {
  sec_sysctl_status
  echo
  ask_num "1 – включить (BBR + UDP 16МБ + SYN/rp_filter), 2 – выключить, Enter – назад: "
  case $REPLY in 1) sec_sysctl_on ;; 2) sec_sysctl_off ;; esac
}

s_updates() {
  sec_updates_status
  echo
  ask_num "1 – включить (только security-патчи, без перезагрузки), 2 – выключить, Enter – назад: "
  case $REPLY in 1) sec_updates_on ;; 2) sec_updates_off ;; esac
}

s_domain() {
  sec_domain_status
  echo
  echo "  1. Автообновление DuckDNS (домен + токен, каждые 5 мин)"
  echo "  2. Автообновление по своему DDNS URL (https://…)"
  echo "  3. Проверить и продлить TLS-сертификат домена (acme.sh)"
  echo "  4. Выключить автообновление домена (DDNS)"
  echo "  0. Назад"
  ask_num "Выбор [0-4]: "
  case $REPLY in
    1)
      local def_dom="" dom tok
      [[ ${LINK_HOST:-} == *.duckdns.org ]] && def_dom=${LINK_HOST%.duckdns.org}
      if [[ -n $def_dom ]]; then ask_tty "Поддомен DuckDNS [$def_dom]: "; dom=${REPLY:-$def_dom}
      else ask_tty "Поддомен DuckDNS (напр. auranode): "; dom=$REPLY; fi
      ask_tty "Токен DuckDNS: "; tok=$REPLY
      [[ -n ${dom//[[:space:]]/} && -n ${tok//[[:space:]]/} ]] && sec_ddns_duckdns "$dom" "$tok" ;;
    2) ask_tty "HTTPS URL для обновления DDNS (можно {IP}): "; [[ -n ${REPLY//[[:space:]]/} ]] && sec_ddns_url "$REPLY" ;;
    3) sec_domain_tls_renew ;;
    4) sec_ddns_off ;;
  esac
}

s_ratelimit() {
  sec_ratelimit_status
  echo
  ask_num "1 – включить (20r/s, burst=40, conn=60), 2 – включить со своими числами, 3 – выключить, Enter – назад: "
  case $REPLY in
    1) sec_ratelimit_on 20r/s 10 20 ;;
    2)
      local r b c
      ask_tty "Лимит запросов [20r/s]: "; r=${REPLY:-20r/s}
      ask_tty "Burst [40]: "; b=${REPLY:-40}
      ask_tty "Максимум соединений с 1 IP [60]: "; c=${REPLY:-60}
      sec_ratelimit_on "$r" "$b" "$c" ;;
    3) sec_ratelimit_off ;;
  esac
}

s_2fa() {
  sec_2fa_status
  echo
  ask_num "1 – включить 2FA (с QR-кодом и проверкой), 2 – выключить 2FA, Enter – назад: "
  case $REPLY in 1) sec_2fa_on ;; 2) sec_2fa_off ;; esac
}

s_headers() {
  sec_headers_status
  echo
  ask_num "1 – включить (заголовки + GET/POST/HEAD + сброс 444), 2 – выключить, Enter – назад: "
  case $REPLY in 1) sec_headers_on auto ;; 2) sec_headers_off ;; esac
}

s_recommended() {
  echo "${B}Рекомендуемый пакет защиты и оптимизации:${N}"
  echo "  • Тюнинг ядра sysctl (BBR + fq + UDP 16 МБ + анти-спуфинг / SYN-cookies)"
  echo "  • Автообновления безопасности ОС (unattended-upgrades, без перезагрузки)"
  echo "  • Fail2ban (sshd + nginx + ваш текущий SSH IP в ignoreip)"
  if [[ ${SINGLE:-no} == yes && -f $PANEL_CONF ]]; then
    echo "  • Rate limiting в Nginx (20r/s, burst=40, limit_conn=60)"
    echo "  • Жёсткие заголовки, запрет лишних методов и сброс 444 в Nginx"
  fi
  echo
  ask_tty "Установить всё из списка выше? [Y/n] "
  [[ ${REPLY,,} == n* || ${REPLY,,} == н* ]] && { echo "Отменено."; return 0; }
  sec_sysctl_on
  sec_updates_on
  sec_f2b_on
  if [[ ${SINGLE:-no} == yes && -f $PANEL_CONF ]]; then
    sec_ratelimit_on 20r/s 10 20
    sec_headers_on auto
  fi
  echo
  say "Рекомендуемый пакет установлен! Дополнительно в меню доступны:"
  echo "  • Пункт 5 – Автообновление домена (DuckDNS / DDNS + TLS)"
  echo "  • Пункт 7 – 2FA (TOTP) для входа в панель 3X-UI"
}


# --- 12. Каскадное подключение (VPN-мост: этот VPS → второй VPS по TCP/UDP) ---
sec_cascade_list() {
  local found=0 f name st proto lport target host
  host=${HOST:-$(hostname -I | awk '{print $1}')}
  echo "${B}🌉 Активные каскадные мосты WAGA (Entry VPS → Exit VPS):${N}"
  for f in /etc/systemd/system/waga-cascade-*.service; do
    [[ -f $f ]] || continue
    found=1
    name=${f##*/waga-cascade-}; name=${name%.service}
    st=$(systemctl is-active "waga-cascade-${name}.service" 2>/dev/null || echo inactive)
    proto=$(grep -oE 'TCP-LISTEN|UDP4?-LISTEN' "$f" | head -n1)
    [[ $proto == UDP* ]] && proto="UDP" || proto="TCP"
    lport=$(grep -oE '(TCP|UDP4?)-LISTEN:[0-9]+' "$f" | head -n1 | cut -d: -f2)
    target=$(grep -oE '(TCP|UDP):[^ ]+' "$f" | tail -n1 | cut -d: -f2-)
    if [[ $st == active ]]; then
      echo "  ✅ ${B}${name}${N} [${proto}] :${lport} → ${target}  ${G}(работает)${N}"
    else
      echo "  ❌ ${B}${name}${N} [${proto}] :${lport} → ${target}  ${R}(остановлен)${N}"
    fi
    echo "     ${D}В 3X-UI (External Proxy / адрес): ${host}:${lport}${N}"
  done
  (( found )) || echo "  ${D}(каскадных мостов нет)${N}"
}

sec_cascade_add() {
  local name=${1:-} lport=${2:-} tip=${3:-} tport=${4:-443} proto=${5:-both}
  [[ $name =~ ^[a-zA-Z0-9_-]{1,24}$ ]] || die "Имя моста: только латиница, цифры, - и _ (до 24 символов)."
  [[ $lport =~ ^[0-9]+$ && $lport -ge 1024 && $lport -le 65535 ]] || die "Локальный порт должен быть от 1024 до 65535 (напр. 8443)."
  [[ -n $tip ]] || die "Укажите IP или домен целевого (выходного) VPS."
  [[ $tport =~ ^[0-9]+$ && $tport -ge 1 && $tport -le 65535 ]] || die "Целевой порт должен быть от 1 до 65535."
  [[ $proto =~ ^(both|tcp|udp)$ ]] || die "Протокол: both, tcp или udp."
  command -v socat >/dev/null 2>&1 || { say "Устанавливаю socat…"; apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq socat >/dev/null; }

  local host
  host=${HOST:-$(hostname -I | awk '{print $1}')}

  if [[ $proto == both || $proto == tcp ]]; then
    cat >"/etc/systemd/system/waga-cascade-${name}-tcp.service" <<EOF
[Unit]
Description=WAGA Cascade TCP Bridge (${name}: ${lport} -> ${tip}:${tport})
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
ExecStart=/usr/bin/socat -T300 TCP-LISTEN:${lport},fork,reuseaddr TCP:${tip}:${tport},keepalive
Restart=always
RestartSec=2
LimitNOFILE=65535

[Install]
WantedBy=multi-user.target
EOF
    command -v ufw >/dev/null 2>&1 && ufw allow "${lport}/tcp" comment "waga-cascade-${name}" >/dev/null 2>&1 || true
    systemctl daemon-reload
    systemctl enable --now "waga-cascade-${name}-tcp.service"
  fi

  if [[ $proto == both || $proto == udp ]]; then
    cat >"/etc/systemd/system/waga-cascade-${name}-udp.service" <<EOF
[Unit]
Description=WAGA Cascade UDP Bridge (${name}: ${lport} -> ${tip}:${tport})
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
ExecStart=/usr/bin/socat -T60 UDP4-LISTEN:${lport},fork,reuseaddr UDP:${tip}:${tport}
Restart=always
RestartSec=2
LimitNOFILE=65535

[Install]
WantedBy=multi-user.target
EOF
    command -v ufw >/dev/null 2>&1 && ufw allow "${lport}/udp" comment "waga-cascade-${name}" >/dev/null 2>&1 || true
    systemctl daemon-reload
    systemctl enable --now "waga-cascade-${name}-udp.service"
  fi

  say "Каскадный мост «${name}» запущен: ${host}:${lport} (${proto}) → ${tip}:${tport}"
  echo
  echo "${B}Как подключить в 3X-UI (чтобы клиенты шли через этот VPS):${N}"
  echo "  1. Откройте инбаунд целевого сервера (${tip}) в панели 3X-UI."
  echo "  2. Внизу включите ${B}External Proxy${N} (Внешний прокси) → Добавить:"
  echo "     • Адрес: ${G}${host}${N}"
  echo "     • Порт:  ${G}${lport}${N}"
  echo "  3. Сохраните инбаунд и обновите подписку в Happ (🔄)."
}

sec_cascade_del() {
  local name=${1:-} found=0 f lport p
  [[ -n $name ]] || die "Укажите имя моста для удаления."
  for p in tcp udp; do
    f="/etc/systemd/system/waga-cascade-${name}-${p}.service"
    [[ -f $f ]] || continue
    found=1
    lport=$(grep -oE '(TCP|UDP4?)-LISTEN:[0-9]+' "$f" | head -n1 | cut -d: -f2)
    systemctl disable --now "waga-cascade-${name}-${p}.service" >/dev/null 2>&1 || true
    rm -f "$f"
    [[ -n $lport ]] && command -v ufw >/dev/null 2>&1 && ufw delete allow "${lport}/${p}" >/dev/null 2>&1 || true
  done
  if (( found )); then
    systemctl daemon-reload
    say "Каскадный мост «${name}» удалён."
  else
    die "Мост «${name}» не найден."
  fi
}


sec_cascade_bind() { # адрес порт [фильтр|--all] [--dry-run]
  local dest="" port="" flt="" dry=no all=no a
  for a in "$@"; do
    case $a in
      --dry-run) dry=yes ;;
      --all) all=yes ;;
      *) if [[ -z $dest ]]; then dest=$a; elif [[ -z $port ]]; then port=$a; elif [[ -z $flt ]]; then flt=$a; else die "Лишний аргумент: $a"; fi ;;
    esac
  done
  [[ -n $dest ]] || die "Укажите адрес/домен входного VPS (напр. vpn.example.com)."
  [[ $port =~ ^[0-9]+$ && $port -ge 1 && $port -le 65535 ]] || die "Укажите порт моста (напр. 8443)."
  [[ -f /etc/x-ui/x-ui.db ]] || die "База /etc/x-ui/x-ui.db не найдена."
  [[ -n $flt || $all == yes ]] || die "Укажите фильтр по названию (напр. REALITY) или --all, чтобы изменить все подключения. Сначала можно проверить: добавьте --dry-run."
  [[ $dry == yes ]] || cp -a /etc/x-ui/x-ui.db "/etc/x-ui/x-ui.db.bak-cascade-$(date +%Y%m%d%H%M%S)"
  python3 - "$dest" "$port" "$flt" "$dry" <<'PY'
import json, sqlite3, sys

dest, port, flt, dry = sys.argv[1], int(sys.argv[2]), sys.argv[3], sys.argv[4] == "yes"
db = sqlite3.connect("/etc/x-ui/x-ui.db")
db.row_factory = sqlite3.Row
upd_inb = 0
q = "SELECT id, remark, stream_settings FROM inbounds"
params = ()
if flt:
    q += " WHERE lower(remark) LIKE ?"
    params = (f"%{flt.lower()}%",)
for r in db.execute(q, params):
    st = json.loads(r["stream_settings"] or "{}")
    ep = st.get("externalProxy") or []
    if not ep:
        ep = [{"forceTls": "same", "dest": dest, "port": port, "remark": ""}]
    else:
        for item in ep:
            item["dest"] = dest
            item["port"] = port
            item.setdefault("forceTls", "same")
            item.setdefault("remark", "")
    st["externalProxy"] = ep
    print(f"  • [{r['id']}] {r['remark']}")
    if dry:
        upd_inb += 1
        continue
    db.execute("UPDATE inbounds SET stream_settings=? WHERE id=?", (json.dumps(st, ensure_ascii=False), r["id"]))
    upd_inb += 1

upd_hosts = 0
tables = {row[0] for row in db.execute("SELECT name FROM sqlite_master WHERE type='table'")}
if "hosts" in tables:
    hq = "SELECT id, remark, address FROM hosts"
    hparams = ()
    if flt:
        hq += " WHERE lower(remark) LIKE ? OR lower(address) LIKE ?"
        hparams = (f"%{flt.lower()}%", f"%{flt.lower()}%")
    for hr in db.execute(hq, hparams):
        if not dry:
            db.execute("UPDATE hosts SET address=? WHERE id=?", (dest, hr["id"]))
        upd_hosts += 1

if dry:
    db.close()
    print(f"--dry-run: изменилось бы inbounds: {upd_inb}, записей hosts: {upd_hosts}. Ничего не записано.")
    sys.exit(0)
db.commit()
db.close()
print(f"Обновлено inbounds: {upd_inb}, записей hosts: {upd_hosts}")
PY
  [[ $dry == no ]] || return 0
  systemctl restart x-ui
  say "Привязка к мосту ${dest}:${port} применена (x-ui перезапущен)."
}

s_cascade() {
  local c name lport tip tport proto
  sec_cascade_list
  echo
  echo "  1. Создать каскадный мост ${D}(порт этого VPS → порт второго VPS: TCP + UDP)${N}"
  echo "  2. Удалить каскадный мост"
  echo "  3. Привязать 3X-UI к мосту ${D}(обновить externalProxy и hosts в x-ui.db)${N}"
  echo "  0. Назад"
  ask_num "Выбор [0-3]: "; c=$REPLY
  case $c in
    1)
      ask_tty "Имя моста (напр. mk): "; name=${REPLY//[[:space:]]/}
      ask_tty "Порт на ЭТОМ VPS (напр. 8443): "; lport=${REPLY//[[:space:]]/}
      ask_tty "IP или домен второго (выходного) VPS: "; tip=${REPLY//[[:space:]]/}
      ask_tty "Порт на втором VPS [443]: "; tport=${REPLY//[[:space:]]/}; tport=${tport:-443}
      ask_tty "Протокол (both / tcp / udp) [both]: "; proto=${REPLY//[[:space:]]/}; proto=${proto:-both}
      sec_cascade_add "$name" "$lport" "$tip" "$tport" "$proto"
      ;;
    2)
      ask_tty "Имя моста для удаления (без -tcp/-udp): "; name=${REPLY//[[:space:]]/}
      sec_cascade_del "$name"
      ;;
    3)
      ask_tty "Домен или IP входного VPS (напр. vpn.example.com): "; tip=${REPLY//[[:space:]]/}
      ask_tty "Порт моста (напр. 8443): "; lport=${REPLY//[[:space:]]/}
      ask_tty "Фильтр по названию/хосту (напр. Македония, Enter – все): "; name=${REPLY}
      sec_cascade_bind "$tip" "$lport" "$name"
      ;;
  esac
}

cmd_sec() {
  local sub=${1:-}
  [[ -z $sub ]] || shift
  case ${sub,,} in
    "") if [[ -t 0 && -t 1 ]]; then menu_sec; else sec_status; fi ;;
    status) sec_status ;;
    fail2ban | f2b)
      case ${1:-status} in
        on) shift; sec_f2b_on "$*" ;;
        off) sec_f2b_off ;;
        status) sec_f2b_status ;;
        ignoreip)
          case ${2:-list} in
            add) shift 2; sec_f2b_ignoreip_add "$*" ;;
            del) shift 2; sec_f2b_ignoreip_del "${1:-}" ;;
            list) echo "ignoreip: $(sec_f2b_get_ignoreip)" ;;
            *) die "waga sec fail2ban ignoreip [list | add IP | del IP]" ;;
          esac ;;
        unban) sec_f2b_unban "${2:---all}" ;;
        *) die "waga sec fail2ban [on [IP] | off | status | ignoreip ... | unban [IP|--all]]" ;;
      esac ;;
    sysctl)
      case ${1:-status} in on) sec_sysctl_on ;; off) sec_sysctl_off ;; status) sec_sysctl_status ;; *) die "waga sec sysctl [on|off|status]" ;; esac ;;
    updates)
      case ${1:-status} in on) sec_updates_on ;; off) sec_updates_off ;; status) sec_updates_status ;; *) die "waga sec updates [on|off|status]" ;; esac ;;
    domain | ddns)
      case ${1:-status} in
        duckdns) sec_ddns_duckdns "${2:-}" "${3:-}" ;;
        url) sec_ddns_url "${2:-}" ;;
        tls) sec_domain_tls_renew ;;
        off) sec_ddns_off ;;
        status) sec_domain_status ;;
        *) die "waga sec domain [duckdns ДОМЕН ТОКЕН | url HTTPS_URL | tls | off | status]" ;;
      esac ;;
    ratelimit)
      case ${1:-status} in on) sec_ratelimit_on "${2:-20r/s}" "${3:-40}" "${4:-60}" ;; off) sec_ratelimit_off ;; status) sec_ratelimit_status ;; *) die "waga sec ratelimit [on [rate] [burst] [conn] | off | status]" ;; esac ;;
    2fa | totp)
      case ${1:-status} in on) sec_2fa_on ;; off) sec_2fa_off ;; status) sec_2fa_status ;; *) die "waga sec 2fa [on|off|status]" ;; esac ;;
    headers)
      case ${1:-status} in on) sec_headers_on "${2:-auto}" ;; off) sec_headers_off ;; status) sec_headers_status ;; *) die "waga sec headers [on [strict|ip-ok] | off | status]" ;; esac ;;
    tunnel)
      case ${1:-list} in relay) shift; sec_tun_add_relay "$@" ;; reverse) shift; sec_tun_add_reverse "$@" ;; del) sec_tun_del "${2:-}" ;; *) sec_tun_list ;; esac ;;
    smtp)
      case ${1:-status} in on) sec_smtp_toggle on ;; off) sec_smtp_toggle off ;; *) sec_smtp_status ;; esac ;;
    sni-auto)
      case ${1:-status} in weekly|monthly) sec_sni_auto_on "$1" ;; off) sec_sni_auto_off ;; *) sec_sni_auto_status ;; esac ;;
    ip-check) sec_ip_check ;;
    cascade)
      case ${1:-list} in add) shift; sec_cascade_add "$@" ;; del) sec_cascade_del "${2:-}" ;; bind) shift; sec_cascade_bind "$@" ;; *) sec_cascade_list ;; esac ;;
    *) die "waga sec [status | fail2ban | sysctl | updates | domain | ratelimit | 2fa | headers]" ;;
  esac
}

menu_sec() {
  local c
  while :; do
    echo
    box "🛡️ Защита и оптимизация сервера" \
      "${B} 1.${N} Статус всех модулей ${D}(сводка активной защиты)${N}" \
      "${B} 2.${N} Fail2ban ${D}(бан брутфорса SSH/Nginx + ignoreip)${N}" \
      "${B} 3.${N} Тюнинг ядра sysctl ${D}(BBR + UDP 16МБ + защита TCP)${N}" \
      "${B} 4.${N} Обновления безопасности ОС ${D}(security-патчи без ребута)${N}" \
      "${B} 5.${N} Автообновление домена ${D}(DDNS каждые 5 мин + TLS)${N}" \
      "${B} 6.${N} Rate limiting в Nginx ${D}(защита панели/подписки от флуда)${N}" \
      "${B} 7.${N} 2FA (TOTP) в 3X-UI ${D}(вход в панель по коду с телефона)${N}" \
      "${B} 8.${N} Заголовки и сброс 444 ${D}(отсечение чужих Host и методов)${N}" \
      "${B} 9.${N} SSH-туннель между VPS ${D}(доступ к SSH без VPN/tun)${N}" \
      "${B}10.${N} Блокировка SMTP-портов ${D}(запрет 25/465/587 от спам-абуз)${N}" \
      "${B}11.${N} Авторотация SNI ${D}(плановая смена маскировки)${N}" \
      "${B}12.${N} Проверка чистоты IP ${D}(блэклисты DNSBL и геолокация)${N}" \
      "${B}13.${N} Каскадное подключение ${D}(VPN-мост: этот VPS → другой VPS)${N}" "" \
      "${B}14.${N} Telegram-бот и Sentinel(sysctl + F2B + Nginx + ОС)${N}" \
      "${B}15.${N} Установить рекомендуемый пакет ${D}(sysctl + F2B + Nginx + ОС)${N}" \
      "${B} 0.${N} Назад"
    ask_num "Выбор [0-15]: "; c=$REPLY
    case $c in
      1) run_action sec_status; pause ;;
      2) run_action s_fail2ban; pause ;;
      3) run_action s_sysctl; pause ;;
      4) run_action s_updates; pause ;;
      5) run_action s_domain; pause ;;
      6) run_action s_ratelimit; pause ;;
      7) run_action s_2fa; pause ;;
      8) run_action s_headers; pause ;;
      9) run_action s_tunnel; pause ;;
      10) run_action s_smtp; pause ;;
      11) run_action s_sni_auto; pause ;;
      12) run_action sec_ip_check; pause ;;
      13) run_action s_cascade; pause ;;
      14) _waga_menu_telegram_sentinel ;;
      15) run_action s_recommended; pause ;;
      0 | "") return 0 ;;
      *) echo "Нет такого пункта." ;;
    esac
  done
}

menu_main() {
  local c
  while :; do
    echo
    waga_logo
    box "🚀 WAGA · Дядя Вова VPN v${WAGA_VERSION} — Центр управления сервером" \
      "${B} 1.${N} Пользователи ${D}(добавить, ссылки, лимиты, импорт БД)${N}" \
      "${B} 2.${N} Протоколы и маскировка ${D}(порты, SNI, Gemini, WARP, бренд)${N}" \
      "${B} 3.${N} Проверка и мониторинг ${D}(тест скорости, ресурсы, онлайн)${N}" \
      "${B} 4.${N} Защита и оптимизация ${D}(Fail2ban, BBR, 2FA, SMTP, Telegram, туннели)${N}" "" \
      "${B} 5.${N} Обновить waga и подписку ${D}(новая версия скриптов WAGA)${N}" \
      "${B} 6.${N} Обновить панель 3X-UI ${D}(проверенная версия с сохранением)${N}" \
      "${B} 7.${N} Автообновление ${D}(вкл/выкл ночных обновлений WAGA)${N}" "" \
      "${B} 8.${N} Резервная копия ${D}(архив базы, ключей и настроек)${N}" \
      "${B} 9.${N} Версии компонентов ${D}(WAGA, 3X-UI, Xray)${N}" "" \
      "${B}10.${N} Меню панели x-ui ${D}(оригинальное консольное меню 3X-UI)${N}" \
      "${B}11.${N} Удалить WAGA с сервера ${D}(полная очистка с бэкапом)${N}" \
      "${B} 0.${N} Выход"
    echo
    menu_status
    update_hint
    echo
    ask_num "${B}Выбор [0-11]:${N} "; c=$REPLY
    case $c in
      1) menu_users ;;
      2) menu_net ;;
      3) menu_check ;;
      4) menu_sec ;;
      5) run_action cmd_update; pause ;;
      6) run_action panel_update; pause ;;
      7) run_action menu_auto; pause ;;
      8) run_action cmd_backup; pause ;;
      9) run_action cmd_version; pause ;;
      10) command -v x-ui >/dev/null && x-ui || echo "Меню x-ui не найдено." ;;
      11) run_action cmd_uninstall; pause ;;
      0 | "") return 0 ;;
      *) echo "Нет такого пункта." ;;
    esac
  done
}

# ---------- полное удаление ----------

# Порты, которые WAGA открывал в ufw: подключения и панель из базы панели, подписка из конфига.
uninstall_ports() {
  python3 - <<'PY' 2>/dev/null || true
import json, sqlite3
out = set()
try:
    db = sqlite3.connect("file:/etc/x-ui/x-ui.db?mode=ro", uri=True)
    out.update(str(r[0]) for r in db.execute("SELECT port FROM inbounds"))
    out.update(r[0] for r in db.execute("SELECT value FROM settings WHERE key IN ('webPort', 'subPort')"))
except Exception:
    pass
try:
    out.add(str(json.load(open("/etc/waga-sub/config.json")).get("port", "")))
except Exception:
    pass
print("\n".join(sorted(p for p in out if p.isdigit())))
PY
}

cmd_uninstall() { # [--yes] [--no-backup] [--dry-run]
  local yes=no backup=ask dry=no a
  for a in "$@"; do
    case $a in
      --yes | -y) yes=yes ;;
      --no-backup) backup=no ;;
      --dry-run) dry=yes ;;
      *) die "waga uninstall [--yes] [--no-backup] [--dry-run]" ;;
    esac
  done
  local -a units=(x-ui waga-sub waga-limit.timer waga-limit.service waga-update.timer waga-update.service waga-ddns.timer waga-ddns.service waga-sni-rotate.timer waga-sni-rotate.service)
  local -a paths=(/usr/local/x-ui /etc/x-ui /var/log/x-ui /usr/local/lib/waga-sub /etc/waga-sub /etc/waga /var/www/waga
    /etc/nginx/waga-stream.conf /etc/nginx/conf.d/waga.conf /etc/cron.d/waga-xui-menu /etc/cron.d/waga-sub-cert /etc/cron.d/waga-nginx-reload
    /root/cert/ip /root/cert/custom /root/cert/self /root/cert/domain /root/waga.txt /usr/bin/x-ui
    /etc/fail2ban/jail.d/3x-ipl.conf /etc/fail2ban/jail.d/3x-ipl-backend.conf /etc/fail2ban/filter.d/3x-ipl.conf /etc/fail2ban/action.d/3x-ipl.conf
    /var/log/3x-ui-install.log /var/log/waga-install-check.log /var/log/waga-domain-cert.log /var/log/waga-update.log
    /etc/sysctl.d/99-waga-security.conf /etc/apt/apt.conf.d/51waga-security-upgrades
    /etc/fail2ban/jail.d/waga.local /etc/fail2ban/filter.d/waga-nginx-scan.conf /etc/fail2ban/filter.d/waga-nginx-limit.conf
    /etc/nginx/conf.d/00-waga-sec-zones.conf /etc/nginx/waga-sec.d /etc/nginx/waga-limit.d /etc/logrotate.d/waga-nginx /var/log/nginx/waga-sec.log
    /usr/local/lib/waga)
  local -a ports=()
  mapfile -t ports < <(uninstall_ports)

  echo
  echo "${B}Полное удаление WAGA · Дядя Вова VPN${N}"
  echo "Будет остановлено и удалено: панель 3X-UI с базой (все пользователи и ключи), подписка, таймеры, настройки nginx от WAGA,"
  echo "сертификаты в /root/cert, логи установки, команда waga. Сделать это обратно нельзя."
  echo "Останутся: пакеты (nginx, fail2ban, jq и др.), ваш SSH и правила ufw для SSH."
  [[ $dry == no ]] || echo "${Y}Пробный прогон: ничего не удаляется.${N}"
  echo
  if [[ $dry == yes ]]; then
    printf '  сервисы:   %s\n' "${units[*]}"
    printf '  каталоги:  %s\n' "${paths[*]}"
    printf '  ufw:       %s\n' "${ports[*]:-нет}"
    return 0
  fi

  if [[ $yes == no ]]; then
    [[ -t 0 && -t 1 ]] || die "Без терминала нужен флаг --yes."
    ask_tty "Для подтверждения введите слово «удалить»: " || return 1
    a=${REPLY//[[:space:]]/}; a=${a,,}
    [[ $a == "удалить" || $a == "delete" ]] || { echo "Отменено, ничего не тронуто."; return 0; }
    if [[ $backup == ask ]]; then
      ask_tty "Сделать резервную копию перед удалением? Она останется в /root. [Y/n] " || REPLY=""
      [[ ${REPLY,,} == n* || ${REPLY,,} == н* ]] && backup=no || backup=yes
    fi
  fi
  if [[ $backup != no ]]; then
    (cmd_backup) || die "Копию сделать не удалось, поэтому ничего не удалил. Повторите или запустите с --no-backup."
  fi

  local u p sshp
  say "Останавливаю сервисы"
  for u in "${units[@]}"; do systemctl disable --now "$u" >/dev/null 2>&1 || true; done
  pkill -f '/usr/local/x-ui/' >/dev/null 2>&1 || true
  for u in /etc/systemd/system/waga-tun-*.service; do [[ -f $u ]] && systemctl disable --now "$(basename "$u")" >/dev/null 2>&1 || true; done
  rm -f /etc/systemd/system/x-ui.service /etc/systemd/system/waga-*.service /etc/systemd/system/waga-*.timer
  systemctl daemon-reload >/dev/null 2>&1 || true

  say "Закрываю порты в ufw"
  sshp=$(sshd -T 2>/dev/null | awk '$1 == "port" {print $2}' | sort -u)
  if command -v ufw >/dev/null 2>&1; then
    for p in "${ports[@]}"; do
      [[ $p == 22 || " $sshp " == *" $p "* ]] && continue
      ufw delete allow "$p" >/dev/null 2>&1 || true
      ufw delete allow "$p/tcp" >/dev/null 2>&1 || true
      ufw delete allow "$p/udp" >/dev/null 2>&1 || true
    done
  fi

  say "Убираю nginx от WAGA"
  sed -i '/waga-stream\.conf/d' /etc/nginx/nginx.conf 2>/dev/null || true
  rm -f /etc/nginx/waga-stream.conf /etc/nginx/conf.d/waga.conf /etc/nginx/conf.d/00-waga-sec-zones.conf
  rm -rf /etc/nginx/waga-sec.d /etc/nginx/waga-limit.d
  if command -v nginx >/dev/null 2>&1; then
    if [[ -z $(find /etc/nginx/conf.d -mindepth 1 -name '*.conf' 2>/dev/null) && -z $(find /etc/nginx/sites-enabled -mindepth 1 ! -name default 2>/dev/null) ]]; then
      systemctl disable --now nginx >/dev/null 2>&1 || true
    elif nginx -t >/dev/null 2>&1; then
      systemctl reload nginx >/dev/null 2>&1 || true
    else
      warn "nginx не принял конфиг после удаления наших файлов: посмотрите nginx -t."
    fi
  fi

  # Порт 80 установщик открывал ради сертификата: если после уборки на нём никто не слушает, закрываем и его.
  if command -v ufw >/dev/null 2>&1 && [[ " $sshp " != *" 80 "* ]] && ! ss -H -ltn 'sport = :80' 2>/dev/null | grep -q .; then
    ufw delete allow 80/tcp >/dev/null 2>&1 || true
    ufw delete allow 80 >/dev/null 2>&1 || true
  fi

  say "Удаляю файлы и сертификаты"
  # acme.sh убираем, только если там нет чужих сертификатов.
  if [[ -x /root/.acme.sh/acme.sh ]]; then
    if [[ -z $(/root/.acme.sh/acme.sh --list 2>/dev/null | awk 'NR > 1 && $1 !~ /^[0-9.]+$/ {print $1}' | grep -vxF -e "${HOST:-}" -e "${LINK_HOST:-}" | grep . || true) ]]; then
      /root/.acme.sh/acme.sh --uninstall >/dev/null 2>&1 || true
      rm -rf /root/.acme.sh
    else
      warn "В acme.sh есть другие сертификаты, его оставил."
    fi
  fi
  rm -rf -- /root/x-ui-before-update-* /root/x-ui-before-sni-*
  for p in "${paths[@]}"; do rm -rf -- "$p"; done
  # /root/cert мог содержать и чужие сертификаты: убираем только наши подкаталоги, а саму папку – если опустела.
  rmdir /root/cert 2>/dev/null || true
  # Правила fail2ban от 3X-UI (3x-ipl): без файлов джейл остался бы загруженным до перезапуска службы.
  if command -v fail2ban-client >/dev/null 2>&1 && systemctl is-active --quiet fail2ban 2>/dev/null; then
    fail2ban-client reload >/dev/null 2>&1 || systemctl reload fail2ban >/dev/null 2>&1 || true
  fi

  echo
  say "Готово: WAGA удалён. Резервные копии (waga-backup-*.tar.gz в /root), если вы их делали, не тронуты: храните как пароль или удалите."
  echo "Пакеты остались; убрать их: apt purge nginx jq qrencode socat fail2ban. Перезагрузка не нужна."
  rm -f /usr/local/bin/waga
}

usage() {
  cat <<EOF
${B}WAGA · Дядя Вова VPN $WAGA_VERSION${N} – команды (то же самое есть в меню: просто ${B}waga${N})

  waga                        меню
  waga user …                 add, list, link, limit, on, off, del
  waga links [имя]            все ссылки на подключения (подписка, протоколы, Telegram)
  waga net …                  протоколы, порты, сайт маскировки, отпечаток
  waga check [--deep|--fix]   проверка сервера
  waga sec …                  защита и оптимизация (fail2ban, sysctl, updates, domain, ratelimit, 2fa, headers)
  waga update [--panel]       обновление (--auto и --manual – автообновление)
  waga backup                 копия сервера
  waga uninstall              полное удаление (спросит подтверждение; --dry-run – только показать)
  waga version                версии
EOF
}


# ==============================================================================
# v1.5.7: Cascade Failover Watchdog, Telegram Encrypted Backup, XHTTP Presets
# ==============================================================================

sec_cascade_watch() { # on <primary_host:port> <backup_host:port> [фильтр|--all] | off | status
  local cmd="${1:-status}"
  local cfg="/etc/waga/cascade-watch.env"
  local bin="/usr/local/bin/waga-cascade-watch.sh"
  local svc="/etc/systemd/system/waga-cascade-watch.service"
  local tmr="/etc/systemd/system/waga-cascade-watch.timer"
  case "$cmd" in
    on)
      local pri="${2:-}" bak="${3:-}" flt="${4:---all}"
      [[ "$pri" == *:* && "$bak" == *:* ]] || die "Формат: waga sec cascade-watch on <основной_хост:порт> <резервный_хост:порт> [фильтр|--all]"
      install -d -m 700 /etc/waga
      cat >"$cfg" <<EOF
PRIMARY_TARGET="$pri"
BACKUP_TARGET="$bak"
FILTER_ARG="$flt"
CURRENT_TARGET="$pri"
EOF
      chmod 600 "$cfg"
      cat >"$bin" <<'SCRIPT'
#!/usr/bin/env bash
set -euo pipefail
CFG="/etc/waga/cascade-watch.env"
[[ -f "$CFG" ]] || exit 0
eval "$(python3 - "$CFG" <<'PY'
import re, shlex, sys
ALLOWED = {
    "PRIMARY_TARGET": r"[A-Za-z0-9.-]+:[0-9]{1,5}",
    "BACKUP_TARGET": r"[A-Za-z0-9.-]+:[0-9]{1,5}",
    "FILTER_ARG": r"[A-Za-z0-9_.-]+",
    "CURRENT_TARGET": r"[A-Za-z0-9.-]+:[0-9]{1,5}",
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
check_tcp() {
  local host="${1%:*}" port="${1##*:}"
  timeout 4 bash -c "exec 3<>/dev/tcp/${host}/${port}" 2>/dev/null
}
target="$PRIMARY_TARGET"
if ! check_tcp "$PRIMARY_TARGET"; then
  if check_tcp "$BACKUP_TARGET"; then
    target="$BACKUP_TARGET"
  fi
fi
if [[ "$target" != "$CURRENT_TARGET" ]]; then
  host="${target%:*}"
  port="${target##*:}"
  /usr/local/bin/waga sec cascade bind "$host" "$port" "$FILTER_ARG" >/dev/null 2>&1 || exit 1
  sed -i "s#^CURRENT_TARGET=.*#CURRENT_TARGET="$target"#" "$CFG"
  logger -t waga-cascade-watch "Switched cascade target to $target"
fi
SCRIPT
      chmod 755 "$bin"
      cat >"$svc" <<EOF
[Unit]
Description=WAGA Cascade Bridge Failover Watchdog
After=network-online.target

[Service]
Type=oneshot
ExecStart=$bin
EOF
      cat >"$tmr" <<EOF
[Unit]
Description=Run WAGA Cascade Watchdog every minute

[Timer]
OnBootSec=45s
OnUnitActiveSec=60s
AccuracySec=10s

[Install]
WantedBy=timers.target
EOF
      systemctl daemon-reload
      systemctl enable --now waga-cascade-watch.timer
      say "Автопереключение каскада включено: $pri -> резерв $bak (проверка каждые 60 сек)."
      ;;
    off)
      systemctl disable --now waga-cascade-watch.timer 2>/dev/null || true
      rm -f "$svc" "$tmr" "$bin"
      systemctl daemon-reload
      say "Автопереключение каскада отключено."
      ;;
    status|*)
      systemctl is-active --quiet waga-cascade-watch.timer && say "Статус cascade-watch: АКТИВЕН" || say "Статус cascade-watch: ВЫКЛЮЧЕН"
      [[ -f "$cfg" ]] && cat "$cfg"
      ;;
  esac
}

_waga_find_backup_crypto() {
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

_waga_migrate_legacy_tg_backup_env() {
  local legacy_cfg="${1:-/etc/waga/tg-backup.env}"
  local target_cfg="${2:-/etc/waga/tg.env}"
  [[ -f "$legacy_cfg" ]] || return 0
  if [[ ! -s "$target_cfg" ]]; then
    local tok="" chat=""
    tok=$(python3 -c '
import re, shlex, sys
for line in open(sys.argv[1], encoding="utf-8", errors="ignore"):
    k, _, v = line.strip().partition("=")
    if k == "TG_BOT_TOKEN":
        val = shlex.split(v, posix=True)[0] if v else ""
        if re.fullmatch(r"[0-9]+:[A-Za-z0-9_-]{30,}", val):
            print(val, end="")
' "$legacy_cfg" 2>/dev/null || true)
    chat=$(python3 -c '
import re, shlex, sys
for line in open(sys.argv[1], encoding="utf-8", errors="ignore"):
    k, _, v = line.strip().partition("=")
    if k == "TG_CHAT_ID":
        val = shlex.split(v, posix=True)[0] if v else ""
        if re.fullmatch(r"-?[0-9]+", val):
            print(val, end="")
' "$legacy_cfg" 2>/dev/null || true)
    if [[ -n "$tok" && -n "$chat" ]]; then
      mkdir -p "$(dirname "$target_cfg")"
      printf 'TG_BOT_TOKEN="%s"\nTG_CHAT_ID="%s"\n' "$tok" "$chat" >"$target_cfg"
      chown root:root "$target_cfg" 2>/dev/null || true
      chmod 0600 "$target_cfg" 2>/dev/null || true
    fi
  fi
  rm -f "$legacy_cfg" /usr/local/bin/waga-tg-backup.sh 2>/dev/null || true
}

sec_tg_backup() { # on | now | verify [file] | off
  local cmd="${1:-now}"
  local cfg="${WAGA_TG_ENV:-/etc/waga/tg.env}"
  local svc="/etc/systemd/system/waga-tg-backup.service"
  local tmr="/etc/systemd/system/waga-tg-backup.timer"
  _waga_migrate_legacy_tg_backup_env "/etc/waga/tg-backup.env" "$cfg"
  case "$cmd" in
    on)
      if [[ $# -gt 1 ]]; then
        die "Передача TG_BOT_TOKEN через аргументы CLI запрещена (защита shell history). Настройте секреты интерактивно через /etc/waga/tg.env (waga → Telegram-бот и Sentinel)."
      fi
      local key_file
      key_file=$(_waga_ensure_backup_key)
      if [[ ! -s "$cfg" ]]; then
        if declare -F waga_tg_setup_menu >/dev/null 2>&1; then
          waga_tg_setup_menu || die "Настройка Telegram не завершена."
        else
          die "Сначала настройте /etc/waga/tg.env через меню Telegram."
        fi
      fi
      cat >"$svc" <<'EOF'
[Unit]
Description=WAGA Daily Encrypted Backup to Telegram
After=network-online.target

[Service]
Type=oneshot
ExecStart=/usr/local/bin/waga --tg-backup
EOF
      cat >"$tmr" <<'EOF'
[Unit]
Description=Run WAGA Encrypted Telegram Backup Daily

[Timer]
OnCalendar=*-*-* 04:15:00
RandomizedDelaySec=900
Persistent=true

[Install]
WantedBy=timers.target
EOF
      systemctl daemon-reload
      systemctl enable --now waga-tg-backup.timer
      say "Ежедневный зашифрованный бэкап (AES-256-GCM) в Telegram включён (04:15, конфиг: $cfg)."
      say "Ключ шифрования сохранён в $key_file (сделайте его резервную копию!)."
      ;;
    now)
      [[ -s "$cfg" ]] || die "Сначала настройте /etc/waga/tg.env (waga → Telegram-бот и Sentinel)."
      _waga_run_tg_encrypted_backup && say "Зашифрованная резервная копия (AES-256-GCM) отправлена в Telegram."
      ;;
    verify)
      _waga_tg_backup_verify "${2:-}"
      ;;
    off)
      systemctl disable --now waga-tg-backup.timer 2>/dev/null || true
      rm -f "$svc" "$tmr" /usr/local/bin/waga-tg-backup.sh
      systemctl daemon-reload
      say "Автобэкап в Telegram отключён."
      ;;
    *)
      die "Использование: waga sec tg-backup [on | now | verify [файл.gcm] | off]"
      ;;
  esac
}

net_xhttp_preset() { # mobile|home|stealth
  local mode="${1:-mobile}"
  [[ -f /etc/x-ui/x-ui.db ]] || die "База /etc/x-ui/x-ui.db не найдена."
  local pad="100-1000" max_post="1000000" min_int="30"
  case "$mode" in
    mobile)  pad="256-1200"; max_post="500000";  min_int="20" ;;
    home)    pad="64-512";   max_post="2000000"; min_int="50" ;;
    stealth) pad="512-2048"; max_post="262144";  min_int="15" ;;
    *) die "Доступные пресеты XHTTP: mobile | home | stealth" ;;
  esac
  cp -a /etc/x-ui/x-ui.db "/etc/x-ui/x-ui.db.bak-xhttp-$(date +%Y%m%d%H%M%S)"
  python3 - "$pad" "$max_post" "$min_int" <<'PY'
import json, sqlite3, sys
pad, max_post, min_int = sys.argv[1], int(sys.argv[2]), int(sys.argv[3])
db = sqlite3.connect("/etc/x-ui/x-ui.db")
cnt = 0
for row_id, raw in db.execute("SELECT id, stream_settings FROM inbounds WHERE protocol='vless'"):
    st = json.loads(raw or "{}")
    if st.get("network") == "xhttp":
        xh = st.setdefault("xhttpSettings", {})
        xh["xPaddingBytes"] = pad
        xh["scMaxEachPostBytes"] = max_post
        xh["scMinPostsIntervalMs"] = min_int
        db.execute("UPDATE inbounds SET stream_settings=? WHERE id=?", (json.dumps(st, ensure_ascii=False), row_id))
        cnt += 1
db.commit()
db.close()
print(f"Обновлено XHTTP-инбаундов: {cnt} (xPaddingBytes={pad}, scMaxEachPostBytes={max_post})")
PY
  systemctl restart x-ui
  say "Пресет XHTTP '$mode' применён (x-ui перезапущен)."
}


# ==============================================================================
# v1.5.7: Adaptive TUI Dashboard, Single-Key Input, Status Line & Completion
# ==============================================================================

_waga_is_tty() { [[ -t 1 ]]; }
_waga_use_color() { _waga_is_tty && [[ -z "${NO_COLOR:-}" ]]; }
_waga_use_ascii() {
  [[ "${WAGA_ASCII:-0}" == "1" ]] && return 0
  ! _waga_is_tty && return 0
  case "${TERM:-}" in
    ""|dumb|linux|vt100|vt220) return 0 ;;
  esac
  return 1
}

_waga_cols() {
  local c=80
  if _waga_is_tty; then
    c=$(tput cols 2>/dev/null || echo "${COLUMNS:-80}")
  fi
  [[ "$c" =~ ^[0-9]+$ ]] || c=80
  (( c < 60 )) && c=60
  (( c > 100 )) && c=100
  echo "$c"
}

_waga_rows() {
  local r=24
  if _waga_is_tty; then
    r=$(tput lines 2>/dev/null || echo "${LINES:-24}")
  fi
  [[ "$r" =~ ^[0-9]+$ ]] || r=24
  echo "$r"
}

_waga_hr() {
  local w
  w=$(_waga_cols)
  local ch="─"
  _waga_use_ascii && ch="-"
  printf ' '
  printf '%*s\n' "$((w - 2))" '' | tr ' ' "$ch"
}

_waga_box_line() {
  local text="$1"
  local w
  w=$(_waga_cols)
  local inner=$((w - 4))
  local v="│"
  _waga_use_ascii && v="|"
  local clean
  clean=$(printf '%b' "$text" | sed -E 's/\x1B\[[0-9;]*[mK]//g')
  local len=${#clean}
  local pad=$((inner - len))
  (( pad < 0 )) && pad=0
  printf ' %s %b%*s %s\n' "$v" "$text" "$pad" '' "$v"
}

_waga_box_top() {
  local w
  w=$(_waga_cols)
  local tl="┌" tr="┐" h="─"
  if _waga_use_ascii; then tl="+"; tr="+"; h="-"; fi
  printf ' %s' "$tl"
  printf '%*s' "$((w - 4))" '' | tr ' ' "$h"
  printf '%s\n' "$tr"
}

_waga_box_bot() {
  local w
  w=$(_waga_cols)
  local bl="└" br="┘" h="─"
  if _waga_use_ascii; then bl="+"; br="+"; h="-"; fi
  printf ' %s' "$bl"
  printf '%*s' "$((w - 4))" '' | tr ' ' "$h"
  printf '%s\n' "$br"
}

_waga_get_latest_ver() {
  local cache="/tmp/.waga_latest_ver"
  if [[ -f "$cache" ]] && [[ $(($(date +%s) - $(stat -c %Y "$cache" 2>/dev/null || echo 0))) -lt 1800 ]]; then
    cat "$cache" 2>/dev/null
    return
  fi
  local ver
  ver=$(curl -fsSL --max-time 2 "https://github.com/lvl853137-bot/3X-UI_Waga/releases/latest/download/VERSION" 2>/dev/null | tr -d '[:space:]' || true)
  [[ "$ver" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] && echo "$ver" >"$cache" 2>/dev/null
  echo "$ver"
}

_waga_collect_status() {
  local xui_ok=0
  systemctl is-active --quiet x-ui 2>/dev/null && xui_ok=1

  local xray_ver="${XRAY_PIN:-v26.11.9}"
  if [[ -x /usr/local/x-ui/bin/xray-linux-amd64 ]]; then
    local xv
    xv=$(/usr/local/x-ui/bin/xray-linux-amd64 version 2>/dev/null | awk 'NR==1{print $2}')
    [[ -n "$xv" ]] && xray_ver="v${xv#v}"
  fi

  local online_cnt=0
  if command -v ss >/dev/null 2>&1; then
    online_cnt=$(ss -tn state established '( sport = :443 or sport = :8443 )' 2>/dev/null | awk 'NR>1{print $5}' | cut -d: -f1 | sort -u | wc -l | tr -d ' ')
  fi

  local cert_days="—"
  local crt
  crt=$(find /etc/letsencrypt/live /root/cert -name 'fullchain.pem' 2>/dev/null | head -n1 || true)
  if [[ -n "$crt" ]] && command -v openssl >/dev/null 2>&1; then
    local end_dt end_ts now_ts
    end_dt=$(openssl x509 -enddate -noout -in "$crt" 2>/dev/null | cut -d= -f2 || true)
    if [[ -n "$end_dt" ]]; then
      end_ts=$(date -d "$end_dt" +%s 2>/dev/null || echo 0)
      now_ts=$(date +%s)
      (( end_ts > 0 )) && cert_days=$(( (end_ts - now_ts) / 86400 ))
    fi
  fi

  local cpu_pct=0
  cpu_pct=$(awk '/^cpu /{u=$2+$4; t=$2+$4+$5; if(t>0) printf "%.0f", u*100/t}' /proc/stat 2>/dev/null || echo 0)

  local ram_pct=0
  ram_pct=$(free 2>/dev/null | awk '/Mem:/{if($2>0) printf "%.0f", $3*100/$2}' || echo 0)

  local disk_pct=0
  disk_pct=$(df -P / 2>/dev/null | awk 'NR==2{gsub(/%/,"",$5); print $5}' || echo 0)

  local up_days=0
  up_days=$(awk '{printf "%.0f", $1/86400}' /proc/uptime 2>/dev/null || echo 0)

  echo "${xui_ok}|${xray_ver}|${online_cnt}|${cert_days}|${cpu_pct}|${ram_pct}|${disk_pct}|${up_days}"
}

waga_status() { # [--oneline|--json]
  local mode="${1:-full}"
  local raw
  raw=$(_waga_collect_status)
  IFS='|' read -r xui_ok xray_ver online_cnt cert_days cpu_pct ram_pct disk_pct up_days <<<"$raw"

  local c_reset="" c_green="" c_red="" c_yellow=""
  if _waga_use_color; then
    c_reset="\033[0m"; c_green="\033[32m"; c_red="\033[31m"; c_yellow="\033[33m"
  fi

  local dot="●"
  _waga_use_ascii && dot="*"

  local st_txt="${c_green}${dot} работает${c_reset}"
  (( xui_ok == 0 )) && st_txt="${c_red}${dot} остановлен${c_reset}"

  local cert_txt="${cert_days} дн."
  if [[ "$cert_days" =~ ^-?[0-9]+$ ]]; then
    if (( cert_days < 14 )); then
      cert_txt="${c_red}${cert_days} дн.${c_reset}"
    elif (( cert_days < 30 )); then
      cert_txt="${c_yellow}${cert_days} дн.${c_reset}"
    fi
  fi

  local disk_txt="${disk_pct}%"
  if [[ "$disk_pct" =~ ^[0-9]+$ ]] && (( disk_pct >= 90 )); then
    disk_txt="${c_red}${disk_pct}%${c_reset}"
  fi

  if [[ "$mode" == "--json" ]]; then
    printf '{"xui_active":%s,"xray":"%s","online":%s,"cert_days":"%s","cpu_pct":%s,"ram_pct":%s,"disk_pct":%s,"uptime_days":%s}\n' \
      "$xui_ok" "$xray_ver" "$online_cnt" "$cert_days" "$cpu_pct" "$ram_pct" "$disk_pct" "$up_days"
    return
  fi

  if [[ "$mode" == "--oneline" ]]; then
    printf ' x-ui %b · Xray %s · онлайн: %s · сертификат: %b · CPU %s%% · диск %b\n' \
      "$st_txt" "$xray_ver" "$online_cnt" "$cert_txt" "$cpu_pct" "$disk_txt"
    return
  fi

  printf ' x-ui %b   Xray %s   онлайн %s   сертификат %b\n' "$st_txt" "$xray_ver" "$online_cnt" "$cert_txt"
  printf ' CPU %s%%   RAM %s%%   диск %b   uptime %s д.\n' "$cpu_pct" "$ram_pct" "$disk_txt" "$up_days"
}

waga_completion() {
  local shell="${1:-bash}"
  if [[ "$shell" == "bash" ]]; then
    cat <<'COMP'
_waga_complete() {
  local cur prev
  COMPREPLY=()
  cur="${COMP_WORDS[COMP_CWORD]}"
  prev="${COMP_WORDS[COMP_CWORD-1]}"
  local top="doctor qr status update check fix net sec speed res online backup uninstall completion help"
  local net_cmds="gemini awg happ xhttp-preset"
  local sec_cmds="fail2ban sysctl updates domain 2fa tunnel smtp sni-auto ip-check cascade cascade-watch tg-backup"
  if [[ $COMP_CWORD -eq 1 ]]; then
    COMPREPLY=( $(compgen -W "$top" -- "$cur") )
  elif [[ "$prev" == "net" ]]; then
    COMPREPLY=( $(compgen -W "$net_cmds" -- "$cur") )
  elif [[ "$prev" == "sec" ]]; then
    COMPREPLY=( $(compgen -W "$sec_cmds" -- "$cur") )
  elif [[ "$prev" == "cascade" ]]; then
    COMPREPLY=( $(compgen -W "add del list bind" -- "$cur") )
  elif [[ "$prev" == "cascade-watch" ]]; then
    COMPREPLY=( $(compgen -W "on off status" -- "$cur") )
  elif [[ "$prev" == "tg-backup" ]]; then
    COMPREPLY=( $(compgen -W "on now off" -- "$cur") )
  elif [[ "$prev" == "xhttp-preset" ]]; then
    COMPREPLY=( $(compgen -W "mobile home stealth" -- "$cur") )
  fi
}
complete -F _waga_complete waga
COMP
  fi
}

_waga_read_key() {
  local k1="" k2=""
  if ! _waga_is_tty; then
    read -r k1 || return 1
    echo "$k1"
    return 0
  fi
  IFS= read -rsn1 k1 || return 1
  case "$k1" in
    ""|$'\n'|$'\r') echo ""; return 0 ;;
    q|Q|"?") echo "${k1,,}"; return 0 ;;
    1)
      if IFS= read -rsn1 -t 0.35 k2; then
        [[ "$k2" =~ ^[0-9]$ ]] && { echo "1${k2}"; return 0; }
      fi
      echo "1"
      return 0
      ;;
    *)
      echo "$k1"
      return 0
      ;;
  esac
}

_waga_confirm_word() {
  local word="$1" prompt="$2"
  local ans=""
  printf '\n %s (введите %s для подтверждения): ' "$prompt" "$word"
  read -r ans
  [[ "$ans" == "$word" ]]
}



# ==============================================================================
# v1.5.7: Signed Installer Verification & Multi-Key Rotation (WAGA_SIGNERS)
# ==============================================================================
# Первый ключ — основной релизный, второй — резервный (офлайн).
_waga_verify_release_archive() {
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
    printf '%s
' "${WAGA_PINNED_SIGNERS:-$WAGA_PINNED_SIGNERS_DEFAULT}" >"$tmp_pub"
  fi
  chmod 600 "$tmp_pub"
  local signer_id="${WAGA_SIG_ID:-${WAGA_SIGNER_IDENTITY:-waga-release@3x-ui-waga}}"
  if ! ssh-keygen -Y verify -f "$tmp_pub" -I "$signer_id" -n "waga-release" -s "$sig_file" <"$sums_file" >/dev/null 2>&1; then
    rm -f "$tmp_pub"
    echo "ERROR: Проверка Ed25519-подписи SHA256SUMS.sig не пройдена!" >&2
    return 1
  fi
  rm -f "$tmp_pub"
  (cd "$target_dir" && sha256sum -c --ignore-missing "$sums_file")
}


# ==============================================================================
# v1.5.7: Pure Validators & CLI Helpers (covered by bats)
# ==============================================================================

_waga_valid_domain() {
  local d="$1"
  [[ ${#d} -le 253 ]] && [[ "$d" =~ ^([a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?\.)+[a-zA-Z]{2,63}$ ]]
}

_waga_valid_port() {
  local p="$1"
  [[ "$p" =~ ^[0-9]+$ ]] && (( p >= 1 && p <= 65535 ))
}

_waga_valid_ipv4() {
  local ip="$1"
  [[ "$ip" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]] || return 1
  local IFS='.'
  read -r o1 o2 o3 o4 <<<"$ip"
  for o in "$o1" "$o2" "$o3" "$o4"; do
    (( o >= 0 && o <= 255 )) || return 1
  done
  return 0
}


# ==============================================================================
# v1.5.7: Authenticated AES-256-GCM Backup, Verify & Strict Signature Gate
# ==============================================================================
_waga_tg_backup_verify() {
  local archive_file="${1:-}"
  local key_file="/etc/waga/backup.key"
  [[ -f "$key_file" ]] || { echo "✗ Не найден ключ /etc/waga/backup.key" >&2; return 1; }
  if [[ -z "$archive_file" ]]; then
    archive_file=$(ls -1t /var/backups/waga/*.gcm /tmp/waga-backup-*.gcm 2>/dev/null | head -n1 || true)
  fi
  [[ -s "$archive_file" ]] || { echo "✗ Файл бэкапа не найден для проверки" >&2; return 1; }

  local tmp_dir
  tmp_dir=$(mktemp -d)
  trap 'rm -rf "$tmp_dir"' RETURN

  local py_dec=""
  if command -v python3 >/dev/null 2>&1 && python3 -c 'import sys' >/dev/null 2>&1; then
    py_dec="python3"
  elif command -v python >/dev/null 2>&1 && python -c 'import sys' >/dev/null 2>&1; then
    py_dec="python"
  else
    echo "✗ Не найден интерпретатор Python (python3/python)." >&2
    return 1
  fi
  if ! "$py_dec" /usr/local/share/waga/tools/backup_crypto.py decrypt \
      -i "$archive_file" -o "$tmp_dir/backup.tar.gz" -k "$key_file"; then
    echo "✗ Ошибка аутентификации AES-256-GCM: архив повреждён или подменён!" >&2
    return 1
  fi

  tar -xzf "$tmp_dir/backup.tar.gz" -C "$tmp_dir"
  local db_copy
  db_copy=$(find "$tmp_dir" -name "x-ui.db" | head -n1 || true)
  if [[ -n "$db_copy" ]]; then
    if command -v sqlite3 >/dev/null 2>&1; then
      local chk
      chk=$(sqlite3 "$db_copy" "PRAGMA integrity_check;" 2>/dev/null || echo "error")
      [[ "$chk" == "ok" ]] || { echo "✗ SQLite integrity_check не пройден: $chk" >&2; return 1; }
    elif command -v python3 >/dev/null 2>&1 || command -v python >/dev/null 2>&1; then
      local py_chk="python3"
      command -v python3 >/dev/null 2>&1 || py_chk="python"
      if ! "$py_chk" - "$db_copy" <<'PY'
import sqlite3, sys
db = sqlite3.connect(sys.argv[1])
try:
    result = db.execute("PRAGMA integrity_check").fetchone()
    if not result or result[0] != "ok":
        raise SystemExit(1)
finally:
    db.close()
PY
      then
        echo "✗ SQLite integrity_check (Python) не пройден!" >&2
        return 1
      fi
    else
      echo "✗ Невозможно проверить целостность SQLite: отсутствуют sqlite3 и python3." >&2
      return 1
    fi
  fi
  echo "✓ Бэкап проверен: AES-256-GCM подпись валидна, архив и SQLite целы."
}

_waga_verify_required_files() {
  local sums_file="$1" target_dir="${2:-.}"
  shift 2
  local req
  for req in "$@"; do
    grep -qE "[[:space:]](\./)?${req}$" "$sums_file" || {
      echo "ERROR: Обязательный файл ${req} отсутствует в SHA256SUMS" >&2
      return 1
    }
  done
  (cd "$target_dir" && sha256sum -c "$sums_file" >/dev/null 2>&1) || \
    (cd "$target_dir" && awk 'NR==FNR{req[$0]=1; next} {f=$2; sub(/^\.\//,"",f); if (f in req) print}' \
      <(printf '%s\n' "$@") "$sums_file" | sha256sum -c -)
}

# >>> WAGA_BUNDLED_MODULES_START >>>
# --- Bundled lib: doctor.sh ---
# shellcheck shell=bash
# ==============================================================================
# WAGA Module: Unified Diagnostics (`waga doctor`) & Subscription QR (v1.5.4)
# ==============================================================================

_waga_check_secrets_perms() {
  local bad=()
  local f mode owner
  for f in /etc/waga/ddns.env /etc/x-ui/install-result.env /etc/waga/backup.key /etc/waga/tg.env /root/waga.txt; do
    [[ -e "$f" ]] || continue
    mode=$(stat -c '%a' "$f" 2>/dev/null || echo "000")
    owner=$(stat -c '%U:%G' "$f" 2>/dev/null || echo "unknown")
    if [[ "$mode" != "600" || "$owner" != "root:root" ]]; then
      bad+=("${f}(${mode},${owner})")
    fi
  done
  if (( ${#bad[@]} == 0 )); then
    echo "ok"
    return 0
  fi
  echo "${bad[*]}"
  return 1
}

_waga_check_sqlite_db() {
  local db="/etc/x-ui/x-ui.db"
  [[ -f "$db" ]] || { echo "missing"; return 0; }
  command -v sqlite3 >/dev/null 2>&1 || { echo "no_sqlite3"; return 0; }
  local res
  res=$(sqlite3 "$db" "PRAGMA integrity_check;" 2>/dev/null || echo "corrupt")
  echo "$res"
  [[ "$res" == "ok" ]]
}

_waga_check_mtu_dns() {
  local iface mtu dns_servers
  iface=$(ip route show default 2>/dev/null | awk '{print $5; exit}')
  mtu=$(cat "/sys/class/net/${iface}/mtu" 2>/dev/null || echo "1500")
  dns_servers=$(grep -E '^nameserver[[:space:]]+' /etc/resolv.conf 2>/dev/null | awk '{print $2}' | paste -sd ',' -)
  echo "iface=${iface:-none} mtu=${mtu} dns=${dns_servers:-none}"
}

waga_doctor() {
  local json_mode=0
  [[ "${1:-}" == "--json" ]] && json_mode=1

  local perms_res db_res net_res sentinel_res cert_days="n/a"
  perms_res=$(_waga_check_secrets_perms || true)
  db_res=$(_waga_check_sqlite_db || true)
  net_res=$(_waga_check_mtu_dns)
  sentinel_res=$(waga_sentinel_run --json 2>/dev/null || echo '{"ok":false}')

  local cert_file
  cert_file=$(find /etc/letsencrypt/live /root/cert -name "fullchain.pem" 2>/dev/null | head -n1 || true)
  if [[ -n "$cert_file" ]] && command -v openssl >/dev/null 2>&1; then
    local end_ts now_ts
    end_ts=$(date -d "$(openssl x509 -enddate -noout -in "$cert_file" 2>/dev/null | cut -d= -f2)" +%s 2>/dev/null || echo 0)
    now_ts=$(date +%s)
    (( end_ts > now_ts )) && cert_days=$(( (end_ts - now_ts) / 86400 ))
  fi

  if [[ "$cert_days" =~ ^[0-9]+$ ]] && (( cert_days < 14 )); then
    declare -F waga_tg_send >/dev/null 2>&1 && waga_tg_send "⚠️ TLS-сертификат истекает через ${cert_days} дн.!"
  fi

  if (( json_mode == 1 )); then
    printf '{"version":"%s","secrets_perms":"%s","sqlite_integrity":"%s","cert_days":"%s","network":"%s","sentinel":%s}\n' \
      "${WAGA_VERSION:-1.5.4}" "$perms_res" "$db_res" "$cert_days" "$net_res" "$sentinel_res"
    return 0
  fi

  echo "============================================================"
  echo "  WAGA DOCTOR · Диагностика узла (v${WAGA_VERSION:-1.5.4})"
  echo "============================================================"
  echo "  1. Права на секреты (600 root:root): ${perms_res}"
  echo "  2. Целостность базы x-ui.db:        ${db_res}"
  echo "  3. Срок TLS-сертификата (дней):     ${cert_days}"
  echo "  4. Сетевой стек (MTU / DNS):        ${net_res}"
  echo "  5. Sentinel (службы и порты):       ${sentinel_res}"
  echo "============================================================"
  if [[ "$perms_res" != "ok" ]]; then
    echo "  Подсказка: исправить права можно командой:"
    echo "  chmod 600 /etc/waga/*.env /etc/waga/*.key /root/waga.txt 2>/dev/null"
  fi
}

waga_show_sub_qr() {
  local url="${1:-}"
  [[ -n "$url" ]] || { echo "Укажите URL подписки: waga qr <url>" >&2; return 1; }
  echo "Ссылка подписки: $url"
  if command -v qrencode >/dev/null 2>&1; then
    qrencode -t ANSIUTF8 -m 2 "$url"
  else
    echo "(Установите qrencode для отображения QR в терминале: apt-get install -y qrencode)"
  fi
}

# --- Bundled lib: env_safe.sh ---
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

# --- Bundled lib: notify.sh ---
# shellcheck shell=bash
# ==============================================================================
# WAGA Module: Telegram Alerts & Interactive Bot Configurator (v1.5.5)
# ==============================================================================

WAGA_TG_ENV="/etc/waga/tg.env"

waga_tg_send() {
  local text="$1"
  [[ -f "$WAGA_TG_ENV" ]] || return 0
  local TG_BOT_TOKEN="" TG_CHAT_ID=""
  # shellcheck disable=SC1090
  [[ -f "$WAGA_TG_ENV" ]] && source "$WAGA_TG_ENV" 2>/dev/null || true
  [[ -n "${TG_BOT_TOKEN:-}" && -n "${TG_CHAT_ID:-}" ]] || return 0
  local host_tag
  host_tag=$(hostname -s 2>/dev/null || echo "waga-node")
  curl -fsS -m 10 -X POST "https://api.telegram.org/bot${TG_BOT_TOKEN}/sendMessage" \
    --data-urlencode "chat_id=${TG_CHAT_ID}" \
    --data-urlencode "text=[WAGA · ${host_tag}] ${text}" >/dev/null 2>&1 || true
}

waga_tg_setup_menu() {
  echo "============================================================"
  echo "  Настройка Telegram-уведомлений WAGA"
  echo "============================================================"
  local cur_token="" cur_chat=""
  if [[ -f "$WAGA_TG_ENV" ]]; then
    # shellcheck disable=SC1090
    [[ -f "$WAGA_TG_ENV" ]] && source "$WAGA_TG_ENV" 2>/dev/null || true
    cur_token="${TG_BOT_TOKEN:-}"
    cur_chat="${TG_CHAT_ID:-}"
  fi
  echo "Текущий Chat ID: ${cur_chat:-не задан}"
  read -r -p "Введите Bot Token (Enter — оставить текущий): " inp_token
  read -r -p "Введите Chat ID (Enter — оставить текущий): " inp_chat
  local final_token="${inp_token:-$cur_token}"
  local final_chat="${inp_chat:-$cur_chat}"
  if [[ -z "$final_token" || -z "$final_chat" ]]; then
    echo "! Токен или Chat ID не заданы. Изменения не сохранены."
    return 1
  fi
  mkdir -p /etc/waga
  chmod 700 /etc/waga
  printf 'TG_BOT_TOKEN="%s"\nTG_CHAT_ID="%s"\n' "$final_token" "$final_chat" >"$WAGA_TG_ENV"
  chown root:root "$WAGA_TG_ENV"
  chmod 600 "$WAGA_TG_ENV"
  echo "✓ Конфигурация сохранена в $WAGA_TG_ENV (права 600 root:root)."
  waga_tg_send "✅ Тестовое уведомление WAGA v${WAGA_VERSION:-1.5.5} успешно настроено!"
  echo "✓ Тестовое сообщение отправлено в Telegram."
}

# --- Bundled lib: safe_fix.sh ---
# shellcheck shell=bash
# ==============================================================================
# WAGA Module: Safe Auto-Repair (`waga fix`) incl. REALITY SNI Hot-Swap (v1.5.5)
# ==============================================================================

_waga_probe_tls13_h2() {
  local host="$1" out
  [[ -n "$host" ]] || return 1
  out=$(timeout 5 openssl s_client -connect "${host}:443" -servername "$host" -tls1_3 -alpn h2 </dev/null 2>/dev/null || true)
  grep -qE "Protocol[[:space:]]*:[[:space:]]*TLSv1\.3" <<<"$out" && \
  grep -qE "ALPN protocol:[[:space:]]*h2" <<<"$out"
}

_waga_pick_working_sni() {
  local domains_file="/usr/local/share/waga/domains.json"
  local candidates=(
    "www.microsoft.com" "www.apple.com" "dl.google.com"
    "www.samsung.com" "www.cloudflare.com" "aws.amazon.com"
  )
  if [[ -f "$domains_file" ]] && command -v python3 >/dev/null 2>&1; then
    mapfile -t candidates < <(python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print("\n".join(d.get("sni_candidates",[])))' "$domains_file" 2>/dev/null || true)
  fi
  local cand
  for cand in "${candidates[@]}"; do
    [[ -z "$cand" ]] && continue
    if _waga_probe_tls13_h2 "$cand"; then
      echo "$cand"
      return 0
    fi
  done
  return 1
}

waga_fix_broken_reality_sni() {
  local db="/etc/x-ui/x-ui.db"
  [[ -f "$db" ]] || { echo "  - База $db не найдена, пропуск проверки SNI."; return 0; }
  command -v python3 >/dev/null 2>&1 || { echo "  - Python3 недоступен для обновления SNI."; return 1; }
  command -v openssl >/dev/null 2>&1 || { echo "  - OpenSSL недоступен для проверки TLS 1.3."; return 1; }

  # Извлекаем уникальные serverNames из REALITY-инбаундов
  local sni_list
  sni_list=$(python3 - "$db" <<'PY'
import json, sqlite3, sys
conn = sqlite3.connect(sys.argv[1])
cur = conn.cursor()
cur.execute("SELECT id, remark, stream_settings FROM inbounds WHERE enable = 1")
seen = set()
for iid, remark, raw in cur.fetchall():
    try:
        st = json.loads(raw or "{}")
    except Exception:
        continue
    if st.get("security") != "reality":
        continue
    rs = st.get("realitySettings") or {}
    names = rs.get("serverNames") or []
    dest = str(rs.get("target") or rs.get("dest") or "")
    for n in names:
        n = str(n).strip()
        if n and n not in seen:
            seen.add(n)
            print(f"{iid}|{remark}|{n}|{dest}")
PY
)
  [[ -z "$sni_list" ]] && { echo "  ✓ Активные REALITY SNI не требуют замены."; return 0; }

  local line iid remark sni dest new_sni
  while IFS='|' read -r iid remark sni dest; do
    [[ -z "$sni" ]] && continue
    if _waga_probe_tls13_h2 "$sni"; then
      echo "  ✓ SNI ${sni} (${remark}) отвечает по TLS 1.3 + HTTP/2."
      continue
    fi
    echo "  ! Обнаружен недоступный SNI ${sni} в инбаунде '${remark}' (ID ${iid}). Подбираю замену..."
    new_sni=$(_waga_pick_working_sni || true)
    if [[ -z "$new_sni" ]]; then
      echo "  ✗ Не удалось подобрать рабочий SNI с TLS 1.3 + HTTP/2."
      continue
    fi

    # Создаём страховочную копию БД перед правкой
    mkdir -p /var/backups/waga
    cp -a "$db" "/var/backups/waga/x-ui.db.pre-sni-$(date +%Y%m%d-%H%M%S)"

    # Обновляем serverNames и dest, сохраняя прежние privateKey / shortIds (клиенты не ломаются)
    python3 - "$db" "$sni" "$new_sni" <<'PY'
import json, sqlite3, sys
db_path, old_sni, new_sni = sys.argv[1], sys.argv[2], sys.argv[3]
conn = sqlite3.connect(db_path)
cur = conn.cursor()
cur.execute("SELECT id, stream_settings FROM inbounds")
updated = 0
for iid, raw in cur.fetchall():
    try:
        st = json.loads(raw or "{}")
    except Exception:
        continue
    if st.get("security") != "reality":
        continue
    rs = st.get("realitySettings") or {}
    names = rs.get("serverNames") or []
    changed = False
    if old_sni in names:
        rs["serverNames"] = [new_sni if x == old_sni else x for x in names]
        changed = True
    dest = str(rs.get("target") or rs.get("dest") or "")
    if dest.startswith(old_sni + ":") or dest == old_sni:
        port = dest.split(":", 1)[1] if ":" in dest else "443"
        rs["dest"] = f"{new_sni}:{port}"
        changed = True
    if changed:
        st["realitySettings"] = rs
        cur.execute("UPDATE inbounds SET stream_settings = ? WHERE id = ?", (json.dumps(st, ensure_ascii=False), iid))
        updated += 1
conn.commit()
print(f"UPDATED_ROWS={updated}")
PY

    # Синхронизируем актуальный SNI в конфигурациях waga-sub / env если присутствует
    if [[ -d /etc/waga ]]; then
      esc_sni=$(printf "%s" "$sni" | sed "s/[.[\*^$()+?{|]/\\&/g"); grep -rlF "$sni" /etc/waga 2>/dev/null | xargs -r sed -i "s/${esc_sni}/${new_sni}/g" || true
    fi

    systemctl restart x-ui 2>/dev/null || true
    sleep 2
    systemctl restart waga-sub 2>/dev/null || true
    echo "  ✓ Заменено: ${sni} → ${new_sni} (ключи и UUID клиентов сохранены, x-ui перезапущен)."
    if declare -F waga_tg_send >/dev/null 2>&1; then
      waga_tg_send "🔧 Автозамена битого SNI: ${sni} → ${new_sni} (инбаунд '${remark}')"
    fi
  done <<<"$sni_list"
}

waga_fix_safe() {
  echo "============================================================"
  echo "  waga fix · Безопасное автоисправление (v${WAGA_VERSION:-1.5.5})"
  echo "============================================================"

  # 1. Права на секреты и каталоги (600 / 700 root:root)
  echo "[1/5] Проверка и исправление прав доступа на секреты..."
  if [[ -d /etc/waga ]]; then
    chown -R root:root /etc/waga
    chmod 700 /etc/waga
    find /etc/waga -maxdepth 1 -type f -exec chmod 600 {} +
  fi
  [[ -f /root/waga.txt ]] && chown root:root /root/waga.txt && chmod 600 /root/waga.txt
  echo "  ✓ Права 600/700 root:root приведены в норму."

  # 2. Проверка DNS резолвинга и резервный fallback (1.1.1.1 / 8.8.8.8)
  echo "[2/5] Проверка DNS-резолвинга..."
  if ! getent hosts github.com >/dev/null 2>&1; then
    echo "  ! Системный DNS не отвечает — добавляю резервные nameserver 1.1.1.1 и 8.8.8.8..."
    chattr -i /etc/resolv.conf 2>/dev/null || true
    printf 'nameserver 1.1.1.1\nnameserver 8.8.8.8\n' >/etc/resolv.conf
    echo "  ✓ DNS восстановлен."
  else
    echo "  ✓ DNS работает штатно."
  fi

  # 3. Проверка и автозамена битых REALITY SNI (TLS 1.3 + HTTP/2)
  echo "[3/5] Проверка сайтов маскировки REALITY (TLS 1.3 + HTTP/2)..."
  waga_fix_broken_reality_sni

  # 4. Синхронизация системного времени (критично для TOTP 2FA и REALITY)
  echo "[4/5] Синхронизация системного времени..."
  timedatectl set-ntp true 2>/dev/null || true
  echo "  ✓ NTP включён."

  # 5. Восстановление служб через Sentinel
  echo "[5/5] Проверка и восстановление служб x-ui / xray / nginx / waga-sub..."
  if declare -F waga_sentinel_run >/dev/null 2>&1; then
    waga_sentinel_run heal || true
  else
    systemctl restart x-ui nginx waga-sub 2>/dev/null || true
  fi
  echo "============================================================"
  echo "  ✓ Безопасное исправление завершено без разрыва клиентских ключей."
}

# --- Bundled lib: safe_update.sh ---
#!/usr/bin/env bash
# ==============================================================================
# WAGA Module: Checkpoint & Auto-Rollback on Update Failure (v1.5.5)
# ==============================================================================

waga_create_update_checkpoint() {
  local label="${1:-update}"
  local bdir="/var/backups/waga"
  mkdir -p "$bdir"
  local archive="${bdir}/pre-${label}-$(date +%Y%m%d-%H%M%S).tar.gz"
  local items=()
  [[ -f /usr/local/bin/waga ]] && items+=("/usr/local/bin/waga")
  [[ -f /etc/x-ui/x-ui.db ]] && items+=("/etc/x-ui/x-ui.db")
  [[ -d /etc/waga ]] && items+=("/etc/waga")
  [[ -f /usr/local/bin/waga-sub.py ]] && items+=("/usr/local/bin/waga-sub.py")
  [[ -d /usr/local/lib/waga-sub ]] && items+=("/usr/local/lib/waga-sub")
  [[ -d /etc/waga-sub ]] && items+=("/etc/waga-sub")
  if (( ${#items[@]} > 0 )); then
    tar -czf "$archive" "${items[@]}" 2>/dev/null || true
    chmod 600 "$archive" 2>/dev/null || true
    echo "$archive"
  fi
}

waga_verify_or_rollback() {
  local archive="$1"
  sleep 2
  if declare -F waga_sentinel_run >/dev/null 2>&1; then
    if waga_sentinel_run check >/dev/null 2>&1; then
      echo "✓ Проверка Sentinel после обновления пройдена."
      if declare -F waga_tg_send >/dev/null 2>&1; then
        waga_tg_send "✅ Обновление успешно завершено и подтверждено Sentinel."
      fi
      return 0
    fi
  fi

  echo "✗ Ошибка после обновления! Выполняю автоматический откат из ${archive}..." >&2
  if [[ -n "$archive" && -f "$archive" ]]; then
    tar -xzf "$archive" -C / 2>/dev/null || true
    chmod +x /usr/local/bin/waga 2>/dev/null || true
    systemctl restart x-ui nginx waga-sub 2>/dev/null || true
  fi
  if declare -F waga_tg_send >/dev/null 2>&1; then
    waga_tg_send "⚠️ Сбой после обновления! Выполнен автоматический откат из контрольной точки."
  fi
  return 1
}
# WAGA_SAFE_UPDATE_V166: SQLite Online Backup API + строгая проверка архива checkpoint + верификация служб при rollback
_waga_sqlite_online_snapshot() {
  local src_db="${1:-/etc/x-ui/x-ui.db}"
  local dst_db="${2:-}"
  [[ -f "$src_db" && -n "$dst_db" ]] || return 1
  python3 - "$src_db" "$dst_db" <<'PY'
import sqlite3, sys
src = sqlite3.connect(sys.argv[1], timeout=15.0)
dst = sqlite3.connect(sys.argv[2])
try:
    src.backup(dst)
finally:
    dst.close()
    src.close()
PY
}

waga_create_update_checkpoint() {
  local label="${1:-update}"
  local ckpt_root="/var/backups/waga/checkpoints"
  local ts ckpt_dir archive
  ts="$(date +%Y%m%d-%H%M%S)"
  ckpt_dir="${ckpt_root}/${label}-${ts}"
  archive="${ckpt_dir}/checkpoint.tar.gz"
  mkdir -p "$ckpt_dir"
  chmod 700 "$ckpt_root" "$ckpt_dir"

  local items=()
  if [[ -f /etc/x-ui/x-ui.db ]]; then
    _waga_sqlite_online_snapshot /etc/x-ui/x-ui.db "${ckpt_dir}/x-ui.db" || return 1
    items+=("${ckpt_dir}/x-ui.db")
  fi
  [[ -x /usr/local/bin/waga ]] && items+=("/usr/local/bin/waga")
  [[ -d /usr/local/lib/waga-sub ]] && items+=("/usr/local/lib/waga-sub")
  [[ -d /usr/local/share/waga ]] && items+=("/usr/local/share/waga")
  [[ -d /etc/waga ]] && items+=("/etc/waga")

  (( ${#items[@]} > 0 )) || return 1
  tar -czf "$archive" "${items[@]}" || return 1
  tar -tzf "$archive" >/dev/null || return 1
  printf '%s\n' "$ckpt_dir"
}

waga_verify_or_rollback() {
  local ckpt_dir="${1:-}"
  local ok=0

  if [[ -x /usr/local/bin/waga ]]; then
    bash -n /usr/local/bin/waga || ok=1
  fi
  if systemctl is-enabled --quiet x-ui 2>/dev/null; then
    systemctl is-active --quiet x-ui || ok=1
  fi
  if systemctl is-enabled --quiet waga-sub 2>/dev/null; then
    systemctl is-active --quiet waga-sub || ok=1
  fi

  if (( ok == 0 )); then
    return 0
  fi

  printf '[!] Обнаружен сбой после обновления — запускаю откат из %s...\n' "$ckpt_dir" >&2
  [[ -n "$ckpt_dir" && -f "${ckpt_dir}/checkpoint.tar.gz" ]] || return 1
  tar -tzf "${ckpt_dir}/checkpoint.tar.gz" >/dev/null || return 1
  tar -xzf "${ckpt_dir}/checkpoint.tar.gz" -C / || return 1

  if [[ -f "${ckpt_dir}/x-ui.db" ]]; then
    systemctl stop x-ui 2>/dev/null || true
    rm -f /etc/x-ui/x-ui.db-wal /etc/x-ui/x-ui.db-shm
    cp -f "${ckpt_dir}/x-ui.db" /etc/x-ui/x-ui.db
    chmod 600 /etc/x-ui/x-ui.db
  fi

  systemctl daemon-reload 2>/dev/null || true
  systemctl restart x-ui 2>/dev/null || true
  systemctl restart waga-sub 2>/dev/null || true
  systemctl is-enabled --quiet waga-bot 2>/dev/null && systemctl restart waga-bot 2>/dev/null || true

  if systemctl is-enabled --quiet x-ui 2>/dev/null && ! systemctl is-active --quiet x-ui; then
    printf '[!] КРИТИЧНО: x-ui не запустился даже после отката!\n' >&2
    return 1
  fi
  printf '[+] Откат успешно завершён, службы восстановлены.\n' >&2
  return 1
}

# --- Bundled lib: sentinel.sh ---
# shellcheck shell=bash
# ==============================================================================
# WAGA Module: 4-Level Sentinel Health Engine & Anti-Loop Self-Healing (v1.6.3)
# ==============================================================================

WAGA_SENTINEL_STATE_DIR="${WAGA_SENTINEL_STATE_DIR:-/var/lib/waga/sentinel}"
WAGA_SUB_NODES_CONF="${WAGA_SUB_NODES_CONF:-/etc/waga/sub-nodes.conf}"
WAGA_SENTINEL_MAX_RESTARTS="${WAGA_SENTINEL_MAX_RESTARTS:-3}"
WAGA_SENTINEL_WINDOW_SEC="${WAGA_SENTINEL_WINDOW_SEC:-600}"

_waga_sentinel_valid_endpoint() {
  local host="$1" port="$2"
  [[ "$port" =~ ^[0-9]{1,5}$ ]] || return 1
  (( 10#$port >= 1 && 10#$port <= 65535 )) || return 1
  [[ ${#host} -ge 1 && ${#host} -le 253 ]] || return 1
  if [[ "$host" =~ ^[A-Za-z0-9]([A-Za-z0-9.-]{0,251}[A-Za-z0-9])?$ ]]; then
    return 0
  fi
  if [[ "$host" =~ ^[0-9A-Fa-f:]+$ && "$host" == *:* ]]; then
    return 0
  fi
  return 1
}

_waga_sentinel_tcp_connect() {
  local host="$1" port="$2" timeout_sec="${3:-4}"
  _waga_sentinel_valid_endpoint "$host" "$port" || return 1
  local py_bin=""
  if command -v python3 >/dev/null 2>&1; then
    py_bin="python3"
  elif command -v python >/dev/null 2>&1; then
    py_bin="python"
  fi
  if [[ -n "$py_bin" ]]; then
    "$py_bin" - "$host" "$port" "$timeout_sec" <<'PY'
import socket, sys
host = sys.argv[1]
port = int(sys.argv[2])
tout = float(sys.argv[3])
with socket.create_connection((host, port), timeout=tout):
    pass
PY
    return $?
  fi
  timeout "$timeout_sec" nc -z -w "$timeout_sec" "$host" "$port" >/dev/null 2>&1
}

_waga_sentinel_probe_local() {
  local port="$1" host="${2:-127.0.0.1}"
  _waga_sentinel_tcp_connect "$host" "$port" "3"
}

_waga_sentinel_probe_tls() {
  local host="$1" port="${2:-443}" sni="${3:-$1}"
  _waga_sentinel_valid_endpoint "$host" "$port" || return 1
  _waga_sentinel_valid_endpoint "$sni" "443" || return 1
  command -v openssl >/dev/null 2>&1 || return 1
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
  awk -v cutoff="$cutoff" '$1 >= cutoff' "$stamp_file" >"${stamp_file}.tmp.$$" && mv -f "${stamp_file}.tmp.$$" "$stamp_file"
  count=$(wc -l <"$stamp_file" | tr -d ' ')
  if (( count >= max_restarts )); then
    return 1
  fi
  echo "$now" >>"$stamp_file"
  return 0
}

# Коды возврата зондов узлов:
#   0 = HEALTHY (подтверждено TCP/TLS handshake)
#   1 = OFFLINE (явный отказ/недоступность TCP/TLS или некорректный адрес)
#   2 = UNKNOWN (UDP/QUIC/Hysteria2/AmneziaWG без нативного handshake-клиента)
_waga_sentinel_udp_probe() {
  local host="$1" port="$2"
  _waga_sentinel_valid_endpoint "$host" "$port" || return 1
  return 2
}

_waga_sentinel_probe_node() {
  local host="$1" port="$2" transport="${3:-tcp}" sni="${4:-$1}"
  _waga_sentinel_valid_endpoint "$host" "$port" || return 1
  case "${transport,,}" in
    udp|quic|hysteria2|hy2|tuic|wireguard|wg|amneziawg|awg|awg3)
      _waga_sentinel_udp_probe "$host" "$port"
      return $?
      ;;
    tls)
      if _waga_sentinel_probe_tls "$host" "$port" "$sni"; then
        return 0
      fi
      return 1
      ;;
    *)
      if _waga_sentinel_tcp_connect "$host" "$port" "4"; then
        return 0
      fi
      return 1
      ;;
  esac
}

_waga_sentinel_update_sub_nodes() {
  mkdir -p "$WAGA_SENTINEL_STATE_DIR"
  chmod 0755 "$WAGA_SENTINEL_STATE_DIR" 2>/dev/null || true
  local dead_file="${WAGA_SENTINEL_STATE_DIR}/dead_nodes.list"
  local opt_dead_file="${WAGA_SENTINEL_STATE_DIR}/dead_optional_nodes.list"
  local unknown_file="${WAGA_SENTINEL_STATE_DIR}/unknown_nodes.list"
  local tmp_dead="${dead_file}.tmp.$$"
  local tmp_opt="${opt_dead_file}.tmp.$$"
  local tmp_unk="${unknown_file}.tmp.$$"
  : >"$tmp_dead"
  : >"$tmp_opt"
  : >"$tmp_unk"
  if [[ ! -f "$WAGA_SUB_NODES_CONF" ]]; then
    : >"$dead_file"
    : >"$opt_dead_file"
    : >"$unknown_file"
    chmod 0644 "$dead_file" "$opt_dead_file" "$unknown_file" 2>/dev/null || true
    rm -f "$tmp_dead" "$tmp_opt" "$tmp_unk"
    return 0
  fi
  local host port transport role
  while IFS='|' read -r host port transport role || [[ -n "${host:-}" ]]; do
    host="${host//$'\r'/}"
    port="${port//$'\r'/}"
    transport="${transport//$'\r'/}"
    role="${role//$'\r'/}"
    host="${host#"${host%%[![:space:]]*}"}"
    host="${host%"${host##*[![:space:]]}"}"
    port="${port#"${port%%[![:space:]]*}"}"
    port="${port%"${port##*[![:space:]]}"}"
    transport="${transport#"${transport%%[![:space:]]*}"}"
    transport="${transport%"${transport##*[![:space:]]}"}"
    role="${role#"${role%%[![:space:]]*}"}"
    role="${role%"${role##*[![:space:]]}"}"
    [[ -z "$host" || "$host" == \#* ]] && continue
    port="${port:-443}"
    transport="${transport:-tcp}"
    if ! _waga_sentinel_valid_endpoint "$host" "$port"; then
      echo "invalid_node_entry" >>"$tmp_dead"
      continue
    fi
    local probe_rc=0
    _waga_sentinel_probe_node "$host" "$port" "${transport,,}" "$host" || probe_rc=$?
    if (( probe_rc == 2 )); then
      echo "${host}|${port}|${transport,,}|UNKNOWN" >>"$tmp_unk"
    elif (( probe_rc != 0 )); then
      if [[ "${role,,}" == "optional" || "${role,,}" == "backup" ]]; then
        echo "$host" >>"$tmp_opt"
      else
        echo "$host" >>"$tmp_dead"
      fi
    fi
  done <"$WAGA_SUB_NODES_CONF"
  chmod 0644 "$tmp_dead" "$tmp_opt" "$tmp_unk" 2>/dev/null || true
  mv -f "$tmp_dead" "$dead_file"
  mv -f "$tmp_opt" "$opt_dead_file"
  mv -f "$tmp_unk" "$unknown_file"
}

_waga_sentinel_check_integrity() {
  local ok=1
  if command -v nginx >/dev/null 2>&1 && [[ -f /etc/nginx/nginx.conf ]]; then
    if ! nginx -t >/dev/null 2>&1; then
      echo "nginx_config_invalid"
      ok=0
    fi
  elif [[ "${WAGA_SENTINEL_REQUIRE_NGINX:-0}" == "1" ]]; then
    echo "nginx_check_unavailable"
    ok=0
  fi

  if [[ -f /etc/x-ui/x-ui.db ]]; then
    if command -v sqlite3 >/dev/null 2>&1; then
      local qcheck
      qcheck=$(sqlite3 -cmd ".timeout 2000" /etc/x-ui/x-ui.db "PRAGMA quick_check;" 2>/dev/null | head -n1 || echo "err")
      if [[ "$qcheck" != "ok" ]]; then
        echo "xui_db_corrupt"
        ok=0
      fi
    elif command -v python3 >/dev/null 2>&1; then
      if ! python3 -c "import sqlite3,sys; c=sqlite3.connect('/etc/x-ui/x-ui.db',timeout=2.0); r=c.execute('PRAGMA quick_check;').fetchone(); sys.exit(0 if r and r[0]=='ok' else 1)" 2>/dev/null; then
        echo "xui_db_corrupt"
        ok=0
      fi
    else
      echo "xui_db_check_unavailable"
      ok=0
    fi
  elif [[ "${WAGA_SENTINEL_REQUIRE_DB:-0}" == "1" ]]; then
    echo "xui_db_missing"
    ok=0
  fi
  (( ok == 1 ))
}

_waga_sentinel_heal_unit() {
  local unit="$1"
  if ! _waga_sentinel_can_restart "$unit"; then
    return 2
  fi
  if ! systemctl restart "$unit" >/dev/null 2>&1; then
    return 1
  fi
  sleep 1
  if ! systemctl is-active --quiet "$unit" 2>/dev/null; then
    return 1
  fi
  if [[ "$unit" == "x-ui" ]]; then
    pgrep -f '[x]ray' >/dev/null 2>&1 || return 1
  fi
  return 0
}

waga_sentinel_run() {
  local mode="${1:-${WAGA_SENTINEL_ACTION:-check}}"
  local lock_dir="/run/lock"
  [[ -w "$lock_dir" ]] || lock_dir="/tmp"
  local lock_file="${lock_dir}/waga-sentinel.lock"
  mkdir -p "$WAGA_SENTINEL_STATE_DIR"

  if command -v flock >/dev/null 2>&1; then
    exec 9>"$lock_file"
    if ! flock -n 9; then
      exec 9>&-
      if [[ "$mode" == "--json" ]]; then
        printf '{"ok":false,"status":"BUSY","issues":"sentinel_busy"}\n'
      else
        echo "BUSY: Sentinel уже выполняется"
      fi
      return 75
    fi
    trap 'exec 9>&- 2>/dev/null || true' RETURN
  fi

  local issues=()
  local healed=()
  local blocked=()
  local l1_ok=1 l2_tcp_ok=1 l2_udp_ok=1 l3_ok=1 l4_ok=1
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

  # --- Level 2: Separate TCP & UDP Socket Diagnostics ---
  if (( xray_proc == 1 )); then
    local tcp_endpoints udp_ports
    tcp_endpoints=$({ ss -H -tlnp 2>/dev/null | grep -i xray || true; } | awk '{print $4}' | sort -u)
    udp_ports=$({ ss -H -ulnp 2>/dev/null | grep -i xray || true; } | awk '{print $4}' | sed -E 's/.*:([0-9]+)$/\1/' | sort -u)
    if [[ -z "$tcp_endpoints" ]]; then
      issues+=("xray_no_tcp_ports")
      l2_tcp_ok=0
    else
      local ep bind_ip p
      for ep in $tcp_endpoints; do
        p="${ep##*:}"
        bind_ip="${ep%:*}"
        bind_ip="${bind_ip#[}"
        bind_ip="${bind_ip%]}"
        [[ -z "$bind_ip" || "$bind_ip" == "0.0.0.0" || "$bind_ip" == "*" || "$bind_ip" == "::" ]] && bind_ip="127.0.0.1"
        if ! _waga_sentinel_probe_local "$p" "$bind_ip"; then
          issues+=("xray_tcp_port_${p}_unresponsive")
          l2_tcp_ok=0
        fi
      done
    fi
    if [[ "${WAGA_SENTINEL_REQUIRE_UDP:-0}" == "1" && -z "$udp_ports" ]]; then
      issues+=("xray_no_udp_ports")
      l2_udp_ok=0
    fi
  fi

  if (( sub_proc == 1 )); then
    local sub_port="${WAGA_SUB_PORT:-}"
    if [[ -z "$sub_port" && -r /etc/waga-sub/config.json ]]; then
      sub_port=$(jq -r '.port // empty' /etc/waga-sub/config.json 2>/dev/null || true)
    fi
    sub_port="${sub_port:-8843}"
    if ! _waga_sentinel_probe_local "$sub_port"; then
      issues+=("waga-sub_tcp_port_${sub_port}_unresponsive")
      l2_tcp_ok=0
    fi
  fi

  local l2_ok=1
  (( l2_tcp_ok == 1 && l2_udp_ok == 1 )) || l2_ok=0

  # --- Level 3: External Nodes & Fail-Closed TLS/SNI Probe ---
  _waga_sentinel_update_sub_nodes
  if [[ -s "${WAGA_SENTINEL_STATE_DIR}/dead_nodes.list" ]]; then
    l3_ok=0
    issues+=("l3_external_nodes_degraded")
  fi
  if [[ "${WAGA_SENTINEL_TLS_CHECK:-0}" == "1" || "${WAGA_SENTINEL_REQUIRE_TLS:-0}" == "1" ]]; then
    if [[ -z "${WAGA_TLS_PROBE_HOST:-}" ]]; then
      issues+=("external_tls_probe_unconfigured")
      l3_ok=0
    elif ! _waga_sentinel_probe_tls "${WAGA_TLS_PROBE_HOST}" "${WAGA_TLS_PROBE_PORT:-443}" "${WAGA_TLS_PROBE_SNI:-$WAGA_TLS_PROBE_HOST}"; then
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

  local is_ok=0
  if (( ${#issues[@]} == 0 && l1_ok == 1 && l2_ok == 1 && l3_ok == 1 && l4_ok == 1 )); then
    is_ok=1
  fi

  if [[ "$mode" == "--json" ]]; then
    printf '{"ok":%s,"status":"%s","L1_procs":%d,"L2_ports":%d,"L2_tcp":%d,"L2_udp":%d,"L3_external":%d,"L4_integrity":%d,"xui":%d,"xray":%d,"nginx":%d,"waga_sub":%d,"issues":"%s"}\n' \
      "$([[ $is_ok -eq 1 ]] && echo true || echo false)" \
      "$([[ $is_ok -eq 1 ]] && echo HEALTHY || echo DEGRADED)" \
      "$l1_ok" "$l2_ok" "$l2_tcp_ok" "$l2_udp_ok" "$l3_ok" "$l4_ok" \
      "$xui_proc" "$xray_proc" "$nginx_proc" "$sub_proc" \
      "${issues[*]:-none}"
    [[ $is_ok -eq 1 ]] && return 0 || return 1
  fi

  if (( is_ok == 1 )); then
    echo "✓ Sentinel (4-Level): все службы, порты и конфигурации работают штатно."
    return 0
  fi

  echo "! Sentinel обнаружил проблемы: ${issues[*]}"
  if [[ "$mode" == "heal" ]]; then
    local issue_str=" ${issues[*]} "
    local rc=0

    if [[ "$issue_str" == *" xui_db_corrupt "* ]]; then
      blocked+=("x-ui:db_corrupt")
    elif [[ "$issue_str" == *" x-ui_down "* || "$issue_str" == *" xray_down "* || "$issue_str" == *" xray_no_tcp_ports "* || "$issue_str" == *" xray_tcp_port_"* ]]; then
      rc=0; _waga_sentinel_heal_unit "x-ui" || rc=$?
      if (( rc == 0 )); then
        healed+=("x-ui")
      elif (( rc == 2 )); then
        blocked+=("x-ui:rate_limited")
      else
        blocked+=("x-ui:restart_failed")
      fi
    fi

    if [[ "$issue_str" == *" nginx_config_invalid "* ]]; then
      blocked+=("nginx:config_invalid")
    elif [[ "$issue_str" == *" nginx_down "* ]]; then
      rc=0; _waga_sentinel_heal_unit "nginx" || rc=$?
      if (( rc == 0 )); then
        healed+=("nginx")
      elif (( rc == 2 )); then
        blocked+=("nginx:rate_limited")
      else
        blocked+=("nginx:restart_failed")
      fi
    fi

    if [[ "$issue_str" == *" waga-sub_down "* || "$issue_str" == *" waga-sub_tcp_port_"* ]]; then
      rc=0; _waga_sentinel_heal_unit "waga-sub" || rc=$?
      if (( rc == 0 )); then
        healed+=("waga-sub")
      elif (( rc == 2 )); then
        blocked+=("waga-sub:rate_limited")
      else
        blocked+=("waga-sub:restart_failed")
      fi
    fi

    if (( ${#healed[@]} > 0 )); then
      echo "↻ Sentinel выполнил контролируемый перезапуск: ${healed[*]}"
    fi

    if (( ${#blocked[@]} > 0 )); then
      echo "✗ Sentinel заблокировал или не смог завершить восстановление: ${blocked[*]}" >&2
      if declare -F waga_tg_send >/dev/null 2>&1; then
        waga_tg_send "🚨 Sentinel: сбой восстановления (${blocked[*]})! Проблемы: ${issues[*]}"
      fi
      return 1
    fi
  fi
  return 1
}

# --- Bundled lib: user_wizard.sh ---
# shellcheck shell=bash
# ==============================================================================
# WAGA Module: 1-Screen Client Creation Wizard (`waga user add`) + QR (v1.5.5)
# ==============================================================================

waga_user_add_wizard() {
  local db="/etc/x-ui/x-ui.db"
  [[ -f "$db" ]] || { echo "ERROR: База $db не найдена." >&2; return 1; }
  command -v python3 >/dev/null 2>&1 || { echo "ERROR: Требуется python3." >&2; return 1; }

  echo "============================================================"
  echo "  Мастер создания клиента WAGA (1 экран · все протоколы)"
  echo "============================================================"
  local email="" gb_limit="0" days_limit="0"
  read -r -p "Имя клиента (латиница/цифры, например alex_phone): " email
  email=$(printf '%s' "$email" | tr -cd 'a-zA-Z0-9._-')
  [[ -n "$email" ]] || { echo "ERROR: Имя клиента не может быть пустым." >&2; return 1; }

  read -r -p "Лимит трафика в ГБ (0 = безлимит) [0]: " gb_limit
  gb_limit="${gb_limit:-0}"
  [[ "$gb_limit" =~ ^[0-9]+$ ]] || gb_limit="0"

  read -r -p "Срок действия в днях (0 = бессрочно) [0]: " days_limit
  days_limit="${days_limit:-0}"
  [[ "$days_limit" =~ ^[0-9]+$ ]] || days_limit="0"

  mkdir -p /var/backups/waga
  cp -a "$db" "/var/backups/waga/x-ui.db.pre-useradd-$(date +%Y%m%d-%H%M%S)"

  local sub_token
  sub_token=$(python3 - "$db" "$email" "$gb_limit" "$days_limit" <<'PY'
import json, secrets, sqlite3, sys, time, uuid

db_path, email, gb_str, days_str = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4]
total_bytes = int(gb_str) * (1024 ** 3) if int(gb_str) > 0 else 0
expiry_ms = int((time.time() + int(days_str) * 86400) * 1000) if int(days_str) > 0 else 0

client_uuid = str(uuid.uuid4())
sub_id = secrets.token_urlsafe(12)

conn = sqlite3.connect(db_path)
cur = conn.cursor()
cur.execute("SELECT id, remark, protocol, settings, stream_settings FROM inbounds WHERE enable = 1")
added = 0
for iid, remark, proto, raw_settings, raw_stream in cur.fetchall():
    try:
        st = json.loads(raw_settings or "{}")
        stream = json.loads(raw_stream or "{}")
    except Exception:
        continue
    clients = st.get("clients")
    if not isinstance(clients, list):
        continue
    tag_email = f"{email}_{iid}" if added > 0 else email
    entry = {
        "id": client_uuid,
        "email": tag_email,
        "limitIp": 3,
        "totalGB": total_bytes,
        "expiryTime": expiry_ms,
        "enable": True,
        "tgId": "",
        "subId": sub_id,
        "reset": 0
    }
    net = stream.get("network", "tcp")
    sec = stream.get("security", "none")
    if proto == "vless" and net in ("tcp", "raw") and sec in ("reality", "tls"):
        entry["flow"] = "xtls-rprx-vision"
    clients.append(entry)
    st["clients"] = clients
    cur.execute("UPDATE inbounds SET settings = ? WHERE id = ?", (json.dumps(st, ensure_ascii=False), iid))
    added += 1

conn.commit()
print(f"{sub_id}|{added}")
PY
)
  local sub_id count
  sub_id="${sub_token%%|*}"
  count="${sub_token##*|}"

  systemctl restart x-ui 2>/dev/null || true
  sleep 1
  systemctl restart waga-sub 2>/dev/null || true

  local sub_base=""
  if [[ -f /etc/waga/waga.env ]]; then
    # shellcheck disable=SC1091
    [[ -f /etc/waga/waga.env ]] && source /etc/waga/waga.env 2>/dev/null || true
    sub_base="${SUB_BASE:-}"
  fi

  echo "✓ Клиент '${email}' добавлен в ${count} активных инбаундов (лимит: ${gb_limit} ГБ, срок: ${days_limit} дн.)."
  if [[ -n "$sub_base" ]]; then
    local full_url="${sub_base%/}/${sub_id}"
    echo "Единая ссылка подписки: ${full_url}"
    if declare -F waga_show_sub_qr >/dev/null 2>&1; then
      waga_show_sub_qr "$full_url"
    fi
  else
    echo "SubID клиента: ${sub_id}"
  fi
}

# --- Bundled module: notify.sh ---
# shellcheck shell=bash
# ==============================================================================
# WAGA Module: Hardened Telegram Alerts, Configurator & Secret-Safe Backup v1.5.7
# ==============================================================================

WAGA_TG_ENV="/etc/waga/tg.env"
WAGA_BACKUP_KEY_FILE="/etc/waga/backup.key"
WAGA_BACKUP_CONF="/etc/waga/backup.conf"

_waga_read_secret() {
  local cred_name="$1"
  local fallback_file="$2"
  local var_name="${3:-}"

  if [[ -n "${CREDENTIALS_DIRECTORY:-}" && -r "${CREDENTIALS_DIRECTORY}/${cred_name}" ]]; then
    tr -d '\r\n' <"${CREDENTIALS_DIRECTORY}/${cred_name}"
    return 0
  fi

  if [[ -f "$fallback_file" ]]; then
    if [[ -n "$var_name" ]]; then
      python3 -c '
import pathlib, re, sys
p = pathlib.Path(sys.argv[1])
key = sys.argv[2]
for line in p.read_text(encoding="utf-8", errors="ignore").splitlines():
    m = re.match(r"^\s*" + re.escape(key) + r"\s*=\s*[\"\x27]?(.*?)[\"\x27]?\s*$", line)
    if m:
        print(m.group(1), end="")
        break
' "$fallback_file" "$var_name" 2>/dev/null || true
    else
      tr -d '\r\n' <"$fallback_file"
    fi
  fi
}

waga_tg_send() {
  local text="$1"
  local token chat_id
  token=$(_waga_read_secret "tg_bot_token" "$WAGA_TG_ENV" "TG_BOT_TOKEN")
  chat_id=$(_waga_read_secret "tg_chat_id" "$WAGA_TG_ENV" "TG_CHAT_ID")
  [[ -n "$token" && -n "$chat_id" ]] || return 0

  local host_tag resp
  host_tag=$(hostname -s 2>/dev/null || echo "waga-node")

  resp=$(printf 'url = "https://api.telegram.org/bot%s/sendMessage"\n' "$token" | \
    timeout 20 curl -fsS -m 15 --config - \
      --data-urlencode "chat_id=${chat_id}" \
      --data-urlencode "text=[WAGA · ${host_tag}] ${text}" 2>/dev/null || true)

  printf '%s' "$resp" | grep -q '"ok"[[:space:]]*:[[:space:]]*true'
}

waga_tg_send_document_safe() {
  local doc_path="$1"
  local caption="${2:-WAGA Encrypted Backup}"
  [[ -f "$doc_path" ]] || return 1

  local token chat_id
  token=$(_waga_read_secret "tg_bot_token" "$WAGA_TG_ENV" "TG_BOT_TOKEN")
  chat_id=$(_waga_read_secret "tg_chat_id" "$WAGA_TG_ENV" "TG_CHAT_ID")
  [[ -n "$token" && -n "$chat_id" ]] || {
    echo "ERROR: TG_BOT_TOKEN или TG_CHAT_ID не настроены." >&2
    return 1
  }

  local resp
  resp=$(printf 'url = "https://api.telegram.org/bot%s/sendDocument"\n' "$token" | \
    timeout 60 curl -fsS --connect-timeout 10 --max-time 50 --config - \
      -F "chat_id=${chat_id}" \
      -F "caption=${caption}" \
      -F "document=@${doc_path}" 2>/dev/null || true)

  if ! printf '%s' "$resp" | grep -q '"ok"[[:space:]]*:[[:space:]]*true'; then
    echo "ERROR: Telegram API не подтвердил доставку документа (ok != true)." >&2
    return 1
  fi
  return 0
}

_waga_normalize_backup_key() {
  local key_file="${1:-${WAGA_BACKUP_KEY_FILE:-/etc/waga/backup.key}}"
  [[ -f "$key_file" ]] || return 1
  local raw
  raw="$(tr -d '\r\n' < "$key_file")"
  raw="${raw#BACKUP_PASS=}"
  raw="${raw#\"}"
  raw="${raw%\"}"
  raw="${raw#\'}"
  raw="${raw%\'}"
  [[ -n "$raw" ]] || return 1
  printf '%s' "$raw"
}

_waga_create_encrypted_backup_archive() {
  local out_dir="${1:-/var/backups/waga}"
  local key_file="${2:-${WAGA_BACKUP_KEY_FILE:-/etc/waga/backup.key}}"
  mkdir -p "$out_dir" 2>/dev/null || return 1
  chmod 700 "$out_dir" 2>/dev/null || true

  local pass
  pass="$(_waga_normalize_backup_key "$key_file")" || return 1

  local stage ts raw_tar enc_file
  stage="$(mktemp -d "${out_dir}/.stage.XXXXXX")" || return 1
  ts="$(date +%Y%m%d-%H%M%S)"
  raw_tar="${stage}/waga-backup-${ts}.tar.gz"
  enc_file="${out_dir}/waga-backup-${ts}.tar.gz.gcm"

  if [[ -f /etc/x-ui/x-ui.db ]]; then
    if ! python3 -c '
import sqlite3, sys
src = sqlite3.connect("/etc/x-ui/x-ui.db", timeout=15.0)
dst = sqlite3.connect(sys.argv[1])
try:
    src.backup(dst)
finally:
    dst.close()
    src.close()
' "${stage}/x-ui.db" 2>/dev/null; then
      rm -rf "$stage"
      echo "ERROR: SQLite Online Backup API завершился ошибкой — резервная копия отменена." >&2
      declare -F waga_tg_send >/dev/null 2>&1 && waga_tg_send "🚨 WAGA Backup: ошибка SQLite Online Backup API (x-ui.db), копия не создана." || true
      return 1
    fi
  fi

  [[ -d /etc/waga ]] && cp -a /etc/waga "${stage}/etc-waga"
  [[ -d /etc/waga-sub ]] && cp -a /etc/waga-sub "${stage}/etc-waga-sub"

  tar -czf "$raw_tar" -C "$stage" . || { rm -rf "$stage"; return 1; }
  WAGA_BACKUP_KEY_FILE="$key_file" waga_sec_tg_backup_safe "$raw_tar" "$enc_file" || { rm -rf "$stage"; return 1; }
  rm -rf "$stage"

  local keep_days="${BACKUP_RETENTION_DAYS:-14}"
  find "$out_dir" -maxdepth 1 -type f \( -name 'waga-backup-*.gcm' -o -name 'waga-backup-*.enc' \) -mtime "+${keep_days}" -delete 2>/dev/null || true
  printf '%s\n' "$enc_file"
}

_waga_tg_backup() {
  if [[ $# -gt 0 ]]; then
    echo "ERROR: Передача TG_BOT_TOKEN/TG_CHAT_ID через аргументы запрещена. Используйте /etc/waga/tg.env." >&2
    return 1
  fi
  _waga_create_encrypted_backup_archive /var/backups/waga "${WAGA_BACKUP_KEY_FILE:-/etc/waga/backup.key}" >/dev/null
}

waga_sec_tg_backup_safe() {
  local src_tar="$1"
  local out_enc="$2"
  [[ -f "$src_tar" ]] || return 1

  local pass
  pass=$(_waga_read_secret "backup_pass" "$WAGA_BACKUP_KEY_FILE" "BACKUP_PASS")
  if [[ -z "$pass" ]]; then
    echo "ERROR: Не задан ключ шифрования бекапа (/etc/waga/backup.key или LoadCredential=backup_pass)." >&2
    return 1
  fi

  local crypto_py="" p
  for p in /usr/local/share/waga/tools/backup_crypto.py "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." 2>/dev/null && pwd)/tools/backup_crypto.py"; do
    [[ -f "$p" ]] && { crypto_py="$p"; break; }
  done
  if [[ -z "$crypto_py" ]]; then
    echo "ERROR: Не найден tools/backup_crypto.py для AES-256-GCM шифрования." >&2
    return 1
  fi

  local tmp_key
  tmp_key=$(mktemp /tmp/waga_bkey.XXXXXX) || return 1
  chmod 600 "$tmp_key"
  printf '%s\n' "$pass" >"$tmp_key"

  umask 077
  if ! timeout 60 python3 "$crypto_py" encrypt -i "$src_tar" -o "$out_enc" -k "$tmp_key" 2>/dev/null \
    || ! python3 "$crypto_py" verify -i "$out_enc" -k "$tmp_key" 2>/dev/null; then
    rm -f "$tmp_key" "$out_enc"
    echo "ERROR: Ошибка шифрования AES-256-GCM резервной копии." >&2
    return 1
  fi
  rm -f "$tmp_key"
  chown root:root "$out_enc" 2>/dev/null || true
  chmod 600 "$out_enc"

  local host_tag ts
  host_tag=$(hostname -s 2>/dev/null || echo "waga-node")
  ts=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  waga_tg_send_document_safe "$out_enc" "🔐 WAGA AES-256-GCM Backup · ${host_tag} · ${ts}"
}

waga_tg_setup_menu() {
  echo "========================================================="
  echo "  Настройка Telegram-уведомлений и ключа бекапа WAGA"
  echo "========================================================="
  local cur_token cur_chat cur_pass
  cur_token=$(_waga_read_secret "tg_bot_token" "$WAGA_TG_ENV" "TG_BOT_TOKEN")
  cur_chat=$(_waga_read_secret "tg_chat_id" "$WAGA_TG_ENV" "TG_CHAT_ID")
  cur_pass=$(_waga_read_secret "backup_pass" "$WAGA_BACKUP_KEY_FILE" "BACKUP_PASS")

  echo "Текущий Chat ID: ${cur_chat:-не задан}"
  read -r -p "Введите Bot Token (Enter — оставить текущий): " inp_token
  read -r -p "Введите Chat ID (Enter — оставить текущий): " inp_chat
  read -r -s -p "Пароль шифрования TG-бекапов (Enter — оставить/сгенерировать): " inp_pass
  echo ""

  local final_token="${inp_token:-$cur_token}"
  local final_chat="${inp_chat:-$cur_chat}"
  local final_pass="${inp_pass:-$cur_pass}"
  if [[ -z "$final_pass" ]]; then
    final_pass=$(openssl rand -base64 32 | tr -d '\r\n')
    echo "✓ Сгенерирован новый 256-битный ключ шифрования в $WAGA_BACKUP_KEY_FILE"
  fi

  if [[ -z "$final_token" || -z "$final_chat" ]]; then
    echo "! Токен или Chat ID не заданы. Изменения не сохранены."
    return 1
  fi

  mkdir -p /etc/waga
  chmod 700 /etc/waga
  umask 077

  printf 'TG_BOT_TOKEN="%s"\nTG_CHAT_ID="%s"\n' "$final_token" "$final_chat" >"$WAGA_TG_ENV"
  chown root:root "$WAGA_TG_ENV" && chmod 600 "$WAGA_TG_ENV"

  printf 'BACKUP_PASS="%s"\n' "$final_pass" >"$WAGA_BACKUP_KEY_FILE"
  chown root:root "$WAGA_BACKUP_KEY_FILE" && chmod 600 "$WAGA_BACKUP_KEY_FILE"

  if [[ ! -f "$WAGA_BACKUP_CONF" ]]; then
    printf 'BACKUP_RETENTION_DAYS=14\nBACKUP_VERIFY_ON_CREATE=1\n' >"$WAGA_BACKUP_CONF"
    chown root:root "$WAGA_BACKUP_CONF" && chmod 640 "$WAGA_BACKUP_CONF"
  fi

  echo "✓ Секреты сохранены отдельно (600 root:root): $WAGA_TG_ENV и $WAGA_BACKUP_KEY_FILE."
  if waga_tg_send "✅ testing WAGA v${WAGA_VERSION:-1.5.6} (JSON ok:true)!"; then
    echo "✓ Тестовое сообщение подтверждено Telegram API."
  else
    echo "! Не удалось подтвердить доставку в Telegram. Проверьте токен и Chat ID."
  fi
}

# --- Bundled module: supply_chain.sh ---
#!/usr/bin/env bash
WAGA_RELEASE_LEGACY_PUBKEY="AAAAC3NzaC1lZDI1NTE5AAAAIIkTEyhu1783GyWx++i4Fh3/lppN4b7GtAOLEV3JdM1M"
# ==============================================================================
# WAGA Module: Supply Chain Security (OpenSSH Ed25519 + Anti-Downgrade) v1.6.0
# ==============================================================================

# Pinned OpenSSH Ed25519 public key(s) for verifying SHA256SUMS.sig
WAGA_PINNED_SIGNERS_DEFAULT='waga-release@3x-ui-waga ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIL6jsWEgFSMHuBif6GO/eYR1b5X3rdw7y5dPh3FQV2CV'

WAGA_MANDATORY_RELEASE_FILES=(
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
  # WAGA_KEY_ROTATION_TRANSITIONAL_V166: сначала проверяем переходный релиз текущим+старым ключом во временном файле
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

  local signer_id="${WAGA_SIG_ID:-${WAGA_SIGNER_IDENTITY:-waga-release@3x-ui-waga}}"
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

  if [[ -f "${stage_dir}/allowed_signers.next" || -f "${stage_dir}/allowed_signers.next.sig" ]]; then
    local cur_trust_tmp
    cur_trust_tmp=$(mktemp /tmp/waga_trust_cur.XXXXXX) || return 1
    waga_prepare_allowed_signers "$cur_trust_tmp"
    if ! waga_migrate_allowed_signers "$cur_trust_tmp" "${stage_dir}/allowed_signers.next" "${stage_dir}/allowed_signers.next.sig" "${WAGA_ALLOWED_SIGNERS_FILE:-/etc/waga/allowed_signers}"; then
      rm -f "$cur_trust_tmp"
      return 1
    fi
    rm -f "$cur_trust_tmp"
  fi

  return 0
}

waga_migrate_allowed_signers() {
  # Args: <current_signers_file> <next_signers_file> <next_sig_file> [target_signers_file]
  local cur_signers="$1"
  local next_signers="$2"
  local next_sig="$3"
  local target_signers="${4:-/etc/waga/allowed_signers}"
  local signer_id="${WAGA_SIG_ID:-${WAGA_SIGNER_IDENTITY:-waga-release@3x-ui-waga}}"

  [[ -s "$cur_signers" ]] || { echo "SECURITY ERROR: Отсутствует текущий доверенный файл ключей: ${cur_signers}" >&2; return 1; }
  [[ -s "$next_signers" && -s "$next_sig" ]] || { echo "SECURITY ERROR: Отсутствуют allowed_signers.next или подпись ротации." >&2; return 1; }
  command -v ssh-keygen >/dev/null 2>&1 || { echo "SECURITY ERROR: Требуется ssh-keygen (OpenSSH)." >&2; return 1; }

  if ! grep -Eq '^[[:space:]]*[^#[:space:]]+[[:space:]]+ssh-ed25519[[:space:]]+AAAA[A-Za-z0-9+/=]+' "$next_signers"; then
    echo "SECURITY ERROR: Некорректный формат нового файла ключей." >&2
    return 1
  fi

  if ! ssh-keygen -Y verify -f "$cur_signers" -I "$signer_id" -n "waga-key-rotation" -s "$next_sig" <"$next_signers" >/dev/null 2>&1; then
    echo "SECURITY ERROR: Миграция ключей отклонена — подпись не подтверждена действующим ключом!" >&2
    return 1
  fi

  local dst_dir tmp_s
  dst_dir="$(dirname "$target_signers")"
  mkdir -p "$dst_dir" 2>/dev/null || return 1
  tmp_s="$(mktemp "${target_signers}.tmp.XXXXXX")" || return 1
  tr -d '\r' <"$next_signers" >"$tmp_s"
  chmod 0644 "$tmp_s"
  chown root:root "$tmp_s" 2>/dev/null || true
  mv -f "$tmp_s" "$target_signers"
  return 0
}


# Поддержка нескольких публичных ключей Ed25519 для бесшовной плановой ротации
WAGA_PINNED_SIGNERS_LIST="${WAGA_PINNED_SIGNERS:-$WAGA_PINNED_SIGNERS_DEFAULT}"
_waga_sync_allowed_signers() {
  local signers_dst="${1:-/etc/waga/allowed_signers}"
  local sig_id="${WAGA_SIG_ID:-${WAGA_SIGNER_IDENTITY:-waga-release@3x-ui-waga}}"
  local dst_dir
  dst_dir="$(dirname "$signers_dst")"
  mkdir -p "$dst_dir" 2>/dev/null || true
  chmod 700 "$dst_dir" 2>/dev/null || true

  local cur_key="${WAGA_RELEASE_PUBKEY:-AAAAC3NzaC1lZDI1NTE5AAAAIL6jsWEgFSMHuBif6GO/eYR1b5X3rdw7y5dPh3FQV2CV}"
  local leg_key="${WAGA_RELEASE_LEGACY_PUBKEY:-AAAAC3NzaC1lZDI1NTE5AAAAIIkTEyhu1783GyWx++i4Fh3/lppN4b7GtAOLEV3JdM1M}"
  local tmp_s
  tmp_s="$(mktemp "${signers_dst}.tmp.XXXXXX")"

  printf '%s ssh-ed25519 %s
' "$sig_id" "$cur_key" > "$tmp_s"
  if [[ -n "$leg_key" && "$leg_key" != "$cur_key" ]]; then
    printf '%s ssh-ed25519 %s
' "$sig_id" "$leg_key" >> "$tmp_s"
  fi
  chmod 644 "$tmp_s"
  mv -f "$tmp_s" "$signers_dst"
}

# --- Bundled module: telegram_sentinel.sh ---
#!/usr/bin/env bash
# Module: Telegram Bot, Sentinel (L1-L4 + UDP), Alert Cooldown & Encrypted TG Backups

_waga_tg_env_path() {
  if [[ -n "${WAGA_TG_ENV_FILE:-}" ]]; then
    printf '%s\n' "$WAGA_TG_ENV_FILE"
  elif [[ -n "${WAGA_ENV_FILE:-}" ]]; then
    printf '%s\n' "$WAGA_ENV_FILE"
  else
    printf '%s\n' "/etc/waga/tg.env"
  fi
}

_waga_tg_load_vars() {
  local tg_file legacy_file val=""
  tg_file="$(_waga_tg_env_path)"
  : "${TG_BOT_TOKEN:=}"
  : "${TG_CHAT_ID:=}"
  : "${TELEGRAM_BOT_TOKEN:=}"
  : "${TELEGRAM_CHAT_ID:=}"

  if [[ -f "$tg_file" ]]; then
    if [[ -z "$TG_BOT_TOKEN" ]]; then
      val="$(_waga_env_get "$tg_file" "TG_BOT_TOKEN" 2>/dev/null || _waga_env_get "$tg_file" "TELEGRAM_BOT_TOKEN" 2>/dev/null || _waga_env_get "$tg_file" "WAGA_TG_TOKEN" 2>/dev/null || true)"
      [[ -n "$val" ]] && TG_BOT_TOKEN="$val"
    fi
    if [[ -z "$TG_CHAT_ID" ]]; then
      val="$(_waga_env_get "$tg_file" "TG_CHAT_ID" 2>/dev/null || _waga_env_get "$tg_file" "TELEGRAM_CHAT_ID" 2>/dev/null || _waga_env_get "$tg_file" "WAGA_TG_CHAT_ID" 2>/dev/null || true)"
      [[ -n "$val" ]] && TG_CHAT_ID="$val"
    fi
  fi

  # Миграция из legacy /etc/waga/waga.env или /etc/waga/config.env при первом чтении
  if [[ -z "$TG_BOT_TOKEN" || -z "$TG_CHAT_ID" ]]; then
    for legacy_file in /etc/waga/waga.env /etc/waga/config.env; do
      [[ -f "$legacy_file" && "$legacy_file" != "$tg_file" ]] || continue
      if [[ -z "$TG_BOT_TOKEN" ]]; then
        val="$(_waga_env_get "$legacy_file" "TG_BOT_TOKEN" 2>/dev/null || _waga_env_get "$legacy_file" "TELEGRAM_BOT_TOKEN" 2>/dev/null || true)"
        [[ -n "$val" ]] && TG_BOT_TOKEN="$val"
      fi
      if [[ -z "$TG_CHAT_ID" ]]; then
        val="$(_waga_env_get "$legacy_file" "TG_CHAT_ID" 2>/dev/null || _waga_env_get "$legacy_file" "TELEGRAM_CHAT_ID" 2>/dev/null || true)"
        [[ -n "$val" ]] && TG_CHAT_ID="$val"
      fi
    done
    if [[ -n "$TG_BOT_TOKEN" && -n "$TG_CHAT_ID" && ! -f "$tg_file" ]]; then
      _waga_tg_save_vars "$TG_BOT_TOKEN" "$TG_CHAT_ID" >/dev/null 2>&1 || true
    fi
  fi

  TELEGRAM_BOT_TOKEN="$TG_BOT_TOKEN"
  TELEGRAM_CHAT_ID="$TG_CHAT_ID"
  return 0
}

_waga_tg_save_vars() {
  local new_token="${1:-}"
  local new_chat="${2:-}"
  local tg_file
  tg_file="$(_waga_tg_env_path)"

  _waga_env_set "$tg_file" "TG_BOT_TOKEN" "$new_token"
  _waga_env_set "$tg_file" "TG_CHAT_ID" "$new_chat"
  _waga_env_set "$tg_file" "TELEGRAM_BOT_TOKEN" "$new_token"
  _waga_env_set "$tg_file" "TELEGRAM_CHAT_ID" "$new_chat"

  TG_BOT_TOKEN="$new_token"
  TG_CHAT_ID="$new_chat"
  TELEGRAM_BOT_TOKEN="$new_token"
  TELEGRAM_CHAT_ID="$new_chat"
  return 0
}

_waga_tg_mask_token() {
  local tok="${1:-}"
  local len=${#tok}
  if (( len <= 10 )); then
    printf '***'
  else
    printf '%s***%s' "${tok:0:6}" "${tok:len-4:4}"
  fi
}

_waga_tg_send_raw() {
  local text="${1:-}"
  _waga_tg_load_vars
  if [[ -z "${TG_BOT_TOKEN:-}" || -z "${TG_CHAT_ID:-}" ]]; then
    return 1
  fi
  command -v curl >/dev/null 2>&1 || return 1

  local resp
  resp="$(curl -sS --max-time 15 --config - \
    --data-urlencode "chat_id=${TG_CHAT_ID}" \
    --data-urlencode "text=${text}" <<EOF 2>&1 || true
url = "https://api.telegram.org/bot${TG_BOT_TOKEN}/sendMessage"
request = "POST"
EOF
)"
  [[ "$resp" == *'"ok":true'* ]]
}

_waga_tg_send_test() {
  _waga_tg_load_vars
  if [[ -z "${TG_BOT_TOKEN:-}" || -z "${TG_CHAT_ID:-}" ]]; then
    printf '\n[!] Сначала укажите Bot Token и Chat ID (пункт 1).\n'
    return 1
  fi
  if ! command -v curl >/dev/null 2>&1; then
    printf '\n[!] Утилита curl не установлена.\n'
    return 1
  fi

  local host_label msg resp
  host_label="$(hostname 2>/dev/null || printf 'VPS')"
  msg="WAGA Sentinel (${host_label}): тестовое уведомление успешно доставлено (конфиг: $(_waga_tg_env_path))."

  resp="$(curl -sS --max-time 15 --config - \
    --data-urlencode "chat_id=${TG_CHAT_ID}" \
    --data-urlencode "text=${msg}" <<EOF 2>&1 || true
url = "https://api.telegram.org/bot${TG_BOT_TOKEN}/sendMessage"
request = "POST"
EOF
)"
  if [[ "$resp" == *'"ok":true'* ]]; then
    printf '\n[+] Тестовое сообщение успешно отправлено в Telegram (Chat ID: %s).\n' "$TG_CHAT_ID"
    return 0
  else
    printf '\n[!] Ошибка отправки в Telegram: %s\n' "$resp"
    return 1
  fi
}

# Антифлуд и дедупликация уведомлений Sentinel (Cooldown + Recovery summary)
_waga_tg_notify_unit() {
  local unit="${1:-unknown}"
  local state="${2:-DOWN}"
  local details="${3:-}"
  local state_dir="${WAGA_ALERT_STATE_DIR:-/run/waga/alert_state}"
  local cooldown="${WAGA_ALERT_COOLDOWN_SEC:-900}"
  local safe_unit state_file now prev_ts="" prev_state="" host_label

  mkdir -p "$state_dir" 2>/dev/null || {
    state_dir="/tmp/waga-alert-state"
    mkdir -p "$state_dir" 2>/dev/null || true
  }
  safe_unit="${unit//[^A-Za-z0-9_.-]/_}"
  state_file="${state_dir}/${safe_unit}.state"
  now="$(date +%s)"
  host_label="$(hostname 2>/dev/null || printf 'VPS')"

  if [[ -f "$state_file" ]]; then
    IFS='|' read -r prev_ts prev_state < "$state_file" || true
  fi

  if [[ "$state" == "OK" || "$state" == "RECOVERED" ]]; then
    if [[ "$prev_state" == "DOWN" ]]; then
      rm -f "$state_file" 2>/dev/null || true
      _waga_tg_send_raw "WAGA Sentinel (${host_label}): восстановлен сервис/узел ${unit}. ${details}" || true
    fi
    return 0
  fi

  if [[ "$prev_state" == "DOWN" && "$prev_ts" =~ ^[0-9]+$ ]]; then
    if (( now - prev_ts < cooldown )); then
      return 0
    fi
  fi

  printf '%s|DOWN\n' "$now" > "$state_file"
  _waga_tg_send_raw "WAGA Sentinel (${host_label}) [ALERT]: сбой ${unit}. ${details}" || true
  return 0
}

# Функциональная проверка TCP и UDP (WireGuard/AWG Type-1 Handshake / QUIC Initial)
_waga_sentinel_probe_endpoint() {
  local host="${1:-}"
  local port="${2:-}"
  local proto="${3:-tcp}"
  local timeout_sec="${4:-4}"
  [[ -n "$host" && "$port" =~ ^[0-9]+$ ]] || return 1

  if [[ "${proto,,}" == "udp" ]]; then
    python3 - "$host" "$port" "$timeout_sec" <<'PY'
import os, socket, struct, sys

host = sys.argv[1]
port = int(sys.argv[2])
timeout = float(sys.argv[3])

# WireGuard / AmneziaWG Type-1 Handshake Initiation (148 bytes) or QUIC Initial packet
if port == 443:
    # QUIC v1 Initial long header packet (1200 bytes)
    payload = b"\xc0\x00\x00\x00\x01\x08" + os.urandom(8) + b"\x00\x00\x01\x00" + os.urandom(1180)
else:
    # WireGuard / AWG Type 1 initiation (type=1, reserved=0, sender_index, random ephemeral + encrypted payload)
    payload = struct.pack("<II", 1, int.from_bytes(os.urandom(4), "little")) + os.urandom(140)

family = socket.AF_INET6 if ":" in host else socket.AF_INET
sock = socket.socket(family, socket.SOCK_DGRAM)
sock.settimeout(timeout)
try:
    sock.connect((host, port))
    sock.send(payload)
    try:
        data = sock.recv(2048)
        # Valid response received (e.g., WG Type 2 response or QUIC Version Negotiation/Initial)
        sys.exit(0 if len(data) > 0 else 1)
    except socket.timeout:
        # Silent drop is normal for silent-drop WireGuard/AWG servers when port is open (no ICMP Port Unreachable)
        sys.exit(0)
except ConnectionRefusedError:
    # ICMP Port Unreachable received -> UDP service is definitely closed/down
    sys.exit(1)
except OSError:
    sys.exit(1)
finally:
    sock.close()
PY
    return $?
  else
    if declare -F _waga_sentinel_tcp_connect >/dev/null 2>&1; then
      _waga_sentinel_tcp_connect "$host" "$port" "$timeout_sec"
      return $?
    fi
    python3 -c 'import socket,sys; s=socket.create_connection((sys.argv[1], int(sys.argv[2])), float(sys.argv[3])); s.close()' "$host" "$port" "$timeout_sec" >/dev/null 2>&1
    return $?
  fi
}

_waga_sentinel_is_active() {
  if command -v systemctl >/dev/null 2>&1; then
    if systemctl is-active --quiet waga-sentinel.timer 2>/dev/null || systemctl is-active --quiet waga-sentinel.service 2>/dev/null; then
      return 0
    fi
  fi
  if [[ -f /etc/cron.d/waga-sentinel ]] || (crontab -l 2>/dev/null | grep -q 'waga.*sentinel'); then
    return 0
  fi
  return 1
}

_waga_sentinel_status_text() {
  if command -v systemctl >/dev/null 2>&1; then
    if systemctl is-active --quiet waga-sentinel.timer 2>/dev/null || systemctl is-active --quiet waga-sentinel.service 2>/dev/null; then
      printf 'активен (systemd)'
      return 0
    fi
  fi
  if [[ -f /etc/cron.d/waga-sentinel ]] || (crontab -l 2>/dev/null | grep -q 'waga.*sentinel'); then
    printf 'активен (cron)'
    return 0
  fi
  printf 'остановлен'
}

_waga_sentinel_toggle() {
  local action="${1:-enable}"
  if [[ "$action" == "enable" ]]; then
    if declare -F _waga_sentinel_install >/dev/null 2>&1; then
      _waga_sentinel_install || true
    elif declare -F waga_sentinel_setup >/dev/null 2>&1; then
      waga_sentinel_setup || true
    elif command -v systemctl >/dev/null 2>&1 && [[ -f /etc/systemd/system/waga-sentinel.timer || -f /usr/lib/systemd/system/waga-sentinel.timer ]]; then
      systemctl daemon-reload 2>/dev/null || true
      systemctl enable --now waga-sentinel.timer 2>/dev/null || systemctl enable --now waga-sentinel.service 2>/dev/null || true
    elif [[ -x /usr/local/bin/waga ]]; then
      cat > /etc/cron.d/waga-sentinel <<'EOF'
SHELL=/bin/bash
PATH=/usr/local/sbin:/usr/local/bin:/sbin:/bin:/usr/sbin:/usr/bin
*/2 * * * * root /usr/local/bin/waga --sentinel >/var/log/waga-sentinel.log 2>&1
EOF
      chmod 644 /etc/cron.d/waga-sentinel
    fi

    if _waga_sentinel_is_active; then
      printf '\n[+] Sentinel включён и активен (%s).\n' "$(_waga_sentinel_status_text)"
      return 0
    else
      printf '\n[!] Не удалось запустить Sentinel (проверьте systemd или наличие /usr/local/bin/waga).\n'
      return 1
    fi
  else
    if command -v systemctl >/dev/null 2>&1; then
      systemctl disable --now waga-sentinel.timer 2>/dev/null || true
      systemctl disable --now waga-sentinel.service 2>/dev/null || true
    fi
    rm -f /etc/cron.d/waga-sentinel 2>/dev/null || true
    if _waga_sentinel_is_active; then
      printf '\n[!] Не удалось полностью остановить Sentinel.\n'
      return 1
    fi
    printf '\n[+] Sentinel отключён.\n'
    return 0
  fi
}

_waga_sentinel_run_now() {
  printf '\n[*] Запуск проверки Sentinel...\n'
  if declare -F waga_sentinel_run >/dev/null 2>&1; then
    waga_sentinel_run
  elif declare -F _waga_sentinel_run >/dev/null 2>&1; then
    _waga_sentinel_run
  elif declare -F waga_sentinel_check >/dev/null 2>&1; then
    waga_sentinel_check
  elif [[ -x /usr/local/bin/waga ]]; then
    /usr/local/bin/waga --sentinel
  else
    printf '[!] Обработчик Sentinel не найден.\n'
    return 1
  fi
}

_waga_bot_status_text() {
  if command -v systemctl >/dev/null 2>&1 && systemctl is-active --quiet waga-bot.service 2>/dev/null; then
    printf 'активен (systemd)'
  else
    printf 'остановлен'
  fi
}

_waga_bot_toggle() {
  local action="${1:-enable}"
  if ! command -v systemctl >/dev/null 2>&1; then
    printf '\n[!] systemd недоступен.\n'
    return 1
  fi
  if [[ "$action" == "enable" ]]; then
    _waga_tg_load_vars
    if [[ -z "${TG_BOT_TOKEN:-}" || -z "${TG_CHAT_ID:-}" ]]; then
      printf '\n[!] Сначала настройте Bot Token и Chat ID (пункт 1).\n'
      return 1
    fi
    if ! id -u waga-bot >/dev/null 2>&1; then
      useradd --system --no-create-home --shell /usr/sbin/nologin waga-bot 2>/dev/null || true
    fi
    install -d -m 0755 /usr/local/libexec
    cat > /usr/local/libexec/waga-bot-helper <<'HELPER'
#!/usr/bin/env bash
set -euo pipefail
case "${1:-}" in
  restart-xui) exec /bin/systemctl restart x-ui ;;
  restart-waga-sub) exec /bin/systemctl restart waga-sub ;;
  tg-backup) exec /usr/local/bin/waga --tg-backup ;;
  *) echo "Forbidden action" >&2; exit 2 ;;
esac
HELPER
    chown root:root /usr/local/libexec/waga-bot-helper
    chmod 0755 /usr/local/libexec/waga-bot-helper
    if [[ -d /etc/sudoers.d ]]; then
      printf 'waga-bot ALL=(root) NOPASSWD: /usr/local/libexec/waga-bot-helper *\n' > /etc/sudoers.d/waga-bot
      chmod 0440 /etc/sudoers.d/waga-bot
    fi
    if id -u waga-bot >/dev/null 2>&1; then
      chown root:waga-bot /etc/waga /etc/waga/tg.env /var/lib/waga 2>/dev/null || true
      chmod 0750 /etc/waga /var/lib/waga 2>/dev/null || true
      chmod 0640 /etc/waga/tg.env 2>/dev/null || true
    fi
    cat > /etc/systemd/system/waga-bot.service <<'EOF'
[Unit]
Description=WAGA Two-Way Telegram Command Bot
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=waga-bot
Group=waga-bot
ExecStart=/usr/bin/python3 /usr/local/share/waga/tools/waga_bot.py
Restart=always
RestartSec=5
ProtectSystem=strict
ProtectHome=yes
PrivateTmp=yes
CapabilityBoundingSet=CAP_SETUID CAP_SETGID CAP_AUDIT_WRITE
ReadWritePaths=/var/lib/waga /tmp

[Install]
WantedBy=multi-user.target
EOF
    systemctl daemon-reload
    systemctl enable --now waga-bot.service
    if systemctl is-active --quiet waga-bot.service; then
      printf '\n[+] Демон команд Telegram (waga-bot) запущен.\n'
      return 0
    fi
    printf '\n[!] Ошибка запуска waga-bot.service.\n'
    return 1
  else
    systemctl disable --now waga-bot.service 2>/dev/null || true
    printf '\n[+] Демон команд Telegram (waga-bot) остановлен.\n'
    return 0
  fi
}

_waga_run_tg_encrypted_backup() {
  if ! declare -F _waga_tg_backup >/dev/null 2>&1 && [[ -f /usr/local/share/waga/scripts/modules/notify.sh ]]; then
    # shellcheck source=/dev/null
    source /usr/local/share/waga/scripts/modules/notify.sh
  fi
  _waga_tg_backup "$@"
}

_waga_tg_backup_timer_toggle() {
  if ! command -v systemctl >/dev/null 2>&1; then
    printf '\n[!] systemd недоступен.\n'
    return 1
  fi
  if systemctl is-active --quiet waga-tg-backup.timer 2>/dev/null; then
    systemctl disable --now waga-tg-backup.timer 2>/dev/null || true
    printf '\n[+] Ежедневный автобэкап в Telegram отключён.\n'
    return 0
  fi

  cat > /etc/systemd/system/waga-tg-backup.service <<'EOF'
[Unit]
Description=WAGA Daily Encrypted Backup to Telegram
After=network-online.target

[Service]
Type=oneshot
ExecStart=/usr/local/bin/waga --tg-backup
EOF

  cat > /etc/systemd/system/waga-tg-backup.timer <<'EOF'
[Unit]
Description=Run WAGA Encrypted Telegram Backup Daily

[Timer]
OnCalendar=*-*-* 04:15:00
RandomizedDelaySec=900
Persistent=true

[Install]
WantedBy=timers.target
EOF

  systemctl daemon-reload
  systemctl enable --now waga-tg-backup.timer
  if systemctl is-active --quiet waga-tg-backup.timer; then
    printf '\n[+] Ежедневный зашифрованный бэкап в Telegram включён (04:15).\n'
    return 0
  fi
  printf '\n[!] Не удалось включить таймер waga-tg-backup.timer.\n'
  return 1
}

_waga_menu_telegram_sentinel() {
  local choice="" tok_in="" chat_in="" confirm_del=""
  while true; do
    _waga_tg_load_vars
    local tg_state sent_state bot_state bkp_state env_path
    env_path="$(_waga_tg_env_path)"
    sent_state="$(_waga_sentinel_status_text)"
    bot_state="$(_waga_bot_status_text)"
    if command -v systemctl >/dev/null 2>&1 && systemctl is-active --quiet waga-tg-backup.timer 2>/dev/null; then
      bkp_state="включён (ежедневно 04:15)"
    else
      bkp_state="отключён"
    fi
    if [[ -n "${TG_BOT_TOKEN:-}" && -n "${TG_CHAT_ID:-}" ]]; then
      tg_state="настроен ($(_waga_tg_mask_token "$TG_BOT_TOKEN"), Chat ID: ${TG_CHAT_ID})"
    else
      tg_state="не настроен"
    fi

    printf '\n============================================================\n'
    printf '  Telegram-бот и Sentinel (автовосстановление 4 уровней)\n'
    printf '============================================================\n'
    printf '  Telegram   : %s\n' "$tg_state"
    printf '  Sentinel   : %s\n' "$sent_state"
    printf '  Бот команд : %s\n' "$bot_state"
    printf '  Автобэкап  : %s\n' "$bkp_state"
    printf '  Конфиг     : %s\n' "$env_path"
    printf -- '------------------------------------------------------------\n'
    printf '  1. Настроить Telegram-бота (Bot Token и Chat ID)\n'
    printf '  2. Отправить тестовое уведомление в Telegram\n'
    printf '  3. Включить / перезапустить Sentinel\n'
    printf '  4. Отключить Sentinel\n'
    printf '  5. Запустить диагностику Sentinel сейчас\n'
    printf '  6. Включить / отключить двустороннего бота команд (/status, /backup)\n'
    printf '  7. Отправить зашифрованный бэкап в Telegram сейчас\n'
    printf '  8. Включить / отключить ежедневный автобэкап в Telegram\n'
    printf '  9. Сбросить настройки Telegram\n'
    printf '  0. Назад\n'
    printf -- '------------------------------------------------------------\n'
    read -r -p 'Выбор [0-9]: ' choice || return 0

    case "$choice" in
      1)
        read -r -p 'Введите Bot Token (от @BotFather): ' tok_in || continue
        tok_in="${tok_in//[[:space:]]/}"
        if [[ ! "$tok_in" =~ ^[0-9]{6,15}:[A-Za-z0-9_-]{25,64}$ ]]; then
          printf '[!] Неверный формат Bot Token (ожидается вид 123456789:AA...).\n'
          continue
        fi
        read -r -p 'Введите Chat ID (число или -100... для группы/канала): ' chat_in || continue
        chat_in="${chat_in//[[:space:]]/}"
        if [[ ! "$chat_in" =~ ^-?[0-9]{5,20}$ ]]; then
          printf '[!] Неверный формат Chat ID (ожидается целое число).\n'
          continue
        fi
        _waga_tg_save_vars "$tok_in" "$chat_in"
        printf '[+] Настройки Telegram сохранены в %s (права 600).\n' "$env_path"
        ;;
      2)
        _waga_tg_send_test || true
        ;;
      3)
        _waga_sentinel_toggle enable || true
        ;;
      4)
        _waga_sentinel_toggle disable || true
        ;;
      5)
        _waga_sentinel_run_now || true
        ;;
      6)
        if [[ "$bot_state" == активен* ]]; then
          _waga_bot_toggle disable || true
        else
          _waga_bot_toggle enable || true
        fi
        ;;
      7)
        _waga_run_tg_encrypted_backup || true
        ;;
      8)
        _waga_tg_backup_timer_toggle || true
        ;;
      9)
        read -r -p 'Удалить сохранённый Bot Token и Chat ID? [y/N]: ' confirm_del || continue
        if [[ "$confirm_del" =~ ^[yYdDдД]$ ]]; then
          _waga_tg_save_vars "" ""
          printf '[+] Настройки Telegram очищены.\n'
        fi
        ;;
      0|"")
        return 0
        ;;
      *)
        printf '[!] Неизвестный пункт: %s\n' "$choice"
        ;;
    esac
  done
}
# WAGA_SENTINEL_MODES_V166: явное разделение режимов monitor | automatic | disabled
_waga_sentinel_mode_get() {
  local tg_file mode=""
  tg_file="$(_waga_tg_env_path)"
  if [[ -f "$tg_file" ]]; then
    mode="$(_waga_env_get "$tg_file" "WAGA_SENTINEL_MODE" 2>/dev/null || true)"
  fi
  case "$mode" in
    monitor|automatic|disabled) printf '%s\n' "$mode" ;;
    *)
      if _waga_sentinel_is_active; then
        printf 'monitor\n'
      else
        printf 'disabled\n'
      fi
      ;;
  esac
}

_waga_sentinel_mode_set() {
  local new_mode="${1:-monitor}"
  local tg_file
  tg_file="$(_waga_tg_env_path)"
  case "$new_mode" in
    monitor|automatic|disabled)
      _waga_env_set "$tg_file" "WAGA_SENTINEL_MODE" "$new_mode"
      ;;
    *) return 1 ;;
  esac
}

_waga_sentinel_cli_dispatch() {
  local action="${1:-auto}"
  local mode="${WAGA_SENTINEL_MODE:-}"
  if [[ -z "$mode" ]] && declare -F _waga_sentinel_mode_get >/dev/null 2>&1; then
    mode="$(_waga_sentinel_mode_get)"
  fi
  : "${mode:=notify}"
  case "$action" in
    check)
      WAGA_SENTINEL_ACTION="check" waga_sentinel_run check
      return $?
      ;;
    heal)
      local state_dir="/run/waga/sentinel"
      mkdir -p "$state_dir" 2>/dev/null || state_dir="/tmp/waga-sentinel"
      mkdir -p "$state_dir" 2>/dev/null || true
      local fail_file="${state_dir}/fail_count"
      local heal_log="${state_dir}/heal_timestamps"
      local count=0 rc=0
      [[ -f "$fail_file" ]] && count="$(tr -dc '0-9' < "$fail_file")"
      : "${count:=0}"

      WAGA_SENTINEL_ACTION="check" waga_sentinel_run check || rc=$?
      if (( rc == 0 )); then
        rm -f "$fail_file"
        return 0
      elif (( rc == 75 )); then
        return 75
      fi

      count=$((count + 1))
      printf '%s
' "$count" > "$fail_file"
      local threshold="${WAGA_SENTINEL_FAIL_THRESHOLD:-2}"
      if (( count < threshold )); then
        return "$rc"
      fi

      local now_ts max_per_hour recent_count
      now_ts="$(date +%s)"
      max_per_hour="${WAGA_SENTINEL_MAX_HEALS_PER_HOUR:-3}"
      touch "$heal_log" 2>/dev/null || true
      awk -v cutoff="$((now_ts - 3600))" '$1 >= cutoff' "$heal_log" > "${heal_log}.tmp" 2>/dev/null && mv -f "${heal_log}.tmp" "$heal_log"
      recent_count="$(wc -l < "$heal_log" 2>/dev/null | tr -dc '0-9')"
      : "${recent_count:=0}"
      if (( recent_count >= max_per_hour )); then
        return "$rc"
      fi

      printf '%s
' "$now_ts" >> "$heal_log"
      rm -f "$fail_file"
      WAGA_SENTINEL_ACTION="heal" waga_sentinel_run heal
      return $?
      ;;
    auto|"")
      case "$mode" in
        disabled) return 0 ;;
        automatic) _waga_sentinel_cli_dispatch heal ;;
        monitor|notify|*) WAGA_SENTINEL_ACTION="check" waga_sentinel_run check ;;
      esac
      return $?
      ;;
    *)
      echo "Unknown sentinel action: $action" >&2
      return 2
      ;;
  esac
}

# <<< WAGA_BUNDLED_MODULES_END <<<

# >>> WAGA_MAIN_ENTRYPOINT_START >>>

_waga_cli_verify() {
  local manifest_dir="${1:-/etc/waga}"
  local ok=0
  printf '[*] Проверка целостности установки WAGA...\n'

  if [[ -x /usr/local/bin/waga ]]; then
    if [[ "$(head -n 1 /usr/local/bin/waga)" != "#!/usr/bin/env bash" ]]; then
      printf '[!] Ошибка shebang в /usr/local/bin/waga\n'
      ok=1
    elif ! bash -n /usr/local/bin/waga; then
      printf '[!] Синтаксическая ошибка в /usr/local/bin/waga\n'
      ok=1
    else
      printf '[OK] /usr/local/bin/waga (shebang + syntax)\n'
    fi
  fi

  local py_target=""
  for cand in /usr/local/bin/waga-sub /usr/local/lib/waga-sub/waga_sub.py; do
    [[ -f "$cand" ]] && py_target="$cand" && break
  done
  if [[ -n "$py_target" ]]; then
    if python3 -m py_compile "$py_target" 2>/dev/null; then
      printf '[OK] %s (py_compile)\n' "$py_target"
    else
      printf '[!] Ошибка компиляции %s\n' "$py_target"
      ok=1
    fi
  fi

  if [[ -f "${manifest_dir}/SHA256SUMS" && -f "${manifest_dir}/SHA256SUMS.sig" ]]; then
    if declare -F _waga_sync_allowed_signers >/dev/null 2>&1; then
      _waga_sync_allowed_signers /etc/waga/allowed_signers 2>/dev/null || true
    fi
    if ssh-keygen -Y verify -f /etc/waga/allowed_signers -I "${WAGA_SIG_ID:-${WAGA_SIGNER_IDENTITY:-waga-release@3x-ui-waga}}" -n waga-release -s "${manifest_dir}/SHA256SUMS.sig" < "${manifest_dir}/SHA256SUMS" >/dev/null 2>&1; then
      printf '[OK] Подпись SHA256SUMS.sig подтверждена\n'
    else
      printf '[!] Подпись SHA256SUMS.sig не прошла проверку!\n'
      ok=1
    fi
  fi

  return "$ok"
}

main() {
  if [[ "${1:-}" == "--source-only" ]]; then
    return 0
  fi

  local cmd_key="${1:-} ${2:-}"
  cmd_key=${cmd_key,,}
  cmd_key=${cmd_key/users /user }

  case "$cmd_key" in
    " ") if [[ -t 0 && -t 1 ]]; then menu_main; else usage; fi ;;
    "doctor "*) shift; waga_doctor "$@" ;;
    "qr "*) shift; waga_show_sub_qr "$@" ;;
    "status "*) shift; waga_status "$@" ;;
    "completion "*) shift; waga_completion "$@" ;;
    "user add")
      shift 2
      if [[ $# -eq 0 ]] && declare -F waga_user_add_wizard >/dev/null 2>&1; then
        waga_user_add_wizard
      else
        cmd_add "$@"
      fi
      update_hint
      ;;
    "user list") cmd_list; update_hint ;;
    "user link") shift 2; cmd_link "$@" ;;
    "links "*) shift; cmd_links "$@" ;;
    "user limit") shift 2; cmd_limit "$@" ;;
    "user off") cmd_toggle "${3:-}" false ;;
    "user on") cmd_toggle "${3:-}" true ;;
    "user del") shift 2; cmd_del "$@" ;;
    "user import") shift 2; cmd_import "$@" ;;
    "user enforce") shift 2; cmd_enforce "$@" ;;
    "user vision") shift 2; cmd_vision "$@" ;;
    "net ") shift; cmd_net; update_hint ;;
    "net xhttp-preset") shift 2; net_xhttp_preset "$@" ;;
    "gemini "*) shift; net_gemini "$@" ;;
    "net "*) shift; cmd_net "$@" ;;
    "sni rotate") shift 2; sni_rotate "$@" ;;
    "sni "*) [[ -z ${2:-} ]] || die "Команда: waga net site"; sni_show ;;
    "port set") shift 2; port_set "$@" ;;
    "port "*) [[ -z ${2:-} ]] || die "Команда: waga net port имя порт"; net_show ;;
    "reality add") shift 2; reality_add "$@" ;;
    "panel update") shift 2; panel_update "$@" ;;
    "__limit-timer on") limit_timer_on ;;
    "__xver "*)
      [[ ${2:-} =~ ^[01]$ ]] || exit 1
      while read -r _id; do
        inbound_patch "$_id" '.streamSettings |= ((if type == "string" then fromjson else . end) | .realitySettings.xver = $x)' --argjson x "$2" || true
      done < <(sni_targets | awk -F'\t' '$2 == "self" {print $1}') ;;
    "__links "*) links_block "${2:-}" "${3:-}" ;;
    "__subextra "*)
      limit_timer_enabled || limit_timer_on >/dev/null 2>&1 || true
      (mt_sync) >/dev/null 2>&1 || true
      (grace_cleanup) >/dev/null 2>&1 || true
      sub_extra_sync ;;
    "__mtproto "*) mt_sync "${2:-}" ;;
    "__applinks "*) app_links "${2:-}" ;;
    "update "*)
      shift
      if [[ " $* " != *" --check "* && " $* " != *" --dry-run "* ]] && declare -F waga_create_update_checkpoint >/dev/null 2>&1; then
        local _ckpt=""
        # WAGA_UPDATE_TRAP_V166: гарантированный rollback даже при вызове die() внутри cmd_update
        _ckpt="$(waga_create_update_checkpoint "update")" || die "Не удалось создать валидный checkpoint перед обновлением"
        trap '_rc=$?; if (( _rc != 0 )) && [[ -n "${_ckpt:-}" ]] && declare -F waga_verify_or_rollback >/dev/null 2>&1; then waga_verify_or_rollback "$_ckpt" || true; fi' EXIT
        cmd_update "$@"
        waga_verify_or_rollback "$_ckpt"
        trap - EXIT
        if declare -F _waga_sync_allowed_signers >/dev/null 2>&1; then
          _waga_sync_allowed_signers /etc/waga/allowed_signers 2>/dev/null || true
        fi
      else
        cmd_update "$@"
      fi
      ;;
    "--sentinel "*|"sentinel "*)
      _waga_sentinel_cli_dispatch "${2:-auto}"
      return $?
      ;;
    "--bot "*|"bot "*)
      exec python3 /usr/local/share/waga/tools/waga_bot.py
      ;;
    "--tg-backup "*|"tg-backup "*)
      _waga_run_tg_encrypted_backup
      return $?
      ;;
    "--verify "*|"verify "*)
      _waga_cli_verify "${2:-/etc/waga}"
      return $?
      ;;
    "backup "*) cmd_backup ;;
    "uninstall"*) shift; cmd_uninstall "$@" ;;
    "sec tg-backup") shift 2; sec_tg_backup "$@" ;;
    "sec cascade-watch") shift 2; sec_cascade_watch "$@" ;;
    "sec ") shift; cmd_sec ;;
    "sec "*) shift; cmd_sec "$@" ;;
    "speed"*) cmd_speedtest ;;
    "res"*) cmd_resources ;;
    "online"*) cmd_online ;;
    "check "*) shift; cmd_check "$@" ;;
    "fix sni") shift 2; waga_fix_broken_reality_sni "$@" ;;
    "fix ")
      shift
      if declare -F waga_fix_safe >/dev/null 2>&1; then
        waga_fix_safe
      else
        cmd_fix
      fi
      ;;
    "fix "*) shift; cmd_fix "$@" ;;
    "version "*|"--version "*|"-v "*) cmd_version ;;
    *) usage; update_hint ;;
  esac
}

if [[ "${1:-}" == "--source-only" ]]; then
  return 0 2>/dev/null || exit 0
fi

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  main "$@"
fi
# <<< WAGA_MAIN_ENTRYPOINT_END <<<
