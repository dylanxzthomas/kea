"""HTTP routes for the analyst desk, called from the private assistant handler.

GET  /owner/v1/analyst-desk
GET  /owner/v1/analyst-memo?ticker=X
GET  /owner/v1/analyst-runs?ticker=X
GET  /owner/v1/analyst-trace?ticker=X   (how the call was reached: steps, drivers, roles, calculation, checks)
GET  /owner/v1/analyst-news?ticker=X    (the latest news scan, analyst-news-v1)
GET  /owner/v1/analyst-lenses           (strategy lenses over Kea's universe, analyst-lenses-v1)
POST /owner/v1/analyst-news   {"ticker": "MSFT", "cik": "0000789019" | null}  (202 running, 200 reused)
POST /owner/v1/analyst-runs   {"ticker": "MSFT", "cik": "0000789019" | null}
POST /owner/v1/analyst-chat   {"messages": [{"role": "user"|"assistant", "text": str}], "ticker": str (optional),
                               "profile": dict (optional; a signed-in user's stored profile replaces it)}

Authentication, framing, rate limits and the 4,096-byte request body bound are the
inherited owner handler's; these functions only validate and answer.

Design: docs/design/analyst.md
"""
from __future__ import annotations

from urllib.parse import parse_qs, urlsplit

from .desk import RunRefused, valid_cik, valid_ticker
from .newsscan import ScanRefused

DESK_ROUTE = "/owner/v1/analyst-desk"
MEMO_ROUTE = "/owner/v1/analyst-memo"
RUNS_ROUTE = "/owner/v1/analyst-runs"
CHAT_ROUTE = "/owner/v1/analyst-chat"
TRACE_ROUTE = "/owner/v1/analyst-trace"
NEWS_ROUTE = "/owner/v1/analyst-news"
LENSES_ROUTE = "/owner/v1/analyst-lenses"
GET_ROUTES = frozenset({DESK_ROUTE, MEMO_ROUTE, RUNS_ROUTE, TRACE_ROUTE, NEWS_ROUTE, LENSES_ROUTE})
POST_ROUTES = frozenset({RUNS_ROUTE, CHAT_ROUTE, NEWS_ROUTE})


def _ticker_query(query: str) -> str:
    values = parse_qs(query, keep_blank_values=True, strict_parsing=True, max_num_fields=1)
    if set(values) != {"ticker"} or len(values["ticker"]) != 1 or not valid_ticker(values["ticker"][0]):
        raise ValueError("Invalid ticker query.")
    return values["ticker"][0]


def handles_get(path: str) -> bool:
    """True when the request path (query ignored) is one of the analyst GET routes."""
    return urlsplit(path).path in GET_ROUTES


def handle_get(handler, desk) -> None:
    """Answer an analyst GET on `handler` via `handler.send_json`.

    400 for a malformed path or ticker query (paths over 512 characters are refused), 404 when the desk,
    lenses or the requested memo/scan/trace is absent, 503 when reading fails.
    """
    if desk is None:
        handler.send_json(404, {"error": "The analyst desk is not enabled on this server."})
        return
    try:
        if len(handler.path) > 512:
            raise ValueError()
        target = urlsplit(handler.path)
        if target.scheme or target.netloc or target.fragment:
            raise ValueError()
        if target.path == DESK_ROUTE:
            if target.query:
                raise ValueError()
            handler.send_json(200, desk.desk())
            return
        if target.path == LENSES_ROUTE:
            if target.query:
                raise ValueError()
            lenses = getattr(desk, "lenses", None)
            if lenses is None:
                handler.send_json(404, {"error": "Strategy lenses are not enabled on this server."})
                return
            try:
                handler.send_json(200, lenses.read())
            except Exception:
                handler.send_json(503, {"error": "The strategy lenses could not be computed."})
            return
        ticker = _ticker_query(target.query)
    except ValueError:
        handler.send_json(400, {"error": "The analyst request is invalid."})
        return
    try:
        if target.path == MEMO_ROUTE:
            memo = desk.memo(ticker)
            if memo is None:
                handler.send_json(404, {"error": f"Kea hasn't published an analysis of {ticker} yet."})
            else:
                handler.send_json(200, memo)
        elif target.path == NEWS_ROUTE:
            scanner = getattr(desk, "news", None)
            scan = scanner.read(ticker) if scanner is not None else None
            if scan is None:
                handler.send_json(404, {"error": f"Kea hasn't scanned {ticker} news yet."})
            else:
                handler.send_json(200, scan)
        elif target.path == TRACE_ROUTE:
            trace = desk.trace(ticker)
            if trace is None:
                handler.send_json(404, {"error": f"Kea has no trace for {ticker}."})
            else:
                handler.send_json(200, trace)
        else:
            handler.send_json(200, {"run": desk.run(ticker)})
    except Exception:
        handler.send_json(503, {"error": "The analyst desk could not be read."})


def handle_post(handler, path: str, body, desk, chat) -> None:
    """Answer an analyst POST whose JSON body the caller has already read and bounded.

    Runs: 202 queued or 409 refused. News: the scanner's 200/202, 409 refused, 503 on failure. Chat: 200
    with the reply (online or offline), using `handler.kea_profile` when set, 400 on a bad body.
    """
    if desk is None:
        handler.send_json(404, {"error": "The analyst desk is not enabled on this server."})
        return
    if path == RUNS_ROUTE:
        if (not isinstance(body, dict) or not set(body) <= {"ticker", "cik"} or not valid_ticker(body.get("ticker"))
                or (body.get("cik") is not None and not valid_cik(body.get("cik")))):
            handler.send_json(400, {"error": "Send a ticker and an optional ten-digit CIK."})
            return
        try:
            run = desk.start_run(body["ticker"], body.get("cik"))
        except RunRefused as exc:
            handler.send_json(409, {"error": str(exc)})
            return
        handler.send_json(202, {"run": run})
        return
    if path == NEWS_ROUTE:
        if (not isinstance(body, dict) or not set(body) <= {"ticker", "cik"} or not valid_ticker(body.get("ticker"))
                or (body.get("cik") is not None and not valid_cik(body.get("cik")))):
            handler.send_json(400, {"error": "Send a ticker and an optional ten-digit CIK."})
            return
        scanner = getattr(desk, "news", None)
        if scanner is None:
            handler.send_json(409, {"error": "News scans are not enabled on this server."})
            return
        try:
            status, scan = scanner.start(body["ticker"], body.get("cik"))
        except ScanRefused as exc:
            handler.send_json(409, {"error": str(exc)})
            return
        except Exception:
            handler.send_json(503, {"error": "The news scan could not be started."})
            return
        handler.send_json(status, scan)
        return
    if path == CHAT_ROUTE:
        if chat is None:
            handler.send_json(404, {"error": "Talking with the analyst is not enabled on this server."})
            return
        try:
            handler.send_json(200, chat.respond(body, profile=getattr(handler, "kea_profile", None)))
        except ValueError as exc:
            handler.send_json(400, {"error": str(exc)})
        return
    handler.send_json(404, {"error": "Endpoint not found."})
