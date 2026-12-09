<div align="center">

<!-- Обложка проекта -->
<img src="https://raw.githubusercontent.com/lvl853137-bot/3X-UI_Waga/main/images/banner.webp" alt="WAGA · Дядя Вова VPN Banner" width="900" style="border-radius: 12px;" />

# 🚀 WAGA · Дядя Вова VPN `v1.5.5`

[![Core](https://img.shields.io/badge/Xray-v26.11.9-00B4D8?style=for-the-badge&logo=go&logoColor=white)](https://github.com/XTLS/Xray-core)
[![Panel](https://img.shields.io/badge/3X--UI-v3.12.0-7B2CBF?style=for-the-badge&logo=linux&logoColor=white)](https://github.com/MHSanaei/3x-ui)
[![OS](https://img.shields.io/badge/OS-Ubuntu_22.04%2F24.04_%7C_Debian_12%2F13-E95420?style=for-the-badge&logo=ubuntu&logoColor=white)](#)
[![Security](https://img.shields.io/badge/Signed-Ed25519_%2B_SHA256-2EC4B6?style=for-the-badge&logo=shieldsdotio&logoColor=white)](#)

</div>

> [!WARNING]
> 🔴 **Проект – набор скриптов с открытым кодом.** **Он не оказывает услуг связи и не предоставляет доступ к серверам. Вы ставите его на собственный сервер и сами отвечаете за соблюдение законодательства своей страны. Проект создан в образовательных целях.**

---

> **WAGA** — это не просто «ещё один скрипт установки VPN», а полноценный **центр управления личным сервером** на базе **3X-UI v3.12.0 + Xray v26.11.9 + Nginx (SNI 443) + waga-sub**.
>
> Забудьте о часах ручной настройки конфигов, сертификатов, фаервола и подписок. **WAGA** разворачивает всё за пару минут одной командой и берёт на себя самое сложное:
>
> - 🛡 **Обход ТСПУ и мобильных блокировок** — маскировка под реальные сайты (VLESS Reality / XHTTP), запасной UDP-транспорт (Hysteria2 / AmneziaWG), **каскадные мосты между VPS** с автопереключением (`cascade-watch`) и пресетами XHTTP.
> - 🔐 **Криптографическая защита обновлений и бэкапов** — релизы подписываются ключом **Ed25519** (`SHA256SUMS.sig`), а резервные копии шифруются в AES-256-CBC и отправляются в Telegram.
> - 🗺 **Умная маршрутизация и веб-подписка из коробки** — клиенты **Happ** и **Incy** получают правила `RoscomVPN`, а при открытии ссылки подписки в браузере открывается страница с остатком трафика и кнопками импорта в один клик.
> - 🖥 **Адаптивная панель управления в терминале** — живая строка состояния сервера, выбор пунктов одной клавишей без Enter, поддержка `80×24`, `NO_COLOR`, `--no-banner` и режим `waga status`.

```text
 ┌────────────────────────────────────────────────────────────────────────────┐
 │ WAGA · Дядя Вова VPN v1.5.5                                                │
 └────────────────────────────────────────────────────────────────────────────┘
 x-ui ● работает   Xray v26.11.9   онлайн 14   сертификат 62 дн.
 CPU 8%   RAM 41%   диск 41%   uptime 23 д.
 ──────────────────────────────────────────────────────────────────────────────

  УПРАВЛЕНИЕ
   1  Пользователи           добавить, ссылки, лимиты, импорт БД
   2  Протоколы              порты, SNI, Gemini, WARP, XHTTP
   3  Мониторинг             тест скорости, ресурсы, онлайн
   4  Защита                 Fail2ban, BBR, 2FA, каскад, бэкап TG

  ОБСЛУЖИВАНИЕ
   5  Обновить waga          ↑ 1.5.5 доступна
   6  Обновить 3X-UI         проверенная версия с сохранением
   7  Автообновление         выкл
   8  Резервная копия        архив базы, ключей и настроек
   9  Версии компонентов

  СИСТЕМА
  10  Меню x-ui              оригинальное консольное меню
  11  Удалить WAGA           ⚠ полная очистка с бэкапом
   0  Выход

 ──────────────────────────────────────────────────────────────────────────────
 Главное  ·  Пункт [0-11]  ·  ? справка  ·  q выход
```

---

## ⚡ Установка одной командой

Поддерживаются **Ubuntu 22.04 / 24.04** и **Debian 12 / 13**:

### Рекомендуемая установка с проверкой цифровой подписи Ed25519

```bash
BASE="https://raw.githubusercontent.com/lvl853137-bot/3X-UI_Waga/main"
curl -fsSLO "$BASE/scripts/waga-install.sh" -fsSLO "$BASE/SHA256SUMS" -fsSLO "$BASE/SHA256SUMS.sig"
sha256sum -c --ignore-missing SHA256SUMS && sudo bash waga-install.sh
```

### Быстрый запуск одной командой

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/lvl853137-bot/3X-UI_Waga/main/scripts/waga-install.sh)
```

---

## ✨ Что нового в `v1.5.5`

- **🖥 Новый консольный интерфейс `waga`:**
  - Адаптивная ширина рамок (`60–100` колонок по `tput cols`) без разъезжающихся границ и запасной режим `WAGA_ASCII=1` (`+--+`) для простых терминалов.
  - Большой баннер отображается только при высоте терминала от 35 строк; добавлены флаг `--no-banner` и переменная `WAGA_BANNER=0`.
  - Живая строка состояния над меню (`x-ui`, версия `Xray`, онлайн, срок TLS-сертификата, CPU, RAM, диск, uptime) с цветовой индикацией проблем и уважением `NO_COLOR`.
  - Ввод пунктов одной клавишей без Enter (с поддержкой двузначных `10`/`11`), «хлебные крошки», клавиши `q` (выход) и `?` (справка), а также подтверждение удаления словом.
  - Новая команда `waga status` (`--oneline` / `--json`) для скриптов и мониторинга + bash-автодополнение (`waga completion bash`).
- **🚀 Обновление ядер до актуальных финальных релизов:** панель **3X-UI v3.12.0** (поддержка native kernel-mode для AmneziaWG и усиленный sandbox) + ядро **Xray-core v26.11.9** (постквантовое шифрование VLESS, улучшенный XHTTP).
- **🔄 Автопереключение каскадных мостов (`waga sec cascade-watch`):** фоновый watchdog проверяет доступность входного VPS каждую минуту и переключает клиентов на резервный мост при блокировке основного.
- **📲 Веб-страница подписки для браузера (`waga-sub`):** при открытии ссылки подписки в браузере пользователь видит карточку с остатком трафика, сроком действия и кнопками импорта в **Happ**, **Incy** и **v2rayNG**.
- **🔐 Зашифрованные авто-бэкапы в Telegram (`waga sec tg-backup`):** ежедневное резервное копирование `x-ui.db`, конфигураций `waga-sub` и ключей в AES-256-CBC с отправкой в ваш Telegram.
- **🎛 Пресеты XHTTP против ТСПУ (`waga net xhttp-preset`):** быстрое переключение параметров `xPaddingBytes` и фрагментации под мобильные сети (`mobile`), домашний интернет (`home`) или усиленную маскировку (`stealth`).
- **🛡 Подпись релизов Ed25519 и харденинг:** проверка `SHA256SUMS.sig` при `waga update`, безопасный парсер `ddns.env` и режим `--dry-run` в `waga sec cascade bind`.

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
| `waga` / `waga --no-banner` | Интерактивное консольное меню (ввод одной клавишей без Enter) |
| `waga status [--oneline\|--json]` | Строка состояния сервера (`x-ui`, `Xray`, онлайн, сертификат, CPU/RAM/диск) |
| `waga update` | Обновление скриптов с проверкой цифровой подписи Ed25519 |
| `waga check --deep` / `waga fix` | Диагностика сервера и безопасное автоисправление |
| `waga net gemini ipv4\|warp\|direct` | Переключение маршрута доменов Gemini |
| `waga net awg classic\|mid\|full` | Переключение уровня обфускации AmneziaWG |
| `waga net xhttp-preset mobile\|home\|stealth` | Пресеты паддинга и фрагментации XHTTP против ТСПУ |
| `waga net happ` | Баннер `announce.txt`, внешние ноды `extra_nodes.txt` и маршрутизация Happ/Incy |
| `waga speed` / `waga res` / `waga online` | Тест скорости, ресурсы сервера и активные подключения |
| `waga completion bash` | Вывод скрипта автодополнения подкоманд для Bash |
| `waga backup` / `waga uninstall` | Резервная копия и полное удаление |

---

## 🛡 Защита и оптимизация сервера (`waga → 4` / `waga sec`)

```text
🔐 Release Sign (waga update)       ──► Проверка SHA256SUMS + Ed25519 подписи при каждом обновлении
📦 TG Backup (waga sec tg-backup)   ──► Ежедневные зашифрованные AES-256 бэкапы в Telegram
🛡 Fail2ban (waga sec fail2ban)     ──► Джейлы sshd + nginx (без ложных банов по 404) + ignoreip
🚀 sysctl (waga sec sysctl)         ──► BBR + fq, UDP-буферы 16 МБ (rmem_max/wmem_max), защита TCP
🔄 Updates (waga sec updates)       ──► Автообновления безопасности ОС без перезагрузки
🌐 Domain (waga sec domain)         ──► DDNS (DuckDNS / HTTPS URL с валидацией) + продление TLS
🧱 Nginx (ratelimit / headers)      ──► CGNAT-лимиты (20r/s, burst 40, conn 60) и тихий сброс 444
🔑 2FA (waga sec 2fa)               ──► Вход в панель 3X-UI по TOTP-коду с телефона
🚇 Tunnel (waga sec tunnel)         ──► SSH-туннель между VPS: TCP-проброс (relay) и обратный (reverse)
🚦 Anti-Abuse (smtp/sni/ip-check)   ──► Блок SMTP 25/465/587, ротация SNI (sni-auto), проверка IP по DNSBL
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

### 2. Автопривязка инбаундов и автопереключение (`v1.5.5`)

```bash
# Предпросмотр изменений без записи в базу
waga sec cascade bind bridge.example.com 8443 REALITY --dry-run

# Применить к инбаундам, содержащим "REALITY" в названии
waga sec cascade bind bridge.example.com 8443 REALITY

# Включить автопереключение на резервный входной VPS при сбое основного
waga sec cascade-watch on bridge1.example.com:8443 bridge2.example.com:8443 REALITY
```

---

## 📡 Рекомендации против блокировок мобильных операторов

1. **Используйте каскад с failover (`Entry VPS → Exit VPS`)** для проблемных локаций: клиенты подключаются к стабильному входному IP/домену, а при блокировке автоматически переключаются на резервный вход.
2. **Включите тюнинг ядра** (`waga sec sysctl on` — BBR + UDP 16 МБ) на обоих серверах.
3. **Подбирайте чистый SNI** для VLESS REALITY / XHTTP (`waga sec sni-auto`), реально отвечающий по TLS 1.3.
4. **Комбинируйте транспорты:** держите в подписке `Hysteria2` и `VLESS XHTTP` (`waga net xhttp-preset mobile`) как запасные варианты на случай троттлинга TCP или UDP отдельным оператором.

---

<div align="center">
  <sub>🚀 WAGA Project · Дядя Вова VPN</sub>
</div>
