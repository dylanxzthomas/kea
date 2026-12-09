"""Builds the Kea launch funnel report as print HTML (Letter). Charts are computed here and drawn as SVG."""
import math, html

# ---------- retention model (same as the launch plan) ----------
def share_active(t, act=0.35, d1=0.40, d30=0.15):
    b = math.log(d1 / d30) / math.log(30)
    return act * max(d1 * t ** (-b), d30 * 0.73)

def installs_needed(days, act=0.35, d1=0.40, d30=0.15):
    s = 1 + sum(share_active(t, act, d1, d30) for t in range(1, days + 1))
    return 100 / s, 100 / s * days

# ---------- funnel SVG (to scale) ----------
FUNNEL = [
    ("Opened app", "app_opened", 100, "Can notify once allowed"),
    ("Saw a real Kea call", "onboarding_started", 95, "Value on screen one"),
    ("Picked companies", "make_it_yours", 70, ""),
    ("First win: calls on their picks", "first_win_viewed", 65, "The aha moment"),
    ("Created account", "signup_completed", 45, "Can email them"),
    ("Activated: memo or question", "activated", 35, "The number to grow"),
    ("Back and active on day 7", "core_action", 8, ""),
    ("Invited a friend", "share_invite", 3.5, "Feeds the referral flow"),
]

def funnel_svg():
    W, label_w, bar_max, row = 690, 230, 400, 40
    H = len(FUNNEL) * row + 6
    out = [f'<svg viewBox="0 0 {W} {H}" width="100%" xmlns="http://www.w3.org/2000/svg" font-family="Geist">']
    for i, (name, event, pct, note) in enumerate(FUNNEL):
        y = i * row + 4
        w = max(3, bar_max * pct / 100)
        strong = name.startswith("Activated")
        fill = "#1631E6" if not strong else "#2F6BFF"
        out.append(f'<text x="0" y="{y+15}" font-size="12.5" font-weight="600" fill="#0B1033">{html.escape(name)}</text>')
        out.append(f'<text x="0" y="{y+30}" font-size="10" fill="#5A6283">{event}{" · " + note if note else ""}</text>')
        out.append(f'<rect x="{label_w}" y="{y+6}" width="{bar_max}" height="22" rx="5" fill="#E4E8F6"/>')
        out.append(f'<rect x="{label_w}" y="{y+6}" width="{w:.1f}" height="22" rx="5" fill="{fill}"/>')
        out.append(f'<text x="{label_w + w + 8:.1f}" y="{y+21.5}" font-size="12" font-weight="600" fill="#0B1033">{pct:g}%</text>')
    out.append("</svg>")
    return "\n".join(out)

# ---------- retention curve SVG ----------
def curve_svg():
    W, H, l, r, t, b = 690, 230, 46, 44, 14, 34
    days = 90
    ymax = 16
    xs = lambda d: l + (W - l - r) * d / days
    ys = lambda v: t + (H - t - b) * (1 - v / ymax)
    pts = " ".join(f"{xs(d):.1f},{ys(share_active(d)*100):.1f}" for d in range(1, days + 1))
    out = [f'<svg viewBox="0 0 {W} {H}" width="100%" xmlns="http://www.w3.org/2000/svg" font-family="Geist">']
    for v in (0, 4, 8, 12, 16):
        out.append(f'<line x1="{l}" x2="{W-r}" y1="{ys(v):.1f}" y2="{ys(v):.1f}" stroke="#E4E8F6"/>')
        out.append(f'<text x="{l-8}" y="{ys(v)+4:.1f}" font-size="10" text-anchor="end" fill="#5A6283">{v}%</text>')
    for d in (1, 7, 14, 30, 60, 90):
        out.append(f'<text x="{xs(d):.1f}" y="{H-12}" font-size="10" text-anchor="middle" fill="#5A6283">day {d}</text>')
    area = f"{xs(1):.1f},{ys(0):.1f} " + pts + f" {xs(days):.1f},{ys(0):.1f}"
    out.append(f'<polygon points="{area}" fill="#1631E6" opacity="0.10"/>')
    out.append(f'<polyline points="{pts}" fill="none" stroke="#1631E6" stroke-width="2.2"/>')
    for d in (1, 7, 30, 90):
        v = share_active(d) * 100
        out.append(f'<circle cx="{xs(d):.1f}" cy="{ys(v):.1f}" r="4" fill="#fff" stroke="#1631E6" stroke-width="2"/>')
        out.append(f'<text x="{xs(d)+7:.1f}" y="{ys(v)-7:.1f}" font-size="11" font-weight="600" fill="#0B1033">{v:.1f}%</text>')
    out.append("</svg>")
    return "\n".join(out)

sens_rows = []
for act in (0.25, 0.35, 0.45):
    cells = []
    for d in (30, 60, 90):
        per_day, total = installs_needed(d, act)
        cells.append(f"<td class='num'>{total:,.0f} <span class='sub'>({per_day:.0f}/day)</span></td>")
    mark = " class='hl'" if act == 0.35 else ""
    sens_rows.append(f"<tr{mark}><td>{int(act*100)}% activate{' (target)' if act == 0.35 else ''}</td>{''.join(cells)}</tr>")

ret_rows = []
for label, d1, d30 in (("Weaker: 30% / 10%", 0.30, 0.10), ("Target: 40% / 15%", 0.40, 0.15), ("Stronger: 50% / 22%", 0.50, 0.22)):
    _, total = installs_needed(30, 0.35, d1, d30)
    mark = " class='hl'" if d1 == 0.40 else ""
    ret_rows.append(f"<tr{mark}><td>{label}</td><td class='num'>{total:,.0f}</td></tr>")

base30 = installs_needed(30)
base90 = installs_needed(90)

page = open("template.html").read()
page = (page.replace("{{FUNNEL_SVG}}", funnel_svg())
            .replace("{{CURVE_SVG}}", curve_svg())
            .replace("{{SENS_ROWS}}", "\n".join(sens_rows))
            .replace("{{RET_ROWS}}", "\n".join(ret_rows))
            .replace("{{N30}}", f"{base30[1]:,.0f}")
            .replace("{{N30_DAY}}", f"{base30[0]:.0f}")
            .replace("{{N90}}", f"{base90[1]:,.0f}")
            .replace("{{N90_DAY}}", f"{base90[0]:.0f}"))
open("kea-launch-funnel.html", "w").write(page)
print("built", base30, base90)
