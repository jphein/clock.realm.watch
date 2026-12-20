"""weekday_date_scan: find weekday+date pairs in a final reply whose weekday is wrong ("Thu 12-04" when 12-04 is a Friday).

Used by hooks/weekday-date-check.sh (a Stop hook). Reads the Stop payload (JSON) on stdin and prints one line per
wrong pair (at most three): the finding text, in the same words as dreamteam's weekday-date guard.

The pair shapes, the year rule and the verdicts are dreamteam's weekday-date guard's (scripts/weekday-date-guard.py,
dreamteam#538, which judges outbound Bash commands at PreToolUse); this file judges the final reply at Stop, and the
two must agree on every input (tests/weekday-date-drift.sh compares them pair by pair):
- a pair is <Weekday>[,] <MM-DD> or <Weekday>[,] <YYYY-MM-DD>: Weekday one of Mon..Sun or Monday..Sunday, capitalised,
  with no letter before it; month and day of one or two digits, no digit after;
- a month outside 1-12 or a day outside 1-31 is no date and is left alone;
- a bare MM-DD is the one such day from 60 days before today to 305 days after (the earliest if two); when no real
  day is in that window, today's year (and a day that does not exist, 02-30, is then reported as no such day);
- an explicit year is judged in that year.
Prose only (a Stop reply quotes things): fenced blocks and inline code spans are skipped, a pair inside quotation
marks (a quote mark right before the weekday) is an example, not a claim, and a blockquote line ("> ...") is skipped.
Reply text: payload["last_assistant_message"] when it is a string (an empty string: nothing), else the text blocks of
the assistant entries after the last user entry in payload["transcript_path"] (last 2 MB). Any other event: nothing.
Today: WEEKDAY_CHECK_TODAY=YYYY-MM-DD when set (tests), else the local date.
"""
import datetime
import json
import os
import re
import sys

TAIL_BYTES = 2_000_000
MAX_HITS = 3
DAYS = {"Monday": 1, "Tuesday": 2, "Wednesday": 3, "Thursday": 4, "Friday": 5, "Saturday": 6, "Sunday": 7}
SHORT = {name[:3]: n for name, n in DAYS.items()}
NAMES = sorted(list(DAYS) + list(SHORT), key=len, reverse=True)
PAIR = re.compile(r"(?<![A-Za-z])(" + "|".join(NAMES) + r"),?\s+(?:(\d{4})-)?(\d{1,2})-(\d{1,2})(?![\d])")
BACK, AHEAD = 60, 305
QUOTES = "'\"‘“«`"
FENCE = re.compile(r"^ {0,3}(`{3,}|~{3,})")
CODE = re.compile(r"(`+)[^`\n]+?\1")


def today():
    t = os.environ.get("WEEKDAY_CHECK_TODAY")
    return datetime.date.fromisoformat(t) if t else datetime.date.today()


def resolve_year(month, day, now):
    for y in (now.year - 1, now.year, now.year + 1):
        try:
            d = datetime.date(y, month, day)
        except ValueError:
            continue
        if -BACK <= (d - now).days <= AHEAD:
            return y
    return now.year


def verdict(m, now):
    """(iso, None) when the pair is right · (iso, 'Tuesday') when the date is that other weekday · (iso, '') when no
    such day · None when the shape is no date at all."""
    name, year, month, day = m.group(1), m.group(2), int(m.group(3)), int(m.group(4))
    if not (1 <= month <= 12 and 1 <= day <= 31):
        return None
    y = int(year) if year else resolve_year(month, day, now)
    iso = "%04d-%02d-%02d" % (y, month, day)
    try:
        got = datetime.date(y, month, day).isoweekday()
    except ValueError:
        return iso, ""
    want = DAYS.get(name) or SHORT.get(name)
    if got == want:
        return iso, None
    return iso, next(k for k, v in DAYS.items() if v == got)


def finding(m, iso, right):
    name, written = m.group(1), m.group(0).strip()
    if right == "":
        return "'%s': %s is no such day" % (written, iso)
    fix = right if len(name) > 3 else right[:3]
    rest = m.group(0)[len(name):].lstrip(",").strip()
    return "'%s': %s is a %s; write '%s %s'" % (written, iso, right, fix, rest)


def prose(text):
    """The reply with fenced blocks, inline code spans and blockquote lines blanked out."""
    out, fence = [], None
    for line in text.split("\n"):
        m = FENCE.match(line)
        if fence:
            if m and m.group(1)[0] == fence[0] and len(m.group(1)) >= len(fence):
                fence = None
            out.append("")
        elif m:
            fence = m.group(1)
            out.append("")
        elif line.lstrip().startswith(">"):
            out.append("")
        else:
            out.append(line)
    return CODE.sub(lambda c: " " * len(c.group(0)), "\n".join(out))


def find(text, now):
    hits = []
    for m in PAIR.finditer(text):
        if m.start() > 0 and text[m.start() - 1] in QUOTES:
            continue
        v = verdict(m, now)
        if v is None or v[1] is None:
            continue
        hits.append(finding(m, *v))
        if len(hits) >= MAX_HITS:
            break
    return hits


def reply_from_transcript(path):
    with open(path, "rb") as f:
        f.seek(0, 2)
        f.seek(max(0, f.tell() - TAIL_BYTES))
        data = f.read()
    texts = []
    for line in data.split(b"\n"):
        try:
            e = json.loads(line)
        except Exception:
            continue
        if not isinstance(e, dict) or e.get("isSidechain"):
            continue
        if e.get("type") == "user":
            texts = []
        elif e.get("type") == "assistant":
            content = (e.get("message") or {}).get("content") or []
            if isinstance(content, str):
                texts.append(content)
                continue
            for b in content:
                if isinstance(b, dict) and b.get("type") == "text" and isinstance(b.get("text"), str):
                    texts.append(b["text"])
    return "\n\n".join(texts)


def reply(payload):
    if payload.get("hook_event_name", "Stop") != "Stop":
        return ""
    msg = payload.get("last_assistant_message")
    if isinstance(msg, str):
        return msg
    path = payload.get("transcript_path")
    return reply_from_transcript(path) if isinstance(path, str) and path else ""


def main():
    try:
        payload = json.loads(sys.stdin.read())
    except Exception:
        return 0
    if not isinstance(payload, dict):
        return 0
    try:
        text = reply(payload)
    except OSError:
        return 0
    for h in find(prose(text), today()) if text else []:
        print(h)
    return 0


if __name__ == "__main__":
    sys.exit(main())
