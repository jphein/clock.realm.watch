#!/usr/bin/env bash
# UserPromptSubmit hook — inject system time only when the prompt is time-related.
# False positives cost ~25 tokens; false negatives miss grounding. Pattern errs slightly
# toward over-matching since the failure mode of missing is worse than redundant context.

LOG=${TIME_AWARENESS_LOG:-${XDG_STATE_HOME:-$HOME/.local/state}/time-awareness.log}   # per user: on serialhub /tmp/time-awareness.log belonged to another account and failed the hook (2026-11-17)
# never stdout (it is the hook's JSON), never a failed hook: `--` so a LOG starting with "-" is not an option,
# stderr redirected before the append's own redirection. Per user, not symlink-safe: the state dir is trusted.
mkdir -p -- "$(dirname -- "$LOG" 2>/dev/null)" 2>/dev/null || true
INPUT=$(cat)
PROMPT=$(echo "$INPUT" | jq -r '.prompt // .userPrompt // ""' 2>/dev/null)

if echo "$PROMPT" | grep -qiE '(what (time|day|date)|how long (ago|until|has|did|will)|(second|minute|hour|day|week|month|year)s? (ago|from now)|elapsed|deadline|schedule|[Ee][Tt][Aa]\b|(this|last|next) (morning|evening|afternoon|night|week|month|year)|tonight|yesterday|tomorrow|today|right now|current (time|date)|since when|time ?zone|stale|out.?of.?date)'; then
  TIME=$(date +"%A %Y-%m-%d %H:%M %Z")
  printf '{"hookSpecificOutput":{"hookEventName":"UserPromptSubmit","additionalContext":"Current system time: %s"}}\n' "$TIME"
  echo "$(date -Iseconds) UserPromptSubmit MATCH" 2>/dev/null >> "$LOG" || true
else
  echo "$(date -Iseconds) UserPromptSubmit skip" 2>/dev/null >> "$LOG" || true
fi
