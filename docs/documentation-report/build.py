"""Builds docs/kea-documentation-overview.pdf: what Kea is and where each layer of its
documentation lives, with examples and screenshots.

Run from the repository root:

    python3 docs/documentation-report/readme_shots.py   # README screenshots (needs Chrome)
    python3 docs/documentation-report/build.py          # report.html -> PDF (needs Chrome)

App screenshots in img/app-*.jpg were taken in the iOS Simulator on December 10, 2026
(dark mode, -kea.analystFixture sample desk for the tab, memo and companies screens).
"""
import html
import os
import subprocess

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "..", "kea-documentation-overview.pdf")
CHROME = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
e = html.escape

CSS = """
@font-face { font-family: "Geist"; src: url("../../App/Fonts/Geist-Light.ttf"); font-weight: 300; }
@font-face { font-family: "Geist"; src: url("../../App/Fonts/Geist-Regular.ttf"); font-weight: 400; }
@font-face { font-family: "Geist"; src: url("../../App/Fonts/Geist-SemiBold.ttf"); font-weight: 600; }
@font-face { font-family: "Geist"; src: url("../../App/Fonts/Geist-Bold.ttf"); font-weight: 700; }
@page { size: Letter; margin: 0.6in 0.7in 0.65in; }
@page :first { margin: 0; }
a { color: #1631E6; text-decoration: none; }
:root { --ink:#0B1033; --muted:#5A6283; --line:#DDE2F0; --soft:#F3F5FB; --accent:#1631E6; --cyan:#45D6F5; }
* { box-sizing: border-box; -webkit-print-color-adjust: exact; print-color-adjust: exact; }
html, body { margin: 0; }
body { font-family: "Geist", -apple-system, sans-serif; color: var(--ink); font-size: 10pt; line-height: 1.45; font-variant-numeric: tabular-nums; }
h2 { font-size: 19pt; font-weight: 400; letter-spacing: -0.02em; margin: 0 0 3pt; }
h3 { font-size: 10.5pt; font-weight: 600; margin: 12pt 0 4pt; }
p { margin: 0 0 7pt; }
section { break-before: page; }
.kicker { font-size: 7.8pt; letter-spacing: 0.14em; text-transform: uppercase; color: var(--accent); font-weight: 600; margin-bottom: 3pt; }
.lede { color: var(--muted); font-size: 10.3pt; margin-bottom: 11pt; }
.small { font-size: 8.4pt; color: var(--muted); }
code { font-family: "SF Mono", Menlo, monospace; font-size: 8.2pt; background: var(--soft); border-radius: 3pt; padding: 0 3pt; color: #1A2258; }
table { width: 100%; border-collapse: collapse; font-size: 8.6pt; margin: 3pt 0 8pt; }
th { text-align: left; font-weight: 600; font-size: 7.4pt; letter-spacing: 0.06em; text-transform: uppercase; color: var(--muted); border-bottom: 1.2pt solid var(--ink); padding: 4pt 6pt; }
td { border-bottom: 0.6pt solid var(--line); padding: 4pt 6pt; vertical-align: top; line-height: 1.35; }
td:first-child { font-weight: 600; }
td.plain { font-weight: 400; }
.cover { height: 11in; width: 8.5in; position: relative; color: #F1F6FF; overflow: hidden;
  background: radial-gradient(60% 45% at 12% 96%, rgba(69,214,245,.95), rgba(69,214,245,0) 70%),
    radial-gradient(70% 55% at 88% 78%, rgba(75,43,232,.95), rgba(75,43,232,0) 72%),
    radial-gradient(85% 60% at 45% 70%, rgba(22,49,230,1), rgba(22,49,230,0) 75%),
    radial-gradient(60% 40% at 90% 8%, rgba(26,11,92,.9), rgba(26,11,92,0) 70%), #020313; }
.cover .inner { position: absolute; left: .85in; right: .85in; top: 1.15in; }
.cover .label { font-size: 9pt; letter-spacing: .32em; color: var(--cyan); font-weight: 600; margin-top: .5in; }
.cover h1 { margin: 10pt 0 0; font-size: 44pt; line-height: 1.02; font-weight: 300; letter-spacing: -.03em; }
.cover .sub { margin-top: 14pt; font-size: 12.5pt; color: #C9D6F6; max-width: 5.8in; line-height: 1.45; }
.cover .stats { position: absolute; left: .85in; right: .85in; bottom: 1.05in; display: grid; grid-template-columns: repeat(4, 1fr); gap: 10pt; }
.cover .stat { background: rgba(255,255,255,.09); border: 1px solid rgba(255,255,255,.22); border-radius: 12pt; padding: 11pt 12pt; }
.cover .stat b { display: block; font-size: 24pt; font-weight: 300; color: #fff; }
.cover .stat span { font-size: 8.4pt; color: #C9D6F6; }
.cover .date { position: absolute; left: .85in; bottom: .55in; font-size: 8.5pt; color: #AFC0EA; }
.shot img { width: 100%; display: block; border-radius: 6pt; border: 0.75pt solid #DDE2F0; }
.cap { font-size: 8.2pt; color: var(--muted); margin-top: 5pt; line-height: 1.35; }
.cap b { color: var(--ink); }
.two { display: grid; grid-template-columns: 1fr 1fr; gap: 14pt; align-items: start; }
.phone img { width: 100%; border-radius: 15pt; border: 1px solid #C9CFE4; display: block; }
.phones { display: grid; grid-template-columns: repeat(4, 1fr); gap: 12pt; }
.phones .cap b { display: block; font-size: 8.8pt; }
pre.code { font-family: "SF Mono", Menlo, monospace; font-size: 7.4pt; line-height: 1.38; background: #0B1033; color: #DDE6FF; border-radius: 8pt; padding: 10pt 12pt; margin: 0 0 6pt; white-space: pre-wrap; }
pre.code .c { color: #7FE3A0; }
pre.code .k { color: #9DB4FF; }
.file { font-size: 7.8pt; font-weight: 600; color: var(--muted); margin: 8pt 0 3pt; }
.tree { font-family: "SF Mono", Menlo, monospace; font-size: 7.9pt; line-height: 1.55; background: var(--soft); border-radius: 8pt; padding: 9pt 12pt; white-space: pre; }
.tree b { color: var(--accent); font-weight: 600; }
.spec { background: var(--soft); border-radius: 9pt; padding: 9pt 12pt; font-size: 8.6pt; line-height: 1.42; }
.spec ol, .spec ul { margin: 3pt 0 0; padding-left: 13pt; } .spec li { margin-bottom: 3pt; }
.spec .h { font-weight: 600; font-size: 9pt; margin-bottom: 2pt; }
.note { border-left: 2.5pt solid var(--accent); padding: 3pt 0 3pt 9pt; margin: 8pt 0; font-size: 9pt; }
.tag { display: inline-block; font-size: 7pt; font-weight: 600; letter-spacing: .05em; border-radius: 4pt; padding: 0 4pt; background: #E6EBFF; color: var(--accent); }
"""


def table(head, rows, cls=""):
    out = [f'<table class="{cls}"><tr>' + "".join(f"<th>{h}</th>" for h in head) + "</tr>"]
    for r in rows:
        out.append("<tr>" + "".join(f"<td>{c}</td>" for c in r) + "</tr>")
    return "".join(out) + "</table>"


def arch_svg():
    """Projected topology: docs/future/member-data-and-hosted-worker.md, push-notifications.md, analyst-v2.md."""
    W, H = 690, 318
    s = [f'<svg viewBox="0 0 {W} {H}" width="100%" xmlns="http://www.w3.org/2000/svg" font-family="Geist">',
         '<defs><marker id="a" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto-start-reverse">'
         '<path d="M0 0L10 5L0 10z" fill="#5A6283"/></marker></defs>']

    def box(x, y, w, h, title, lines, fill="#F3F5FB", stroke="#C9CFE4", tcol="#0B1033", scol="#5A6283", dash=False):
        d = ' stroke-dasharray="5 3"' if dash else ""
        s.append(f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="10" fill="{fill}" stroke="{stroke}"{d}/>')
        s.append(f'<text x="{x+12}" y="{y+20}" font-size="11.5" font-weight="600" fill="{tcol}">{e(title)}</text>')
        for i, ln in enumerate(lines):
            s.append(f'<text x="{x+12}" y="{y+37+i*13.5}" font-size="9" fill="{scol}">{e(ln)}</text>')

    def path(d, end=True, start=False):
        me = ' marker-end="url(#a)"' if end else ""
        ms = ' marker-start="url(#a)"' if start else ""
        s.append(f'<path d="{d}" fill="none" stroke="#5A6283" stroke-width="1.3"{me}{ms}/>')

    def label(x, y, text, anchor="middle"):
        s.append(f'<text x="{x}" y="{y}" font-size="8.6" fill="#1631E6" text-anchor="{anchor}">{e(text)}</text>')

    # clients
    box(10, 22, 180, 78, "iPhone app", ["SwiftUI, iOS 17+ (App/)", "Portfolio, Today, Kea,", "Companies, Settings"],
        fill="#0B1033", stroke="#0B1033", tcol="#FFFFFF", scol="#B8C4EE")
    box(10, 112, 180, 78, "Web app", ["Same features in the browser", "Same accounts and data", "Planned"],
        fill="#0B1033", stroke="#0B1033", tcol="#FFFFFF", scol="#B8C4EE")
    # backend
    box(245, 22, 205, 168, "Supabase", ["Auth: email code, Apple", "Postgres + row-level security:", "  calls, memos, news, prices,", "  financials, filings, calendar,",
                                        "  holdings, analysis requests", "Edge Functions: kea-chat,", "  brokerage-connect, push-dispatch", "Storage: feedback screenshots"])
    box(505, 22, 175, 168, "Hosted research worker", ["Container on a cloud VM,", "persistent disk for SEC cache", "Analyst pipeline (v2)",
                                                    "Exporters: prices, financials,", "  filings, earnings dates", "Drains analysis requests", "Refreshes linked holdings"])
    path("M190 61 L243 61"); path("M190 151 L243 151")
    label(216, 55, "HTTPS"); label(216, 145, "HTTPS")
    s.append('<text x="216" y="108" font-size="7.6" fill="#5A6283" text-anchor="middle">RLS: own</text>')
    s.append('<text x="216" y="118" font-size="7.6" fill="#5A6283" text-anchor="middle">rows only</text>')
    path("M503 80 L452 80"); label(477, 73, "publishes")
    path("M452 130 L503 130"); label(477, 123, "requests")
    s.append('<text x="477" y="150" font-size="7.6" fill="#5A6283" text-anchor="middle">service role</text>')
    # externals
    ext = [("PostHog", "analytics"), ("OpenAI", "chat replies"), ("APNs", "push alerts"), ("SEC EDGAR", "filings, figures"),
           ("Anthropic", "Sonnet, Haiku"), ("Price vendor", "licensed end of day"), ("SnapTrade", "commercial tier")]
    ey, cx = 248, []
    for i, (t, sub) in enumerate(ext):
        x = 10 + i * 98.3
        cx.append(x + 45)
        s.append(f'<rect x="{x:.1f}" y="{ey}" width="90" height="44" rx="8" fill="#FFFFFF" stroke="#C9CFE4"/>')
        s.append(f'<text x="{x+45:.1f}" y="{ey+18}" font-size="9.6" font-weight="600" fill="#0B1033" text-anchor="middle">{e(t)}</text>')
        s.append(f'<text x="{x+45:.1f}" y="{ey+32}" font-size="7.8" fill="#5A6283" text-anchor="middle">{e(sub)}</text>')
    s.append(f'<text x="10" y="{H-4}" font-size="7.6" font-weight="600" letter-spacing="1.2" fill="#5A6283">EXTERNAL PROVIDERS</text>')
    path(f"M{cx[0]:.1f} 190 L{cx[0]:.1f} {ey-2}"); label(cx[0]-6, 214, "events", "end")
    path(f"M290 190 L290 206 L{cx[1]:.1f} 206 L{cx[1]:.1f} {ey-2}"); label(296, 202, "chat", "start")
    path(f"M330 190 L330 222 L{cx[2]:.1f} 222 L{cx[2]:.1f} {ey-2}"); label(336, 218, "push", "start")
    path("M592 190 L592 228", end=False)
    path(f"M{cx[3]:.1f} 228 L{cx[6]:.1f} 228", end=False)
    for c in cx[3:]:
        path(f"M{c:.1f} 228 L{c:.1f} {ey-2}")
    label(586, 214, "research, prices, filings, brokerage", "end")
    s.append(f'<text x="680" y="{H-4}" font-size="7.6" fill="#5A6283" text-anchor="end">Designs: docs/future/member-data-and-hosted-worker.md, push-notifications.md, analyst-v2.md, web-app.md</text>')
    s.append("</svg>")
    return "\n".join(s)


SWIFT = """<span class="c">//
//  AnalystDesk.swift
//  Kea
//
//  The analyst desk: wire models for `analyst-desk-v1` (calls, runs, chat) and `AnalystDeskStore`,
//  the observable store behind the Kea tab. The store reads through `OwnerAnalystTransport`, which
//  is backed by the private server (`owner/v1/analyst-desk`, `-memo`, `-runs`, `-chat`, `-trace`,
//  `-news`, `-lenses`), by KeaCloudAnalyst (Supabase), or by AnalystSampleDesk. The conversation
//  is kept in UserDefaults. `AnalystVoice` holds Kea's fixed sentences.
//  Design: docs/design/analyst.md
//</span>
...
    <span class="c">/// Companies whose evidence is prepared; only these can be analyzed now.</span>
    <span class="k">var</span> canAnalyze: [Analyzable]? = nil
    <span class="c">/// The server builds evidence on demand for any US SEC filer, not only the prepared list.</span>
    <span class="k">var</span> analyzeAnySecFiler: Bool? = nil
...
    <span class="c">/// The conversation is kept on this iPhone (last 40 messages) so Kea remembers where you left off.</span>
    <span class="k">private var</span> storageKey = "kea.analyst.conversation\""""

PY = """<span class="c">\"\"\"Ported from analyst-lab/scenarios.py (November 2026) for the backend analyst job.

Turn an analyst's stated cases into returns, ratings and price levels.

The analyst chooses growth, return on new investment and how long the
advantage lasts, and argues for them. Code works out the multiple those
drivers justify and, from it, the return for several holding periods, a
rating against the company's risk-adjusted required return, whether the
stock clears a range of investor hurdle rates, and the prices at which the
rating would change.

Design: docs/design/analyst.md
\"\"\"</span>
HORIZONS = (1, 3, 5, 10)
<span class="c"># Expected annual return minus the required return, highest bound first.</span>
THRESHOLDS = ((0.06, "Strong Buy"), (0.02, "Buy"), (-0.02, "Hold"), (-0.06, "Avoid"))"""


def page_cover():
    stats = [("12", "subsystem design docs"), ("9", "UI/UX screen specs"), ("4", "designs for unbuilt work"), ("240", "code files commented")]
    return f"""<div class="cover"><div class="inner">
<div class="label">KEA · ENGINEERING DOCUMENTATION</div>
<h1>How Kea works,<br>and where it's written down.</h1>
<div class="sub">An overview of the codebase and the four layers of documentation: the README, code comments,
UI/UX specifications and design docs, including designs for what isn't built yet.</div>
<div class="sub" style="margin-top:14pt;font-size:12pt">Repository: <a href="https://github.com/dylanxzthomas/kea" style="color:#7FE3FF;font-weight:600">github.com/dylanxzthomas/kea</a></div></div>
<div class="stats">{''.join(f'<div class="stat"><b>{b}</b><span>{s}</span></div>' for b, s in stats)}</div>
<div class="date">December 10, 2026 · branch claude/kea-docs</div></div>"""


def page_map():
    rows = [
        ("README: product overview and getting started", "<code>README.md</code> (repository root, shown on the GitHub front page)",
         "What Kea is, the architecture in one table, setup in four steps, a “where to make a change” table, and links to every subsystem doc"),
        ("Code comments", "<code>App/</code> (104 Swift files), <code>backend/</code>, <code>scripts/</code>, <code>supabase/functions/</code>",
         "A header on every Swift file (purpose, data source, design doc link), <code>///</code> doc comments on types and members, Python module and function docstrings"),
        ("UI/UX specifications", "<code>docs/ui/</code>",
         "Per screen: layout top to bottom, sizes and type, every state, and what each control does when tapped (navigation, haptics, analytics event)"),
        ("Design docs: how each subsystem works", "<code>docs/design/</code>",
         "How it works today and the modules involved; most also list where the code differs from the plan or falls short"),
        ("Design docs for features not built yet", "<code>docs/future/</code>",
         "Analyst v2 (the main one), member data on a hosted worker, push notifications, the web app"),
        ("Navigation", "<code>docs/README.md</code>, <code>tasks/INDEX.md</code>",
         "An index of every document with its status (current, stale, historical). Stale docs carry a banner naming their replacement"),
    ]
    tree = """<b>README.md</b>                 overview + getting started + links
<b>docs/</b>
  README.md                documentation index, status of every doc
  <b>design/</b>                  how each subsystem works (12)
    system-overview.md  ios-app.md  backend-services.md  data-sources.md
    analyst.md  supabase-and-launch-serving.md  accounts-analytics-growth.md
    portfolio-and-brokerage.md  monitoring-and-alerts.md  company-research.md
    testing-and-ci.md  operations.md
  <b>ui/</b>                      UI/UX specifications (9 + index)
    design-system.md  navigation.md  onboarding.md  kea-analyst.md
    today-and-updates.md  company.md  portfolio.md  settings.md  tools.md
  <b>future/</b>                  designs for unbuilt features
    analyst-v2.md  member-data-and-hosted-worker.md  push-notifications.md
    web-app.md
<b>App/</b>  <b>backend/</b>  <b>scripts/</b>  <b>supabase/</b>   source, commented throughout"""
    return f"""<section><div class="kicker">The assignment</div><h2>Each layer, and where it lives</h2>
<p class="lede">The specs and design docs are Markdown files in a <code>docs/</code> directory of the repository, <a href="https://github.com/dylanxzthomas/kea">github.com/dylanxzthomas/kea</a>. The README links to each subsystem.</p>
{table(["Required", "Where", "What's in it"], rows)}
<h3>Layout</h3><div class="tree">{tree}</div></section>"""


def page_overview():
    rows = [
        ("iPhone app", "SwiftUI, iOS 17+. Reads and writes only through Supabase; no direct connection to any server of ours", "<code>App/</code>", "<code>design/ios-app.md</code>"),
        ("Web app", "Kea in the browser: the same calls, memos, chat and portfolio, with the same accounts and data. A static app with a desktop three-pane layout", "<code>webapp/</code> (not started)", "<code>future/web-app.md</code>"),
        ("Supabase", "Accounts, row-level security, every member-facing table, and Edge Functions for chat, brokerage linking and push", "<code>supabase/</code>", "<code>design/supabase-and-launch-serving.md</code>"),
        ("Hosted research worker", "A container on a cloud VM. Runs the analyst, exports prices, financials, filings and earnings dates, drains analysis requests and refreshes linked holdings", "<code>backend/</code> (moves off the Mac)", "<code>future/member-data-and-hosted-worker.md</code>"),
        ("Analyst v2", "Sector playbooks, about 12 strategy modules, a research agent, coverage tiers and personalization", "<code>backend/analyst/</code>", "<code>future/analyst-v2.md</code>"),
        ("Push", "Server-sent alerts when an analysis is ready, a holding files or a call changes", "<code>supabase/functions/</code>", "<code>future/push-notifications.md</code>"),
    ]
    return f"""<section><div class="kicker">Codebase overview · projected</div><h2>What Kea is and how it will be put together</h2>
<p class="lede">Kea is an AI investment analyst for US stocks, on iPhone and on the web. For each company it covers, it publishes a call (Strong Buy to Strong Avoid)
and a memo that leads with the analysis and keeps every quote, figure and source one tap away. People can use it as an analyst they talk to,
or link a brokerage read-only and see their portfolio through it.</p>
{arch_svg()}
{table(["Piece", "What it does", "Code", "Design doc"], rows)}
<p class="small">Both apps reach only Supabase, and all research runs on the hosted worker, so nothing depends on a personal machine.
Today the worker's job still runs on the owner's Mac and the web app hasn't been started. The current setup is in <code>docs/design/system-overview.md</code>.</p></section>"""


def page_readme():
    return """<section><div class="kicker">Layer 1 · README</div><h2>The README: what Kea is and how to start</h2>
<p class="lede">Rendered by GitHub's own Markdown renderer from <code>README.md</code>. It shows on the repository front page once the branch is merged into <code>main</code>.</p>
<div class="shot"><img src="img/readme-top.jpg"></div>
<div class="cap"><b>Opening:</b> one paragraph on the product, a table of what's in it and how live each part is, then links to the system overview and the plans.</div>
</section>
<section><div class="kicker">Layer 1 · README</div><h2>Getting started, and links to every subsystem</h2>
<div class="two" style="margin-top:8pt">
<div><div class="shot"><img src="img/readme-start.jpg"></div>
<div class="cap"><b>Getting started:</b> prerequisites, clone and run the checks, generate and run the app, debug launch arguments. Two more steps follow: running a backend locally, and where to make a change.</div></div>
<div><div class="shot"><img src="img/readme-docs.jpg"></div>
<div class="cap"><b>Documentation:</b> a link to every design doc, UI spec and future design, so a reader can jump straight to a subsystem.</div></div>
</div></section>"""


def page_comments():
    rows = [
        ("Swift (<code>App/</code>)", "All 104 files", "File header: what the file owns, its main types, where its data comes from, and a <code>Design:</code> link. About 640 <code>///</code> doc comments and 95 <code>// MARK:</code> sections", "About 2,100 comment lines"),
        ("Python (<code>backend/</code>, <code>scripts/</code>)", "134 files", "Module docstrings ending in a <code>Design:</code> link; docstrings on public classes and functions. Wrong docstrings were corrected", "Public items documented: 346 → 899 of about 1,026"),
        ("TypeScript (<code>kea-chat</code>)", "2 files", "Header with design link; JSDoc on every export", ""),
    ]
    return f"""<section><div class="kicker">Layer 2 · Code comments</div><h2>Comments throughout the code</h2>
<p class="lede">Every source file says what it's for and points to the design doc that explains its subsystem. Comments explain intent, limits and data sources rather than restating the code. The change is comment-only: the app still builds and the Python tests give the same result as before.</p>
{table(["Language", "Coverage", "What was added", "Size"], rows)}
<div class="file">App/AnalystDesk.swift: file header and member doc comments</div>
<pre class="code">{SWIFT}</pre>
<div class="file">backend/analyst/pipeline/scenarios.py: module docstring and constant comments</div>
<pre class="code">{PY}</pre>
</section>"""


def page_ui():
    memo = """<div class="spec"><div class="h">From docs/ui/kea-analyst.md: the memo</div>
<ol>
<li><b>Hero</b> on the fluid field: kicker “NVDA · ANALYST VIEW”, the rating word in display 46 Light, “Ranked 3 of 61 · high conviction”, the <b>price ladder</b> (loss-red track, green→cyan fill to fair value, ice marker at today's price) and two figures: implied and required annual return.</li>
<li><b>Your target return</b> chips (6, 8, 10, 12, 15%). <i>Tapping one</i> fades in a ✓ or ✗ line in green or red, with a selection haptic.</li>
<li><b>What the price assumes:</b> one paragraph.</li>
<li><b>The reasoning:</b> one card per driver. <i>Tap to expand</i> (<code>Motion.disclose</code>, chevron rotates).</li>
<li><b>The three cases:</b> <i>tapping a tile</i> gives it a focus stroke and a haptic, and its arithmetic cross-fades in.</li>
<li><b>Sources stay secondary:</b> a quiet link per point. <i>Tapping it</i> opens the sources sheet and logs <code>open_sources</code>.</li>
<li><b>“Ask Kea about Nvidia”</b> capsule: <i>switches</i> to the Kea tab with chat focused on this company.</li>
<li><b>States:</b> a spinner while loading; on failure, “Memo unavailable” with ways back.</li>
</ol></div>"""
    tab = """<div class="spec"><div class="h">From docs/ui/kea-analyst.md: the Kea tab</div>
<ul>
<li><b>Call cards:</b> 248 × 232 pt cards with ticker, conviction, the rating word in its colour, “priced to return X% · Y% required” and a three-line summary. <i>Tapping a card</i> pushes the memo and logs <code>open_memo</code>. VoiceOver reads each card as one element.</li>
<li><b>All calls ›</b> <i>pushes</i> the ledger: filter chips All / Buy / Hold / Avoid, ordered by Best value or Newest.</li>
<li><b>Lens row:</b> <i>tapping</i> Quality compounders, Dividend growers or Deep value pushes that lens's passes and near misses.</li>
<li><b>Chat:</b> composer pinned at the bottom. Kea offers to analyze a followed company it hasn't covered, with the time and cost.</li>
<li><b>States:</b> loading card “Pulling up today's calls…”; offline card “Kea is offline” with the bird asleep; pull to refresh.</li>
</ul></div>"""
    row = lambda img, cap, spec: f'<div style="display:grid;grid-template-columns:1.75in 1fr;gap:16pt;align-items:start;margin-bottom:12pt"><div class="phone"><img src="img/{img}"><div class="cap">{cap}</div></div>{spec}</div>'
    return f"""<section><div class="kicker">Layer 3 · UI/UX specifications</div><h2>What each screen shows and how it responds</h2>
<p class="lede">One spec per area in <code>docs/ui/</code>. Each gives the layout top to bottom, the states, and what every control does when tapped:
the navigation, the haptic, the animation and the analytics event. Below, two excerpts beside the running screens.</p>
{row("app-memo.jpg", "<b>Memo</b>", memo)}
{row("app-kea.jpg", "<b>Kea tab</b> (scrolled to the call cards and chat)", tab)}
</section>"""


def page_ui2():
    specs = [
        ("design-system.md", "Colour, type (Geist), spacing, motion, haptics, rating hues, shared components"),
        ("navigation.md", "Five-tab bar with Kea in the centre, deep links, side panels, sheets"),
        ("onboarding.md", "Value-first funnel: a real call on screen one, account after the first win"),
        ("kea-analyst.md", "Kea tab, call cards, lenses, all-calls ledger, memo, trace, chat"),
        ("today-and-updates.md", "Kea's take, watchlist, market moves, filings, calendar, news, alerts"),
        ("company.md", "Company page: chart, analyst card, financials, valuation, filings"),
        ("portfolio.md", "Mode choice, brokerage link, holdings, value history, activity"),
        ("settings.md", "Account, notifications, privacy, help, private desk"),
        ("tools.md", "Screener, comparison, earnings calendar, digest"),
    ]
    phones = [
        ("app-welcome.jpg", "Welcome", "onboarding.md: a real call on screen one. <i>See today's calls</i> starts the funnel."),
        ("app-firstwin.jpg", "First win", "onboarding.md: your pick and one from the other side of the desk. <i>Save my watchlist</i> leads to the email-code account."),
        ("app-portfolio.jpg", "Choose a mode", "portfolio.md: link a brokerage read-only, or use Kea as an analyst only. Each card <i>pushes</i> its flow."),
        ("app-companies.jpg", "Companies", "company.md, tools.md: search, screener and compare tiles, ranked screens, followed companies."),
    ]
    cells = "".join(f'<div class="phone"><img src="img/{f}"><div class="cap"><b>{t}</b>{c}</div></div>' for f, t, c in phones)
    return f"""<section><div class="kicker">Layer 3 · UI/UX specifications</div><h2>Nine specs, checked against the running app</h2>
{table(["Spec", "Covers"], [(f"<code>{a}</code>", b) for a, b in specs])}
<div class="phones" style="margin-top:6pt">{cells}</div>
<p class="small" style="margin-top:6pt">Simulator screenshots, December 10, 2026. The memo, Kea tab and Companies screens use the app's built-in sample desk.</p></section>"""


def page_design():
    rows = [
        ("system-overview.md", "The pieces, the topology, end-to-end request flows"),
        ("ios-app.md", "Gating, navigation, stores, clients, models, bundled data, persistence"),
        ("backend-services.md", "Processes, request admission, owner and member auth, routes, storage, jobs"),
        ("data-sources.md", "Every external source, its licence and limits; ingestion and extraction"),
        ("analyst.md", "The 12-step pipeline, the calculation, memo fields, lenses, chat, cost"),
        ("supabase-and-launch-serving.md", "Tables, RLS, the sync job, the chat function, security"),
        ("accounts-analytics-growth.md", "Account states, funnel, referrals, event catalogue, feedback"),
        ("portfolio-and-brokerage.md", "SnapTrade link, caching, recovery"),
        ("monitoring-and-alerts.md", "Filing watch, notifications, price alerts, calendar, news"),
        ("company-research.md", "Where each company-page figure comes from"),
        ("testing-and-ci.md", "Suites, native checks, coverage, CI"),
        ("operations.md", "What runs where, deploys, secrets, spend limits, failure modes"),
    ]
    rows = [(f"<code>{a}</code>", b) for a, b in rows]
    pipe = [("1–2", "Evidence and documents", "Ten years of SEC figures with ratios computed in code; 10-K, 10-Q, results release, earnings call"),
            ("3–5", "Read, news, freshness", "Haiku notes kept only if the quote is found word for word; 19-query news fan-out clustered into events"),
            ("6–9", "Driver steps", "Name 3–5 value drivers, read each one's history, research its current reading, check for blind spots"),
            ("10", "Roles ×2 runs", "Lead writes bear/base/bull; Forensic and Skeptic attack; Chair may change only a number, with a reason"),
            ("11–12", "Checks, publish", "Any failed quote, figure, source or structure check blocks publishing; two runs averaged, then rank and conviction")]
    iva = [("Hosted service on PostgreSQL", "A single Mac under launchd with SQLite; Supabase is the reader-facing store"),
           ("Owner routes return 401 to members", "They return 404 by design, so their existence isn't revealed"),
           ("Prices for everyone", "Members have no price source; needs a licensed feed (Analyst v2 §11)")]
    return f"""<section><div class="kicker">Layer 4 · Design docs</div><h2>How each subsystem works</h2>
<p class="lede">Twelve docs in <code>docs/design/</code>, each giving the code paths, data flow, configuration and known limits.
Most end with an “intended versus actual” table or a list of known issues and gaps.</p>
<div class="two"><div>{table(["Doc", "Explains"], rows)}</div>
<div><div class="spec"><div class="h">From analyst.md: the pipeline</div>
{table(["Step", "Stage", "What happens"], pipe)}
<p class="small" style="margin:0">Models argue about the business; code does every calculation. The doc maps each step to its module.</p></div>
<div class="spec" style="margin-top:9pt"><div class="h">From backend-services.md and company-research.md: intended versus actual</div>
{table(["Intended", "Actual"], [(a, b) for a, b in iva])}</div></div></div></section>"""


def page_future():
    v2 = [("Knowledge", "One eight-rule doctrine for every company", "Doctrine plus ~24 sector playbooks, a base-rate library, graded case library, per-company memory"),
          ("Strategies", "One value-driver valuation; three lenses that never change the call", "~12 tested strategy modules, each with its own record, blended into a house view"),
          ("Analysis", "Four roles in a fixed order; one valuation method", "A research planner with tools, five specialist challengers, cross-checking valuation methods"),
          ("Breadth", "61 deep memos plus on demand; manual refresh", "~300 deep memos refreshed on events, ~3,000 quick reads, the rest on demand"),
          ("Personal", "Same call for everyone; a target-return check", "Profile and portfolio shape what Kea surfaces and explains; the call itself stays impersonal")]
    phases = [("0. Ground truth", "Point-in-time data store, licensed prices, live track-record scoring"),
              ("1. Knowledge", "Doctrine v2, first 8 playbooks, base rates, loss-maker path"),
              ("2. Strategies", "Strategy modules backtested out of sample; house-view blend"),
              ("3. Personal", "Profile, portfolio analytics, chat v2 with guardrails, legal review"),
              ("4. Scale and learn", "Hosted worker, coverage tiers, case library, public scorecard")]
    return f"""<section><div class="kicker">Layer 4 · Designs for unbuilt features</div><h2>What's next, designed before it's built</h2>
<p class="lede">Four designs in <code>docs/future/</code>. The largest is <b>Analyst v2</b> (14 sections): a far more trained, broader and more personal analyst,
with each phase gated by a test fixed in advance.</p>
<h3>Analyst v2: from v1 to v2</h3>
{table(["Area", "v1 today", "v2 design"], v2)}
<div class="two"><div><h3>Rollout, each phase with a test fixed in advance</h3>{table(["Phase", "Builds"], phases)}</div>
<div><h3>Also covered in the design</h3>
<ul style="font-size:8.8pt;padding-left:13pt;margin-top:2pt">
<li>Twelve strategy modules, such as quality compounder, earnings revision, insider signals and special situations</li>
<li>Evaluation levels L0–L5, from unit checks to live scored calls</li>
<li>Coverage tiers and running cost (about $5,100 a year)</li>
<li>Where personalization must stop (legal boundary, counsel gate)</li>
<li>Risks and the decisions the owner must make</li></ul>
<h3>Other future designs</h3>
<ul style="font-size:8.8pt;padding-left:13pt;margin-top:2pt">
<li><code>member-data-and-hosted-worker.md</code>: move member data and jobs off the Mac</li>
<li><code>push-notifications.md</code>: server-sent alerts (APNs) when an analysis is ready, a holding files, a price level is hit or a call changes</li>
<li><code>web-app.md</code>: Kea in the browser on the same accounts and data, with phases from read-only calls to invites and member data</li></ul></div></div></section>"""


def main():
    body = "".join([page_cover(), page_map(), page_overview(), page_readme(), page_comments(), page_ui(), page_ui2(), page_design(), page_future()])
    doc = f'<!doctype html><html lang="en"><head><meta charset="utf-8"><title>Kea: codebase documentation</title><style>{CSS}</style></head><body>{body}</body></html>'
    src = os.path.join(HERE, "report.html")
    with open(src, "w", encoding="utf-8") as fh:
        fh.write(doc)
    subprocess.run([CHROME, "--headless=new", "--no-pdf-header-footer", "--allow-file-access-from-files",
                    f"--print-to-pdf={os.path.abspath(OUT)}", "file://" + src], check=True, capture_output=True)
    os.remove(src)
    print("wrote", os.path.relpath(OUT))


if __name__ == "__main__":
    main()
