#!/usr/bin/env python3
"""Generates Tests/DueCoreTests/Fixtures/oracle.json: date and time phrases with the answer computed by Python's calendar,
independent of the Swift resolver, across many "now" values (year ends, leap days, month ends, DST changes) and time zones.
    python3 tools/gen_oracle.py
Each case: tz, now (local wall clock), phrases (what the resolver is given), expect.day (yyyy-MM-dd or null), expect.time (HH:MM or null),
expect.flag (true if the resolver should raise a question), expect.dayOneOf (for next-weekday style questions)."""
import datetime as dt, json, random, calendar, os
from zoneinfo import ZoneInfo

rng = random.Random(2680)
TZS = ["America/New_York", "America/Los_Angeles", "Europe/London", "Asia/Kolkata", "Pacific/Auckland", "UTC", "Asia/Tokyo"]
EDGE = ["2026-01-31", "2026-02-28", "2028-02-29", "2027-12-31", "2026-12-31", "2026-03-07", "2026-03-08", "2026-10-31", "2026-11-01", "2026-03-28",
        "2026-03-29", "2026-10-24", "2026-10-25", "2026-04-30", "2026-06-30", "2026-09-30", "2027-01-01", "2026-05-31", "2028-02-28", "2026-11-29"]

def rand_nows(n):
    out = []
    for e in EDGE:
        d = dt.date.fromisoformat(e)
        out.append((d, rng.choice([8, 10, 12, 15, 18, 21]), rng.choice([0, 7, 30, 42])))
    for _ in range(n):
        d = dt.date(2025, 1, 1) + dt.timedelta(days=rng.randrange(0, 365 * 4))
        out.append((d, rng.choice([5, 8, 10, 12, 14, 17, 19, 22]), rng.choice([0, 5, 15, 30, 42, 55])))
    return out

WD = ["monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday"]
WD3 = ["mon", "tue", "wed", "thu", "fri", "sat", "sun"]
MON = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
MONFULL = ["january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december"]

def add_months(d, n):
    m = d.month - 1 + n
    y = d.year + m // 12
    m = m % 12 + 1
    return dt.date(y, m, min(d.day, calendar.monthrange(y, m)[1]))

def next_md(d, mo, day):
    for y in range(d.year, d.year + 9):
        try:
            c = dt.date(y, mo, day)
        except ValueError:
            continue
        if c >= d:
            return c


ONES = ["zero","one","two","three","four","five","six","seven","eight","nine","ten","eleven","twelve","thirteen","fourteen","fifteen","sixteen","seventeen","eighteen","nineteen"]
TENS = {20:"twenty",30:"thirty",40:"forty",50:"fifty"}
def words(n):
    if n < 20: return ONES[n]
    t, u = divmod(n, 10)
    return TENS[t * 10] + ("" if u == 0 else " " + ONES[u])
ORD1 = ["zeroth","first","second","third","fourth","fifth","sixth","seventh","eighth","ninth","tenth","eleventh","twelfth","thirteenth","fourteenth","fifteenth","sixteenth","seventeenth","eighteenth","nineteenth"]
def ord_words(n):
    if n < 20: return ORD1[n]
    if n == 20: return "twentieth"
    if n == 30: return "thirtieth"
    t, u = divmod(n, 10)
    return TENS[t * 10] + " " + ORD1[u]

cases = []
def add(tmpl, tz, now, phrases, day=None, time=None, flag=False, one_of=None, end=None):
    d, h, m = now
    cases.append({"t": tmpl, "tz": tz, "now": f"{d.isoformat()}T{h:02d}:{m:02d}", "phrases": phrases,
                  "expect": {"day": day.isoformat() if day else None, "time": time, "end": end, "flag": flag, "dayOneOf": [x.isoformat() for x in one_of] if one_of else None}})

def hm(h, m=0): return f"{h:02d}:{m:02d}"

for now in rand_nows(260):
    tz = rng.choice(TZS)
    d = now[0]
    wd = d.weekday()
    # relative days
    add("tomorrow", tz, now, [rng.choice(["tomorrow", "tmrw", "tmr", "2moro"])], d + dt.timedelta(1))
    add("today", tz, now, ["today"], d)
    n = rng.choice([1, 2, 3, 4, 5, 6, 7, 10, 14, 21, 30, 45])
    add("in N days", tz, now, [f"in {n} days"], d + dt.timedelta(n))
    n = rng.choice([1, 2, 3, 4, 6, 8])
    add("in N weeks", tz, now, [f"in {n} weeks"], d + dt.timedelta(7 * n))
    n = rng.choice([1, 2, 3, 6])
    add("in N months", tz, now, [f"in {n} months"], add_months(d, n))
    add("day after tomorrow", tz, now, ["day after tomorrow"], d + dt.timedelta(2))
    add("a week from tomorrow", tz, now, ["a week from tomorrow"], d + dt.timedelta(8))
    n = rng.choice([2, 3])
    add("N weeks from today", tz, now, [f"{n} weeks from today"], d + dt.timedelta(7 * n))
    # weekdays
    t = rng.randrange(7)
    delta = (t - wd) % 7
    name = rng.choice([WD[t], WD3[t]])
    if delta == 0:
        add("weekday same day", tz, now, [name], d, flag=True)
    else:
        add("weekday", tz, now, [name], d + dt.timedelta(delta))
    add("this weekday", tz, now, [f"this {rng.choice([WD[t], WD3[t]])}"], d + dt.timedelta(delta))
    first = delta or 7
    if delta == 0:
        # "next tuesday" said on a Tuesday is a week out: the other reading is today, and +14 is not what anyone means. No question.
        add("next weekday same day", tz, now, [f"next {WD[t]}"], d + dt.timedelta(7))
    else:
        add("next weekday", tz, now, [f"next {WD[t]}"], flag=True, one_of=[d + dt.timedelta(first), d + dt.timedelta(first + 7)])
    # explicit month/day in several formats
    mo = rng.randrange(1, 13); dd = rng.randrange(1, calendar.monthrange(2027, mo)[1] + 1)
    tgt = next_md(d, mo, dd)
    fmt = rng.choice(["mon d", "d mon", "full d", "m/d", "mon dth", "iso"])
    if fmt == "mon d": ph = f"{MON[mo-1]} {dd}"
    elif fmt == "d mon": ph = f"{dd} {MON[mo-1]}"
    elif fmt == "full d": ph = f"{MONFULL[mo-1].capitalize()} {dd}"
    elif fmt == "m/d": ph = f"{mo}/{dd}"
    elif fmt == "mon dth": ph = f"{MON[mo-1]} {dd}{'th' if 10 <= dd % 100 <= 20 else {1:'st',2:'nd',3:'rd'}.get(dd % 10,'th')}"
    else:
        ph = f"{tgt.isoformat()}"
    add("month day " + fmt, tz, now, [ph], tgt)
    # explicit year in the future
    y = d.year + rng.choice([1, 2])
    mo2 = rng.randrange(1, 13); dd2 = rng.randrange(1, calendar.monthrange(y, mo2)[1] + 1)
    add("month day year", tz, now, [f"{MON[mo2-1]} {dd2} {y}"], dt.date(y, mo2, dd2))
    # ordinals
    o = rng.randrange(1, 32)
    found = None
    for k in range(0, 14):
        mm = add_months(dt.date(d.year, d.month, 1), k)
        if o <= calendar.monthrange(mm.year, mm.month)[1] and dt.date(mm.year, mm.month, o) >= d:
            found = dt.date(mm.year, mm.month, o); break
    sfx = 'th' if 10 <= o % 100 <= 20 else {1: 'st', 2: 'nd', 3: 'rd'}.get(o % 10, 'th')
    add("ordinal", tz, now, [f"the {o}{sfx}"], found)
    # end of month / week
    last = dt.date(d.year, d.month, calendar.monthrange(d.year, d.month)[1])
    add("end of month", tz, now, ["end of month"], last, flag=True)
    fri = d + dt.timedelta((4 - wd) % 7)
    add("end of week", tz, now, ["end of week"], fri, flag=True)
    # times (with an explicit far-future day so "past" never applies)
    far = d + dt.timedelta(rng.randrange(2, 40))
    day_ph = f"{MON[far.month-1]} {far.day}"
    h = rng.randrange(1, 13); mi = rng.choice([0, 15, 30, 45])
    ap = rng.choice(["am", "pm"])
    h24 = (h % 12) + (12 if ap == "pm" else 0)
    t_ph = f"{h}{':%02d' % mi if mi else ''}{ap}"
    add("time am/pm", tz, now, [day_ph, t_ph], far, hm(h24, mi))
    h2 = rng.randrange(13, 24); mi2 = rng.choice([0, 15, 30, 45])
    add("time 24h", tz, now, [day_ph, f"{h2}:{mi2:02d}"], far, hm(h2, mi2))
    add("noon", tz, now, [day_ph, "noon"], far, "12:00")
    add("midnight", tz, now, [day_ph, "midnight"], far, "23:59")
    hh = rng.randrange(1, 12)
    add("o'clock in the morning", tz, now, [day_ph, f"{hh} o'clock in the morning"], far, hm(hh))
    add("N in the evening", tz, now, [day_ph, f"{hh} in the evening"], far, hm(hh + 12))
    add("half past", tz, now, [day_ph, f"half past {hh} in the afternoon"], far, hm(hh + 12, 30) if hh < 12 else hm(12, 30))
    add("quarter to", tz, now, [day_ph, f"quarter to {hh + 1} in the afternoon"], far, hm((hh + 12), 45))
    s = rng.randrange(1, 12); e = s + rng.choice([1, 2])
    if e <= 12:
        # "9-10am": both in the same period
        s24 = s % 12; e24 = e % 12
        if e == 12: e24 = 12
        add("range am", tz, now, [day_ph, f"{s}-{e}am"], far, hm(s24), end=hm(e24 if e != 12 else 12)) if e < 12 else None
    # today with a clock time later or earlier than now
    nowmin = now[1] * 60 + now[2]
    later = nowmin + rng.choice([30, 90, 240])
    if later < 23 * 60:
        lh, lm = divmod(later, 60)
        add("today later", tz, now, ["today", f"{lh:02d}:{lm:02d}"], d, hm(lh, lm)) if lh >= 13 else None
    # in N hours (real elapsed time, so a DST change moves the wall clock)
    n = rng.choice([1, 2, 3, 5])
    aware = dt.datetime(d.year, d.month, d.day, now[1], now[2], tzinfo=ZoneInfo(tz))
    tgt = (aware.astimezone(dt.timezone.utc) + dt.timedelta(hours=n)).astimezone(ZoneInfo(tz))
    add("in N hours", tz, now, [f"in {n} hours"], tgt.date(), hm(tgt.hour, tgt.minute))

    # ---- spoken forms (voice dictation): dates and times written out in words
    sd = d + dt.timedelta(rng.randrange(2, 60))
    month_words = MONFULL[sd.month - 1]
    sh = rng.randrange(1, 13); sm = rng.choice([0, 15, 30, 45])
    sap = rng.choice(["am", "pm"])
    sh24 = (sh % 12) + (12 if sap == "pm" else 0)
    ap_words = "a m" if sap == "am" else "p m"
    if sm == 0: tw = f"{words(sh)} {ap_words}"
    else: tw = f"{words(sh)} {words(sm)} {ap_words}"
    add("spoken date and time", tz, now, [f"{month_words} {ord_words(sd.day)}", tw], sd, hm(sh24, sm))
    add("spoken ordinal day", tz, now, [f"the {ord_words(o)}"], found)
    pw = rng.choice([("in the morning", False), ("in the afternoon", True), ("in the evening", True)])
    hh2 = rng.randrange(1, 12)
    mm2 = rng.choice([0, 15, 30, 45])
    t_sp = f"{words(hh2)}" + (f" {words(mm2)}" if mm2 else "") + f" {pw[0]}"
    add("spoken time in the period", tz, now, [f"{month_words} {ord_words(sd.day)}", t_sp], sd, hm(hh2 + (12 if pw[1] else 0), mm2))
    mins = rng.choice([5, 10, 20, 25]); hh3 = rng.randrange(2, 12)
    add("N to hour", tz, now, [f"{month_words} {ord_words(sd.day)}", f"{words(mins)} to {words(hh3)} in the afternoon"], sd, hm(hh3 - 1 + 12, 60 - mins))
    add("N past hour", tz, now, [f"{month_words} {ord_words(sd.day)}", f"{words(mins)} past {words(hh3)} in the evening"], sd, hm(hh3 + 12, mins))
    nn = rng.choice([2, 3, 5, 10, 14])
    add("spoken in N days", tz, now, [f"in {words(nn)} days"], d + dt.timedelta(nn))
    add("a couple of weeks", tz, now, ["in a couple of weeks"], d + dt.timedelta(14))
    add("a fortnight", tz, now, ["in a fortnight"], d + dt.timedelta(14))
    t2 = rng.randrange(7); dl = (t2 - wd) % 7
    add("N weeks from weekday", tz, now, [f"two weeks from {WD[t2]}"], d + dt.timedelta(dl + 14))
    # day-first numeric dates (unambiguous when the first number is above 12)
    fd = d + dt.timedelta(rng.randrange(1, 300))
    if fd.day > 12:
        cases.append({"t": "numeric day over 12", "tz": tz, "now": f"{d.isoformat()}T{now[1]:02d}:{now[2]:02d}", "phrases": [f"{fd.day}/{fd.month}"],
                      "expect": {"day": fd.isoformat(), "time": None, "end": None, "flag": False, "dayOneOf": None}})
    # shift-style ranges with single-letter suffixes, including overnight
    sa = rng.randrange(1, 12); sb = rng.randrange(1, 12)
    if sa != sb:
        add("range a/p overnight", tz, now, [day_ph, f"{sa}p-{sb}a"], far, hm(sa + 12), end=hm(sb))
        add("range a to p", tz, now, [day_ph, f"{sa}a-{sb}p"], far, hm(sa), end=hm(sb + 12))

    # ---- combinations: day word + clock time
    tdelta = (t - wd) % 7
    h3 = rng.randrange(1, 12)
    if tdelta != 0:
        add("weekday + am/pm", tz, now, [f"{rng.choice([WD[t], WD3[t]])} {h3}pm"], d + dt.timedelta(tdelta), hm(h3 + 12))
        add("weekday + 24h", tz, now, [f"{rng.choice([WD[t], WD3[t]])} 17:30"], d + dt.timedelta(tdelta), "17:30")
    add("tomorrow + am", tz, now, ["tomorrow", f"{h3}am"], d + dt.timedelta(1), hm(h3))
    add("tomorrow at pm", tz, now, [f"tmrw at {h3}:30pm"], d + dt.timedelta(1), hm(h3 + 12, 30))
    add("tomorrow morning N", tz, now, ["tomorrow", f"morning {h3}"], d + dt.timedelta(1), hm(h3))
    add("tomorrow evening N", tz, now, ["tomorrow", f"evening {h3}"], d + dt.timedelta(1), hm(h3 + 12))
    add("tonight N", tz, now, ["tonight", f"{rng.randrange(7, 12)}"], d, hm(rng.randrange(7, 12) + 12)) if False else None
    # ranges
    a = rng.randrange(1, 10); b = a + rng.choice([1, 2])
    add("range pm", tz, now, [day_ph, f"{a}-{b}pm"], far, hm(a + 12), end=hm(b + 12))
    add("range to", tz, now, [day_ph, f"{a}pm to {b}pm"], far, hm(a + 12), end=hm(b + 12))
    add("range 24h", tz, now, [day_ph, f"1{a % 4}:00 to 1{a % 4 + 3}:30"], far, hm(10 + a % 4 + 0 if False else int(f"1{a % 4}")), end=hm(int(f"1{a % 4 + 3}"), 30))
    # minutes ahead
    nm = rng.choice([10, 20, 45, 90])
    aware2 = dt.datetime(d.year, d.month, d.day, now[1], now[2], tzinfo=ZoneInfo(tz))
    tg = (aware2.astimezone(dt.timezone.utc) + dt.timedelta(minutes=nm)).astimezone(ZoneInfo(tz))
    add("in N minutes", tz, now, [f"in {nm} minutes"], tg.date(), hm(tg.hour, tg.minute))
    # vague weeks
    nxt_mon = d + dt.timedelta(8 if wd == 6 else 7 - wd)   # weeks start on Sunday
    add("next week", tz, now, ["next week"], nxt_mon, flag=True)
    sat = d + dt.timedelta((5 - wd) % 7)
    add("this weekend", tz, now, ["this weekend"], sat, flag=True)
    # holidays (next occurrence on or after today)
    hol = rng.choice([("christmas", 12, 25), ("christmas eve", 12, 24), ("new years eve", 12, 31), ("new year's day", 1, 1), ("halloween", 10, 31), ("valentine's day", 2, 14)])
    add("holiday", tz, now, [hol[0]], next_md(d, hol[1], hol[2]))

    # ---- keyboard and spelling damage: the same dates and times, written the way a rushed thumb writes them
    def typo(w):
        i = rng.randrange(1, len(w) - 1)
        kind = rng.choice(["drop", "swap", "double"])
        if kind == "drop": return w[:i] + w[i + 1:]
        if kind == "swap": return w[:i] + w[i + 1] + w[i] + w[i + 2:]
        return w[:i] + w[i] + w[i:]
    def mangle_time(h, mi, ap):
        base = f"{h}:{mi:02d}" if mi else f"{h}"
        opts = [f"{base}{ap}", f"{base} {ap}", f"{base} {ap.upper()}", f"{base}{ap[0]}.m.", f"{base} {ap[0].upper()}.M."]
        if mi: opts += [f"{h}: {mi:02d} {ap}", f"{h}.{mi:02d}{ap}", f"{h} :{mi:02d}{ap}"]
        return rng.choice(opts)
    add("damaged tomorrow", tz, now, [typo("tomorrow")], d + dt.timedelta(1))
    wt = typo(WD[t])
    while wt == "tursday": wt = typo(WD[t])      # one edit from both tuesday and thursday: the app asks instead of guessing
    add("damaged weekday", tz, now, [wt] if tdelta != 0 or True else [WD[t]], d + dt.timedelta(tdelta) if tdelta != 0 else d, flag=(tdelta == 0))
    mfull = MONFULL[mo - 1]
    dm_ph = rng.choice([f"{typo(mfull) if len(mfull) >= 7 else mfull} {dd}", f"{MON[mo-1]}-{dd}", f"{dd}-{MON[mo-1]}", f"{MON[mo-1]}{dd}", f"{MON[mo-1].capitalize()}. {dd}", f"{mo}/ {dd}", f"{mo} / {dd}"])
    add("damaged month day", tz, now, [dm_ph], next_md(d, mo, dd))
    add("damaged time", tz, now, [day_ph, mangle_time(h, mi, ap)], far, hm(h24, mi))
    add("glued day and time", tz, now, [f"{MON[far.month-1]}{far.day}{h}{ap}" if False else f"{WD3[far.weekday()]}{h}{ap}"], far if far.weekday() != wd else None, hm(h24, 0)) if False else None
    add("glued tmrw and time", tz, now, [f"tmrw{h}{ap}"], d + dt.timedelta(1), hm(h24, 0))
    add("glued in N days", tz, now, [f"in{rng.choice(['three','two','five'])} days"], None) if False else None

    # ---- noise around otherwise clean phrases: case, emoji, punctuation, odd spaces, smart punctuation
    def noisy(ph):
        k = rng.choice(["upper", "emoji", "bang", "nbsp", "paren", "quote", "trail"])
        if k == "upper": return ph.upper()
        if k == "emoji": return "🗓️ " + ph + " ✅"
        if k == "bang": return ph + "!!"
        if k == "nbsp": return ph.replace(" ", "\u00a0")
        if k == "paren": return "(" + ph + ")"
        if k == "quote": return "\u201c" + ph + "\u201d"
        return ph + " ??"
    add("noisy month day", tz, now, [noisy(f"{MON[mo-1]} {dd}")], next_md(d, mo, dd))
    add("noisy time", tz, now, [day_ph, noisy(t_ph)], far, hm(h24, mi))
    add("noisy tomorrow", tz, now, [noisy("tomorrow")], d + dt.timedelta(1))
    add("noisy weekday", tz, now, [noisy(WD[t])], d + dt.timedelta(tdelta) if tdelta != 0 else d, flag=(tdelta == 0))

out = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "Tests", "DueCoreTests", "Fixtures", "oracle.json")
json.dump(cases, open(out, "w"), separators=(",", ":"))
print(len(cases), "cases ->", os.path.normpath(out))
