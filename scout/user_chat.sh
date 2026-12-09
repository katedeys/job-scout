#!/bin/bash
# Answers one Telegram message from an invited user (not Ekaterina) with headless Claude.
# Usage: user_chat.sh <chat_id> <message_file>   (DRY_RUN=1 prints the reply instead of sending)
# Users live in secrets/users.json: {"<chat_id>": {"name": "...", "dir": "private/<folder>", "daily_limit": 40}}.
# Claude gets only that user's folder (profile, targets, resume, facts, recent chat) and no tools:
# the user's text is untrusted input, so the model can read and write nothing on this machine.
cd "$(dirname "$0")/.." || exit 1
source secrets/telegram.env
chat=$1; msg_file=$2
user=$(jq -c --arg c "$chat" '.[$c] // empty' secrets/users.json 2>/dev/null)
[ -z "$user" ] && exit 0
name=$(jq -r .name <<<"$user"); dir=$(jq -r .dir <<<"$user"); limit=$(jq -r '.daily_limit // 40' <<<"$user")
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

text=$(cat "$msg_file"); rm -f "$msg_file"
today=$(date +%F)
used=0; [ -s "$log" ] && used=$(jq -s --arg d "$today" '[.[] | select(.role=="user" and (.ts|startswith($d)))] | length' "$log")
if [ "$used" -ge "$limit" ]; then
  send "На сегодня я уже ответил на много сообщений. Продолжим завтра, а если срочно, напишите Кате."
  exit 0
fi
jq -cn --arg t "$text" --arg ts "$(date +%FT%T)" '{role:"user", text:$t, ts:$ts}' >> "$log"
[ -z "$DRY_RUN" ] && curl -s -K <(printf 'url = "%s/sendChatAction"\n' "$API") --data-urlencode "chat_id=$chat" --data-urlencode "action=typing" >/dev/null

prompt=$(mktemp); {
  cat scout/user_chat_prompt.md
  for f in profile.md targets.md resume.txt resume_v2.md questions.md facts.md; do
    [ -s "$dir/$f" ] && printf '\n\n=== %s ===\n%s\n' "$f" "$(cat "$dir/$f")"
  done
  printf '\n\n=== Последние сообщения (старые сверху) ===\n'
  tail -n 30 "$log" | jq -r '(if .role=="user" then "'"$name"'" else "Ты" end) + ": " + .text'
  printf '\n\nОтветь на последнее сообщение %s.\n' "$name"
} > "$prompt"

# server: claude on PATH or ~/.local/bin; Mac: the copy bundled with the Claude app
CLAUDE=$(command -v claude || { [ -x "$HOME/.local/bin/claude" ] && echo "$HOME/.local/bin/claude"; } || ls -t "$HOME"/Library/Application\ Support/Claude/claude-code/*/*/claude.app/Contents/MacOS/claude 2>/dev/null | head -1)
work=$(mktemp -d)
# no built-in tools, no MCP servers or claude.ai connectors (mail, calendar), no skills, nothing saved; 4-minute cap
reply=$(cd "$work" && perl -e 'alarm shift; exec @ARGV' 240 "$CLAUDE" -p --tools "" --strict-mcp-config --mcp-config '{"mcpServers":{}}' \
  --disable-slash-commands --no-session-persistence < "$prompt" 2>>"$OLDPWD/scout/data/listener.log")
rm -rf "$work" "$prompt"
[ -z "$reply" ] && reply="Что-то пошло не так, я не смог ответить. Попробуйте ещё раз чуть позже."

# lines "#факт ..." are facts for the resume: keep them, don't show them
new_facts=$(grep -E '^#факт ' <<<"$reply" | sed "s/^#факт \(.*\)/- \1 ($today)/")
[ -n "$new_facts" ] && printf '%s\n' "$new_facts" >> "$facts"
reply=$(grep -vE '^#факт ' <<<"$reply")

jq -cn --arg t "$reply" --arg ts "$(date +%FT%T)" '{role:"assistant", text:$t, ts:$ts}' >> "$log"
send "$reply"
