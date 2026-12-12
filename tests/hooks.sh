#!/usr/bin/env bash
# Tests for hooks/time-anchor.sh (SessionStart) and hooks/time-awareness.sh (UserPromptSubmit).
# 2026-11-17: on serialhub /tmp/time-awareness.log belonged to another account, the append failed and the hook exited 1.
# The log is now per user (TIME_AWARENESS_LOG, else $XDG_STATE_HOME, else ~/.local/state) and a failed write never
# fails the hook. stdout is the hook's JSON: an emitting run must print exactly one JSON object, a skip prints nothing.
# Usage: tests/hooks.sh [repo root]
set -uo pipefail
R="$(cd "${1:-$(dirname "$0")/..}" && pwd)"; fails=0; ok() { echo "ok:   $*"; }; bad() { echo "FAIL: $*"; fails=$((fails+1)); }
T=$(mktemp -d "${TMPDIR:-/var/tmp}/clock-hooks.XXXX"); trap 'chmod -R u+w "$T" 2>/dev/null; rm -rf "$T"' EXIT
A="$R/hooks/time-anchor.sh"; W="$R/hooks/time-awareness.sh"
ASK='{"prompt":"how long ago did the deploy finish?"}'; OTHER='{"prompt":"refactor the parser"}'
run() {   # run <name> <hook> <stdin> [VAR=value ...]: cwd and HOME are fresh dirs; the two log variables start unset
  local n="$1" h="$2" in="$3"; shift 3; mkdir -p "$T/$n/home" "$T/$n/cwd"
  ( cd "$T/$n/cwd" && printf '%s' "$in" | env -u TIME_AWARENESS_LOG -u XDG_STATE_HOME HOME="$T/$n/home" "$@" bash "$h" ) \
    > "$T/$n/out" 2> "$T/$n/err"; echo $? > "$T/$n/rc"
}
rc() { cat "$T/$1/rc"; }
emits() {   # emits <name> <event> <context prefix>: rc 0 and stdout is exactly one JSON object of that event and prefix
  [ "$(rc "$1")" = 0 ] || return 1
  [ "$(jq -s 'length' "$T/$1/out" 2>/dev/null)" = 1 ] || return 1
  jq -e --arg e "$2" --arg p "$3" '(.hookSpecificOutput.hookEventName == $e) and (.hookSpecificOutput.additionalContext | startswith($p))' "$T/$1/out" > /dev/null 2>&1
}
silent() { [ "$(rc "$1")" = 0 ] && [ ! -s "$T/$1/out" ]; }
anchor_ok() { emits "$1" SessionStart "Session begins at "; }
match_ok() { emits "$1" UserPromptSubmit "Current system time: "; }
why() { echo "rc $(rc "$1") out $(head -c 120 "$T/$1/out" | tr '\n' '|')"; }
logged() { grep -q "$2" "$1" 2>/dev/null; }

# 1. default log: ~/.local/state/time-awareness.log of the running user (created), never /tmp
run anchor "$A" ""
anchor_ok anchor && logged "$T/anchor/home/.local/state/time-awareness.log" 'SessionStart anchor=' \
  && ok "time-anchor: one JSON object, log in ~/.local/state (created)" || bad "time-anchor default: $(why anchor)"
run match "$W" "$ASK"
match_ok match && logged "$T/match/home/.local/state/time-awareness.log" 'UserPromptSubmit MATCH' \
  && ok "time-awareness: a time question gets one JSON object, logged MATCH in ~/.local/state" || bad "time-awareness match: $(why match)"
run skip "$W" "$OTHER"
silent skip && logged "$T/skip/home/.local/state/time-awareness.log" 'UserPromptSubmit skip' \
  && ok "time-awareness: another prompt prints nothing, logged skip" || bad "time-awareness skip: $(why skip)"
# 2. precedence, both emitting paths: TIME_AWARENESS_LOG > XDG_STATE_HOME > ~/.local/state; empty counts as unset
for k in anchor match; do
  if [ "$k" = anchor ]; then f="$A"; in=""; else f="$W"; in="$ASK"; fi
  run "$k-xdg" "$f" "$in" XDG_STATE_HOME="$T/$k-xdg/state"
  [ -s "$T/$k-xdg/state/time-awareness.log" ] && [ ! -e "$T/$k-xdg/home/.local/state/time-awareness.log" ] && "${k}_ok" "$k-xdg" \
    && ok "$k: XDG_STATE_HOME is used when set" || bad "$k: XDG_STATE_HOME not used: $(why "$k-xdg")"
  run "$k-exp" "$f" "$in" XDG_STATE_HOME="$T/$k-exp/x" TIME_AWARENESS_LOG="$T/$k-exp/my.log"
  [ -s "$T/$k-exp/my.log" ] && [ ! -e "$T/$k-exp/x/time-awareness.log" ] && "${k}_ok" "$k-exp" \
    && ok "$k: TIME_AWARENESS_LOG wins over XDG_STATE_HOME" || bad "$k: TIME_AWARENESS_LOG not used: $(why "$k-exp")"
  run "$k-empty" "$f" "$in" XDG_STATE_HOME= TIME_AWARENESS_LOG=
  [ -s "$T/$k-empty/home/.local/state/time-awareness.log" ] && "${k}_ok" "$k-empty" \
    && ok "$k: empty TIME_AWARENESS_LOG and XDG_STATE_HOME fall back to ~/.local/state" || bad "$k: empty variables: $(why "$k-empty")"
done
# 3. a log whose directory part starts with "-": dirname and mkdir must take it as a path. Without "--" both GNU 9.4
#    and uutils 0.10 dirname reject "--help/time-awareness.log" as an option (rc 1), so mkdir gets "" and the log is
#    silently never written; stdout must stay exactly the JSON either way.
for o in --help --version; do
  run "anchor$o" "$A" "" TIME_AWARENESS_LOG="$o/time-awareness.log"
  anchor_ok "anchor$o" && logged "$T/anchor$o/cwd/$o/time-awareness.log" 'SessionStart' \
    && ok "time-anchor with TIME_AWARENESS_LOG=$o/...: one JSON object, log under ./$o" || bad "time-anchor $o: $(why "anchor$o")"
  run "match$o" "$W" "$ASK" TIME_AWARENESS_LOG="$o/time-awareness.log"
  match_ok "match$o" && logged "$T/match$o/cwd/$o/time-awareness.log" 'UserPromptSubmit MATCH' \
    && ok "time-awareness with TIME_AWARENESS_LOG=$o/...: one JSON object, log under ./$o" || bad "time-awareness $o: $(why "match$o")"
  run "skip$o" "$W" "$OTHER" TIME_AWARENESS_LOG="$o/time-awareness.log"
  silent "skip$o" && ok "time-awareness skip with TIME_AWARENESS_LOG=$o/...: nothing printed" || bad "time-awareness skip $o: $(why "skip$o")"
done
# 4. the log cannot be written. (a) its parent is a regular file: mkdir -p and the append both fail for any user,
#    root too. (b) the 11-17 case, a 0444 log in a 0555 dir: an append failure only (cannot be shown as root).
mkdir -p "$T/f"; : > "$T/f/notadir"
for k in file ro; do
  if [ "$k" = file ]; then L="$T/f/notadir/sub/time-awareness.log"
  else
    L="$T/ro/time-awareness.log"; mkdir -p "$T/ro"; : > "$L"; chmod 444 "$L"; chmod 555 "$T/ro"
    if ( : >> "$L" ) 2>/dev/null; then echo "skip: this user can write a 0444 file (root?): case 4b cannot be shown here"; continue; fi
  fi
  run "$k-a" "$A" "" TIME_AWARENESS_LOG="$L"
  anchor_ok "$k-a" && ok "time-anchor, unwritable log ($k): rc 0, one JSON object" || bad "time-anchor unwritable ($k): $(why "$k-a")"
  run "$k-m" "$W" "$ASK" TIME_AWARENESS_LOG="$L"
  match_ok "$k-m" && ok "time-awareness match, unwritable log ($k): rc 0, one JSON object" || bad "time-awareness match unwritable ($k): $(why "$k-m")"
  run "$k-s" "$W" "$OTHER" TIME_AWARENESS_LOG="$L"
  silent "$k-s" && ok "time-awareness skip, unwritable log ($k): rc 0, nothing printed" || bad "time-awareness skip unwritable ($k): $(why "$k-s")"
done
echo "clock hooks: $fails failure(s)"; exit $((fails>0))
