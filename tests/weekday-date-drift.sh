#!/usr/bin/env bash
# Drift check: hooks/weekday_date_scan.py (this repo, the final reply at Stop) and dreamteam's weekday-date guard
# (scripts/weekday-date-guard.py, outbound commands at PreToolUse) must give the same verdict on every pair: the same
# pair found, the same date, the same weekday or "no such day". A fixture list of right, wrong, no-date and edge-year
# pairs (both ends of the 60-back / 305-ahead window, a year change, leap days), each with its own today, goes through
# both. The guard is found at DREAMTEAM_WEEKDAY_GUARD_PY; unset, this prints one note and passes (nothing compared).
# A stub `date` gives the guard the fixture's today (+%F) and passes every other call to the real date.
# Usage: tests/weekday-date-drift.sh [repo root]
set -uo pipefail
R="$(cd "${1:-$(dirname "$0")/..}" && pwd)"; SCAN=${WEEKDAY_SCAN_PY:-$R/hooks/weekday_date_scan.py}
G=${DREAMTEAM_WEEKDAY_GUARD_PY:-}
if [ -z "$G" ]; then echo "weekday-date-drift: SKIPPED, DREAMTEAM_WEEKDAY_GUARD_PY is not set (nothing compared)"; exit 0; fi
[ -f "$G" ] || { echo "weekday-date-drift: FAIL, DREAMTEAM_WEEKDAY_GUARD_PY=$G is not a file"; exit 1; }
T=$(mktemp -d "${TMPDIR:-/var/tmp}/clock-drift.XXXX"); trap 'rm -rf "$T"' EXIT
real=$(command -v date)
cat > "$T/date" <<EOS
#!/usr/bin/env bash
[ "\$*" = "+%F" ] && { echo "\$STUB_TODAY"; exit 0; }
exec "$real" "\$@"
EOS
chmod +x "$T/date"
cat > "$T/fixtures.txt" <<'EOF'
2026-12-19|Thu 12-04
2026-12-19|Thu 12-03
2026-12-19|Thursday 2026-12-04
2026-12-19|Thursday 2026-12-03
2026-12-19|Sun 12-20 01:00
2026-12-19|Sun 12-21 01:00
2026-12-19|Mon 12-21
2026-12-19|Mon 12-22
2026-12-19|Monday 12-22
2026-12-19|Tue, 12-23
2026-12-19|Sunday, 2026-12-20
2026-12-19|Tue 10-20
2026-12-19|Wed 10-20
2026-12-19|Tue 10-19
2026-12-19|Mon 10-19
2026-12-19|Wed 10-21
2026-12-19|Sat 02-30
2026-12-19|Wed 2026-02-29
2026-12-19|Mon 13-40
2026-12-19|Mon 12-32
2026-12-19|Fri 1-1
2026-12-19|Thu 9-17
2026-12-19|thu 12-04
2026-12-19|AMon 12-22
2026-12-19|Mondays 12-22
2026-12-19|Mon 12-22-2026
2026-12-19|Mon 12-222
2026-12-30|Fri 01-01
2026-12-30|Thu 01-01
2027-01-02|Thu 12-31
2027-01-02|Wed 12-31
2026-06-01|Tue 12-22
2026-06-01|Mon 03-01
2026-06-01|Sun 03-01
2026-06-01|Sun 02-29
2027-12-01|Tue 02-29
2027-12-01|Wed 02-29
EOF
cat > "$T/cmp.py" <<'PY'
"""cmp.py <scan.py> <guard.py> <fixtures>: one line per fixture; exit 1 on any disagreement."""
import importlib.util, os, re, sys, datetime
def load(name, path):
    spec = importlib.util.spec_from_file_location(name, path); m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m); return m
scan, guard = load("scan", sys.argv[1]), load("guard", sys.argv[2])
NORM = re.compile(r"^'(?P<w>.*)': (?:(?P<iso>\d{4}-\d{2}-\d{2}) is (?:a (?P<day>\w+)|no such day)|date -d cannot read (?P<iso2>\d{4}-\d{2}-\d{2}))")
def norm(lines):
    out = []
    for l in lines:
        m = NORM.match(l)
        out.append((m.group("w"), m.group("iso") or m.group("iso2"), m.group("day") or "-") if m else ("?", l, "?"))
    return out
bad = 0
for line in open(sys.argv[3]):
    today, text = line.rstrip("\n").split("|", 1)
    os.environ["STUB_TODAY"] = today
    mine = norm(scan.find(text, datetime.date.fromisoformat(today)))
    theirs = norm(guard.findings(text))
    if mine == theirs:
        print("same      %s | %-24s -> %s" % (today, text, mine or "right / no pair"))
    else:
        bad += 1
        print("DIFFERENT %s | %-24s scan=%s guard=%s" % (today, text, mine, theirs))
sys.exit(1 if bad else 0)
PY
PATH="$T:$PATH" python3 -I -B "$T/cmp.py" "$SCAN" "$G" "$T/fixtures.txt" > "$T/out" 2>&1; rc=$?
cat "$T/out"
n=$(grep -c . "$T/fixtures.txt"); d=$(grep -c '^DIFFERENT' "$T/out"); s=$(grep -c '^same' "$T/out")
if [ "$rc" = 0 ] && [ "$s" = "$n" ]; then echo "weekday-date-drift: $n pairs, all the same verdict"; exit 0; fi
echo "weekday-date-drift: FAIL, $d of $n differ ($s same, rc $rc)"; exit 1
