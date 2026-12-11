#!/usr/bin/env bash
# Подпись релиза 3X-UI WAGA. Запускает только автор, на своём компьютере, перед тегом:
#
#   tools/release.sh [~/.ssh/3xui_waga_release]
#
# Проверяет, что версии сходятся и установщик 3X-UI не подменили, пишет SHA256SUMS,
# подписывает его закрытым ключом (ssh-keygen спросит пароль ключа) и сразу проверяет
# подпись открытым ключом, записанным в waga. Сервер 3X-UI WAGA ставит обновление, только
# если эта проверка у него тоже сошлась. Закрытый ключ никуда не отправляется.

set -euo pipefail
cd "$(dirname "$0")/.."

die() { printf '✗  %s\n' "$*" >&2; exit 1; }
ok()  { printf '✓  %s\n' "$*"; }
sha() { if command -v sha256sum >/dev/null; then sha256sum "$@"; else shasum -a 256 "$@"; fi; }
# Скачивание с GitHub: сеть бывает нестабильной, поэтому несколько попыток, а при неудаче – понятное сообщение
# (раньше скрипт молча останавливался на случайном месте).
get() { curl -fsSL --retry 5 --retry-all-errors --retry-delay 3 "$1" || { echo "✗  Не скачалось с GitHub: $1 (сеть нестабильна: повторите запуск или включите VPN)" >&2; return 1; }; }

key=${1:-$HOME/.ssh/3xui_waga_release}
[[ -f $key ]] || die "Нет закрытого ключа $key. Создать: ssh-keygen -t ed25519 -C \"3X-UI WAGA releases\" -f $key"
NS="3x-ui-waga-release"
ID="releases@3x-ui-waga"
FILES=(scripts/3x-ui.sh scripts/hysteria2.sh scripts/waga.sh scripts/waga-sub.py VERSION)

v=$(tr -d '[:space:]' <VERSION)
[[ $v =~ ^[0-9]+(\.[0-9]+)+$ ]] || die "VERSION: $v"
for f in scripts/3x-ui.sh scripts/hysteria2.sh scripts/waga.sh; do
  grep -qx "WAGA_VERSION=\"$v\"" "$f" || die "$f: WAGA_VERSION не $v"
done
# Точно эта версия: «## v1.2» не должна находить «## v1.2.1», а точка – не любой символ.
grep -qE "^## v${v//./\\.}([: ]|$)" CHANGELOG.md || die "В CHANGELOG.md нет раздела ## v$v"
ok "Версия $v во всех скриптах и в CHANGELOG"
# Команда установки в README и в инструкции закреплена за тегом: при выпуске тег должен быть этой версии.
for f in README.md manuals/3x-ui.md; do
  grep -q "3X-UI_WAGA/v${v}/scripts/3x-ui.sh" "$f" || die "$f: команда установки не закреплена за тегом v$v"
done
ok "Команда установки в README закреплена за тегом v$v"

[[ -z $(git status --porcelain -- "${FILES[@]}" CHANGELOG.md) ]] || die "Есть незакоммиченные изменения в файлах релиза – сначала коммит."

# Установщик 3X-UI: хеш в скрипте должен совпадать с тем, что сейчас лежит на GitHub.
xv=$(sed -n 's/^XUI_VERSION="\(.*\)"/\1/p' scripts/3x-ui.sh)
xs=$(sed -n 's/^XUI_INSTALL_SHA256="\(.*\)"/\1/p' scripts/3x-ui.sh)
got=$(get "https://raw.githubusercontent.com/MHSanaei/3x-ui/$xv/install.sh" | sha | awk '{print $1}')
[[ $got == "$xs" ]] || die "Установщик 3X-UI $xv изменился: $got вместо $xs. Проверьте, что поменялось, прежде чем выпускать."
ok "Установщик 3X-UI $xv совпадает с закреплённым SHA256"

# Суммы архивов ядра Xray в скрипте должны совпадать с официальными (.dgst релиза Xray-core).
xc=$(sed -n 's/^XRAY_CORE="\(.*\)"/\1/p' scripts/3x-ui.sh)
for a in 64 arm64-v8a; do
  pin=$(sed -n "s/^  \[$a\]=\([0-9a-f]\{64\}\)\$/\1/p" scripts/3x-ui.sh)
  off=$(get "https://github.com/XTLS/Xray-core/releases/download/$xc/Xray-linux-$a.zip.dgst" | awk '/^SHA2-256=/ {print $2}')
  [[ -n $pin && $pin == "$off" ]] || die "Сумма ядра Xray $xc ($a) в 3x-ui.sh не совпадает с официальной: «$pin» вместо «$off»."
done
ok "Суммы архивов ядра Xray $xc совпадают с официальными"

# Проверенная панель и ядро в waga.sh (waga panel update, waga check): те же версии, что в установщике,
# а суммы архива панели и скрипта меню x-ui – официальные.
kp=$(sed -n 's/^XUI_PIN="\(.*\)"/\1/p' scripts/waga.sh)
[[ $kp == "$xv" ]] || die "XUI_PIN в waga.sh ($kp) не совпадает с XUI_VERSION в 3x-ui.sh ($xv)."
kx=$(sed -n 's/^XRAY_PIN="\(.*\)"/\1/p' scripts/waga.sh)
[[ $kx == "$xc" ]] || die "XRAY_PIN в waga.sh ($kx) не совпадает с XRAY_CORE в 3x-ui.sh ($xc)."
for a in amd64 arm64; do
  pin=$(sed -n "s/^  \[$a\]=\([0-9a-f]\{64\}\)\$/\1/p" scripts/waga.sh)
  off=$(get "https://github.com/MHSanaei/3x-ui/releases/download/$kp/x-ui-linux-$a.tar.gz.sha256" | awk 'NR == 1 {print $1}')
  [[ -n $pin && $pin == "$off" ]] || die "Сумма архива панели $kp ($a) в waga.sh не совпадает с официальной: «$pin» вместо «$off»."
done
shs=$(sed -n 's/^XUI_SH_SHA256=\(.*\)/\1/p' scripts/waga.sh)
got=$(get "https://raw.githubusercontent.com/MHSanaei/3x-ui/$kp/x-ui.sh" | sha | awk '{print $1}')
[[ $shs == "$got" ]] || die "Сумма x-ui.sh $kp в waga.sh не совпадает с официальной: «$shs» вместо «$got»."
ok "Панель $kp и ядро $kx в waga.sh совпадают с установщиком и официальными суммами"

# В waga записан открытый ключ, которым подписываем.
signers() { awk '/^WAGA_SIGNERS=\(/ {on = 1; next} on && /^\)/ {exit} on && /^ *"/ {gsub(/^ *"|"$/, ""); print}' "$1"; }
[[ -n $(signers scripts/waga.sh) ]] || die "В scripts/waga.sh пустой WAGA_SIGNERS: впишите туда открытую часть ключа ($key.pub)."
pub=$(ssh-keygen -y -f "$key" | awk '{print $1, $2}')
signers scripts/waga.sh | awk '{print $1, $2}' | grep -qxF "$pub" || die "Ключа $key нет в WAGA_SIGNERS – серверы не примут такую подпись."
ok "Ключ подписи записан в waga"

{ echo "# 3X-UI WAGA $v"; sha "${FILES[@]}"; } >SHA256SUMS
rm -f SHA256SUMS.sig
ssh-keygen -Y sign -f "$key" -n "$NS" SHA256SUMS >/dev/null
tmp=$(mktemp)
trap 'rm -f "$tmp"' EXIT
signers scripts/waga.sh | while read -r k; do printf '%s namespaces="%s" %s\n' "$ID" "$NS" "$k"; done >"$tmp"
ssh-keygen -Y verify -f "$tmp" -I "$ID" -n "$NS" -s SHA256SUMS.sig <SHA256SUMS >/dev/null || die "Подпись не прошла проверку."
ok "SHA256SUMS подписан и проверен так же, как это сделает сервер"
echo
cat SHA256SUMS
echo
echo "Дальше:"
echo "  git add SHA256SUMS SHA256SUMS.sig && git commit -m \"Релиз v$v: подпись\""
echo "  git tag v$v && git push origin main v$v"
