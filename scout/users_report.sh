#!/bin/bash
# /users (or /evgeny) in Ekaterina's chat: what invited users wrote today, without calling Claude.
# Per user: messages today, the last few exchanges (cut short) and resume facts captured today.
cd "$(dirname "$0")/.." || exit 1
today=$(date +%F); out=scout/data/out/users_report.html
{
  n=$(jq 'length' secrets/users.json 2>/dev/null || echo 0)
  [ "$n" -eq 0 ] && echo "Приглашённых пользователей пока нет."
  jq -r 'to_entries[] | "\(.value.name)\t\(.value.dir)\t\(.value.daily_limit // 25)"' secrets/users.json 2>/dev/null |
  while IFS=$'\t' read -r name dir limit; do
    log="$dir/chat.jsonl"
    printf '👤 <b>%s</b>\n' "$(jq -rn --arg s "$name" '$s|@html')"
    if [ ! -s "$log" ]; then echo "Пока не писал."; echo; continue; fi
    used=$(jq -s --arg d "$today" '[.[] | select(.role=="user" and (.ts|startswith($d)))] | length' "$log")
    last=$(tail -n 1 "$log" | jq -r '.ts | .[5:10] + " " + .[11:16]')
    printf 'Сегодня сообщений: %s из %s · последнее: %s\n\n' "$used" "$limit" "$last"
    tail -n 8 "$log" | jq -r '(.ts[11:16]) + " " + (if .role=="user" then "🗣 " else "🤖 " end)
      + ((.text | gsub("\\s+"; " ")) as $t | if ($t|length) > 140 then $t[0:140] + "…" else $t end | @html)'
    f=$(grep -F "($today)" "$dir/facts.md" 2>/dev/null)
    [ -n "$f" ] && printf '\n📝 <b>Новые факты для резюме</b>\n%s\n' "$(jq -Rrs '@html' <<<"$f")"
    echo
  done
} > "$out"
scout/send_tg.sh "$out" >/dev/null
