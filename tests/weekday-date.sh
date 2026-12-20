#!/usr/bin/env bash
# Tests for hooks/weekday-date-check.sh (Stop, warn only): a wrong weekday+date pair in the final reply gets one WARN
# (stderr + systemMessage, exit 0, never a block) naming the pair, the date's real weekday and the fix; a right pair,
# no date, code, a quoted pair and a blockquote never do; the year of a bare MM-DD follows dreamteam's weekday-date
# guard (60 days back, 305 ahead); bad input, another event, a missing transcript, an empty reply, a timeout and
# WEEKDAY_DATE_OK=1 are silent. Today is pinned with WEEKDAY_CHECK_TODAY. Usage: tests/weekday-date.sh [repo root]
set -uo pipefail
R="$(cd "${1:-$(dirname "$0")/..}" && pwd)"; H=${WEEKDAY_CHECK_HOOK:-$R/hooks/weekday-date-check.sh}
T=$(mktemp -d "${TMPDIR:-/var/tmp}/clock-wd.XXXX"); trap 'rm -rf "$T"' EXIT
n=0; fails=0; ok() { n=$((n+1)); echo "ok:   $*"; }; bad() { n=$((n+1)); echo "FAIL: $*"; fails=$((fails+1)); }
F=$'```'
hook() {   # hook <payload> [VAR=value ...]: rc; stdout in $T/out, stderr in $T/err
  local p=$1; shift
  printf '%s' "$p" | env -u WEEKDAY_DATE_OK WEEKDAY_CHECK_TODAY=2026-12-19 "$@" bash "$H" > "$T/out" 2> "$T/err"; echo $?
}
lam() { jq -cn --arg m "$1" '{hook_event_name:"Stop",stop_hook_active:false,transcript_path:"/nonexistent/t.jsonl",last_assistant_message:$m}'; }
flags() {   # flags <label> <payload> <finding fragment> [VAR=value ...]
  local l=$1 p=$2 want=$3; shift 3; local rc; rc=$(hook "$p" "$@")
  if [ "$rc" = 0 ] && [ "$(wc -l < "$T/err")" = 1 ] && grep -q '⚓ hook: weekday-date-check → WARN' "$T/err" \
     && jq -e --arg w "$want" '(.systemMessage | contains("⚓ hook: weekday-date-check → WARN") and contains($w)) and (has("decision") | not)' "$T/out" >/dev/null 2>&1
  then ok "flags: $l"; else bad "should flag: $l (rc=$rc out=$(head -c 260 "$T/out") err=$(head -c 80 "$T/err"))"; fi
}
silent() {   # silent <label> <payload> [VAR=value ...]
  local l=$1 p=$2; shift 2; local rc; rc=$(hook "$p" "$@")
  if [ "$rc" = 0 ] && [ ! -s "$T/out" ] && [ ! -s "$T/err" ]; then ok "silent: $l"; else bad "should be silent: $l (rc=$rc out=$(head -c 200 "$T/out"))"; fi
}

# --- wrong pairs (today 2026-12-19, a Saturday)
flags "Thu 12-04 (a Friday)"             "$(lam 'Swap night is Thu 12-04.')"            "'Thu 12-04': 2026-12-04 is a Friday; write 'Fri 12-04'"
flags "Thursday 2026-12-04"              "$(lam 'Due Thursday 2026-12-04.')"            "'Thursday 2026-12-04': 2026-12-04 is a Friday; write 'Friday 2026-12-04'"
flags "Sun 12-21 01:00"                  "$(lam 'The window is Sun 12-21 01:00.')"      "'Sun 12-21': 2026-12-21 is a Monday; write 'Mon 12-21'"
flags "Mon 12-22 (a Tuesday)"            "$(lam 'Next look Mon 12-22.')"                "2026-12-22 is a Tuesday"
flags "a comma: Tue, 12-23"              "$(lam 'Due Tue, 12-23 17:00.')"               "'Tue, 12-23': 2026-12-23 is a Wednesday; write 'Wed 12-23'"
flags "no such day: Sat 02-30"           "$(lam 'Booked for Sat 02-30.')"               "is no such day"
flags "edge: Mon 10-19 is next year's (a Tuesday)" "$(lam 'Back Mon 10-19.')"           "'Mon 10-19': 2027-10-19 is a Tuesday"
flags "edge: Wed 10-20 is this year's (a Tuesday)" "$(lam 'Back Wed 10-20.')"           "'Wed 10-20': 2026-10-20 is a Tuesday"
flags "three findings listed"            "$(lam 'Thu 12-04, Mon 12-22, Tue 12-23 and Sun 12-21.')" "Wednesday; write 'Wed 12-23'"
jq -r .systemMessage "$T/out" | grep -q "Sun 12-21" && bad "more than three findings listed" || ok "at most three findings are listed"
# --- the transcript path (no last_assistant_message): the turn after the last user entry, over several entries
{ jq -cn '{type:"user",message:{role:"user",content:"go"}}'
  jq -cn '{type:"assistant",message:{role:"assistant",content:[{type:"text",text:"Earlier: Mon 12-22 was wrong."}]}}'
  jq -cn '{type:"user",message:{role:"user",content:[{type:"tool_result",tool_use_id:"t",content:"ok"}]}}'
  jq -cn '{type:"assistant",message:{role:"assistant",content:[{type:"text",text:"The swap is Thu 12-04."}]}}'
  jq -cn '{type:"assistant",message:{role:"assistant",content:[{type:"text",text:"That is all."}]}}'
} > "$T/t1.jsonl"
flags "transcript: the final turn" "$(jq -cn --arg p "$T/t1.jsonl" '{hook_event_name:"Stop",transcript_path:$p}')" "'Thu 12-04'"
jq -r .systemMessage "$T/out" | grep -q "Mon 12-22" && bad "transcript: an earlier turn was read" || ok "transcript: an earlier turn is not read"

# --- right pairs and no-dates
silent "Thu 12-03"                      "$(lam 'Swap night is Thu 12-03.')"
silent "Thursday 2026-12-03"            "$(lam 'Due Thursday 2026-12-03.')"
silent "Sun 12-20 01:00"                "$(lam 'The window is Sun 12-20 01:00.')"
silent "Mon 12-21, Wed 12-23"           "$(lam 'Mon 12-21, then Wed 12-23.')"
silent "edge: Tue 10-20 is this year's" "$(lam 'Back Tue 10-20.')"
silent "edge: Tue 10-19 is next year's" "$(lam 'Back Tue 10-19.')"
silent "not a date: Mon 13-40"          "$(lam 'Code Mon 13-40.')"
silent "lowercase thu 12-04 (not a pair to the guard either)" "$(lam 'thu 12-04 is lowercase.')"
silent "a weekday inside a word"        "$(lam 'AMon 12-22 and Mondays 12-22.')"
silent "a weekday alone, a date alone"  "$(lam 'Thursday, and later 12-04.')"
# --- prose only
silent "an inline code span"            "$(lam 'The test sends `ask add --due Mon 12-22` as its wrong pair.')"
silent "a fenced block"                 "$(lam "Output:
${F}
Mon 12-22 Thu 12-04
${F}")"
silent "a quoted pair (an example)"     "$(lam 'Sen wrote "Tue 12-23", but 12-23 is a Wednesday.')"
silent "a single-quoted pair"           "$(lam "The guard's message reads 'Mon 12-22': 12-22 is a Tuesday.")"
silent "a blockquote line"              "$(lam $'Quoted:\n> Mon 12-22 went out\nfixed now.')"
flags "a quote elsewhere does not hide a bare pair" "$(lam 'He said "ok" and the date is Mon 12-22.')" "'Mon 12-22'"
# --- silent exits
silent "WEEKDAY_DATE_OK=1"              "$(lam 'Swap night is Thu 12-04.')" WEEKDAY_DATE_OK=1
flags "WEEKDAY_DATE_OK=0 is no bypass"  "$(lam 'Swap night is Thu 12-04.')" "'Thu 12-04'" WEEKDAY_DATE_OK=0
silent "another event (PreToolUse is the guard's), even with a transcript" "$(jq -cn --arg p "$T/t1.jsonl" '{hook_event_name:"PreToolUse",tool_name:"Bash",transcript_path:$p,tool_input:{command:"raven send x \"Thu 12-04\""}}')"
silent "garbage JSON"                   'not json {'
silent "a JSON array"                   '[1]'
silent "no stdin"                       ''
silent "a missing transcript"           "$(jq -cn '{hook_event_name:"Stop",transcript_path:"/nonexistent/x.jsonl"}')"
silent "an empty reply (no fallback)"   "$(jq -cn --arg p "$T/t1.jsonl" '{hook_event_name:"Stop",transcript_path:$p,last_assistant_message:""}')"
silent "a timed-out scan"               "$(lam 'Swap night is Thu 12-04.')" WEEKDAY_CHECK_TIMEOUT=0.001
# --- found through a symlink (it is installed as ~/.claude/hooks/weekday-date-check.sh -> the repo)
mkdir -p "$T/linkdir"; ln -s "$H" "$T/linkdir/weekday-date-check.sh"
rc=$(printf '%s' "$(lam 'Swap night is Thu 12-04.')" | env -u WEEKDAY_DATE_OK WEEKDAY_CHECK_TODAY=2026-12-19 bash "$T/linkdir/weekday-date-check.sh" 2>/dev/null > "$T/out"; echo $?)
[ "$rc" = 0 ] && jq -e '.systemMessage | contains("Thu 12-04")' "$T/out" >/dev/null 2>&1 && ok "run through a symlink, it finds its scanner" || bad "symlink: rc=$rc out=$(cat "$T/out")"

echo "weekday-date: $n checks, $fails failed"
[ "$fails" = 0 ]
