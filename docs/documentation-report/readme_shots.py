"""Screenshots of README.md as GitHub renders it, for the documentation report.

readme-render.html is README.md rendered by GitHub's Markdown API
(`gh api /markdown`, mode gfm). This wraps chosen sections in a GitHub-like
page and captures them with headless Chrome at 2x.
"""
import os, re, subprocess
HERE = os.path.dirname(os.path.abspath(__file__))
CHROME = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
CSS = """
body{margin:0;background:#fff;font-family:-apple-system,BlinkMacSystemFont,"Segoe UI","Noto Sans",Helvetica,Arial,sans-serif;color:#1f2328;font-size:16px;line-height:1.5}
.box{margin:0;border:1px solid #d1d9e0;border-radius:6px;overflow:hidden;width:900px}
.bar{display:flex;gap:8px;align-items:center;padding:8px 16px;border-bottom:1px solid #d1d9e0;background:#f6f8fa;font-size:14px;font-weight:600}
.bar svg{fill:#59636e}
.md{padding:32px}
h1,h2,h3{font-weight:600;line-height:1.25;margin:24px 0 16px}
h1{font-size:2em;border-bottom:1px solid #d1d9e0b3;padding-bottom:.3em;margin-top:0}
h2{font-size:1.5em;border-bottom:1px solid #d1d9e0b3;padding-bottom:.3em}
h3{font-size:1.25em}
p,ul,ol,table,pre{margin:0 0 16px}
a{color:#0969da;text-decoration:none}
hr{height:.25em;border:0;background:#d1d9e0;margin:24px 0}
table{border-collapse:collapse;display:block;width:max-content;max-width:100%}
th,td{border:1px solid #d1d9e0;padding:6px 13px;font-size:15px}
th{font-weight:600} tr:nth-child(2n){background:#f6f8fa}
code{font-family:ui-monospace,SFMono-Regular,Menlo,monospace;font-size:85%;background:#818b981f;border-radius:6px;padding:.2em .4em}
pre{background:#f6f8fa;border-radius:6px;padding:16px;font-size:85%}
pre code{background:none;padding:0;font-size:100%}
ul,ol{padding-left:2em} li+li{margin-top:.25em}
.fade{height:60px;margin-top:-60px;position:relative;background:linear-gradient(#fff0,#fff)}
"""
BAR = '<div class="bar"><svg width="16" height="16" viewBox="0 0 16 16"><path d="M0 1.75A.75.75 0 0 1 .75 1h4.253c1.227 0 2.317.59 3 1.501A3.743 3.743 0 0 1 11.006 1h4.245a.75.75 0 0 1 .75.75v10.5a.75.75 0 0 1-.75.75h-4.507a2.25 2.25 0 0 0-1.591.659l-.622.621a.75.75 0 0 1-1.06 0l-.622-.621A2.25 2.25 0 0 0 5.258 13H.75a.75.75 0 0 1-.75-.75Z"/></svg>README</div>'

def sections(html):
    parts = re.split(r'(?=<h2 dir="auto">)', html)
    return parts[0], {re.sub(r"<.*?>", "", p.split("</h2>")[0]).strip(): p for p in parts[1:]}

def shot(name, body, height, width=900):
    page = os.path.join(HERE, f"_{name}.html")
    with open(page, "w") as fh:
        fh.write(f"<!doctype html><meta charset=utf-8><style>{CSS}</style><div class=box style='width:{width}px'>{BAR}<div class=md>{body}</div></div>")
    out = os.path.join(HERE, "img", f"{name}.png")  # build.py uses the .jpg copies (sips -s format jpeg)
    subprocess.run([CHROME, "--headless=new", "--hide-scrollbars", "--force-device-scale-factor=2",
                    f"--window-size={width + 2},{height}", f"--screenshot={out}", "file://" + page],
                   check=True, capture_output=True)
    os.remove(page)

html = open(os.path.join(HERE, "readme-render.html")).read()
top, s = sections(html)
shot("readme-top", top + s["What's in the product"], 990)
gs = s["Getting started"]
shot("readme-start", gs.split('<h3 dir="auto">3.')[0], 1200, 600)
shot("readme-docs", s["Documentation"], 1310, 600)
print("ok")
