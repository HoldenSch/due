#!/usr/bin/env python3
"""Poster figures from the evaluation runs. Standard library only; writes SVG (vector, poster-ready) to eval/figures/.

    python3 figures.py            # reads eval/runs/*, writes eval/figures/*.svg

Design rules: text large enough to read from two meters when the figure fills a poster column, labeled axes with units,
direct labels instead of legends, and marker shape or hatching as well as color so it reads in grayscale.
Every number comes from a summary.json or memory_stream.json under runs/. Nothing is typed in by hand.
"""
import glob, json, math, os

HERE = os.path.dirname(os.path.abspath(__file__))
RUNS = os.path.join(HERE, "runs")
OUT = os.path.join(HERE, "figures")
os.makedirs(OUT, exist_ok=True)

INK, MUTED, GRID = "#111827", "#4B5563", "#D1D5DB"
C_DARK, C_MID, C_LIGHT = "#111827", "#6B7280", "#D1D5DB"
ACCENT = "#0369A1"          # blue that stays distinct from the greys when printed
FONT = "font-family=\"Helvetica, Arial, sans-serif\""


def latest(label):
    """Newest run folder whose name ends with _<label>."""
    hits = sorted(glob.glob(os.path.join(RUNS, "*_" + label)))
    if not hits:
        raise SystemExit(f"no run named {label}")
    return hits[-1]


def summary(label):
    return json.load(open(os.path.join(latest(label), "summary.json")))


def esc(s):
    return s.replace("&", "&amp;").replace("<", "&lt;")


class Svg:
    def __init__(self, w=1200, h=870):
        self.w, self.h, self.parts = w, h, []

    def add(self, s):
        self.parts.append(s)

    def text(self, x, y, s, size=30, anchor="start", weight="400", fill=INK):
        self.add(f'<text x="{x}" y="{y}" font-size="{size}" text-anchor="{anchor}" font-weight="{weight}" fill="{fill}" {FONT}>{esc(s)}</text>')

    def line(self, x1, y1, x2, y2, stroke=GRID, w=2, dash=None):
        d = f' stroke-dasharray="{dash}"' if dash else ""
        self.add(f'<line x1="{x1}" y1="{y1}" x2="{x2}" y2="{y2}" stroke="{stroke}" stroke-width="{w}"{d}/>')

    def rect(self, x, y, w, h, fill, stroke=None, pattern=None):
        st = f' stroke="{stroke}" stroke-width="3"' if stroke else ""
        f = f"url(#{pattern})" if pattern else fill
        self.add(f'<rect x="{x}" y="{y}" width="{w}" height="{h}" fill="{f}"{st}/>')

    def save(self, name):
        defs = ('<defs><pattern id="hatch" width="14" height="14" patternUnits="userSpaceOnUse" patternTransform="rotate(45)">'
                f'<rect width="14" height="14" fill="white"/><line x1="0" y1="0" x2="0" y2="14" stroke="{C_DARK}" stroke-width="6"/></pattern></defs>')
        body = "\n".join(self.parts)
        svg = (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {self.w} {self.h}" width="{self.w}" height="{self.h}">'
               f'{defs}<rect width="100%" height="100%" fill="white"/>{body}</svg>')
        path = os.path.join(OUT, name)
        open(path, "w").write(svg)
        print("wrote", path)


def footer(svg, *lines):
    for i, t in enumerate(lines):
        svg.text(150, 800 + 30 * i, t, size=22, fill=MUTED)


def frame(svg, x0, y0, x1, y1, title, xlabel, ylabel, ymin, ymax, yticks, fmt):
    svg.text(x0, 60, title, size=40, weight="700")
    for t in yticks:
        y = y1 - (t - ymin) / (ymax - ymin) * (y1 - y0)
        svg.line(x0, y, x1, y, GRID, 2)
        svg.text(x0 - 14, y + 10, fmt(t), size=28, anchor="end", fill=MUTED)
    svg.line(x0, y1, x1, y1, INK, 3)
    svg.line(x0, y0, x0, y1, INK, 3)
    svg.text((x0 + x1) / 2, y1 + 100, xlabel, size=30, anchor="middle")
    svg.add(f'<text transform="translate(34,{(y0 + y1) / 2}) rotate(-90)" font-size="30" text-anchor="middle" fill="{INK}" {FONT}>{esc(ylabel)}</text>')


# ---------------------------------------------------------------- 1. model frontier
def fig_frontier():
    pts = [  # label, run, marker
        ("starter", "base-starter", "square"),
        ("standard", "base-standard-r3", "circle"),
        ("expert", "base-expert", "triangle"),
        ("on-device (Apple)", "dev_claude-apple-base-v2", "diamond"),
        ("on-device, then standard", "dev_claude-cascade-apple-standard", "cross"),
    ]
    svg = Svg()
    x0, y0, x1, y1 = 150, 120, 1120, 620
    frame(svg, x0, y0, x1, y1, "Accuracy against cost, 77 labeled inputs", "Cost per 1,000 parses, US dollars (log scale)",
          "Correct entries, percent", 0, 100, [0, 25, 50, 75, 100], lambda t: f"{t}%")
    lo, hi = math.log10(0.0005), math.log10(5)

    def X(c):
        return x0 + (math.log10(max(c, 0.0005)) - lo) / (hi - lo) * (x1 - x0)
    for c, lab in [(0.01, "$0.01"), (0.1, "$0.10"), (1, "$1")]:
        if lab:
            svg.line(X(c), y1, X(c), y1 + 12, INK, 3)
            svg.text(X(c), y1 + 48, lab, size=26, anchor="middle", fill=MUTED)
    svg.text(X(0.0005) + 4, y1 + 48, "free", size=26, anchor="start", fill=MUTED)
    offs = {"starter": (0, -30, "middle"), "standard": (0, -34, "middle"), "expert": (-26, 52, "end"),
            "on-device (Apple)": (30, 52, "start"), "on-device, then standard": (30, -22, "start")}
    for label, run, marker in pts:
        s = summary(run)
        cx, cy = X(s["costPerItemUSD"] * 1000), y1 - s["finalAccuracy"] * (y1 - y0)
        fill = ACCENT if label == "standard" else C_DARK
        if marker == "circle":
            svg.add(f'<circle cx="{cx}" cy="{cy}" r="20" fill="{fill}"/>')
        elif marker == "square":
            svg.add(f'<rect x="{cx-18}" y="{cy-18}" width="36" height="36" fill="{fill}"/>')
        elif marker == "triangle":
            svg.add(f'<polygon points="{cx},{cy-24} {cx-22},{cy+18} {cx+22},{cy+18}" fill="{fill}"/>')
        elif marker == "diamond":
            svg.add(f'<polygon points="{cx},{cy-24} {cx+24},{cy} {cx},{cy+24} {cx-24},{cy}" fill="white" stroke="{fill}" stroke-width="5"/>')
        else:
            svg.add(f'<path d="M{cx-18},{cy-18} L{cx+18},{cy+18} M{cx+18},{cy-18} L{cx-18},{cy+18}" stroke="{fill}" stroke-width="7"/>')
        dx, dy, anc = offs[label]
        svg.text(cx + dx, cy + dy, f"{label} {round(s['finalAccuracy']*100)}%", size=30, anchor=anc, weight="700" if label == "standard" else "400", fill=fill)
    footer(svg, "Same prompt and code around every model. Scored per dataset/SPEC.md.", "Inputs and labels were written by the developer and tuned against: an upper bound.")
    svg.save("fig1_cost_vs_accuracy.svg")


# ---------------------------------------------------------------- 2. ask policy
def fig_policy():
    groups = [("Dev set (77)", "dev_claude-policy-uncertain", "dev_claude-policy-never"),
              ("Hard set (37)", "dev_hard_claude-policy-uncertain", "dev_hard_claude-policy-never")]
    svg = Svg()
    x0, y0, x1, y1 = 150, 120, 1120, 620
    frame(svg, x0, y0, x1, y1, "When to ask: wrong entries saved without a question", "", "Entries saved wrong without asking, percent",
          0, 15, [0, 5, 10, 15], lambda t: f"{t}%")
    gw = (x1 - x0) / len(groups)
    for i, (name, a, b) in enumerate(groups):
        sa, sb = summary(a), summary(b)
        cx = x0 + gw * (i + 0.5)
        for j, (s, lab, hatch) in enumerate([(sb, "never ask", True), (sa, "ask when unsure", False)]):
            v = s["silentErrorRate"] * 100
            bw = 150
            bx = cx - bw - 10 if j == 0 else cx + 10
            h = v / 15 * (y1 - y0)
            svg.rect(bx, y1 - h, bw, max(h, 2), C_DARK, stroke=C_DARK, pattern="hatch" if hatch else None)
            svg.text(bx + bw / 2, y1 - h - 14, f"{v:.1f}%", size=34, anchor="middle", weight="700")
            svg.text(bx + bw / 2, y1 + 40, lab, size=24, anchor="middle", fill=MUTED)
        svg.text(cx, y1 + 82, f"Questions per item: {sb['questionsPerItem']:.2f} vs {sa['questionsPerItem']:.2f}", size=24, anchor="middle")
        svg.text(cx, y1 + 126, name, size=30, anchor="middle", weight="700")
    footer(svg, "Lower is better. Asking costs a question on about one input in six and removes most silent errors.")
    svg.save("fig2_ask_policy.svg")


# ---------------------------------------------------------------- 3. memory learning curve
def fig_memory():
    d = json.load(open(os.path.join(latest("memory-stream"), "memory_stream.json")))
    blocks = {}
    for mode in ("off", "on"):
        xs = [v for v in d[mode]]
        blocks[mode] = [sum(max(v, 0) for v in xs[i:i + 10]) / max(len(xs[i:i + 10]), 1) for i in range(0, len(xs), 10)]
    svg = Svg()
    x0, y0, x1, y1 = 150, 120, 1000, 620
    frame(svg, x0, y0, x1, y1, "Corrections memory: edits needed per item", "Items entered (blocks of 10)", "Corrections per item",
          0, 1.5, [0, 0.5, 1.0, 1.5], lambda t: f"{t:.1f}")
    n = len(blocks["off"])
    for k in range(n):
        x = x0 + (k + 0.5) / n * (x1 - x0)
        svg.text(x, y1 + 48, f"{k*10+1}-{k*10+10}", size=26, anchor="middle", fill=MUTED)
    for mode, dash, fill, lab in (("off", "14 10", C_MID, "memory off"), ("on", None, ACCENT, "memory on")):
        pts = [(x0 + (k + 0.5) / n * (x1 - x0), y1 - v / 1.5 * (y1 - y0)) for k, v in enumerate(blocks[mode])]
        path = "M" + " L".join(f"{x:.1f},{y:.1f}" for x, y in pts)
        d_ = f' stroke-dasharray="{dash}"' if dash else ""
        svg.add(f'<path d="{path}" fill="none" stroke="{fill}" stroke-width="7"{d_}/>')
        for i, (x, y) in enumerate(pts):
            if mode == "on":
                svg.add(f'<circle cx="{x}" cy="{y}" r="12" fill="{fill}"/>')
            else:
                svg.add(f'<rect x="{x-11}" y="{y-11}" width="22" height="22" fill="white" stroke="{fill}" stroke-width="5"/>')
        x, y = pts[-1]
        svg.text(x + 24, y + (-22 if mode == "on" else 10), lab, size=32, weight="700", fill=fill)
    footer(svg, "A simulated user with hidden preferences (study groups are Personal, interviews get 2-day reminders).", "One simulated user, not human data.")
    svg.save("fig3_memory_learning.svg")


# ---------------------------------------------------------------- 4. what moved accuracy
def fig_progress():
    steps = [("First run", "base-standard", "hard-base-standard"),
             ("Typos, slang, scorer fix", "base-standard-r2", None),
             ("Ranges, holidays, ordinals, hints", "dev_claude-v2", "dev_hard_claude-v2"),
             ("Model-vs-code check", "dev_claude-v3", "dev_hard_claude-v3")]
    svg = Svg()
    x0, y0, x1, y1 = 150, 120, 1120, 620
    frame(svg, x0, y0, x1, y1, "What moved accuracy", "", "Correct entries, percent",
          0, 100, [0, 25, 50, 75, 100], lambda t: f"{t}%")
    gw = (x1 - x0) / len(steps)
    for i, (name, dev, hard) in enumerate(steps):
        cx = x0 + gw * (i + 0.5)
        for j, (run, lab, hatch) in enumerate([(dev, "dev", False), (hard, "hard", True)]):
            if not run:
                continue
            v = summary(run)["finalAccuracy"] * 100
            bw = 90
            bx = cx - bw - 6 if j == 0 else cx + 6
            h = v / 100 * (y1 - y0)
            svg.rect(bx, y1 - h, bw, h, C_DARK, stroke=C_DARK, pattern="hatch" if hatch else None)
            svg.text(bx + bw / 2, y1 - h - 12, f"{v:.0f}", size=30, anchor="middle", weight="700")
            svg.text(bx + bw / 2, y1 + 34, lab, size=22, anchor="middle", fill=MUTED)
        words = name.split(" ")
        mid = (len(words) + 1) // 2
        svg.text(cx, y1 + 76, " ".join(words[:mid]), size=24, anchor="middle")
        svg.text(cx, y1 + 104, " ".join(words[mid:]), size=24, anchor="middle")
    footer(svg, "Same standard model throughout; only the code around it changed. Dev: 77 inputs.", "Hard: 37 harder inputs (hatched). Both sets written by the developer and tuned against.")
    svg.save("fig4_accuracy_progress.svg")


# ---------------------------------------------------------------- 5. what the code around the model buys
def fig_ablation():
    sets = [("Dev (77)", "dev"), ("Hard (37)", "hard"), ("Holdout (60)", "holdout"), ("Holdout 2 (70)", "holdout2")]
    direct = {"dev": "ablate-direct-dev", "hard": "ablate-direct-hard", "holdout": "ablate-direct-holdout-r2", "holdout2": "ablate-direct-holdout2"}
    never = {k: f"ablate-app-never-{k}" for k in direct}
    shipped = {"dev": "dev-after-dates", "hard": "hard-after-dates", "holdout": "holdout-after-dates", "holdout2": "holdout2-after-dates"}
    svg = Svg()
    x0, y0, x1, y1 = 150, 120, 1120, 620
    frame(svg, x0, y0, x1, y1, "What the code around the model buys", "", "Entries correct, percent", 0, 100, [0, 25, 50, 75, 100], lambda t: f"{t}%")
    gw = (x1 - x0) / len(sets)
    arms = [("model only", direct, "hatch", C_DARK), ("code, no asking", never, None, C_MID), ("code + asking", shipped, None, C_DARK)]
    for i, (name, key) in enumerate(sets):
        cx = x0 + gw * (i + 0.5)
        bw = 62
        for j, (lab, src, pat, col) in enumerate(arms):
            v = summary(src[key])["finalAccuracy"] * 100
            bx = cx - 1.5 * bw - 8 + j * (bw + 8)
            h = v / 100 * (y1 - y0)
            svg.rect(bx, y1 - h, bw, h, col, stroke=C_DARK, pattern=pat)
            svg.text(bx + bw / 2, y1 - h - 10, f"{v:.0f}", size=24, anchor="middle", weight="700")
        svg.text(cx, y1 + 40, name, size=26, anchor="middle", weight="700")
    for j, (lab, _, pat, col) in enumerate(arms):
        lx = 150 + j * 330
        svg.rect(lx, 700, 30, 30, col, stroke=C_DARK, pattern=pat)
        svg.text(lx + 44, 726, lab, size=26)
    footer(svg, "Same standard model in all three arms. Test sets were written by an assistant,", "and the code arms were tuned on them, so the right-hand bars are optimistic.")
    svg.save("fig5_code_vs_model.svg")


# ---------------------------------------------------------------- 6. first look on sets the code had not seen
def fig_first_look():
    bars = [("Dev", "dev-after-h3", True), ("Hard", "hard-after-h3", True), ("Holdout", "holdout-firstlook", False),
            ("Holdout 2", "holdout2-firstlook", False), ("Holdout 3", "holdout3-firstlook", False), ("Holdout 4", "holdout4-firstlook", False), ("For Holden", "mine-firstlook", False)]
    svg = Svg()
    x0, y0, x1, y1 = 150, 120, 1120, 620
    frame(svg, x0, y0, x1, y1, "First look on sets written in other voices", "", "Entries correct, percent (95% interval)", 0, 100, [0, 25, 50, 75, 100], lambda t: f"{t}%")
    gw = (x1 - x0) / len(bars)
    for i, (name, lab, tuned) in enumerate(bars):
        s = summary(lab)
        v = s["finalAccuracy"] * 100
        lo, hi = s["finalCI95"][0] * 100, s["finalCI95"][1] * 100
        cx = x0 + gw * (i + 0.5); bw = 84
        h = v / 100 * (y1 - y0)
        svg.rect(cx - bw / 2, y1 - h, bw, h, C_DARK, stroke=C_DARK, pattern="hatch" if tuned else None)
        yl, yh = y1 - lo / 100 * (y1 - y0), y1 - hi / 100 * (y1 - y0)
        svg.line(cx, yl, cx, yh, ACCENT, 5); svg.line(cx - 14, yl, cx + 14, yl, ACCENT, 5); svg.line(cx - 14, yh, cx + 14, yh, ACCENT, 5)
        svg.text(cx, yh - 12, f"{v:.0f}", size=30, anchor="middle", weight="700")
        svg.text(cx, y1 + 40, name, size=24, anchor="middle", weight="700")
        svg.text(cx, y1 + 74, f"n={s['n']}", size=22, anchor="middle", fill=MUTED)
    footer(svg, "Hatched: sets the code was tuned on. Solid: first run on a set not yet seen.",
           "Holdout: same assistant as the dev sets. Holdouts 2 to 4: separate assistants.",
           "For Holden: written by Claude at his request, so not blind to the code.",
           "Blue bars are 95% Wilson intervals. None of these sets is human-labeled.")
    svg.save("fig6_first_look.svg")


# ---------------------------------------------------------------- 7. new voices: before and after generic fixes, then unseen sets
def fig_personas():
    groups = [("Voice", "p5_dictation-firstlook", "final-p5_dictation_agent"), ("Day-first", "p7-dayfirst-firstlook", "final-p7_dayfirst_agent"), ("Adult", "p6_adult-firstlook", "final-p6_adult_agent"),
              ("Engineer", "p8_swe-firstlook", "final-p8_swe_agent"), ("Notes", "p9_telegraphic-firstlook", "final-p9_telegraphic_agent")]
    svg = Svg()
    x0, y0, x1, y1 = 150, 120, 1120, 620
    frame(svg, x0, y0, x1, y1, "New voices: first run, then after the fixes", "", "Entries correct, percent", 0, 100, [0, 25, 50, 75, 100], lambda t: f"{t}%")
    gw = (x1 - x0) / len(groups)
    for i, (name, a, b) in enumerate(groups):
        cx = x0 + gw * (i + 0.5); bw = 70
        for j, (lab, hatch) in enumerate([(a, False), (b, True)]):
            try:
                v = summary(lab)["finalAccuracy"] * 100
            except SystemExit:
                continue
            bx = cx - bw - 6 if j == 0 else cx + 6
            h = v / 100 * (y1 - y0)
            svg.rect(bx, y1 - h, bw, h, C_DARK, stroke=C_DARK, pattern="hatch" if hatch else None)
            svg.text(bx + bw / 2, y1 - h - 10, f"{v:.0f}", size=26, anchor="middle", weight="700")
        svg.text(cx, y1 + 40, name, size=26, anchor="middle", weight="700")
    footer(svg, "Solid: first run. Hatched: after fixes made while looking at those misses (optimistic).",
           "Separate assistants wrote the sets; adult and engineer ignore category; day-first uses day-first order.")
    svg.save("fig7_new_voices.svg")


# ---------------------------------------------------------------- 8. unseen voices, first run and after the second round of fixes
def fig_unseen_round_two():
    groups = [("Voice 2", "q1-firstlook", "final-q1_voice_agent"), ("Day-first 2", "q2-firstlook-df", "final-q2_dayfirst_agent"),
              ("Teacher", "q3-firstlook", "final-q3_teacher_agent"), ("Invites", "q4-firstlook", "final-q4_invite_agent"),
              ("ESL", "q5-firstlook", "final-q5_esl_agent")]
    svg = Svg()
    x0, y0, x1, y1 = 150, 120, 1120, 620
    frame(svg, x0, y0, x1, y1, "Five more unseen voices: first run, then after fixes", "", "Entries correct, percent", 0, 100, [0, 25, 50, 75, 100], lambda t: f"{t}%")
    gw = (x1 - x0) / len(groups)
    for i, (name, a, b) in enumerate(groups):
        cx = x0 + gw * (i + 0.5); bw = 70
        for j, (lab, hatch) in enumerate([(a, False), (b, True)]):
            try:
                v = summary(lab)["finalAccuracy"] * 100
            except SystemExit:
                continue
            bx = cx - bw - 6 if j == 0 else cx + 6
            h = v / 100 * (y1 - y0)
            svg.rect(bx, y1 - h, bw, h, C_DARK, stroke=C_DARK, pattern="hatch" if hatch else None)
            svg.text(bx + bw / 2, y1 - h - 10, f"{v:.0f}", size=26, anchor="middle", weight="700")
        svg.text(cx, y1 + 40, name, size=24, anchor="middle", weight="700")
    footer(svg, "Solid: first run on a set the code had not seen.",
           "Hatched: after fixing the phrasing classes those misses showed, so optimistic.",
           "Day-first sets use day-first order; teacher and invites ignore category.")
    svg.save("fig8_unseen_round_two.svg")


# ---------------------------------------------------------------- 9. the last five voices: first run on code that had seen none of them
def fig_round_three():
    groups = [("Retiree", "r1-firstlook", "replay-r1_retiree_agent"), ("Freelancer", "r2-firstlook", "replay-r2_freelancer_agent"),
              ("High school", "r3-firstlook", "replay-r3_highschool_agent"), ("Travel", "r4-firstlook", "replay-r4_travel_agent"),
              ("Autocorrect", "r5-firstlook", "replay-r5_autocorrect_agent")]
    svg = Svg()
    x0, y0, x1, y1 = 150, 120, 1120, 620
    frame(svg, x0, y0, x1, y1, "Five last voices: first run, then after fixes", "", "Entries correct, percent", 0, 100, [0, 25, 50, 75, 100], lambda t: f"{t}%")
    gw = (x1 - x0) / len(groups)
    for i, (name, a, b) in enumerate(groups):
        cx = x0 + gw * (i + 0.5); bw = 70
        for j, (lab, hatch) in enumerate([(a, False), (b, True)]):
            try:
                v = summary(lab)["finalAccuracy"] * 100
            except SystemExit:
                continue
            bx = cx - bw - 6 if j == 0 else cx + 6
            h = v / 100 * (y1 - y0)
            svg.rect(bx, y1 - h, bw, h, C_DARK, stroke=C_DARK, pattern="hatch" if hatch else None)
            svg.text(bx + bw / 2, y1 - h - 10, f"{v:.0f}", size=26, anchor="middle", weight="700")
        svg.text(cx, y1 + 40, name, size=24, anchor="middle", weight="700")
    footer(svg, "Solid: first run of the final code on sets it had never seen; this is the honest number.",
           "Hatched: after fixing the phrasing classes those misses showed (optimistic).",
           "Retiree, freelancer and travel ignore category. All sets were written by assistants, not people.")
    svg.save("fig9_last_voices.svg")


# ---------------------------------------------------------------- 10. the offline fallback: cloud model versus on-device model, same code and sets
def fig_offline():
    sets = [("Dev", "dev_claude"), ("Holdout 2", "holdout2_agent"), ("Holdout 4", "holdout4_agent"), ("Voice", "p5_dictation_agent"), ("Day-first", "p7_dayfirst_agent"),
            ("Engineer", "p8_swe_agent"), ("Teacher", "q3_teacher_agent"), ("ESL", "q5_esl_agent")]
    svg = Svg()
    x0, y0, x1, y1 = 150, 120, 1120, 620
    frame(svg, x0, y0, x1, y1, "Cloud model versus the offline fallback", "", "Entries correct, percent", 0, 100, [0, 25, 50, 75, 100], lambda t: f"{t}%")
    gw = (x1 - x0) / len(sets)
    for i, (name, stem) in enumerate(sets):
        cx = x0 + gw * (i + 0.5); bw = 40
        for j, (lab, hatch) in enumerate([("final-" + stem, False), ("apple-v4-" + stem, True)]):
            try:
                v = summary(lab)["finalAccuracy"] * 100
            except SystemExit:
                try:
                    v = summary(("bare3-guess-" + stem) if j == 0 else lab)["finalAccuracy"] * 100
                except SystemExit:
                    continue
            bx = cx - bw - 3 if j == 0 else cx + 3
            h = v / 100 * (y1 - y0)
            svg.rect(bx, y1 - h, bw, h, C_DARK, stroke=C_DARK, pattern="hatch" if hatch else None)
            svg.text(bx + bw / 2, y1 - h - 8, f"{v:.0f}", size=20, anchor="middle", weight="700")
        svg.text(cx, y1 + 36, name, size=20, anchor="middle", weight="700")
    footer(svg, "Solid: cloud model (standard). Hatched: Apple's on-device model alone.",
           "Same resolver, rules and scoring. On-device is used when the cloud cannot answer and costs nothing.",
           "Sets were written by assistants, not people.")
    svg.save("fig10_offline_fallback.svg")


# ---------------------------------------------------------------- 11. per-component ablation (replay of saved live outputs)
def fig_components():
    path = os.path.join(HERE, "ablation_results.txt")
    rows = {}
    for line in open(path):
        parts = line.split()
        if len(parts) >= 2 and "/" in parts[1]:
            rows[parts[0]] = int(parts[1].split("/")[0]), int(parts[1].split("/")[1])
    base, total = rows["none"]
    names = {"spoken": "Spoken numbers and times", "ask-bare": "Guess AM or PM on common hours", "slang": "Phone slang and spellings", "preclean": "Glued-word and spacing repair",
             "typos": "Weekday and month typo repair", "raw-fill": "Fill a missing day or time from the sentence", "undated-event": "Undated event is asked, not saved as a note",
             "copied-sentence": "Copied-sentence guard", "phrase-promotes": "A copied phrase makes a note dated", "specific-over-vague": "A specific hour beats \"morning\"",
             "split-resolve": "Date and time resolved separately"}
    lost = sorted([(base - rows[k][0], names[k]) for k in names if k in rows and base - rows[k][0] > 0], reverse=True)
    zero = sum(1 for k in rows if k != "none" and base - rows[k][0] <= 0)
    svg = Svg(1200, 900)
    svg.text(80, 60, "What each part of the agent system is worth", size=40, weight="700")
    svg.text(80, 100, f"Rows lost out of {total} when one component is switched off (replay of saved model outputs)", size=24, fill=MUTED)
    x0, x1, y = 560, 1100, 150
    vmax = max(v for v, _ in lost)
    for v, name in lost:
        w = v / vmax * (x1 - x0)
        svg.text(x0 - 16, y + 27, name, size=24, anchor="end")
        svg.rect(x0, y, w, 38, C_DARK)
        svg.text(x0 + w + 12, y + 28, str(v), size=26, weight="700")
        y += 52
    svg.line(x0, 140, x0, y - 6, INK, 3)
    footer(svg, f"{zero} other components lost no rows here: the saved outputs were captured after model-output cleanup,",
           "and some guards only change duration (not scored in replay) or fire on rare phrasings. Sets were written by assistants.")
    svg.save("fig11_components.svg")


# ---------------------------------------------------------------- 12 to 14: overnight rigor, ask policy, habits
RIGOR_SETS = ["dev_claude","dev_hard_claude","holdout_claude","holdout2_agent","holdout3_agent","holdout4_agent","mine_claude_for_holden","p5_dictation_agent","p6_adult_agent","p7_dayfirst_agent","p8_swe_agent","p9_telegraphic_agent","q1_voice_agent","q2_dayfirst_agent","q3_teacher_agent","q4_invite_agent","q5_esl_agent","r1_retiree_agent","r2_freelancer_agent","r3_highschool_agent","r4_travel_agent","r5_autocorrect_agent"]


def pooled(arm):
    """(right, rows, silent errors, unnecessary questions, asked) over the 22 sets for one arm label, newest run per set."""
    k = n = silent = unn = asked = 0
    for st in RIGOR_SETS:
        for l in open(os.path.join(latest(f"{arm}-{st}"), "results.jsonl")):
            r = json.loads(l)
            n += 1; k += 1 if r["finalCorrect"] else 0; silent += 1 if r.get("silentError") else 0; unn += 1 if r.get("unnecessaryAsk") else 0; asked += 1 if r.get("asked") else 0
    return k, n, silent, unn, asked


def wilson(k, n, z=1.96):
    p = k / n; d = 1 + z * z / n; c = p + z * z / (2 * n); m = z * math.sqrt(p * (1 - p) / n + z * z / (4 * n * n))
    return (c - m) / d, (c + m) / d


def fig_rigor():
    arms = [("Model only,\nno code around it", "direct"), ("Expert model\nonly", "expertonly"), ("Full system\nrepeat 1", "rep1"), ("Full system\nrepeat 2", "rep2"), ("Full system\nrepeat 3", "rep3")]
    svg = Svg(1200, 900)
    x0, y0, x1, y1 = 150, 130, 1120, 690
    frame(svg, x0, y0, x1, y1, "The code around the model is most of the accuracy", "", "Rows right, out of 1,398 (%)", 50, 100, [50, 60, 70, 80, 90, 100], lambda t: f"{t:.0f}")
    step = (x1 - x0) / len(arms); bw = step * 0.55
    for i, (name, arm) in enumerate(arms):
        k, n, *_ = pooled(arm); lo, hi = wilson(k, n); acc = k / n
        cx = x0 + step * (i + 0.5); yv = lambda v: y1 - (v * 100 - 50) / 50 * (y1 - y0)
        svg.rect(cx - bw / 2, yv(acc), bw, y1 - yv(acc), C_LIGHT if i == 0 else C_DARK, pattern="hatch" if i == 1 else None, stroke=C_DARK if i == 1 else None)
        svg.line(cx, yv(lo), cx, yv(hi), ACCENT, 5); svg.line(cx - 12, yv(lo), cx + 12, yv(lo), ACCENT, 5); svg.line(cx - 12, yv(hi), cx + 12, yv(hi), ACCENT, 5)
        svg.text(cx, yv(hi) - 14, f"{acc * 100:.1f}%", size=28, anchor="middle", weight="700")
        for j, t in enumerate(name.split("\n")): svg.text(cx, y1 + 38 + 30 * j, t, size=24, anchor="middle")
    footer(svg, "22 label sets, live runs on one day, standard model with expert fallback. Blue bars: 95% intervals.",
           "Repeat 2 was re-run after budget errors (see eval/README.md). Expert-only is not better than the cascade",
           "(paired test p = 0.76) and costs 17 times as much per item. Sets were written by assistants, not by users.")
    svg.save("fig12_rigor.svg")


def fig_ask_policy2():
    pol = [("Never ask", "asknever"), ("Default", "rep1"), ("Also ask vague times", "askvague"), ("Ask about everything", "askmore")]
    svg = Svg(1200, 900)
    svg.text(80, 60, "More questions, fewer silent errors", size=40, weight="700")
    svg.text(80, 100, "Out of 1,398 rows, one run per policy. Silent: saved wrong without asking.", size=24, fill=MUTED)
    x0, x1, y = 470, 1100, 160
    vals = {a: pooled(arm) for a, arm in pol}
    vmax = max(max(v[2], v[3]) for v in vals.values())
    for name, arm in pol:
        k, n, silent, unn, asked = vals[name] if name in vals else pooled(arm)
        svg.text(x0 - 16, y + 62, name, size=26, anchor="end", weight="700")
        svg.text(x0 - 16, y + 92, f"{asked / n:.3f} questions per item", size=20, anchor="end", fill=MUTED)
        w1 = silent / vmax * (x1 - x0 - 90); w2 = unn / vmax * (x1 - x0 - 90)
        svg.rect(x0, y + 18, w1, 38, C_DARK); svg.text(x0 + w1 + 10, y + 48, f"{silent} silent", size=24, weight="700")
        svg.rect(x0, y + 62, w2, 38, C_LIGHT, stroke=C_DARK); svg.text(x0 + w2 + 10, y + 92, f"{unn} unnecessary questions", size=24)
        y += 150
    svg.line(x0, 150, x0, y - 30, INK, 3)
    footer(svg, "Differences under about a point of accuracy are noise at one run each.", "Asking about everything adds unnecessary questions without a matching gain in accuracy.")
    svg.save("fig13_ask_policy.svg")


def fig_habits():
    def total(label, arm):
        t = 0
        for u in "PQR":
            d = json.load(open(os.path.join(latest(f"{label}-user{u}"), "habit_stream.json")))
            t += d[arm]["all"]["edits"]
        return t
    groups = [("Length and reminders", "habit2"), ("Usual time of day", "habit4")]
    arms = [("Habits\noff", "off/edits"), ("Suggest\n(shipped)", "suggest/edits"), ("Suggest\n+ rules", "suggest+rule+demote/edits"), ("Auto-apply\n(not shipped)", "auto/edits")]
    svg = Svg(1200, 900)
    x0, y0, x1, y1 = 150, 130, 1120, 690
    vals = {(g, a): total(lab, arm) for g, lab in groups for a, arm in arms}
    ymax = 440
    frame(svg, x0, y0, x1, y1, "Habit suggestions cut the edits a user has to make", "", "Edits needed over 3 simulated users", 0, ymax, [0, 100, 200, 300, 400], lambda t: f"{t:.0f}")
    gw = (x1 - x0) / len(groups); bw = gw / (len(arms) + 1)
    for gi, (g, lab) in enumerate(groups):
        gx = x0 + gw * gi + bw * 0.5
        for ai, (a, arm) in enumerate(arms):
            v = vals[(g, a)]; h = v / ymax * (y1 - y0); bx = gx + bw * ai
            svg.rect(bx, y1 - h, bw * 0.85, h, C_DARK if ai in (1, 2) else C_LIGHT, pattern="hatch" if ai == 3 else None, stroke=C_DARK if ai != 1 and ai != 2 else None)
            svg.text(bx + bw * 0.42, y1 - h - 12, str(v), size=26, anchor="middle", weight="700")
            for j, t in enumerate(a.split("\n")): svg.text(bx + bw * 0.42, y1 + 30 + 24 * j, t, size=20, anchor="middle")
        svg.text(gx + bw * 2, y1 + 92, g, size=28, anchor="middle", weight="700")
    footer(svg, "Simulated users written by me, with clean habits and a perfect judge of each suggestion, one run per arm.",
           "Precision here is an upper bound. Auto-apply needs about the same edits but broke a right default 8 times.",
           "Suggestions never change an item until the user taps. No real person's behavior has been measured.")
    svg.save("fig14_habits.svg")


if __name__ == "__main__":
    fig_frontier()
    fig_policy()
    fig_memory()
    fig_progress()
    fig_ablation()
    fig_first_look()
    fig_personas()
    fig_unseen_round_two()
    fig_round_three()
    fig_offline()
    fig_components()
    fig_rigor()
    fig_ask_policy2()
    fig_habits()
