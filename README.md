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
bash <(curl -fsSL [https://raw.githubusercontent.com/lvl853137-bot/3X-UI_Waga/main/scripts/waga-install.sh](https://raw.githubusercontent.com/lvl853137-bot/3X-UI_Waga/main/scripts/waga-install.sh))