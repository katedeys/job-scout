#!/bin/bash
# Server cron (09:05 Asia/Almaty): the morning "Get Rich" run with headless Claude Code.
# Same job as the Mac scheduled task job-scout-daily; the prompt is RUN_DAILY.md.
cd "$(dirname "$0")" || exit 1
mkdir -p data/runs; log="data/runs/$(date +%F_%H%M).log"
claude=$(command -v claude || echo "$HOME/.local/bin/claude")
tools="Read Write Edit Glob Grep ToolSearch WebSearch Agent Task Bash(./*) Bash(bash *) Bash(curl *) Bash(jq *) Bash(cat *) Bash(ls *) Bash(mkdir *) Bash(mv *) Bash(rm data/*) Bash(cp *) Bash(grep *) Bash(head *) Bash(tail *) Bash(wc *) Bash(date *) Bash(sort *) Bash(test *) Bash(echo *) Bash(printf *) Bash(sed *) Bash(awk *) Bash(perl *) Bash(find *) Bash(cd *) mcp__claude_ai_Gmail__search_threads mcp__claude_ai_Gmail__get_thread mcp__claude_ai_Gmail__get_message mcp__claude_ai_Gmail__list_labels"
"$claude" -p "$(cat RUN_DAILY.md)" --model sonnet --allowedTools $tools < /dev/null > "$log" 2>&1
st=$?
[ $st -ne 0 ] && { printf '⚠️ Утренний прогон Get Rich упал (код %s). Лог: scout/%s' "$st" "$log" > data/out/run_fail.html; ./send_tg.sh data/out/run_fail.html >/dev/null; }
find data/runs -name '*.log' -mtime +30 -delete
exit $st
