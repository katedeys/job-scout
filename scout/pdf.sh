#!/bin/bash
# pdf.sh <in.html> <out.pdf>: print an HTML file to PDF with headless Chrome/Chromium (Mac app or Linux binary)
set -euo pipefail
# physical paths: the Chromium snap only sees files under the real home dir (not /Users/katedeys symlink, not /tmp)
in=$(cd "$(dirname "$1")" && pwd -P)/$(basename "$1"); out=$(cd "$(dirname "$2")" && pwd -P)/$(basename "$2")
for c in "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" "$(command -v chromium 2>/dev/null)" "$(command -v chromium-browser 2>/dev/null)" "$(command -v google-chrome 2>/dev/null)"; do
  [[ -n $c && -x $c ]] && { chrome=$c; break; }
done
[[ -n ${chrome:-} ]] || { echo "no Chrome/Chromium found" >&2; exit 1; }
tmp=${TMPDIR:-$HOME/tmp}; mkdir -p "$tmp"
"$chrome" --headless=new --disable-gpu --no-sandbox --no-pdf-header-footer --user-data-dir="$tmp/chrome-cv" --print-to-pdf="$out" "file://$in" 2>/dev/null
[[ -s $out ]] || { echo "PDF not written: $out" >&2; exit 1; }
