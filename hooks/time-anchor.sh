#!/usr/bin/env bash
# SessionStart hook — anchor the conversation with a single timestamp at session start.
# Pairs with time-awareness.sh (UserPromptSubmit) so the model has a baseline plus
# on-demand grounding. Cheap (~15 tokens, fires once).

LOG=${TIME_AWARENESS_LOG:-${XDG_STATE_HOME:-$HOME/.local/state}/time-awareness.log}   # per user: on serialhub /tmp/time-awareness.log belonged to another account and failed the hook (2026-11-17)
# never stdout (it is the hook's JSON), never a failed hook: `--` so a LOG starting with "-" is not an option,
# stderr redirected before the append's own redirection. Per user, not symlink-safe: the state dir is trusted.
mkdir -p -- "$(dirname -- "$LOG" 2>/dev/null)" 2>/dev/null || true
TIME=$(date +"%A %Y-%m-%d %H:%M %Z")
printf '{"hookSpecificOutput":{"hookEventName":"SessionStart","additionalContext":"Session begins at %s."}}\n' "$TIME"
echo "$(date -Iseconds) SessionStart anchor=$TIME" 2>/dev/null >> "$LOG" || true
