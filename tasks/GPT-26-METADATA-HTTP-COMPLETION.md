# Actual urllib bounded-body completion

Root identified a real transport lifecycle gap in the deadline reader. Reproduced before the fix against an authored temporary localhost HTTP server and actual urllib HTTPResponse: a complete Content-Length body caused HTTPResponse.read1 to close its file/socket; the next settimeout raised BadFD. Fake sockets in earlier tests did not exercise that lifecycle.

The bounded loop now checks the remaining deadline, then actual response completion before touching the socket again. It accepts completion only when the received size exactly matches a declared Content-Length, if present; truncated bodies fail. Streamed oversize checks and remaining-deadline checks before/after each read remain. The default deadline-omitted transport path is unchanged.

After the fix, all4 actual urllib scenarios pass: complete Content-Length, chunked, connection-close EOF, and truncated declared length refused. The temporary server uses invented JSON only, no SEC/contact/API/provider request. Normal sandbox blocked binding; the explicitly authorized localhost-only test ran with approved escalation and cleaned up its listener. A new offline unit method also emulates final-read socket closure and truncation, proving no second timeout reset occurs. Focused23 check/deadline methods pass. Full-suite result below.

Reproduce actual transport lifecycle: `python3 -m tests.check_sec_deadline_http`. It calls the bounded read helper with the localhost response URL solely inside the test; no production source URL acceptance rule is widened. Root owns the independent live SEC verification and subsequent UI integration.

Full verification:488 offline Python tests and7 reader v1 fixtures passed. No real source/model/key or app container was accessed.
