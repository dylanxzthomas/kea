# Research prototype API v1

The product is a personalized investing research feed. Working name: Research. This interface supports a native first vertical slice, not a complete Seeking Alpha replacement.

GET /health -> {"status":"ok"}

GET /v1/companies -> {"companies":[{"symbol":"NVDA","name":"NVIDIA","cik":"0001045810"},...]}

GET /v1/feed?symbols=NVDA,MSFT&mode=demo|live -> {"mode":"demo|live","generated_at":"ISO8601","items":[Brief],"warnings":["string"]}

Brief = {"id":"stable-string","symbol":"NVDA","company_name":"NVIDIA","title":"string","published_at":"ISO8601 or YYYY-MM-DD","retrieved_at":"ISO8601","kind":"filing|earnings|company_update","summary":"string","facts":[Claim],"bull_case":[Claim],"bear_case":[Claim],"watch_next":["string"],"sources":[Evidence],"coverage":"metadata_only|source_excerpt|illustrative","is_demo":true|false}

Claim = {"text":"string","evidence_ids":["E1"],"type":"fact|interpretation"}

Evidence = {"id":"E1","title":"string","url":"https://...","published_at":"ISO8601 or YYYY-MM-DD","retrieved_at":"ISO8601","excerpt":"exact source excerpt or clearly labeled fictional text"}

Claims must reference existing evidence IDs. Facts and interpretations have separate labels. Metadata-only filings are never advertised as company-performance research. No generated bull/bear arguments until actual supported source text exists. Empty arrays plus explicit coverage warning are preferable to fabricated content.

Demo mode is synthetic, clearly labeled in app and payload, and never silently substituted after a live failure. Live source errors are warnings with empty or partial actual items. Display both publication and retrieval dates; neither implies continuous monitoring. No market-price data, trade execution or prediction-market connection in this version.

The local prototype server is HTTP on 127.0.0.1:8787 by default; native URL is configurable and HTTPS required outside loopback. SEC_USER_AGENT must be explicitly configured with a real operator contact before live requests. No invented contact identity.
