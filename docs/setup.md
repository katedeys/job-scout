# Установка на новом компьютере

## Что нужно

- macOS с Google Chrome (рендер PDF и проверки страниц в headless-режиме).
- Command Line Tools: `xcode-select --install` (git и стандартные утилиты).
- `jq` и `curl`: curl есть в macOS, jq поставляется в macOS 15+ или ставится отдельно.
- Приложение Claude (Code) с коннекторами Gmail и Claude Docs.

## Шаги

1. Клонировать репозиторий в `~/job scout` (пути в скриптах и `getrich.plist` рассчитаны на `/Users/katedeys/job scout`; на другом пользователе поправь их).
2. Создать секреты:
   ```bash
   cp secrets/telegram.env.example secrets/telegram.env
   # вписать TELEGRAM_BOT_TOKEN и TELEGRAM_CHAT_ID
   ```
   Chat id можно узнать скриптом `scout/tg_setup.sh` после того, как написала боту /start.
3. Создать папку данных: `mkdir -p scout/data/out/pdf`.
4. Запустить слушатель: `scout/install_listener.sh`.
5. В приложении Claude создать запланированную задачу `job-scout-daily`, каждый день в 9:05, промпт: «Run the daily job scout: follow /Users/katedeys/job scout/scout/DAILY.md exactly».
6. Проверить сбор: `cd scout && ./fetch_jobs.sh` — в конце строка `fetched_total=… relevant=… new=…`.

## Проверка, что всё работает

- `launchctl list | grep getrich` — слушатель жив.
- Написать боту `/more` — должен ответить.
- На следующее утро в `scout/data/runs.log` появится строка за день.

## Семейный VPN и Telegram-прокси на сервере (с 10.12)

Вход: `ssh kate@5.222.95.133` (только этот пользователь; перебор логинов включает временный бан SSH). На сервере 5.222.95.133 работают три сервиса, все замаскированы под один сайт `5-222-95-133.sslip.io`. Это бесплатное имя, которое указывает на сам сервер, с настоящим сертификатом Let's Encrypt:
- **caddy**: сайт-маскировка на :9443 (снаружи закрыт) и :80 для продления сертификата;
- **xray**: VPN VLESS-Reality на :443, свой ключ на каждого человека (`/etc/xray/clients/<имя>.txt`), конфиг `/etc/xray/config.json`;
- **mtg**: Telegram-прокси MTProto на :8443, фронтинг на локальный сайт, конфиг `/etc/mtg/config.toml`.

Сторож `ops/vpn_watchdog.sh` (на сервере `~/vpn_watchdog.sh`, cron каждые 10 минут) перезапускает упавший сервис и пишет в бот. Ссылки и QR-коды лежат локально в `secrets/vpn/`, в git не попадают.
Как добавить человека: новый `xray uuid` → добавить клиента в `config.json` с его `email` → `systemctl restart xray` → собрать ссылку по образцу из `clients/`.
