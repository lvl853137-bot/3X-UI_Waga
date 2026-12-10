# Changelog

Все заметные изменения проекта **WAGA · Дядя Вова VPN** документируются в этом файле.

## [1.6.9] - 2026-12-10
### Исправлено и усилено (Final Integration Hardening)
- **0037 · Атомарное обновление всех 9 компонентов и ротация ключей:** `cmd_update` разворачивает и проверяет по SHA-256 и версии все 9 файлов релиза (`waga.sh`, `waga-install.sh`, `waga-sub.py`, `backup_crypto.py`, `core-compat.sh`, `waga_bot.py`, `domains.json`, `routing.json`, `VERSION`) с автоматическим откатом при сбое; добавлена криптографическая миграция `/etc/waga/allowed_signers` (`waga_migrate_allowed_signers`), подтверждаемая подписью действующего доверенного ключа.
- **0038 · Изоляция прав `/var/lib/waga` и `/var/lib/waga-bot`:** каталог `/var/lib/waga/sentinel` (`0755`) и `dead_nodes.list` (`0644`) отделены от состояния бота `/var/lib/waga-bot/bot_offset` (`0750 waga-bot:waga-bot`), устраняя конфликт прав с `DynamicUser=yes` в `waga-sub` и обеспечивая надёжное сохранение `update_id` с логированием ошибок.
- **0039 · Честный статус `UNKNOWN` для UDP/QUIC в Sentinel:** удалён ложноположительный UDP-зонд по таймауту; транспорты `udp`/`quic`/`hysteria2`/`amneziawg` помечаются как `UNKNOWN` в `unknown_nodes.list` и не удаляются ошибочно из подписок.
- **0040 · Единый Telegram Backup, SQLite Python-fallback и проверка YAML:** `waga sec tg-backup` объединён с `/etc/waga/tg.env` и `waga-tg-backup.{service,timer}` без передачи токена в CLI; добавлен Python `sqlite3` fallback для `PRAGMA integrity_check`; `_waga_filter_clash_yaml_nodes` проверяет целостность `proxy-groups` и `rules` и безопасно возвращает исходный профиль при неразрешимых ссылках.
- **0041 · Обязательные ShellCheck и Bats в CI/CD:** в `ci.yml` и `release.yml` включена обязательная установка и запуск `shellcheck` и `bats` перед сборкой и подписью релиза.

## [1.6.8] - 2026-12-10
### Добавлено и исправлено
- Исправлен shebang в `scripts/waga.sh`, согласована версия `1.6.8`, подключён ограниченный пул потоков HTTP-сервера (`_WagaBoundedThreadingHTTPServer`), изоляция кэша по `User-Agent`/формату и фильтрация Clash/Mihomo YAML.
- Включены `tools/waga_bot.py` в манифест из 9 файлов релиза и интеграция `waga-bot.service` / `waga-sentinel` CLI.

## [1.6.0 - 1.6.7] - 2026-12-09
### Добавлено
- Шифрование резервных копий в формате **AES-256-GCM (`GCM2`)** через `tools/backup_crypto.py` с проверкой целостности SQLite Online Backup API.
- Четырёхуровневый движок самовосстановления **Sentinel** с защитой от циклов перезапуска (anti-loop) и двусторонний Telegram-бот управления.

## [1.5.2] - 2026-12-09
### Добавлено
- **Двухшаговая верификация установщика:** проверка `SHA256SUMS` и Ed25519-подписи `SHA256SUMS.sig` перед запуском скриптов установки.
- **Ротация ключей подписи (`WAGA_SIGNERS`):** поддержка списка из двух публичных ключей (основной релизный + резервный офлайн-ключ).
- **Набор автотестов `bats` (`tests/waga_core.bats`):** тестирование сравнения версий, валидаторов доменов/портов/IPv4, JSON-статуса и bash-автодополнения в CI.
- **Документация репозитория и автоматизация:** добавлены `CHANGELOG.md`, `SECURITY.md`, `CONTRIBUTING.md`, `NOTICE.md` и `.github/dependabot.yml`.

## [1.5.1] - 2026-12-09
### Изменено
- **Новый адаптивный TUI-интерфейс `waga`:** динамическая ширина рамок (`60–100` колонок по `tput cols`), запасной ASCII-режим (`WAGA_ASCII=1`), поддержка `NO_COLOR`, `--no-banner` и `WAGA_BANNER=0`.
- **Живая строка состояния (`waga status`):** статус `x-ui`, версия `Xray`, онлайн, срок TLS-сертификата, CPU, RAM, диск и uptime (поддержка `--oneline` и `--json`).
- **Быстрый ввод одной клавишей без Enter:** поддержка двузначных пунктов (`10`/`11`), «хлебные крошки», клавиши `q` и `?`, подтверждение удаления контрольным словом и `waga completion bash`.

## [1.5.0] - 2026-12-08
### Добавлено
- Обновление ядер до **3X-UI v3.12.0** и **Xray-core v26.11.9**.
- Фоновый watchdog автопереключения каскадных мостов (`waga sec cascade-watch`).
- Веб-страница подписки для браузера (`waga-sub`) с остатком трафика и кнопками импорта в Happ, Incy и v2rayNG.
- Зашифрованные ежедневные авто-бэкапы AES-256-CBC в Telegram (`waga sec tg-backup`).
- Пресеты XHTTP против ТСПУ (`waga net xhttp-preset mobile|home|stealth`).
- Подпись релизов Ed25519 (`SHA256SUMS.sig`) и режим `--dry-run` в `waga sec cascade bind`.
