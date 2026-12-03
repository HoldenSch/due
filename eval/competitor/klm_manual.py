"""Keystroke-level-model (Card, Moran & Newell 1980) time estimates, in seconds.
Due: think, type the whole sentence, Enter, wait for the parse (measured p50 0.56 s);
     if Due must ask, read the question and tap an answer.
By hand (Google Calendar web, click path): open the event form, type the title, set date,
     time (or All day), optional reminder, Save.  Operators: K 0.28 (average typist),
     P 1.10 (point), B 0.20 (click = press+release), H 0.40 (home hands), M 1.35 (think)."""
import csv, re, statistics as st
K, P, B, H, M = 0.28, 1.10, 0.20, 0.40, 1.35
PARSE_P50 = 0.56
CLICK = P + B
cut = re.compile(r"\s+(due|at|on|by|from|tomorrow|today|tonight|next|this|every|before|after|in|mon|tue|wed|thu|fri|sat|sun|jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec|\d)", re.I)
def title_len(s):
    m = cut.search(s); t = s[:m.start()] if m else s
    return max(len(t), 4)
rows = list(csv.DictReader(open('gold_2026-12-02.csv')))
due, hand = [], []
for r in rows:
    s = r['input']
    d = M + K * len(s) + K + PARSE_P50
    if r['should_ask'] == '1': d += M + CLICK
    due.append(d)
    h = M + CLICK                      # decide, open event form
    h += K * title_len(s)              # title
    h += M + CLICK + K * 5 + K         # date: click, type "12/14", Enter
    h += (CLICK + K * 6 + K) if r['kind'] == 'timed' else CLICK   # time, or All day
    if r['reminders_min'] not in ('', 'default'): h += 3 * CLICK + K + K       # custom reminder
    h += 2 * H + M + CLICK             # hands switch, check, Save
    hand.append(h)
print(len(rows), 'sentences')
print('Due  median %.1f s  mean %.1f s' % (st.median(due), st.mean(due)))
print('Hand median %.1f s  mean %.1f s' % (st.median(hand), st.mean(hand)))
print('ratio of medians %.2f' % (st.median(hand) / st.median(due)))
print('Due faster on %d of %d rows' % (sum(a < b for a, b in zip(due, hand)), len(rows)))
