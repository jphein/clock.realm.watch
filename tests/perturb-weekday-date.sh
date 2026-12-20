#!/usr/bin/env bash
# perturb-weekday-date.sh: tests/weekday-date.sh must be able to go red. Each mutant edits a COPY of
# hooks/weekday-date-check.sh or hooks/weekday_date_scan.py (one at a time); a mutant whose text is not found exactly
# once FAILS this runner (NOT APPLIED). Usage: tests/perturb-weekday-date.sh [repo root]
set -uo pipefail
R="$(cd "${1:-$(dirname "$0")/..}" && pwd)"; W=$(mktemp -d "${TMPDIR:-/var/tmp}/perturb-wd.XXXX"); trap 'rm -rf -- "${W:?}"' EXIT
HK=hooks/weekday-date-check.sh; SC=hooks/weekday_date_scan.py; bad=0; n=0
copy() { rm -rf "$W/c"; mkdir -p "$W/c/hooks"; cp "$R/$HK" "$W/c/$HK"; cp "$R/$SC" "$W/c/$SC"; }
run() { WEEKDAY_CHECK_HOOK="$W/c/$HK" bash "$R/tests/weekday-date.sh" "$R" > "$W/out" 2>&1; }
copy; if run; then echo "  ok: the unchanged copy passes"; else echo "  FAIL: the unchanged copy fails: $(grep -m2 FAIL "$W/out" | tr '\n' ' ')"; bad=1; fi
mut() {   # mut NAME FILE OLD NEW
  n=$((n + 1)); copy
  OLD=$3 NEW=$4 python3 -I -c 'import os, sys
p = sys.argv[1]; s = open(p).read(); o = os.environ["OLD"]
if s.count(o) != 1: sys.exit(3)
open(p, "w").write(s.replace(o, os.environ["NEW"]))' "$W/c/$2"
  case $? in
    0) if run; then echo "  FAIL: $1 survives"; bad=1; else echo "  ok: $1 is caught ($(grep -m1 '^FAIL' "$W/out" | cut -c1-90))"; fi ;;
    *) echo "  FAIL: $1 NOT APPLIED (text not found exactly once)"; bad=1 ;;
  esac
}
mut "the window reaches 61 days back"   "$SC" 'BACK, AHEAD = 60, 305' 'BACK, AHEAD = 61, 305'
mut "the latest year wins, not the earliest" "$SC" '    for y in (now.year - 1, now.year, now.year + 1):
        try:
            d = datetime.date(y, month, day)
        except ValueError:
            continue
        if -BACK' '    for y in (now.year + 1, now.year, now.year - 1):
        try:
            d = datetime.date(y, month, day)
        except ValueError:
            continue
        if -BACK'
mut "no such day is not reported"       "$SC" '        return iso, ""' '        return None'
mut "any case is a weekday"             "$SC" '(?![\d])")' '(?![\d])", re.I)'
mut "a quoted pair is read"             "$SC" '        if m.start() > 0 and text[m.start() - 1] in QUOTES:' '        if False:'
mut "a blockquote line is read"         "$SC" '        elif line.lstrip().startswith(">"):' '        elif False:'
mut "a fenced block is read"            "$SC" '        m = FENCE.match(line)' '        m = None'
mut "inline code is read"               "$SC" '    return CODE.sub(lambda c: " " * len(c.group(0)), "\n".join(out))' '    return "\n".join(out)'
mut "four findings listed"              "$SC" 'MAX_HITS = 3' 'MAX_HITS = 4'
mut "another event is read"             "$SC" '    if payload.get("hook_event_name", "Stop") != "Stop":' '    if False:'
mut "every turn of the transcript read" "$SC" '        if e.get("type") == "user":
            texts = []' '        if e.get("type") == "user":
            pass'
mut "the bypass ignored"                "$HK" '[ "${WEEKDAY_DATE_OK:-}" = 1 ] && exit 0' ':'
mut "any WEEKDAY_DATE_OK bypasses"      "$HK" '[ "${WEEKDAY_DATE_OK:-}" = 1 ] && exit 0' '[ -n "${WEEKDAY_DATE_OK+x}" ] && exit 0'
mut "the scan not bounded"              "$HK" 'timeout -k 1 "${WEEKDAY_CHECK_TIMEOUT:-5}" python3' 'python3'
mut "the symlink not resolved"          "$HK" 'here="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"' 'here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"'
mut "the warning blocks"                "$HK" "'{systemMessage: \$m}'" "'{decision: \"block\", reason: \$m, systemMessage: \$m}'"
mut "no stderr line"                    "$HK" 'echo "$msg" >&2' ':'
echo "perturb-weekday-date: $n mutants, problems=$bad"
exit "$bad"
