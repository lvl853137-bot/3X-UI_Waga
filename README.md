<div align="center">

<!-- Обложка проекта -->
<img src="images/banner.webp" alt="Дядя Вова VPN WAGA · Защищённая панель управления прокси v1.6.10" width="920" style="border-radius: 14px;" />

<h1>🚀 WAGA · Дядя Вова VPN <code>v1.6.10</code></h1>

<p>
  <strong>Автоматизированный центр развёртывания, защиты и управления личным прокси-сервером</strong><br/>
  <sub>3X-UI v3.12.0 &nbsp;•&nbsp; Xray-core v26.11.9 &nbsp;•&nbsp; Nginx SNI 443 &nbsp;•&nbsp; Защищённый Sub Proxy &nbsp;•&nbsp; Supply Chain Ed25519</sub>
</p>

<p>
  <a href="https://github.com/XTLS/Xray-core"><img src="https://img.shields.io/badge/Xray--core-v26.11.9-00B4D8?style=for-the-badge&logo=go&logoColor=white" alt="Xray-core v26.11.9" /></a>
  <a href="https://github.com/MHSanaei/3x-ui"><img src="https://img.shields.io/badge/3X--UI-v3.12.0-7B2CBF?style=for-the-badge&logo=linux&logoColor=white" alt="3X-UI v3.12.0" /></a>
  <img src="https://img.shields.io/badge/OS-Ubuntu_22.04%2F24.04_%7C_Debian_12%2F13-E95420?style=for-the-badge&logo=ubuntu&logoColor=white" alt="Supported OS" />
  <img src="https://img.shields.io/badge/Signed-Ed25519_%2B_SHA256-2EC4B6?style=for-the-badge&logo=shieldsdotio&logoColor=white" alt="Ed25519 Signed" />
  <img src="https://img.shields.io/badge/Hardening-Anti--SSRF_%7C_Anti--Downgrade-F77F00?style=for-the-badge&logo=securityscorecard&logoColor=white" alt="Hardening" />
</p>

<p>
  <a href="#-установка-одной-командой">⚡ Установка</a> &nbsp;·&nbsp;
  <a href="#-ключевые-возможности-и-архитектура">🛡 Архитектура</a> &nbsp;·&nbsp;
  <a href="#-что-нового-в-v1610">✨ Релиз v1.6.10</a> &nbsp;·&nbsp;
  <a href="#-консольный-центр-управления-waga">🖥 Интерфейс CLI</a> &nbsp;·&nbsp;
  <a href="#-протоколы-по-умолчанию">🔌 Протоколы</a> &nbsp;·&nbsp;
  <a href="#-маршрутизация-happ-и-incy-по-умолчанию">🗺 Маршрутизация</a> &nbsp;·&nbsp;
  <a href="#-каскадное-подключение-между-vps">🌉 Каскады VPS</a>
</p>

</div>

> [!WARNING]
> 🔴 Проект — набор скриптов с открытым кодом. Он не оказывает услуг связи и не предоставляет доступ к серверам. Вы ставите его на собственный сервер и сами отвечаете за соблюдение законодательства своей страны. Проект создан в образовательных целях.

---

## 📖 О проекте

**WAGA · Дядя Вова VPN** — это комплексная система автоматизации и харденинга для собственного Linux-сервера, объединяющая панель управления **3X-UI v3.12.0**, ядро **Xray-core v26.11.9**, реверс-прокси **Nginx** (SNI на порту `443`) и изолированный сервис подписок **`waga-sub`**.

Вместо многочасовой ручной сборки конфигов, выпуска TLS-сертификатов, настройки фаервола, маршрутизации и скриптов резервного копирования **WAGA** разворачивает готовую отказоустойчивую инфраструктуру за несколько минут и предоставляет единый интерактивный центр управления в терминале.

### 🛡 Ключевые возможности и архитектура

| Направление | Что реализовано из коробки |
| :--- | :--- |
| **🔐 Криптографическая целостность** | Подпись релизов ключом **OpenSSH Ed25519** (`SHA256SUMS.sig`), подтверждённая ротация ключей (`allowed_signers`), атомарное развёртывание всех 9 компонентов при `waga update` с автооткатом и защита от отката (**Anti-Downgrade**). |
| **🌐 Устойчивость к ТСПУ и блокировкам** | Одновременная работа **VLESS REALITY**, **VLESS XHTTP + REALITY** (с пресетами `mobile` / `home` / `stealth`), **Hysteria2** и **AmneziaWG / 3.1** + **каскадные мосты между VPS** с автопереключением (`cascade-watch`). |
| **🩺 Самодиагностика и Sentinel** | Единая диагностика узла **`waga doctor`** (права секретов, целостность SQLite, срок TLS, MTU/DNS), **4-уровневый движок Sentinel (`L1–L4`)** с проверкой `nginx -t` / SQLite `quick_check` и анти-луп защитой, а также **горячая замена битых REALITY SNI** (`waga fix`). |
| **📲 Защищённый Sub Proxy (`waga-sub`)** | Изолированный локальный сервис подписок за Nginx с **защитой от SSRF, редиректов и медленных потоков**, дисковым кэшем GeoIP/GeoSite, веб-карточкой для браузера и выдачей конфигов для **Happ**, **Incy**, **Mihomo** и **Sing-box**. |
| **🗺 Умная маршрутизация клиентов** | Автоматическая передача правил **RoscomVPN** для **Happ** и **Incy** (разделение РФ/зарубежных ресурсов, блокировка рекламы и телеметрии), встроенные маршруты для **AI-сервисов** (**Gemini**, **ChatGPT**, **Claude**, **Perplexity**, **Copilot**) и **WARP**. |
| **📦 Шифрованные бэкапы и Telegram** | Ежедневное резервное копирование с онлайн-снимком `x-ui.db`, шифрованием **AES-256-GCM**, единым защищённым конфигом `/etc/waga/tg.env`, проверкой SQLite и изолированным двухсторонним ботом управления (`waga-bot`). |
| **🖥 Центр управления в терминале** | Интерактивное меню `waga` с управлением одной клавишей, живой телеметрией (`x-ui`, `Xray`, онлайн, срок TLS, CPU/RAM/диск), одноэкранным мастером создания клиентов **`waga user add`** и выводом QR в консоли. |

```text
                        ┌────────────────────────────────────────────────────────┐
                        │   Клиенты (Happ / Incy / Mihomo / Sing-box / v2rayNG)  │
                        └───────────────────────────┬────────────────────────────┘
                                                    │ HTTPS / TCP 443 / UDP 443, 51821-51822
                                                    ▼
┌────────────────────────────────────────────────────────────────────────────────────────┐
│                              Сервер WAGA (Ubuntu / Debian)                             │
│                                                                                        │
│   ┌─────────────────────────┐      ┌───────────────────────────────────────────────┐   │
│   │  Nginx (SNI :443)       │─────►│  waga-sub (127.0.0.1) · Защищённый Sub Proxy  │   │
│   │  Rate-Limit & Anti-444  │      │  Веб-карточка + RoscomVPN + Anti-SSRF/Stream  │   │
│   └────────────┬────────────┘      └───────────────────────────────────────────────┘   │
│                │                                                                       │
│                ▼                                                                       │
│   ┌─────────────────────────┐      ┌───────────────────────────────────────────────┐   │
│   │  Xray-core v26.11.9     │◄────►│  Панель 3X-UI v3.12.0 + CLI-центр `waga`      │   │
│   │  REALITY / XHTTP / Hy2  │      │  Ed25519 · Sentinel · Doctor · AES-256-GCM TG │   │
│   └─────────────────────────┘      └───────────────────────────────────────────────┘   │
└────────────────────────────────────────────────────────────────────────────────────────┘
```

---

## ⚡ Установка одной командой

Поддерживаются чистые серверы **Ubuntu 22.04 / 24.04 LTS** и **Debian 12 / 13** (права `root` или `sudo`).

### 1. Рекомендуемая установка с проверкой контрольных сумм и подписи Ed25519

```bash
BASE="https://raw.githubusercontent.com/lvl853137-bot/3X-UI_Waga/main"
curl -fsSLO "$BASE/scripts/waga-install.sh" -fsSLO "$BASE/SHA256SUMS" -fsSLO "$BASE/SHA256SUMS.sig"
awk '$2=="scripts/waga-install.sh"{print $1"  waga-install.sh"}' SHA256SUMS | sha256sum -c - && sudo bash waga-install.sh
```

### 2. Быстрый запуск одной командой

```bash
bash <(curl -fsSL https://github.com/lvl853137-bot/3X-UI_Waga/releases/latest/download/waga-install.sh)
```

> [!TIP]
> После завершения установки введите в терминале команду **`waga`**, чтобы открыть интерактивный центр управления сервером.

---

## ✨ Что нового в `v1.6.10`

- **📲 Исправление запуска обработчика подписок (`scripts/waga-sub.py`):**
  - Вспомогательные функции фильтрации недоступных нод (`_waga_load_dead_nodes`, `_waga_filter_dead_nodes`) перенесены выше точки входа `if __name__ == "__main__":`, что устранило `NameError` при обработке запросов подписки (`HTTP 502` / обрыв соединения) и предотвратило откат `waga-sub` при `waga update`.
- **🩺 Чтение фактического порта `waga-sub` из конфигурации (`scripts/lib/sentinel.sh`, `scripts/waga.sh`):**
  - В `waga doctor` и Sentinel локальный порт проверки сервиса подписок считывается напрямую из `/etc/waga-sub/config.json` вместо фиксированного `8843`, устраняя ложные предупреждения при нестандартном порте.
- **🧪 Регрессионный тест структуры модуля (`tests/test_v169_hardening.py`):**
  - Добавлен тест `test_0041_waga_sub_helpers_defined_before_main_guard` (всего **29 автоматических тестов** `pytest`), контролирующий определение всех хелперов до блока `__main__`.

- **🔐 Атомарное обновление всех 9 компонентов и ротация ключей (`scripts/waga.sh`, `supply_chain.sh`):**
  - `waga update` атомарно разворачивает и проверяет по `SHA256SUMS` и версии все 9 файлов релиза (`waga.sh`, `waga-install.sh`, `waga-sub.py`, `backup_crypto.py`, `core-compat.sh`, `waga_bot.py`, `domains.json`, `routing.json`, `VERSION`) с автоматическим откатом при любом сбое.
  - Добавлена криптографическая миграция `/etc/waga/allowed_signers` (`waga_migrate_allowed_signers`), подтверждаемая подписью действующего доверенного ключа Ed25519.
- **🛡 Изоляция прав `waga-bot` и честный статус `UNKNOWN` для UDP/QUIC (`waga_bot.py`, `sentinel.sh`):**
  - Каталог состояния Sentinel `/var/lib/waga/sentinel` (`0755`, `dead_nodes.list` `0644`) отделён от состояния бота `/var/lib/waga-bot/bot_offset` (`0750 waga-bot:waga-bot`), устраняя конфликт прав с `DynamicUser=yes` в `waga-sub` и обеспечивая надёжное сохранение `update_id`.
  - В Sentinel удалён ложноположительный UDP-зонд по таймауту: транспорты `udp`, `quic`, `hysteria2` и `amneziawg` фиксируются как `UNKNOWN` в `unknown_nodes.list` и не исключаются ошибочно из подписок.
- **📦 Единый Telegram Backup, SQLite fallback и целостность YAML (`waga.sh`, `waga-sub.py`):**
  - Команда `waga sec tg-backup` переведена на единый конфиг `/etc/waga/tg.env` и юнит `waga-tg-backup.{service,timer}` с запретом передачи `TG_BOT_TOKEN` через аргументы CLI (защита `history` и `ps`); добавлен Python `sqlite3` fallback для `PRAGMA integrity_check`.
  - В `waga-sub.py` внедрён ограниченный пул потоков HTTP-сервера (`_WagaBoundedThreadingHTTPServer`), изоляция кэша по варианту запроса (`Host`/`Accept`/заголовкам клиента) и проверка ссылочной целостности `proxy-groups` и `rules` при фильтрации Clash/Mihomo YAML.
- **🧪 Усиленный CI/CD и регрессионное тестирование (`ci.yml`, `release.yml`, `tests/`):**
  - В пайплайнах проверки и подписания релиза включены обязательные проверки `shellcheck`, `bats` и `pytest` (29 автоматических тестов безопасности и интеграции).

---

## 🖥 Консольный центр управления `waga`

<div align="center">
  <img src="https://raw.githubusercontent.com/lvl853137-bot/3X-UI_Waga/main/images/waga-menu.png" alt="Консольное меню WAGA VPN v1.6.10 — Центр управления сервером" width="760" style="border-radius: 10px;" />
</div>

<br/>

| Пункт меню | Раздел | Основные возможности |
| :---: | :--- | :--- |
| **`1`** | **Пользователи** | Одноэкранный мастер `waga user add`, удаление клиентов, генерация ссылок и QR-кодов, лимиты трафика и срока, импорт/экспорт базы. |
| **`2`** | **Протоколы и маскировка** | Настройка портов, подбор и ротация SNI, маршрутизация **Gemini / AI** и **WARP**, пресеты XHTTP, брендирование подписки. |
| **`3`** | **Проверка и мониторинг** | Диагностика `waga doctor`, тест скорости канала сервера, загрузка CPU/RAM/диска, список активных подключений. |
| **`4`** | **Защита и оптимизация** | **Fail2ban**, тюнинг ядра **BBR**, двухфакторная аутентификация **2FA**, блок SMTP, настройка Telegram-бота, бэкапы и каскадные туннели. |
| **`5`** | **Обновить waga и подписку** | Обновление скриптов WAGA и сервиса `waga-sub` с проверкой подписи **Ed25519**, контрольной точкой и автооткатом при сбое. |
| **`6`** | **Обновить панель 3X-UI** | Безопасное обновление панели **3X-UI** до проверенного релиза с сохранением базы и сертификатов. |
| **`7`** | **Автообновление** | Включение и отключение автоматического ночного обновления скриптов WAGA. |
| **`8`** | **Резервная копия** | Создание локального или зашифрованного **AES-256-GCM** Telegram-архива базы `x-ui.db`, ключей и настроек. |
| **`9`** | **Версии компонентов** | Сводка установленных версий **WAGA**, **3X-UI**, **Xray-core**, Nginx и системных модулей. |
| **`10`** | **Меню панели x-ui** | Переход в оригинальное консольное меню управления `x-ui`. |
| **`11`** | **Удалить WAGA с сервера** | Полная деинсталляция компонентов WAGA с предварительным созданием резервной копии. |
| **`0`** | **Выход** | Завершение работы интерактивного меню. |

---

## 🛠 Протоколы по умолчанию

| Протокол | Порт / Транспорт | Ключевые параметры | Сценарий применения |
| :--- | :--- | :--- | :--- |
| **VLESS REALITY** | `443/tcp` | `xtls-rprx-vision`, TLS 1.3 + ALPN `h2` | Основной высокоскоростной транспорт с маскировкой под реальный сайт |
| **Hysteria2** | `443/udp` | `masquerade` под живой веб-ресурс | Максимальная пропускная способность на мобильных сетях и при потерях пакетов |
| **VLESS XHTTP + REALITY** | `443/tcp` | `mode=auto`, пресеты `xPaddingBytes` | Устойчивость к глубокой инспекции пакетов (ТСПУ) под видом обычного HTTP |
| **AmneziaWG** | `51821/udp` | Обфусцированный WireGuard | Быстрый нативный туннель с минимальными накладными расходами |
| **AmneziaWG 3.1** | `51822/udp` | Расширенная обфускация заголовков | Запасной UDP-протокол для сетей с жёсткой фильтрацией WireGuard |

---

<a id="-маршрутизация-happ-и-incy-по-умолчанию"></a>
## 🗺 Маршрутизация Happ и Incy по умолчанию

Сервис подписки **`waga-sub`** (с дисковым кэшированием правил `GeoIP` / `GeoSite` и защитой от медленных потоков) автоматически определяет клиент по `User-Agent` / параметру запроса, формирует профиль под нужное ядро и передаёт в HTTP-заголовках `Routing` и `Routing-Enable: 1` готовую таблицу маршрутизации **RoscomVPN** для **Happ** и **Incy**:

| Клиент | Формат подписки (`data/routing.json`) | Поддержка транспортов и особенности профиля |
| :--- | :--- | :--- |
| **Happ** | `uri-list` + заголовки `Routing` | Полная поддержка **VLESS REALITY**, **VLESS XHTTP** и **Hysteria2**; автоприменение правил **RoscomVPN** при обновлении подписки |
| **Incy** | `uri-list` + заголовки `Routing` | Полная поддержка **VLESS REALITY**, **VLESS XHTTP** и **Hysteria2**; единый профиль раздельного туннелирования с Happ |
| **Mihomo** | `clash-yaml` | Автогенерация Clash YAML с режимом `Fake-IP` и маршрутами `proxy-ai` / `direct` |
| **Sing-box** | `singbox-json` | Готовый JSON-конфиг с оптимальным `tun_mtu: 1400` и разделением трафика РФ / AI / зарубежных ресурсов |

```text
[Клиент] ──► { Happ / Incy / Mihomo / Sing-box }
                ├──► 🟢 Direct (РФ)  ──► category-ru, whitelist, yandex, vk, mailru, microsoft, apple, steam, epicgames, riot, twitch
                ├──► 🟣 Proxy-AI     ──► gemini.google.com, aistudio, chatgpt.com, openai.com, claude.ai, anthropic.com, perplexity, copilot
                ├──► 🔵 Proxy (VPN)  ──► youtube, telegram, github, google-play + все зарубежные сайты (GlobalProxy: true)
                └──► 🔴 Block        ──► win-spy, torrent, category-ads
```

- **🌐 DNS:** DoH `77.88.8.8` для российских доменов + DoH `8.8.8.8` для зарубежных ресурсов, а также статические записи `lkfl2.nalog.ru` и `lknpd.nalog.ru`.
- **🟢 Direct (`direct` — напрямую без VPN):** `geosite:private`, `geosite:category-ru`, `geosite:whitelist`, `geosite:ru`, `domain:ru`, `domain:su`, `domain:xn--p1ai`, `yandex`, `vk`, `mailru`, `microsoft`, `apple`, `steam`, `epicgames`, `riot`, `twitch`, `pinterest`, `faceit`, `geoip:private`, `geoip:direct`.
- **🟣 AI-сервисы (`proxy-ai` — через VPN / WARP):** `gemini.google.com`, `aistudio.google.com`, `generativelanguage.googleapis.com`, `openai.com`, `chatgpt.com`, `claude.ai`, `anthropic.com`, `perplexity.ai`, `copilot.microsoft.com`.
- **🔵 Proxy (через сервер):** `youtube`, `telegram`, `github`, `google-play`, `twitch-ads` и весь остальной зарубежный трафик.
- **🔴 Block (блокировка):** `geosite:win-spy`, `geosite:torrent`, `geosite:category-ads`.
- **⚙️ Управление маршрутизацией:** меню `waga → 2 → 15` (`waga net happ`) или файл `/etc/waga-sub/happ_routing.txt` (можно указать собственную ссылку `happ://routing/...`, custom JSON-правила или `off` для отключения передачи заголовков).

---

## 🤖 Встроенные домены Gemini и AI-сервисов

Автоматически добавляются в `xrayTemplateConfig` панели **3X-UI**, в правила `/etc/waga-sub/rules.yaml`, `data/domains.json` и в генератор конфигураций для роутеров (`tools/`):

- **Google Gemini & AI Studio:** `geosite:google-gemini`, `gemini.google.com`, `aistudio.google.com`, `generativelanguage.googleapis.com`, `alkalimining-pa.googleapis.com`, `proactivebackend-pa.googleapis.com`
- **Популярные AI-платформы:** `openai.com`, `chatgpt.com`, `claude.ai`, `anthropic.com`, `perplexity.ai`, `copilot.microsoft.com`

---

## 🎮 Справочник CLI-команд (`waga`)

| Команда | Назначение |
| :--- | :--- |
| `waga` / `waga --no-banner` | Запуск интерактивного консольного центра управления |
| `waga status [--oneline\|--json]` | Вывод статуса `x-ui`, версии `Xray`, онлайна, срока TLS и ресурсов сервера |
| `waga doctor [--json]` | Полная диагностика узла: права на секреты, `PRAGMA integrity_check`, TLS, MTU/DNS и Sentinel |
| `waga fix` | Автоисправление: права доступа, DNS fallback, горячая замена битых REALITY SNI, NTP и рестарт служб |
| `waga user add` | Одноэкранный мастер создания клиента во всех активных инбаундах с генерацией QR |
| `waga qr <url>` | Отображение QR-кода для любой ссылки подписки прямо в терминале |
| `waga update` | Обновление скриптов с проверкой подписи **Ed25519**, контрольной точкой и автооткатом |
| `waga check --deep` | Глубокая проверка конфигурации и сетевых параметров сервера |
| `waga net gemini ipv4\|warp\|direct` | Выбор маршрута для сервисов и API **Google Gemini** |
| `waga net awg classic\|mid\|full` | Переключение уровня обфускации **AmneziaWG** |
| `waga net xhttp-preset mobile\|home\|stealth` | Переключение пресета паддинга и фрагментации **XHTTP** |
| `waga net happ` | Управление баннером `announce.txt`, внешними нодами `extra_nodes.txt` и маршрутизацией Happ/Incy |
| `waga speed` / `waga res` / `waga online` | Тестирование скорости канала, просмотр нагрузки и активных сессий |
| `waga completion bash` | Генерация скрипта автодополнения команд для оболочки Bash |
| `waga backup` / `waga uninstall` | Создание резервной копии и полное удаление WAGA с сервера |

---

## 🛡 Защита и оптимизация сервера (`waga → 4` / `waga sec`)

```text
🔐 Release Sign (waga update)       ──► Проверка SHA256SUMS + Ed25519 подписи и автооткат при сбое
📦 TG & Bot (waga sec tg-backup)    ──► Единый /etc/waga/tg.env, AES-256-GCM бэкапы и изолированный waga-bot
🩺 Sentinel & Doctor (waga doctor)  ──► Контроль прав 600, SQLite integrity_check и защита от цикла рестартов
🛡 Fail2ban (waga sec fail2ban)     ──► Защита sshd + nginx (без ложных банов по 404) + белый список ignoreip
🚀 sysctl (waga sec sysctl)         ──► Алгоритм BBR + fq, UDP-буферы 16 МБ (rmem_max/wmem_max), защита TCP
🔄 Updates (waga sec updates)       ──► Автоматическая установка обновлений безопасности ОС без перезагрузки
🌐 Domain (waga sec domain)         ──► Поддержка DDNS (DuckDNS / HTTPS с анти-SSRF валидацией) + автопродление TLS
🧱 Nginx (ratelimit / headers)      ──► Лимиты под CGNAT (20r/s, burst 40, conn 60) и тихий сброс соединений 444
🔑 2FA (waga sec 2fa)               ──► Вход в веб-панель 3X-UI по одноразовому TOTP-коду
🚇 Tunnel (waga sec tunnel)         ──► Защищённый SSH-туннель между VPS (relay и reverse)
🚦 Anti-Abuse (smtp/sni/ip-check)   ──► Блокировка исходящего SMTP (25/465/587), ротация SNI и проверка IP по DNSBL
```

---

## 🌉 Каскадное подключение между VPS

Каскадная схема (`Entry VPS → Exit VPS`) позволяет сохранить стабильный доступ в сетях мобильных операторов (**МТС, Билайн, Yota, Т2, МегаФон**), когда прямой маршрут до зарубежного выходного сервера фильтруется, а отечественный или нейтральный промежуточный узел доступен без потерь.

```text
[Клиент] ──(TCP + UDP :8443)──► [Entry VPS (Вход)] ──(прозрачный мост)──► [Exit VPS (Выход :443)] ──► Интернет
```

### 1. Создание прозрачного моста на входном сервере (`Entry VPS`)

```bash
waga sec cascade add <имя> <порт_на_входе> <IP_выхода> <порт_на_выходе> [both|tcp|udp]
```

Пример проброса портов `8443` (TCP и UDP) с входного сервера на выходной узел `138.124.252.98:443`:

```bash
waga sec cascade add mk 8443 138.124.252.98 443 both
```

Команда автоматически создаёт systemd-службы `waga-cascade-<имя>-tcp.service` и `waga-cascade-<имя>-udp.service` и открывает нужные порты в `ufw`.

### 2. Автопривязка инбаундов и автопереключение при сбое

```bash
# Предпросмотр изменений в базе 3X-UI без применения
waga sec cascade bind bridge.example.com 8443 REALITY --dry-run

# Привязать инбаунды с меткой "REALITY" к входному мосту
waga sec cascade bind bridge.example.com 8443 REALITY

# Включить автоматическое переключение на резервный входной VPS при недоступности основного
waga sec cascade-watch on bridge1.example.com:8443 bridge2.example.com:8443 REALITY
```

---

## 📡 Рекомендации против блокировок мобильных операторов

1. **Используйте каскад с автопереключением (`Entry VPS → Exit VPS`)** — клиенты подключаются к стабильному входному IP/домену, а watchdog `cascade-watch` автоматически переводит трафик на резервный узел при блокировке.
2. **Активируйте оптимизацию сетевого стека** (`waga sec sysctl on` — BBR + буферы UDP 16 МБ) на входном и выходном серверах.
3. **Поддерживайте актуальный SNI** (`waga fix` или `waga sec sni-auto`) для VLESS REALITY / XHTTP, проверяющий поддержку **TLS 1.3 + ALPN `h2`** без перенаправлений.
4. **Держите резервные транспорты в подписке:** сочетайте `VLESS REALITY`, `VLESS XHTTP` (`waga net xhttp-preset mobile`) и `Hysteria2` для устойчивости при избирательном троттлинге TCP или UDP.

---

<div align="center">
  <sub>🚀 WAGA Project · Дядя Вова VPN · Open-Source Server Automation</sub>
</div>
