#!/bin/bash
# Answers Ekaterina's free-text message in the bot with headless Claude, so she can work from the phone.
# Usage: kate_chat.sh <message_file>   (DRY_RUN=1 prints the reply and the actions instead of doing them)
# Context: scout/kate_chat_prompt.md + private/kate/brief.md (job-search summary, not in git) + tracker jobs in progress
# + upcoming reminders + the last 12 messages (scout/data/kate_chat.jsonl). No tools: the reply can only ask for actions
# through "#..." lines, which this script checks and carries out (reminder, tracker note or status, vacancy queue).
cd "$(dirname "$0")" || exit 1
source ../secrets/telegram.env
msg_file=$1
log=data/kate_chat.jsonl; brief=../private/kate/brief.md
limit=60; hourly=20; model=sonnet
API="https://api.telegram.org/bot$TELEGRAM_BOT_TOKEN"

send() { # plain text, no parse_mode: the model's reply is never treated as markup
  if [ -n "$DRY_RUN" ]; then printf -- '--- reply ---\n%s\n' "$1"; return; fi
  curl -s -K <(printf 'url = "%s/sendMessage"\n' "$API") --data-urlencode "chat_id=$TELEGRAM_CHAT_ID" \
    --data-urlencode "disable_web_page_preview=true" --data-urlencode "text=${1:0:4000}" >/dev/null
}

lock=/tmp/getrich_kate_chat.lock
for _ in $(seq 1 60); do mkdir "$lock" 2>/dev/null && break; sleep 3; done
trap 'rmdir "$lock" 2>/dev/null' EXIT

text=$(head -c 16000 "$msg_file" | iconv -f UTF-8 -t UTF-8 -c 2>/dev/null); rm -f "$msg_file"
today=$(TZ=Asia/Almaty date +%F); hour=$(TZ=Asia/Almaty date +%FT%H)
used=0; used_h=0
[ -s "$log" ] && { used=$(jq -s --arg d "$today" '[.[] | select(.role=="user" and (.ts|startswith($d)))] | length' "$log")
                   used_h=$(jq -s --arg h "$hour" '[.[] | select(.role=="user" and (.ts|startswith($h)))] | length' "$log"); }
if [ "$used" -ge "$limit" ] || [ "$used_h" -ge "$hourly" ]; then
  send "Лимит сообщений на сейчас исчерпан ($used_h за час, $used за день), чтобы не съесть подписку. Продолжим позже или на компьютере."
  exit 0
fi
jq -cn --arg t "$text" --arg ts "$(TZ=Asia/Almaty date +%FT%T)" '{role:"user", text:$t, ts:$ts}' >> "$log"
[ -z "$DRY_RUN" ] && curl -s -K <(printf 'url = "%s/sendChatAction"\n' "$API") --data-urlencode "chat_id=$TELEGRAM_CHAT_ID" --data-urlencode "action=typing" >/dev/null

prompt=$(mktemp); {
  cat kate_chat_prompt.md
  printf '\nСейчас в Астане: %s\n' "$(TZ=Asia/Almaty date '+%F %H:%M, %A')"
  [ -s "$brief" ] && { printf '\n=== Выжимка по поиску работы ===\n'; cat "$brief"; }
  printf '\n=== Вакансии в работе (трекер) ===\n'
  ./tracker.sh query jobs '.status=="interview" or .status=="offer"' 2>/dev/null | jq -r '.[] | "\(.id) | \(.company) — \(.title) | \(.status)\n  \((.notes // "") | split("\n") | .[-3:] | join("\n  "))"'
  printf 'Откликнулась, ждём ответа (последние 15):\n'
  ./tracker.sh query jobs '.status=="applied"' 2>/dev/null | jq -r 'sort_by(.applied_at // .added) | reverse | .[:15][] | "\(.id) | \(.company) — \(.title) | \((.applied_at // .added // "")[:10])"'
  printf '\n=== Ближайшие напоминания ===\n'
  awk 1 reminders.tsv data/reminders_chat.tsv 2>/dev/null | awk -F'\t' -v t="$today" '$1 ~ /^20..-..-..$/ && $1 >= t {print $1, $2, substr($3,1,120)}' | sort | head -10
  printf '\n=== Последние сообщения (старые сверху) ===\n'
  tail -n 12 "$log" | jq -r '(if .role=="user" then "Катя" else "Ты" end) + ": " + .text'
  printf '\n\nОтветь на последнее сообщение Кати.\n'
} > "$prompt"

CLAUDE=${CLAUDE_BIN:-}; [ -z "$CLAUDE" ] && CLAUDE=$(command -v claude || { [ -x "$HOME/.local/bin/claude" ] && echo "$HOME/.local/bin/claude"; } || ls -t "$HOME"/Library/Application\ Support/Claude/claude-code/*/*/claude.app/Contents/MacOS/claude 2>/dev/null | head -1)
work=$(mktemp -d)
reply=$(cd "$work" && perl -e 'alarm shift; exec @ARGV' 240 "$CLAUDE" -p --model "$model" --tools "" --strict-mcp-config --mcp-config '{"mcpServers":{}}' \
  --disable-slash-commands --no-session-persistence < "$prompt" 2>>"$OLDPWD/data/listener.log") || reply=""
rm -rf "$work" "$prompt"
[ -z "$reply" ] && { send "Не получилось ответить, попробуй ещё раз чуть позже."; exit 0; }

# actions requested by the reply; each is validated, failures are reported instead of done silently
done_msgs=""
while IFS= read -r line; do
  case "$line" in
    "#напомнить "*)
      read -r d t rest <<<"${line#\#напомнить }"
      if [[ $d =~ ^20[0-9]{2}-[01][0-9]-[0-3][0-9]$ && $t =~ ^[0-2][0-9]:[0-5][0-9]$ && -n $rest && ! $d < $today ]]; then
        rest=$(tr -d '\t' <<<"$rest" | sed 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g')
        [ -z "$DRY_RUN" ] && printf '%s\t%s\t⏰ %s\n' "$d" "$t" "$rest" >> data/reminders_chat.tsv
      else done_msgs+=$'\n'"⚠️ Не смогла поставить напоминание: «${line#\#напомнить }». Напиши дату и время ещё раз."; fi ;;
    "#заметка "*)
      read -r id note <<<"${line#\#заметка }"
      if ./tracker.sh get jobs "$id" >/dev/null 2>&1 && [ -n "$note" ]; then
        old=$(./tracker.sh get jobs "$id" | jq -r '.notes // ""')
        new=$(jq -n --arg o "$old" --arg n "$(TZ=Asia/Almaty date +%d.%m) — $note" '{notes: (if $o == "" then $n else $o + "\n" + $n end)}')
        [ -z "$DRY_RUN" ] && ./tracker.sh update jobs "$id" "$new" >/dev/null
      else done_msgs+=$'\n'"⚠️ Не нашла в трекере вакансию $id, заметку не записала."; fi ;;
    "#статус "*)
      read -r id st _ <<<"${line#\#статус }"
      if ./tracker.sh get jobs "$id" >/dev/null 2>&1 && [[ $st =~ ^(applied|interview|offer|rejected|skipped)$ ]]; then
        [ -z "$DRY_RUN" ] && ./tracker.sh update jobs "$id" "$(jq -cn --arg s "$st" '{status:$s}')" >/dev/null
      else done_msgs+=$'\n'"⚠️ Не смогла сменить статус: «${line#\#статус }»."; fi ;;
    "#вакансия"*)
      url=$(grep -oE 'https?://[^[:space:]]+' <<<"$text" | head -1)
      [ -z "$DRY_RUN" ] && jq -cn --arg url "$url" --arg text "$text" --arg ts "$(date -u +%FT%TZ)" \
        '{type:"vacancy", id:("tg-"+($ts|gsub("[^0-9]";""))), url:$url, text:$text, ts:$ts}' >> data/ondemand.jsonl ;;
  esac
done < <(grep -E '^#(напомнить|заметка|статус|вакансия)' <<<"$reply")
[ -n "$DRY_RUN" ] && { printf -- '--- actions ---\n'; grep -E '^#(напомнить|заметка|статус|вакансия)' <<<"$reply"; }
reply=$(grep -vE '^#(напомнить|заметка|статус|вакансия)' <<<"$reply")$done_msgs

jq -cn --arg t "$reply" --arg ts "$(TZ=Asia/Almaty date +%FT%T)" '{role:"assistant", text:$t, ts:$ts}' >> "$log"
send "$reply"
