#!/bin/bash
# The job tracker database (replaces the claude.ai artifact's ArtifactData store, so the daily run works on the server).
# One JSON file per collection: data/tracker/<collection>.json = {"<doc id>": {fields…}}. data/ is git-ignored (the repo is public).
#
#   ./tracker.sh get    <coll> <id>                 one document (with "id")
#   ./tracker.sh query  <coll> ['<jq condition>']   matching documents as a JSON array, e.g. '.status=="new" and .score>=7'
#   ./tracker.sh count  <coll> ['<jq condition>']
#   ./tracker.sh set    <coll> <id> '<json>'|@file  replace (create) a document
#   ./tracker.sh update <coll> <id> '<json>'|@file  merge fields into it (creates it if missing); a field set to null is removed
#   ./tracker.sh delete <coll> <id>
#   ./tracker.sh ids    <coll>                      all ids, one per line
set -euo pipefail
cd "$(dirname "$0")"
DB=data/tracker; mkdir -p "$DB"
cmd=${1:?command}; coll=${2:?collection}; f="$DB/$coll.json"
[[ $coll =~ ^[a-z_]+$ ]] || { echo "bad collection: $coll" >&2; exit 1; }
[[ -f $f ]] || echo '{}' > "$f"
body() { [[ $1 == @* ]] && cat "${1#@}" || printf '%s' "$1"; }
# writers take a lock (mkdir is atomic on macOS and Linux) and replace the file in one rename
write() {
  local i=0 tmp; LOCK="$DB/.$coll.lock"
  until mkdir "$LOCK" 2>/dev/null; do (( ++i > 100 )) && { echo "tracker locked: $LOCK" >&2; exit 1; }; sleep 0.1; done
  trap 'rmdir "$LOCK" 2>/dev/null' EXIT
  tmp=$(mktemp "$DB/.$coll.XXXXXX")
  jq "$@" "$f" > "$tmp" && mv "$tmp" "$f"
}
case $cmd in
  get)    jq -e --arg id "${3:?id}" 'if has($id) then .[$id] + {id: $id} else error("no such document") end' "$f" ;;
  query)  jq --argjson x 0 "[to_entries[] | .value + {id: .key} | select(${3:-true})]" "$f" ;;
  count)  jq "[to_entries[] | .value + {id: .key} | select(${3:-true})] | length" "$f" ;;
  ids)    jq -r 'keys[]' "$f" ;;
  set)    d=$(body "${4:?json}"); write --arg id "${3:?id}" --argjson d "$d" '.[$id] = ($d | del(.id))' ;;
  update) d=$(body "${4:?json}"); write --arg id "${3:?id}" --argjson d "$d" \
            '.[$id] = ((.[$id] // {}) + ($d | del(.id)) | with_entries(select(.value != null)))' ;;
  delete) write --arg id "${3:?id}" 'del(.[$id])' ;;
  *)      sed -n '4,12p' "$0"; exit 1 ;;
esac
