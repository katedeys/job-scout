#!/bin/bash
# Sets the bot's command menu (the "Menu" button) for Ekaterina's chat only; invited users see no menu.
# Run once after changing commands: scout/set_commands.sh
cd "$(dirname "$0")/.." || exit 1
source secrets/telegram.env
cmds='[
 {"command":"more","description":"➕ Ещё 10 вакансий"},
 {"command":"evgeny","description":"👤 Что Евгений писал сегодня"},
 {"command":"mode","description":"Какой сейчас режим поиска"},
 {"command":"dream","description":"🎯 Только мечта: DE/AT"},
 {"command":"support","description":"🌿 Режим поддержки: пн и ср"},
 {"command":"active","description":"⚡ Активный режим: каждый день"},
 {"command":"vac","description":"📥 Разобрать вакансию: /vac ссылка или текст"}
]'
scope=$(jq -cn --arg c "$TELEGRAM_CHAT_ID" '{type:"chat", chat_id:($c|tonumber)}')
curl -s -K <(printf 'url = "https://api.telegram.org/bot%s/setMyCommands"\n' "$TELEGRAM_BOT_TOKEN") \
  --data-urlencode "commands=$cmds" --data-urlencode "scope=$scope" | jq -c .
# menu button shows the command list in this chat
curl -s -K <(printf 'url = "https://api.telegram.org/bot%s/setChatMenuButton"\n' "$TELEGRAM_BOT_TOKEN") \
  --data-urlencode "chat_id=$TELEGRAM_CHAT_ID" --data-urlencode 'menu_button={"type":"commands"}' | jq -c .
