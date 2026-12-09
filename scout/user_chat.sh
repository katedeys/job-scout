#!/bin/bash
# Answers one Telegram message from an invited user (not Ekaterina) with headless Claude.
# Usage: user_chat.sh <chat_id> <message_file>   (DRY_RUN=1 prints the reply instead of sending)
# Users live in secrets/users.json: {"<chat_id>": {"name": "...", "dir": "private/<folder>", "daily_limit": 25,
#   "files": [...] (which files from the folder go into the prompt), "skip_sections": [...] (## headings to drop, by prefix)}}.
# Claude gets only that user's folder (profile, targets, resume, facts, recent chat) and no tools:
# the user's text is untrusted input, so the model can read and write nothing on this machine.
cd "$(dirname "$0")/.." || exit 1
source secrets/telegram.env
chat=$1; msg_file=$2
user=$(jq -c --arg c "$chat" '.[$c] // empty' secrets/users.json 2>/dev/null)
[ -z "$user" ] && exit 0
name=$(jq -r .name <<<"$user"); dir=$(jq -r .dir <<<"$user")
# budget: messages per day and per hour, model (Sonnet is plenty for this chat and much lighter on the subscription)
limit=$(jq -r '.daily_limit // 25' <<<"$user"); hourly=$(jq -r '.hourly_limit // 10' <<<"$user"); model=$(jq -r '.model // "sonnet"' <<<"$user")
log="$dir/chat.jsonl"; facts="$dir/facts.md"
API="https://api.telegram.org/bot$TELEGRAM_BOT_TOKEN"

send() { # plain text, no parse_mode: the model's reply is never treated as markup
  if [ -n "$DRY_RUN" ]; then printf -- '--- to %s ---\n%s\n' "$chat" "$1"; return; fi
  curl -s -K <(printf 'url = "%s/sendMessage"\n' "$API") --data-urlencode "chat_id=$chat" \
    --data-urlencode "disable_web_page_preview=true" --data-urlencode "text=${1:0:4000}" >/dev/null
}

# one message at a time per user
lock="/tmp/getrich_user_$chat.lock"
for _ in $(seq 1 60); do mkdir "$lock" 2>/dev/null && break; sleep 3; done
trap 'rmdir "$lock" 2>/dev/null' EXIT

text=$(head -c 12000 "$msg_file" | iconv -f UTF-8 -t UTF-8 -c 2>/dev/null); rm -f "$msg_file"   # ~6000 Cyrillic chars: a pasted vacancy fits, a huge paste is cut
today=$(date +%F)
used=0; [ -s "$log" ] && used=$(jq -s --arg d "$today" '[.[] | select(.role=="user" and (.ts|startswith($d)))] | length' "$log")
hour=$(date +%FT%H)
used_h=0; [ -s "$log" ] && used_h=$(jq -s --arg h "$hour" '[.[] | select(.role=="user" and (.ts|startswith($h)))] | length' "$log")
if [ "$used" -ge "$limit" ]; then
  send "На сегодня мы уже много успели. Продолжим завтра, а если срочно, напишите Кате."
  exit 0
fi
if [ "$used_h" -ge "$hourly" ]; then
  send "Давайте сделаем небольшую паузу, я отвечу на следующие сообщения через час."
  exit 0
fi
jq -cn --arg t "$text" --arg ts "$(date +%FT%T)" '{role:"user", text:$t, ts:$ts}' >> "$log"
[ -z "$DRY_RUN" ] && curl -s -K <(printf 'url = "%s/sendChatAction"\n' "$API") --data-urlencode "chat_id=$chat" --data-urlencode "action=typing" >/dev/null

prompt=$(mktemp); {
  cat scout/user_chat_prompt.md
  # tokens: only the files this user needs now, without sections that no longer matter, and the last 10 messages
  files=$(jq -r '(.files // ["profile.md","targets.md","resume.txt","resume_v2.md","questions.md","facts.md"])[]' <<<"$user")
  skip=$(jq -r '(.skip_sections // [])[]' <<<"$user")
  for f in $files; do
    [ "$f" = resume.txt ] && [ -s "$dir/resume_v2.md" ] && continue
    [ -s "$dir/$f" ] || continue
    printf '\n\n=== %s ===\n' "$f"
    SKIP="$skip" awk 'BEGIN{n=split(ENVIRON["SKIP"],sk,"\n")} /^## /{drop=0; for(i=1;i<=n;i++) if(sk[i]!="" && index($0,"## " sk[i])==1) drop=1} !drop' "$dir/$f"
  done
  printf '\n\n=== Последние сообщения (старые сверху) ===\n'
  tail -n 10 "$log" | jq -r '(if .role=="user" then "'"$name"'" else "Ты" end) + ": " + .text'
  printf '\n\nОтветь на последнее сообщение %s.\n' "$name"
} > "$prompt"

# server: claude on PATH or ~/.local/bin; Mac: the copy bundled with the Claude app
CLAUDE=$(command -v claude || { [ -x "$HOME/.local/bin/claude" ] && echo "$HOME/.local/bin/claude"; } || ls -t "$HOME"/Library/Application\ Support/Claude/claude-code/*/*/claude.app/Contents/MacOS/claude 2>/dev/null | head -1)
work=$(mktemp -d)
# no built-in tools, no MCP servers or claude.ai connectors (mail, calendar), no skills, nothing saved; 4-minute cap
reply=$(cd "$work" && perl -e 'alarm shift; exec @ARGV' 240 "$CLAUDE" -p --model "$model" --tools "" --strict-mcp-config --mcp-config '{"mcpServers":{}}' \
  --disable-slash-commands --no-session-persistence < "$prompt" 2>>"$OLDPWD/scout/data/listener.log")
rm -rf "$work" "$prompt"
[ -z "$reply" ] && reply="Что-то пошло не так, я не смог ответить. Попробуйте ещё раз чуть позже."

# lines "#факт ..." are facts for the resume: keep them, don't show them
new_facts=$(grep -E '^#факт ' <<<"$reply" | sed "s/^#факт \(.*\)/- \1 ($today)/")
[ -n "$new_facts" ] && printf '%s\n' "$new_facts" >> "$facts"
reply=$(grep -vE '^#факт ' <<<"$reply")

# "#резюме_готово": the resume is on hh now, so vacancy digests can start (the first one right away)
digest=""; grep -qE '^#резюме_готово' <<<"$reply" && [ ! -e "$dir/resume_done" ] && { date +%F > "$dir/resume_done"; digest=1; }
reply=$(grep -vE '^#резюме_готово' <<<"$reply")

jq -cn --arg t "$reply" --arg ts "$(date +%FT%T)" '{role:"assistant", text:$t, ts:$ts}' >> "$log"
send "$reply"
[ -n "$digest" ] && [ -z "$DRY_RUN" ] && { rmdir "$lock" 2>/dev/null; nohup scout/user_digest.sh "$chat" >> scout/data/listener.log 2>&1 & }
