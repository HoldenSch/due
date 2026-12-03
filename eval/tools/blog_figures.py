#!/usr/bin/env python3
"""Writes the three blog figures (SVG, grayscale-legible: bar lightness plus direct labels) to blog/hugo/.
Every number below is copied from a file in this repo (source named beside it); nothing is computed from new runs.
  python3 eval/tools/blog_figures.py"""
import os
OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "blog", "hugo")
os.makedirs(OUT, exist_ok=True)
FONT = 'font-family="Helvetica Neue, Helvetica, Arial, sans-serif"'

def svg(w, h, body, title, desc):
    return (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {w} {h}" width="{w}" role="img" aria-labelledby="t d" {FONT}>'
            f'<title id="t">{title}</title><desc id="d">{desc}</desc><rect width="{w}" height="{h}" fill="#fff"/>{body}</svg>')

def bar(x, y, w, h, fill, label_left, value, note="", lx=0, nfill="#444"):
    return (f'<text x="{lx}" y="{y+h*0.68}" font-size="15" fill="#111">{label_left}</text>'
            f'<rect x="{x}" y="{y}" width="{w}" height="{h}" fill="{fill}" stroke="#111" stroke-width="1"/>'
            f'<text x="{x+w+8}" y="{y+h*0.68}" font-size="15" font-weight="700" fill="#111">{value}</text>'
            + (f'<text x="{x+w+66}" y="{y+h*0.68}" font-size="13" fill="{nfill}">{note}</text>' if note else ""))

# ---- Figure 1: accuracy against cost per entry, log scale (source: eval/RIGOR.md, arms table, repeat 1, 1,398 rows) ----
pts = [("Model alone (no code)", 0.00003, 69.6, "#bdbdbd", "a"), ("Due: cascade + code", 0.00006, 93.4, "#111", "b"), ("Expert model + code", 0.00095, 93.2, "#777", "c")]
import math
x0, x1, y0, y1 = 90, 640, 40, 250
def px(c): return x0 + (math.log10(c) - math.log10(2e-5)) / (math.log10(2e-3) - math.log10(2e-5)) * (x1 - x0)
def py(a): return y1 - (a - 60) / (100 - 60) * (y1 - y0)
b = f'<line x1="{x0}" y1="{y1}" x2="{x1}" y2="{y1}" stroke="#111"/><line x1="{x0}" y1="{y0}" x2="{x0}" y2="{y1}" stroke="#111"/>'
for a in (60, 70, 80, 90, 100): b += f'<line x1="{x0-4}" y1="{py(a)}" x2="{x0}" y2="{py(a)}" stroke="#111"/><text x="{x0-8}" y="{py(a)+4}" font-size="12" text-anchor="end">{a}</text>'
for c, l in ((3e-5, "$0.00003"), (1e-4, "$0.0001"), (1e-3, "$0.001")): b += f'<line x1="{px(c)}" y1="{y1}" x2="{px(c)}" y2="{y1+4}" stroke="#111"/><text x="{px(c)}" y="{y1+18}" font-size="12" text-anchor="middle">{l}</text>'
b += f'<text x="{(x0+x1)/2}" y="{y1+42}" font-size="13" text-anchor="middle">cost per entry, US dollars (log scale)</text>'
b += f'<text transform="rotate(-90 22 {(y0+y1)/2})" x="22" y="{(y0+y1)/2}" font-size="13" text-anchor="middle">right on all fields (%)</text>'
for lbl, c, a, f, _ in pts:
    b += f'<circle cx="{px(c)}" cy="{py(a)}" r="9" fill="{f}" stroke="#111" stroke-width="1.5"/><text x="{px(c)+(-14 if c>5e-4 else 14)}" y="{py(a)-12}" font-size="14" font-weight="700" text-anchor="{'end' if c>5e-4 else 'start'}">{lbl}</text><text x="{px(c)+(-14 if c>5e-4 else 14)}" y="{py(a)+6}" font-size="12" fill="#444" text-anchor="{'end' if c>5e-4 else 'start'}">{a}% at ${c:.5f}</text>'
b += f'<text x="{x0+6}" y="{y0-14}" font-size="13" fill="#444">Same 1,398 sentences, same day. Expert + code costs 17x more for 0.2 points less.</text>'
open(os.path.join(OUT, "fig1-accuracy-vs-cost.svg"), "w").write(svg(680, 310, b, "Accuracy against cost per entry for three arms",
    "Scatter plot: model alone 69.6 percent at 0.00003 dollars, Due 93.4 percent at 0.00006 dollars, expert model with code 93.2 percent at 0.00095 dollars."))

# ---- Figure 2: ask policy (source: eval/OVERNIGHT.md, ask policy frontier, 1,398 rows, one run per arm) ----
rows = [("Never ask", 86.8, "#bdbdbd", "0 needless questions, 136 silent errors"), ("Ask by rule (Due)", 93.4, "#111", "10 needless questions, 25 silent errors"), ("Ask more (vague times too)", 89.7, "#777", "77 needless questions, 12 silent errors")]
b = f'<text x="0" y="22" font-size="14" fill="#444">Right after the scripted answer to any question (%). Axis starts at 0.</text>'
for i, (l, a, f, n) in enumerate(rows):
    y = 44 + i * 62
    b += f'<text x="0" y="{y+18}" font-size="15">{l}</text><rect x="250" y="{y}" width="{a/100*380}" height="26" fill="{f}" stroke="#111"/><text x="{250+a/100*380+8}" y="{y+19}" font-size="15" font-weight="700">{a}%</text><text x="250" y="{y+44}" font-size="13" fill="#444">{n}</text>'
b += '<line x1="250" y1="38" x2="250" y2="226" stroke="#111"/>'
open(os.path.join(OUT, "fig2-ask-policy.svg"), "w").write(svg(700, 236, b, "Accuracy and errors under three ask policies",
    "Never ask 86.8 percent with 136 silent errors; ask by rule 93.4 percent with 25 silent errors and 10 needless questions; ask more 89.7 percent with 12 silent errors and 77 needless questions."))

# ---- Figure 3: the same 78 sentences in four tools (source: eval/competitor/results_2026-12-02/SCORES.md) ----
tools = [("Due", 91.0, 83.3, "#111"), ("Plain frontier prompt (ChatGPT, 3 runs)", 92.3, 82.1, "#777"), ("Todoist quick add", 65.4, 64.1, "#bdbdbd"), ("Google Calendar quick-create", 7.7, 6.4, "#e5e5e5")]
b = f'<text x="0" y="16" font-size="14" fill="#444">Solid bar: kind, date and time all right. Dashed bar: also category, reminders, length right.</text><text x="0" y="34" font-size="14" fill="#444">78 sentences, one run per tool (ChatGPT: three runs with identical scores).</text>'
for i, (l, s, f, c) in enumerate(tools):
    y = 56 + i * 70
    b += (f'<text x="0" y="{y+17}" font-size="15">{l}</text><rect x="300" y="{y}" width="{s/100*330}" height="22" fill="{c}" stroke="#111"/><text x="{300+s/100*330+8}" y="{y+17}" font-size="15" font-weight="700">{s}%</text>'
          f'<rect x="300" y="{y+28}" width="{f/100*330}" height="16" fill="#fff" stroke="#111" stroke-dasharray="4 2"/><text x="{300+f/100*330+8}" y="{y+41}" font-size="13">{f}%</text>')
b += '<line x1="300" y1="50" x2="300" y2="334" stroke="#111"/>'
open(os.path.join(OUT, "fig3-four-tools.svg"), "w").write(svg(760, 344, b, "Four tools on the same 78 sentences",
    "Due 91.0 percent schedule right and 83.3 fully right; ChatGPT 92.3 and 82.1; Todoist 65.4 and 64.1; Google Calendar quick-create 7.7 and 6.4."))
# ---- Figure 4: prompt layout and prefix caching (source: eval/runs/*cacheexp2-A-stable, *cacheexp3-B-datefirst, *cacheexp-nonce-C; 77 sentences each) ----
arms = [("Date line last (Due)", 96.4, 0.000029, "#111"), ("Date line first", 1.3, 0.000094, "#777"), ("Random id first (control)", 0.0, 0.000098, "#bdbdbd")]
b = '<text x="0" y="20" font-size="14" fill="#444">Same 77 sentences, each typed one minute after the last. Left bar: share of prompt tokens served from cache. Right bar: cost per entry.</text>'
for i, (l, c, usd, f) in enumerate(arms):
    y = 44 + i * 62
    b += (f'<text x="0" y="{y+18}" font-size="15">{l}</text><rect x="230" y="{y}" width="{max(c,0.4)/100*200}" height="26" fill="{f}" stroke="#111"/><text x="{230+max(c,0.4)/100*200+8}" y="{y+19}" font-size="15" font-weight="700">{c}% cached</text>'
          f'<rect x="520" y="{y}" width="{usd/0.0001*140}" height="26" fill="{f}" stroke="#111"/><text x="{520+usd/0.0001*140+8}" y="{y+19}" font-size="15" font-weight="700">${usd:.6f}</text>')
b += '<line x1="230" y1="38" x2="230" y2="222" stroke="#111"/><line x1="520" y1="38" x2="520" y2="222" stroke="#111"/>'
open(os.path.join(OUT, "fig4-prompt-layout-cache.svg"), "w").write(svg(780, 232, b, "Prompt layout, prefix cache hits and cost per entry",
    "Date line last: 96.4 percent of prompt tokens cached and 0.000029 dollars per entry. Date line first: 1.3 percent cached and 0.000094 dollars. Random id first: 0 percent cached and 0.000098 dollars."))
print("wrote", sorted(os.listdir(OUT)))
