#!/usr/bin/env bash
# weekday-date-check: a Stop hook that warns when the final reply pairs a weekday with a date it is not
# ("Thu 12-04" when 12-04 is a Friday). The slip is day-of-month arithmetic from a correct weekday (2026-12-02: two
# wrong dates in one morning; 2026-12-19: 'Mon 12-22', a Tuesday); the time hooks cannot catch it. Rule: take the
# weekday from `date +"%A %Y-%m-%d"` or `cal`, never from the head.
# The other half is dreamteam's weekday-date guard (PreToolUse Bash, outbound messages, blocking): this hook judges
# only the final reply, never blocks, and uses that guard's pair shapes, year rule and wording, so the two agree
# (tests/weekday-date-drift.sh). Only prose is read: code, quoted pairs and blockquote lines are skipped.
# WARN ONLY: always exit 0 (bad input, a missing transcript and a timeout included), never `decision: block`; on a
# hit, one stderr line and {"systemMessage": "⚓ hook: weekday-date-check → WARN: …"}. Bypass: WEEKDAY_DATE_OK=1 in the
# environment (the guard's name). The scan (hooks/weekday_date_scan.py, found beside the REAL path of this script,
# which is symlinked into ~/.claude/hooks) runs under timeout -k 1 ${WEEKDAY_CHECK_TIMEOUT:-5}.
# Stop payload fields used (Claude Code 2.1.353): hook_event_name, last_assistant_message, transcript_path.
# Tests: tests/weekday-date.sh, tests/weekday-date-drift.sh (+ tests/perturb-weekday-date.sh).
set -uo pipefail
[ "${WEEKDAY_DATE_OK:-}" = 1 ] && exit 0
here="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
payload="$(cat)" || exit 0
[ -n "$payload" ] || exit 0
hits=$(printf '%s' "$payload" | timeout -k 1 "${WEEKDAY_CHECK_TIMEOUT:-5}" python3 -I "$here/weekday_date_scan.py" 2>/dev/null) || exit 0
[ -n "$hits" ] || exit 0
list=$(printf '%s\n' "$hits" | tr -d '\000-\010\013-\037' | awk 'NR > 1 { printf "; " } { printf "%s", $0 }')
msg="⚓ hook: weekday-date-check → WARN: a weekday and date that disagree: $list. Check with cal or date -d before the date is relied on. Not blocked."
echo "$msg" >&2
jq -cn --arg m "$msg" '{systemMessage: $m}' 2>/dev/null
exit 0
