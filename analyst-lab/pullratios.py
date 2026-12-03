"""Pull past valuation ratios for stored companies from a public page.

One request a second, generic browser identity, nothing about the user sent.
Private research use on a single source; not for the product.

  python pullratios.py            fetch and parse every stored company not yet held
"""
from __future__ import annotations

import html
import json
import re
import subprocess
import time
from pathlib import Path

LAB = Path(__file__).resolve().parent
LISTINGS = Path("/Users/dylanszeto/Projects/kea-development/.cache/operator-pilot/sec-cache20/sec-listings.json")
AGENT = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0 Safari/537.36"
ROWS = {"PE Ratio": "pe", "PS Ratio": "ps", "PB Ratio": "pb", "P/FCF Ratio": "p_fcf"}


def parse(page: str) -> dict | None:
    """The ratios table as {"columns": [...], "pe": [...], ...}, or None if the page has none."""
    out = {}
    for row in re.findall(r"<tr[^>]*>(.*?)</tr>", page, flags=re.S):
        cells = [html.unescape(re.sub(r"<[^>]+>", "", c)).strip() for c in re.findall(r"<t[hd][^>]*>(.*?)</t[hd]>", row, flags=re.S)]
        if not cells:
            continue
        if cells[0] == "Fiscal Year" and "columns" not in out:
            out["columns"] = [c for c in cells[1:] if c]
        elif cells[0] in ROWS:
            values = []
            for c in cells[1:]:
                text = c.replace(",", "")
                try:
                    values.append(float(text))
                except ValueError:
                    values.append(None)
            out[ROWS[cells[0]]] = values
    if "columns" not in out or "ps" not in out:
        return None
    width = len(out["columns"])
    for key in ROWS.values():
        out[key] = (out.get(key) or [None] * width)[:width]
    return out


def tickers() -> dict:
    payload = json.loads(LISTINGS.read_text())["payload"]
    payload = json.loads(payload) if isinstance(payload, str) else payload
    fields = payload["fields"]
    ci, ti = fields.index("cik"), fields.index("ticker")
    out = {}
    for row in payload["data"]:
        out.setdefault(str(row[ci]).zfill(10), row[ti])
    return out


def main() -> None:
    history = json.loads((LAB / "multiples_history.json").read_text())
    survey = json.loads((LAB / "survey.json").read_text())
    names = tickers()
    wanted = [(x["cik"], names[x["cik"]], x["name"]) for x in survey
              if x["revenue"] and x["fye"] >= "2025-06" and x["years"] >= 8 and x["cik"] in names and names[x["cik"]] not in history]
    index = json.loads((LAB / "wider-set.json").read_text()) if (LAB / "wider-set.json").exists() else {}
    failed = []
    for cik, ticker, name in wanted:
        url = f"https://stockanalysis.com/stocks/{ticker.lower().replace('-', '.')}/financials/ratios/"
        page = subprocess.run(["curl", "-s", "-m", "30", "-A", AGENT, url], capture_output=True, text=True).stdout
        table = parse(page)
        if table:
            history[ticker] = table
            index[cik] = {"ticker": ticker, "name": name}
        else:
            failed.append(ticker)
        time.sleep(1.0)
    (LAB / "multiples_history.json").write_text(json.dumps(history))
    (LAB / "wider-set.json").write_text(json.dumps(index, indent=1))
    print(f"wanted {len(wanted)}, parsed {len(wanted) - len(failed)}, failed {failed}")


if __name__ == "__main__":
    main()
