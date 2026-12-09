<div align="center">

<!-- Обложка проекта -->
<img src="https://raw.githubusercontent.com/lvl853137-bot/3X-UI_Waga/main/images/banner.webp" alt="WAGA · Дядя Вова VPN Banner" width="900" style="border-radius: 12px;" />

# 🚀 WAGA · Дядя Вова VPN `v1.4.1`

[![Core](https://img.shields.io/badge/Xray-v26.6.27-00B4D8?style=for-the-badge&logo=go&logoColor=white)](https://github.com/XTLS/Xray-core)
[![Panel](https://img.shields.io/badge/3X--UI-v3.9.0-7B2CBF?style=for-the-badge&logo=linux&logoColor=white)](https://github.com/MHSanaei/3x-ui)
[![OS](https://img.shields.io/badge/OS-Ubuntu_22.04%2F24.04_%7C_Debian_12%2F13-E95420?style=for-the-badge&logo=ubuntu&logoColor=white)](#)
[![Security](https://img.shields.io/badge/Signed-Ed25519_%2B_SHA256-2EC4B6?style=for-the-badge&logo=shieldsdotio&logoColor=white)](#)

</div>

> [!WARNING]
> 🔴 **Проект – набор скриптов с открытым кодом.** **Он не оказывает услуг связи и не предоставляет доступ к серверам. Вы ставите его на собственный сервер и сами отвечаете за соблюдение законодательства своей страны. Проект создан в образовательных целях.**

---

> **WAGA** — это не просто «ещё один скрипт установки VPN», а полноценный **центр управления личным сервером** на базе **3X-UI v3.9.0 + Xray v26.6.27 + Nginx (SNI 443) + waga-sub**.
>
> Забудьте о часах ручной настройки конфигов, сертификатов, фаервола и подписок. **WAGA** разворачивает всё за пару минут одной командой и берёт на себя самое сложное:
>
> - 🛡 **Обход ТСПУ и мобильных блокировок** — маскировка под реальные сайты (VLESS Reality / XHTTP), запасной UDP-транспорт (Hysteria2 / AmneziaWG) и готовые **каскадные мосты между VPS** с предпросмотром `--dry-run`.
> - 🔐 **Криптографическая защита обновлений** — релизы подписываются ключом **Ed25519**, а целостность скриптов проверяется по `SHA256SUMS.sig` перед применением.
> - 🗺 **Умная маршрутизация из коробки** — клиенты **Happ** и **Incy** автоматически получают правила `RoscomVPN`: российские сервисы и банки открываются напрямую, YouTube / Telegram / ИИ — через VPN, а реклама и трекеры блокируются.
> - ⚙️ **Всё под рукой в одном меню** — управление пользователями, тест скорости, мониторинг онлайна, защита Fail2ban + 2FA, тюнинг ядра BBR и резервные копии доступны в удобном консольном интерфейсе `waga`.

<div align="center">
  <img src="https://raw.githubusercontent.com/lvl853137-bot/3X-UI_Waga/main/images/waga-menu.png" alt="WAGA v1.4.1 — Центр управления сервером" width="760"/>
  <br/>
  <sub><i>Интерактивный центр управления сервером WAGA v1.4.1</i></sub>
</div>

---

## ⚡ Установка одной командой

Поддерживаются **Ubuntu 22.04 / 24.04** и **Debian 12 / 13**:

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/lvl853137-bot/3X-UI_Waga/main/scripts/waga-install.sh)
```

---

## ✨ Что нового в `v1.4.1`

- **🔐 Подпись релизов Ed25519 (`SHA256SUMS.sig`):** каждый релиз автоматически подписывается в CI/CD, а `waga update` проверяет подпись встроенным публичным ключом перед обновлением.
- **🛡 Харденинг конфигурации и защита от ошибок:**
  - Чтение `/etc/waga/ddns.env` переведено на строгую проверку по белому списку ключей и значений (без выполнения `source` от `root`).
  - В `waga sec cascade bind` добавлена защита от случайного перезаписывания всей базы: требуется явный фильтр по названию или флаг `--all`, а также поддерживается режим предпросмотра `--dry-run`.
- **📱 Адаптация под мобильный интернет и CGNAT:**
  - Из фильтров Fail2ban для Nginx исключён код `404`, чтобы клиенты не получали ложные блокировки при запросах несуществующих путей.
  - Лимиты Nginx по умолчанию смягчены для сетей с общими IP-адресами (`20r/s`, `burst=40`, `conn=60`).
- **🔧 Исправления подписки и автотесты:** исправлена передача заголовка `cache-control` в `waga-sub.py`, в GitHub Actions добавлены E2E-проверки безопасности и согласованности версий.

---

## 🛠 Протоколы по умолчанию

| Протокол | Порт / Транспорт | Особенности | Назначение |
| :--- | :--- | :--- | :--- |
| **VLESS REALITY** | `443/tcp` | `xtls-rprx-vision` | Основной стабильный транспорт |
| **Hysteria2** | `443/udp` | `masquerade` под живой сайт | Максимальная скорость на мобильных сетях |
| **VLESS XHTTP + REALITY** | `443/tcp` | `mode=auto`, `xPaddingBytes` | Маскировка под обычный HTTP-трафик |
| **AmneziaWG** | `51821/udp` | Обфусцированный WireGuard | Быстрый нативный туннель |
| **AmneziaWG 3.1** | `51822/udp` | Усиленная обфускация | Запасной UDP-транспорт для сложных сетей |

---

## 🗺 Маршрутизация Happ и Incy по умолчанию

Сервис подписки `waga-sub` автоматически отдаёт в заголовках `Routing` и `Routing-Enable: 1` готовый профиль маршрутизации **RoscomVPN** для клиентов **Happ** и **Incy**:

```text
[Клиент] ──► { Happ / Incy }
                ├──► Direct (РФ)  ──► category-ru, whitelist, microsoft, apple, steam, epicgames, riot, twitch, pinterest, faceit
                ├──► Proxy (VPN)  ──► youtube, telegram, github, google-play, twitch-ads + все остальные зарубежные сайты (GlobalProxy: true)
                └──► Block        ──► win-spy, torrent, category-ads
```

* **🌐 DNS:** DoH `77.88.8.8` (РФ) + DoH `8.8.8.8` (зарубежные домены), плюс статические записи `lkfl2.nalog.ru` / `lknpd.nalog.ru`.
* **🟢 Direct:** `geosite:private`, `geosite:category-ru`, `geosite:whitelist`, `microsoft`, `apple`, `steam`, `epicgames`, `riot`, `twitch`, `pinterest`, `faceit`, `geoip:private`, `geoip:direct`.
* **🔵 Proxy:** `youtube`, `telegram`, `github`, `google-play`, `twitch-ads` и весь остальной зарубежный трафик.
* **🔴 Block:** `geosite:win-spy`, `geosite:torrent`, `geosite:category-ads`.
* **⚙️ Управление:** `waga → 2 → 15` (`waga net happ`) или файл `/etc/waga-sub/happ_routing.txt` (можно подставить свою ссылку `happ://routing/...` или записать `off`, чтобы отключить).

---

## 🤖 Встроенные домены GEMINI

Автоматически прописываются в `xrayTemplateConfig` панели 3X-UI, в `/etc/waga-sub/rules.yaml` и в генератор роутеров (`tools/`):

* `geosite:google-gemini`
* `domain:gemini.google.com`
* `domain:aistudio.google.com`
* `domain:generativelanguage.googleapis.com`
* `domain:alkalimining-pa.googleapis.com`
* `domain:proactivebackend-pa.googleapis.com`

---

## 🎮 Управление (`waga`)

| Команда | Описание |
| :--- | :--- |
| `waga` | Интерактивное консольное меню |
| `waga update` | Обновление скриптов с проверкой цифровой подписи Ed25519 |
| `waga check --deep` / `waga fix` | Диагностика сервера и безопасное автоисправление |
| `waga net gemini ipv4\|warp\|direct` | Переключение маршрута доменов Gemini |
| `waga net awg classic\|mid\|full` | Переключение уровня обфускации AmneziaWG |
| `waga net happ` | Баннер `announce.txt`, внешние ноды `extra_nodes.txt` и маршрутизация Happ/Incy |
| `waga speed` / `waga res` / `waga online` | Тест скорости, ресурсы сервера и активные подключения |
| `waga backup` / `waga uninstall` | Резервная копия и полное удаление |

---

## 🛡 Защита и оптимизация сервера (`waga → 4` / `waga sec`)

```text
🔐 Release Sign (waga update)      ──► Проверка SHA256SUMS + Ed25519 подписи при каждом обновлении
🛡 Fail2ban (waga sec fail2ban)    ──► Джейлы sshd + nginx (без ложных банов по 404) + ignoreip
🚀 sysctl (waga sec sysctl)        ──► BBR + fq, UDP-буферы 16 МБ (rmem_max/wmem_max), защита TCP
🔄 Updates (waga sec updates)      ──► Автообновления безопасности ОС без перезагрузки
🌐 Domain (waga sec domain)        ──► DDNS (DuckDNS / HTTPS URL с валидацией) + продление TLS
🧱 Nginx (ratelimit / headers)     ──► CGNAT-лимиты (20r/s, burst 40, conn 60) и тихий сброс 444
🔑 2FA (waga sec 2fa)              ──► Вход в панель 3X-UI по TOTP-коду с телефона
🚇 Tunnel (waga sec tunnel)        ──► SSH-туннель между VPS: TCP-проброс (relay) и обратный (reverse)
🚦 Anti-Abuse (smtp/sni/ip-check)  ──► Блок SMTP 25/465/587, ротация SNI (sni-auto), проверка IP по DNSBL
```

---

## 🌉 Каскадное подключение между VPS (`waga sec cascade` / `waga → 4 → 13`)

Помогает обойти блокировки мобильных операторов (**МТС, Билайн, Yota, Т2, МегаФон**), когда прямой доступ к выходному VPS нестабилен, а промежуточный VPS (точка входа) доступен стабильно.

```text
[Клиент] ──(TCP + UDP :8443)──► [Entry VPS (Вход)] ──(прозрачный мост)──► [Exit VPS (Выход :443)] ──► Интернет
```

### 1. Поднятие моста на входном VPS (Entry VPS)

```bash
waga sec cascade add <имя> <порт_на_входе> <IP_выхода> <порт_на_выходе> [both|tcp|udp]
```

Пример (входной VPS пробрасывает `8443` TCP + UDP на выходной сервер `138.124.252.98:443`):

```bash
waga sec cascade add mk 8443 138.124.252.98 443 both
```

Команда создаёт службы `waga-cascade-<имя>-tcp.service` и `waga-cascade-<имя>-udp.service` (с `UDP4-LISTEN`) и открывает порты в `ufw`.

### 2. Автопривязка инбаундов и подписки (`v1.4.1`)

Для защиты от случайного изменения всех подключений команда требует указать фильтр по названию или флаг `--all`, а перед записью можно выполнить сухой прогон `--dry-run`:

```bash
# Предпросмотр изменений без записи в базу
waga sec cascade bind bridge.example.com 8443 REALITY --dry-run

# Применить к инбаундам, содержащим "REALITY" в названии
waga sec cascade bind bridge.example.com 8443 REALITY

# Применить ко всем инбаундам на сервере
waga sec cascade bind bridge.example.com 8443 --all
```

Скрипт создаст резервную копию `/etc/x-ui/x-ui.db`, обновит `externalProxy` и таблицу `hosts` для выбранных записей и перезапустит `x-ui`.

---

## 📡 Рекомендации против блокировок мобильных операторов

1. **Используйте каскад (`Entry VPS → Exit VPS`)** для проблемных локаций: клиенты подключаются к стабильному входному IP/домену, а выходят в интернет с нужной страны.
2. **Включите тюнинг ядра** (`waga sec sysctl on` — BBR + UDP 16 МБ) на обоих серверах.
3. **Подбирайте чистый SNI** для VLESS REALITY / XHTTP (`waga sec sni-auto`), реально отвечающий по TLS 1.3.
4. **Комбинируйте транспорты:** держите в подписке `Hysteria2` и `VLESS XHTTP` как запасные варианты на случай троттлинга TCP или UDP отдельным оператором.

---

<div align="center">
  <sub>🚀 WAGA Project · Дядя Вова VPN</sub>
</div>