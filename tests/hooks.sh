#!/usr/bin/env bash
# Tests for hooks/time-anchor.sh (SessionStart) and hooks/time-awareness.sh (UserPromptSubmit).
# 2026-11-17: on serialhub /tmp/time-awareness.log belonged to another account, the append failed and the hook exited 1.
# The log is now per user (TIME_AWARENESS_LOG, else $XDG_STATE_HOME, else ~/.local/state) and a failed write never
# fails the hook.  Usage: tests/hooks.sh [repo root]
set -uo pipefail
R="$(cd "${1:-$(dirname "$0")/..}" && pwd)"; fails=0; ok() { echo "ok:   $*"; }; bad() { echo "FAIL: $*"; fails=$((fails+1)); }
T=$(mktemp -d "${TMPDIR:-/var/tmp}/clock-hooks.XXXX"); trap 'chmod -R u+w "$T" 2>/dev/null; rm -rf "$T"' EXIT
A="$R/hooks/time-anchor.sh"; W="$R/hooks/time-awareness.sh"
run() {   # run <name> <hook> <stdin> [VAR=value ...]: HOME is a fresh dir; TIME_AWARENESS_LOG / XDG_STATE_HOME unset
  local n="$1" h="$2" in="$3"; shift 3; mkdir -p "$T/$n/home"
  printf '%s' "$in" | env -u TIME_AWARENESS_LOG -u XDG_STATE_HOME HOME="$T/$n/home" "$@" bash "$h" > "$T/$n/out" 2> "$T/$n/err"; echo $? > "$T/$n/rc"
}
ctx() { jq -r '.hookSpecificOutput.additionalContext // empty' "$T/$1/out" 2>/dev/null; }

# 1. default log: ~/.local/state/time-awareness.log of the running user, never /tmp
run anchor "$A" ""
[ "$(cat "$T/anchor/rc")" = 0 ] && [[ "$(ctx anchor)" == "Session begins at "* ]] && grep -q 'SessionStart anchor=' "$T/anchor/home/.local/state/time-awareness.log" \
  && ok "time-anchor: rc 0, SessionStart context, log in ~/.local/state (created)" || bad "time-anchor default: rc $(cat "$T/anchor/rc") out $(head -c 120 "$T/anchor/out")"
# 2. XDG_STATE_HOME wins over ~/.local/state; TIME_AWARENESS_LOG wins over both
run xdg "$A" "" XDG_STATE_HOME="$T/xdg/state"
grep -q 'SessionStart' "$T/xdg/state/time-awareness.log" 2>/dev/null && [ ! -e "$T/xdg/home/.local/state/time-awareness.log" ] && ok "XDG_STATE_HOME is used when set" || bad "XDG_STATE_HOME not used"
run explicit "$A" "" XDG_STATE_HOME="$T/explicit/x" TIME_AWARENESS_LOG="$T/explicit/my.log"
grep -q 'SessionStart' "$T/explicit/my.log" 2>/dev/null && [ ! -e "$T/explicit/x/time-awareness.log" ] && ok "TIME_AWARENESS_LOG wins over XDG_STATE_HOME" || bad "TIME_AWARENESS_LOG not used"
# 3. the 11-17 failure: a log the user cannot write. The hook still exits 0 and still gives its context.
mkdir -p "$T/ro"; : > "$T/ro/time-awareness.log"; chmod 444 "$T/ro/time-awareness.log"; chmod 555 "$T/ro"
if ( : >> "$T/ro/time-awareness.log" ) 2>/dev/null; then echo "skip: running as a user who can write a 0444 file (root?): the unwritable-log cases cannot be shown here"
else
  run roa "$A" "" TIME_AWARENESS_LOG="$T/ro/time-awareness.log"
  [ "$(cat "$T/roa/rc")" = 0 ] && [[ "$(ctx roa)" == "Session begins at "* ]] && ok "time-anchor with an unwritable log: rc 0, context still given" || bad "time-anchor unwritable log: rc $(cat "$T/roa/rc")"
  run row "$W" '{"prompt":"what time is it"}' TIME_AWARENESS_LOG="$T/ro/time-awareness.log"
  [ "$(cat "$T/row/rc")" = 0 ] && [[ "$(ctx row)" == "Current system time: "* ]] && ok "time-awareness (match) with an unwritable log: rc 0, context still given" || bad "time-awareness unwritable log (match): rc $(cat "$T/row/rc")"
  run rows "$W" '{"prompt":"refactor the parser"}' TIME_AWARENESS_LOG="$T/ro/time-awareness.log"
  [ "$(cat "$T/rows/rc")" = 0 ] && [ ! -s "$T/rows/out" ] && ok "time-awareness (skip) with an unwritable log: rc 0, no output" || bad "time-awareness unwritable log (skip): rc $(cat "$T/rows/rc")"
fi
# 4. time-awareness: a time question gets the clock, anything else gets nothing; both are logged per user
run match "$W" '{"prompt":"how long ago did the deploy finish?"}'
[ "$(cat "$T/match/rc")" = 0 ] && [[ "$(ctx match)" == "Current system time: "* ]] && grep -q 'UserPromptSubmit MATCH' "$T/match/home/.local/state/time-awareness.log" \
  && ok "time-awareness: a time question gets the clock, logged MATCH in ~/.local/state" || bad "time-awareness match: rc $(cat "$T/match/rc") out $(head -c 120 "$T/match/out")"
run skip "$W" '{"prompt":"refactor the parser"}'
[ "$(cat "$T/skip/rc")" = 0 ] && [ ! -s "$T/skip/out" ] && grep -q 'UserPromptSubmit skip' "$T/skip/home/.local/state/time-awareness.log" \
  && ok "time-awareness: another prompt gets nothing, logged skip" || bad "time-awareness skip: rc $(cat "$T/skip/rc") out $(head -c 120 "$T/skip/out")"
echo "clock hooks: $fails failure(s)"; exit $((fails>0))
