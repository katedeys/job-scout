#!/bin/bash
# Sends an invited user a vacancy digest: a short intro, then one message per vacancy with
# "🔍 Разобрать" / "👎 Мимо" buttons (handled by user_callback.sh). Scoring is rules only (user_digest.py).
# Usage: user_digest.sh <chat_id>   — sends only if the resume is on hh (<dir>/resume_done) and the last
# digest was at least every_days ago; FORCE=1 skips both checks, DRY_RUN=1 prints instead of sending.
cd "$(dirname "$0")/.." || exit 1
source secrets/telegram.env
chat=$1
user=$(jq -c --arg c "$chat" '.[$c] // empty' secrets/users.json 2>/dev/null); [ -z "$user" ] && exit 0
dir=$(jq -r .dir <<<"$user"); [ -s "$dir/digest.json" ] || exit 0
every=$(jq -r '.every_days // 2' "$dir/digest.json"); log="$dir/digest_log.jsonl"
if [ -z "$FORCE" ]; then
  [ -e "$dir/resume_done" ] || exit 0
  last=$( [ -s "$log" ] && tail -n 1 "$log" | jq -r .date || echo 1970-01-01)
  [ $(( ( $(date +%s) - $(date -d "$last" +%s) ) / 86400 )) -lt "$every" ] && exit 0
fi
res=$(python3 -I scout/user_digest.py pick "$dir" ${DRY_RUN:+--dry}) || exit 1
n=$(jq '.items | length' <<<"$res"); [ "$n" -eq 0 ] && exit 0
API="https://api.telegram.org/bot$TELEGRAM_BOT_TOKEN"
send() { # $1 text, $2 reply_markup (optional)
  if [ -n "$DRY_RUN" ]; then printf -- '--- %s\n%s\n' "${2:+[кнопки]}" "$1"; return; fi
  curl -s -K <(printf 'url = "%s/sendMessage"\n' "$API") --data-urlencode "chat_id=$chat" \
    --data-urlencode "disable_web_page_preview=true" --data-urlencode "text=$1" ${2:+--data-urlencode "reply_markup=$2"} >/dev/null
}
intro="Подборка вакансий: $n штук, отобраны под ваш опыт (Новосибирск или удалённо, снабжение и комплектация, без госзакупок).
Под каждой две кнопки: «Разобрать» — расскажу, подходит ли и что написать в отклике; «Мимо» — если не интересно, так я лучше пойму, что вам подходит."
send "$intro"
summary="$intro"
for i in $(seq 0 $((n - 1))); do
  v=$(jq -c ".items[$i]" <<<"$res")
  msg=$(jq -r '"\(.title)\n\(.company)\n" + ([.salary, .location] | map(select(. != "")) | join(" · ")) + "\nhttps://novosibirsk.hh.ru/vacancy/\(.id)"' <<<"$v")
  kb=$(jq -c '{inline_keyboard: [[{text: "🔍 Разобрать", callback_data: ("ua:" + .id)}, {text: "👎 Мимо", callback_data: ("un:" + .id)}]]}' <<<"$v")
  send "$msg" "$kb"
  summary+=$'\n- '$(jq -r '"\(.title) — \(.company) (\(.id))"' <<<"$v")
  [ -z "$DRY_RUN" ] && jq -c --arg d "$(date +%F)" --argjson r "$i" '{date: $d, rank: $r, id, score, title, company}' <<<"$v" >> "$log"
done
# the chat model should know what was sent
[ -z "$DRY_RUN" ] && jq -cn --arg t "$summary" --arg ts "$(date +%FT%T)" '{role:"assistant", text:$t, ts:$ts}' >> "$dir/chat.jsonl"
exit 0
