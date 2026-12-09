#!/bin/bash
# Buttons under digest vacancies for invited users: "ua:<id>" asks Claude to review the vacancy,
# "un:<id>" records "not interesting". Both go to <dir>/digest_feedback.jsonl (the user's own labels).
# Usage: user_callback.sh <chat_id> <callback_data> <callback_id> <message_id>
cd "$(dirname "$0")/.." || exit 1
source secrets/telegram.env
chat=$1; data=$2; cb=$3; mid=$4
user=$(jq -c --arg c "$chat" '.[$c] // empty' secrets/users.json 2>/dev/null); [ -z "$user" ] && exit 0
dir=$(jq -r .dir <<<"$user"); API="https://api.telegram.org/bot$TELEGRAM_BOT_TOKEN"
act=${data%%:*}; id=$(tr -cd '0-9' <<<"${data#*:}")
answer() { curl -s -K <(printf 'url = "%s/answerCallbackQuery"\n' "$API") --data-urlencode "callback_query_id=$cb" ${1:+--data-urlencode "text=$1"} >/dev/null; }
mark() { [ -n "$mid" ] && curl -s -K <(printf 'url = "%s/editMessageReplyMarkup"\n' "$API") --data-urlencode "chat_id=$chat" \
  --data-urlencode "message_id=$mid" --data-urlencode "reply_markup={\"inline_keyboard\":[[{\"text\":\"$1\",\"callback_data\":\"noop\"}]]}" >/dev/null; }
case "$act" in
  un) answer "Понял, такие показывать реже"; mark "👎 Мимо"
      jq -cn --arg id "$id" --arg ts "$(date +%FT%T)" '{id:$id, action:"skip", ts:$ts}' >> "$dir/digest_feedback.jsonl" ;;
  ua) answer "Читаю вакансию…"; mark "🔍 Разбираю"
      jq -cn --arg id "$id" --arg ts "$(date +%FT%T)" '{id:$id, action:"open", ts:$ts}' >> "$dir/digest_feedback.jsonl"
      f=$(mktemp)
      { echo "Разбери, пожалуйста, вакансию из подборки:"; python3 -I scout/user_digest.py vacancy "$id" 2>/dev/null | head -c 9000; } > "$f"
      exec scout/user_chat.sh "$chat" "$f" ;;
  *) answer ;;
esac
