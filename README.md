<div align="center">

<!-- Обложка проекта -->
<img src="https://raw.githubusercontent.com/lvl853137-bot/3X-UI_Waga/main/images/banner.webp" alt="3X-UI WAGA · Защищённая панель управления прокси v1.5.7" width="920" style="border-radius: 14px;" />

<h1>🚀 WAGA · Дядя Вова VPN <code>v1.5.7</code></h1>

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
  <a href="#-что-нового-в-v157">✨ Релиз v1.5.7</a> &nbsp;·&nbsp;
  <a href="#-консольный-центр-управления-waga">🖥 Интерфейс CLI</a> &nbsp;·&nbsp;
  <a href="#-протоколы-по-умолчанию">🔌 Протоколы</a> &nbsp;·&nbsp;
  <a href="#-маршрутизация-happ-и-incy-по-умолчанию">🗺 Маршрутизация</a> &nbsp;·&nbsp;
  <a href="#-каскадное-подключение-между-vps">🌉 Каскады VPS</a>
</p>

</div>

> [!WARNING]
> 🔴 Проект – набор скриптов с открытым кодом. Он не оказывает услуг связи и не предоставляет доступ к серверам. Вы ставите его на собственный сервер и сами отвечаете за соблюдение законодательства своей страны. Проект создан в образовательных целях.

---

## 📖 О проекте

**WAGA · Дядя Вова VPN** — это комплексная система автоматизации и харденинга для собственного Linux-сервера, объединяющая панель управления **3X-UI v3.12.0**, ядро **Xray-core v26.11.9**, реверс-прокси **Nginx** (SNI на порту `443`) и изолированный сервис подписок **`waga-sub`**.

Вместо многочасовой ручной сборки конфигов, выпуска TLS-сертификатов, настройки фаервола, маршрутизации и скриптов резервного копирования **WAGA** разворачивает готовую отказоустойчивую инфраструктуру за несколько минут и предоставляет единый интерактивный центр управления в терминале.

### 🛡 Ключевые возможности и архитектура

| Направление | Что реализовано из коробки |
| :--- | :--- |
| **🔐 Криптографическая целостность** | Подпись релизов ключом **OpenSSH Ed25519** (`SHA256SUMS.sig`), проверка контрольных сумм при установке и `waga update`, защита от отката на уязвимые версии (**Anti-Downgrade**). |
| **🌐 Устойчивость к ТСПУ и блокировкам** | Одновременная работа **VLESS REALITY**, **VLESS XHTTP + REALITY** (с пресетами `mobile` / `home` / `stealth`), **Hysteria2** и **AmneziaWG / 3.1** + **каскадные мосты между VPS** с автопереключением (`cascade-watch`). |
| **📲 Защищённый Sub Proxy (`waga-sub`)** | Изолированный локальный сервис подписок за Nginx с **защитой от SSRF**, красивой веб-страницей для браузера (остаток трафика, срок действия, QR и кнопки импорта в **Happ**, **Incy**, **v2rayNG**). |
| **🗺 Умная маршрутизация клиентов** | Автоматическая передача правил **RoscomVPN** для **Happ** и **Incy** (разделение РФ/зарубежных ресурсов, блокировка рекламы и телеметрии, встроенные маршруты для **Gemini** и **WARP**). |
| **📦 Шифрованные бэкапы и Telegram** | Ежедневное резервное копирование базы `x-ui.db`, ключей и конфигураций `waga-sub` с шифрованием **AES-256-CBC** и автоматической отправкой в Telegram. |
| **🖥 Центр управления в терминале** | Интерактивное меню `waga` с управлением одной клавишей, живой телеметрией (`x-ui`, `Xray`, онлайн, срок TLS, CPU/RAM/диск), диагностикой `waga check --deep` и автоисправлением `waga fix`. |

```text
                        ┌──────────────────────────────────────────────┐
                        │           Клиенты (Happ / Incy / v2rayNG)     │
                        └──────────────────────┬───────────────────────┘
                                               │ HTTPS / TCP 443 / UDP 443, 51821-51822
                                               ▼
┌────────────────────────────────────────────────────────────────────────────────────────┐
│                              Сервер WAGA (Ubuntu / Debian)                             │
│                                                                                        │
│   ┌─────────────────────────┐      ┌───────────────────────────────────────────────┐   │
│   │  Nginx (SNI :443)       │─────►│  waga-sub (127.0.0.1) · Защищённый Sub Proxy  │   │
│   │  Rate-Limit & Anti-444  │      │  Веб-карточка + правила RoscomVPN + Anti-SSRF │   │
│   └────────────┬────────────┘      └───────────────────────────────────────────────┘   │
│                │                                                                       │
│                ▼                                                                       │
│   ┌─────────────────────────┐      ┌───────────────────────────────────────────────┐   │
│   │  Xray-core v26.11.9     │◄────►│  Панель 3X-UI v3.12.0 + CLI-центр `waga`      │   │
│   │  REALITY / XHTTP / Hy2  │      │  Ed25519 Verify · AES-256 TG Backup · BBR     │   │
│   └─────────────────────────┘      └───────────────────────────────────────────────┘   │
└────────────────────────────────────────────────────────────────────────────────────────┘
```

---

## ⚡ Установка одной командой

Поддерживаются чистые серверы **Ubuntu 22.04 / 24.04 LTS** и **Debian 12 / 13** (права `root` или `sudo`).

### 1. Рекомендуемая установка с проверкой контрольных сумм и подписи Ed25519

```bash
BASE="[https://raw.githubusercontent.com/lvl853137-bot/3X-UI_Waga/main](https://raw.githubusercontent.com/lvl853137-bot/3X-UI_Waga/main)"
curl -fsSLO "$BASE/scripts/waga-install.sh" -fsSLO "$BASE/SHA256SUMS" -fsSLO "$BASE/SHA256SUMS.sig"
sha256sum -c --ignore-missing SHA256SUMS && sudo bash waga-install.sh
```

### 2. Быстрый запуск одной командой

```bash
bash <(curl -fsSL [https://raw.githubusercontent.com/lvl853137-bot/3X-UI_Waga/main/scripts/waga-install.sh](https://raw.githubusercontent.com/lvl853137-bot/3X-UI_Waga/main/scripts/waga-install.sh))
```

> [!TIP]
> После завершения установки введите в терминале команду **`waga`**, чтобы открыть интерактивный центр управления сервером.

---

## ✨ Что нового в `v1.5.7`

- **🔐 Безопасность цепочки поставок (`Supply Chain Security`):**
  - Верификация `SHA256SUMS.sig` публичным ключом **Ed25519** (`ssh-keygen -Y verify`) при установке и каждом `waga update`.
  - Встроенный механизм **Anti-Downgrade**, предотвращающий откат на более старые версии скриптов и модулей.
  - Защита от **SSRF** при подключении внешних нод (`extra_nodes.txt`) и проверке DDNS-эндпоинтов, а также безопасный парсер `ddns.env`.
- **🚀 Обновление ядер до актуальных релизов:**
  - Панель **3X-UI v3.12.0** (нативный режим ядра для AmneziaWG, усиленная изоляция процессов).
  - Ядро **Xray-core v26.11.9** (улучшенный транспорт XHTTP, оптимизация TLS/REALITY и постквантового обмена ключами).
- **🔄 Автопереключение каскадных мостов (`waga sec cascade-watch`):**
  - Фоновый watchdog проверяет доступность входного VPS (`Entry VPS`) и при блокировке оператором автоматически переключает клиентов на резервный мост.
  - Добавлен режим безопасного предпросмотра изменений **`--dry-run`** в `waga sec cascade bind`.
- **🎛 Пресеты XHTTP против ТСПУ (`waga net xhttp-preset`):**
  - Мгновенное переключение профилей `xPaddingBytes` и фрагментации под мобильный интернет (`mobile`), домашний канал (`home`) или усиленную маскировку (`stealth`).
- **📲 Веб-карточка подписки (`waga-sub`) и шифрованные бэкапы (`AES-256-CBC`):**
  - При открытии ссылки подписки в браузере отображается страница с лимитом трафика, сроком действия и кнопками импорта в один клик для **Happ**, **Incy** и **v2rayNG**.
  - Автоматическая отправка зашифрованных архивов `x-ui.db`, ключей и настроек в Telegram (`waga sec tg-backup`).
- **🖥 Улучшенный консольный интерфейс `waga`:**
  - Адаптивная отрисовка рамок под ширину терминала (`tput cols`), поддержка `NO_COLOR`, `WAGA_ASCII=1`, `--no-banner`, быстрый статус `waga status --oneline|--json` и автодополнение `waga completion bash`.

---

## 🖥 Консольный центр управления `waga`

<div align="center">
  <img src="https://raw.githubusercontent.com/lvl853137-bot/3X-UI_Waga/main/images/waga-menu.png" alt="Консольное меню WAGA VPN v1.5.7 — Центр управления сервером" width="760" style="border-radius: 10px;" />
</div>

<br/>

| Пункт меню | Раздел | Основные возможности |
| :---: | :--- | :--- |
| **`1`** | **Пользователи** | Создание и удаление клиентов, генерация ссылок и подписок, лимиты трафика и срока, импорт/экспорт базы. |
| **`2`** | **Протоколы и маскировка** | Настройка портов, подбор и ротация SNI, маршрутизация **Gemini** и **WARP**, пресеты XHTTP, брендирование подписки. |
| **`3`** | **Проверка и мониторинг** | Тест скорости канала сервера, загрузка CPU/RAM/диска, список активных подключений, глубокая диагностика. |
| **`4`** | **Защита и оптимизация** | **Fail2ban**, тюнинг ядра **BBR**, двухфакторная аутентификация **2FA**, блок SMTP, Telegram-бэкапы и каскадные туннели. |
| **`5`** | **Обновить waga и подписку** | Обновление скриптов WAGA и сервиса `waga-sub` с проверкой цифровой подписи **Ed25519**. |
| **`6`** | **Обновить панель 3X-UI** | Безопасное обновление панели **3X-UI** до проверенного релиза с сохранением базы и сертификатов. |
| **`7`** | **Автообновление** | Включение и отключение автоматического ночного обновления скриптов WAGA. |
| **`8`** | **Резервная копия** | Создание локального или зашифрованного Telegram-архива базы `x-ui.db`, ключей и настроек. |
| **`9`** | **Версии компонентов** | Сводка установленных версий **WAGA**, **3X-UI**, **Xray-core**, Nginx и системных модулей. |
| **`10`** | **Меню панели x-ui** | Переход в оригинальное консольное меню управления `x-ui`. |
| **`11`** | **Удалить WAGA с сервера** | Полная деинсталляция компонентов WAGA с предварительным созданием резервной копии. |
| **`0`** | **Выход** | Завершение работы интерактивного меню. |

---

## 🛠 Протоколы по умолчанию

| Протокол | Порт / Транспорт | Ключевые параметры | Сценарий применения |
| :--- | :--- | :--- | :--- |
| **VLESS REALITY** | `443/tcp` | `xtls-rprx-vision`, TLS 1.3 | Основной высокоскоростной транспорт с маскировкой под реальный сайт |
| **Hysteria2** | `443/udp` | `masquerade` под живой веб-ресурс | Максимальная пропускная способность на мобильных сетях и при потерях пакетов |
| **VLESS XHTTP + REALITY** | `443/tcp` | `mode=auto`, пресеты `xPaddingBytes` | Устойчивость к глубокой инспекции пакетов (ТСПУ) под видом обычного HTTP |
| **AmneziaWG** | `51821/udp` | Обфусцированный WireGuard | Быстрый нативный туннель с минимальными накладными расходами |
| **AmneziaWG 3.1** | `51822/udp` | Расширенная обфускация заголовков | Запасной UDP-протокол для сетей с жёсткой фильтрацией WireGuard |

---

## 🗺 Маршрутизация Happ и Incy по умолчанию

Сервис подписки **`waga-sub`** автоматически передаёт в HTTP-заголовках `Routing` и `Routing-Enable: 1` готовый профиль маршрутизации **RoscomVPN** для клиентов **Happ** и **Incy**:

```text
[Клиент] ──► { Happ / Incy }
                ├──► 🟢 Direct (РФ)  ──► category-ru, whitelist, microsoft, apple, steam, epicgames, riot, twitch, pinterest, faceit
                ├──► 🔵 Proxy (VPN)  ──► youtube, telegram, github, google-play, twitch-ads + все зарубежные сайты (GlobalProxy: true)
                └──► 🔴 Block        ──► win-spy, torrent, category-ads
```

- **🌐 DNS:** DoH `77.88.8.8` для российских доменов + DoH `8.8.8.8` для зарубежных ресурсов, а также статические записи `lkfl2.nalog.ru` и `lknpd.nalog.ru`.
- **🟢 Direct (напрямую без VPN):** `geosite:private`, `geosite:category-ru`, `geosite:whitelist`, `microsoft`, `apple`, `steam`, `epicgames`, `riot`, `twitch`, `pinterest`, `faceit`, `geoip:private`, `geoip:direct`.
- **🔵 Proxy (через сервер):** `youtube`, `telegram`, `github`, `google-play`, `twitch-ads` и весь остальной зарубежный трафик.
- **🔴 Block (блокировка):** `geosite:win-spy`, `geosite:torrent`, `geosite:category-ads`.
- **⚙️ Настройка:** `waga → 2 → 15` (`waga net happ`) или файл `/etc/waga-sub/happ_routing.txt` (поддерживается собственная ссылка `happ://routing/...` или значение `off` для отключения).

---

## 🤖 Встроенные домены Gemini

Автоматически добавляются в `xrayTemplateConfig` панели **3X-UI**, в правила `/etc/waga-sub/rules.yaml` и в генератор конфигураций для роутеров (`tools/`):

- `geosite:google-gemini`
- `domain:gemini.google.com`
- `domain:aistudio.google.com`
- `domain:generativelanguage.googleapis.com`
- `domain:alkalimining-pa.googleapis.com`
- `domain:proactivebackend-pa.googleapis.com`

---

## 🎮 Справочник CLI-команд (`waga`)

| Команда | Назначение |
| :--- | :--- |
| `waga` / `waga --no-banner` | Запуск интерактивного консольного центра управления |
| `waga status [--oneline\|--json]` | Вывод статуса `x-ui`, версии `Xray`, онлайна, срока TLS и ресурсов сервера |
| `waga update` | Обновление скриптов с верификацией подписи **Ed25519** и защитой от даунгрейда |
| `waga check --deep` / `waga fix` | Глубокая проверка конфигурации и автоматическое исправление типовых проблем |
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
🔐 Release Sign (waga update)       ──► Проверка SHA256SUMS + Ed25519 подписи при каждом обновлении
📦 TG Backup (waga sec tg-backup)   ──► Ежедневные зашифрованные AES-256-CBC бэкапы в Telegram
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

### 2. Автопривязка инбаундов и автопереключение при сбое (`v1.5.7`)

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
3. **Подбирайте актуальный SNI** (`waga sec sni-auto`) для VLESS REALITY / XHTTP, поддерживающий TLS 1.3 и HTTP/2 без перенаправлений.
4. **Держите резервные транспорты в подписке:** сочетайте `VLESS REALITY`, `VLESS XHTTP` (`waga net xhttp-preset mobile`) и `Hysteria2` для устойчивости при избирательном троттлинге TCP или UDP.

---

<div align="center">
  <sub>🚀 WAGA Project · Дядя Вова VPN · Open-Source Server Automation</sub>
</div>