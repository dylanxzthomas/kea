"""Fills tests-template.html from the coverage outputs in ../cov."""
import json, re, sys
from pathlib import Path

COV = Path(__file__).resolve().parent.parent / "cov"
py = json.load(open(COV / "python-coverage.json"))
t = py["totals"]
py_lines = 100 * t["covered_lines"] / t["num_statements"]
py_br = 100 * t["covered_branches"] / t["num_branches"]

def bar(p):
    return f'<div class="bar"><i style="width:{p:.1f}%"></i></div>'

areas = {}
for name, f in py["files"].items():
    a = "backend/analyst (research pipeline)" if name.startswith("backend/analyst") else ("backend (server)" if name.startswith("backend") else "scripts (sync and tools)")
    s = f["summary"]; v = areas.setdefault(a, [0, 0, 0, 0])
    v[0] += s["covered_lines"]; v[1] += s["num_statements"]; v[2] += s["covered_branches"]; v[3] += s["num_branches"]
rows = []
for a in ("backend (server)", "backend/analyst (research pipeline)", "scripts (sync and tools)"):
    c, n, cb, nb = areas[a]
    rows.append(f"<tr><td>{a}</td><td class='num'>{n:,}</td><td class='num'>{100*c/n:.1f}%</td><td class='num'>{100*cb/max(1,nb):.1f}%</td><td>{bar(100*c/n)}</td></tr>")
rows.append(f"<tr class='total'><td>All Python</td><td class='num'>{t['num_statements']:,}</td><td class='num'>{py_lines:.1f}%</td><td class='num'>{py_br:.1f}%</td><td>{bar(py_lines)}</td></tr>")

key = [("backend/http_limits.py", "rate limits and request bounds"), ("backend/storage.py", "SQLite storage (parameterized)"),
       ("backend/budget.py", "model spend ledger"), ("backend/research_api.py", "public reader API"),
       ("backend/owner_api.py", "owner API routes"), ("backend/accounts.py", "Supabase sign-in and per-user limits"),
       ("backend/assistant_api.py", "assistant routes"), ("backend/analyst/chat.py", "Kea chat (server)"),
       ("backend/analyst/desk.py", "analyst desk and runs"), ("scripts/kea_supabase_sync.py", "Mac → Supabase sync")]
files = []
for k, label in key:
    s = py["files"][k]["summary"]
    files.append(f"<tr><td><code>{k}</code> <span class='small'>{label}</span></td><td class='num'>{s['num_statements']}</td><td class='num'>{100*s['covered_lines']/s['num_statements']:.1f}%</td><td class='num'>{100*s['covered_branches']/max(1,s['num_branches']):.1f}%</td></tr>")

ts = json.load(open(COV / "ts-coverage.json"))
ts_rows = "".join(f"<tr><td><code>{r['file']}</code></td><td class='num'>{r['lines']:.1f}%</td><td class='num'>{r['branches']:.1f}%</td><td class='num'>{r['funcs']:.1f}%</td></tr>" for r in ts["files"])
ts_rows += f"<tr class='total'><td>Function source (excluding the test double)</td><td class='num'>{ts['lines']:.1f}%</td><td class='num'>{ts['branches']:.1f}%</td><td class='num'></td></tr>"

sw_path = COV / "swift-coverage.json"
if sw_path.exists():
    sw = json.load(open(sw_path))["data"][0]
    tot = sw["totals"]
    sw_lines, sw_regions = tot["lines"]["percent"], tot["regions"]["percent"]
    srows = []
    for f in sorted(sw["files"], key=lambda f: -f["summary"]["lines"]["count"])[:16]:
        s = f["summary"]; name = f["filename"].split("/App/")[-1]
        srows.append(f"<tr><td><code>App/{name}</code></td><td class='num'>{s['lines']['count']:,}</td><td class='num'>{s['lines']['percent']:.1f}%</td><td class='num'>{s['regions']['percent']:.1f}%</td></tr>")
    srows.append(f"<tr class='total'><td>All {len(sw['files'])} measured Swift files</td><td class='num'>{tot['lines']['count']:,}</td><td class='num'>{sw_lines:.1f}%</td><td class='num'>{sw_regions:.1f}%</td></tr>")
    sw_rows = "".join(srows)
    meta = json.load(open(COV / "swift-meta.json"))
    sw_checks, sw_result = meta["checks"], meta["result"]
    sw_note = f"The table shows the 16 largest of the {len(sw['files'])} app files that the {sw_checks} headless checks compile. Measured by building each check with <code>-profile-generate -profile-coverage-mapping</code>, merging the profiles with <code>llvm-profdata</code> and reporting with <code>llvm-cov</code>."
else:
    sw_lines = sw_regions = 0; sw_rows = "<tr><td colspan=4>Not measured</td></tr>"; sw_checks = "106"; sw_result = "see text"; sw_note = ""

total_tests = 1432 + 13 + int(sw_checks if str(sw_checks).isdigit() else 0)
html = Path(__file__).with_name("tests-template.html").read_text()
for k, v in {"{{PY_LINES}}": f"{py_lines:.1f}", "{{PY_BRANCHES}}": f"{py_br:.1f}", "{{PY_AREAS}}": "".join(rows), "{{PY_FILES}}": "".join(files),
             "{{TS_LINES}}": f"{ts['lines']:.1f}", "{{TS_BRANCHES}}": f"{ts['branches']:.1f}", "{{TS_ROWS}}": ts_rows,
             "{{SW_LINES}}": f"{sw_lines:.1f}", "{{SW_REGIONS}}": f"{sw_regions:.1f}", "{{SW_ROWS}}": sw_rows, "{{SW_NOTE}}": sw_note,
             "{{SWIFT_CHECKS}}": str(sw_checks), "{{SWIFT_RESULT}}": sw_result, "{{TOTAL_TESTS}}": f"{total_tests:,}"}.items():
    html = html.replace(k, v)
left = re.findall(r"\{\{[A-Z_]+\}\}", html)
assert not left, left
Path(__file__).with_name("kea-tests-coverage.html").write_text(html)
print("built", py_lines, ts["lines"], sw_lines)
