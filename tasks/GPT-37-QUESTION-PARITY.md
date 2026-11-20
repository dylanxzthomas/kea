# Native private-question contract parity

November20,2026. Isolated branch from b60baa4; only OwnerQuestionModels.swift and its focused Foundation runner changed. No UI, Store, client, wire schema, policy, provider, source acquisition or budget change. No actual credential/operator files or app container accessed.

## Fixed reproduced edges

- Actual authored backend run_question -> validate_answer_result -> assistant-job-v1 JSON with measured cost `1E-7` now passes the native validator. Equivalent `0.0000001` also passes. `0E-8` and signed zero retain Python Decimal's nonnegative behavior.
- Cost syntax is bounded to80 code points and finite decimal/scientific forms. Validation computes Python Decimal.adjusted() mathematically from sign/digits/exponent, without Foundation Decimal's lower precision/range. Nonzero negatives, NaN/Infinity and adjusted exponent outside [-100,100] refuse. Eighty-digit valid receipts are not silently rounded. Canonical backend Decimal strings use ASCII digits; raw underscores/whitespace/noncanonical Unicode numeric spellings are not introduced by its serializer.
- Changing only a fact's NFD text to canonically equivalent NFC while keeping the original citation/source is rejected. Echoed questions, source IDs/versions, optional previous-version IDs and source-label filtering use exact UTF8 equality.
- Citation equality/hash and source-label dedup preserve original bytes. Two real NFC/NFD quotes in the same source remain distinct; exact repeated citations refuse. Exact repeated point texts also refuse, as the backend does.
- Each citation is at most2,000 Unicode scalar/code points and total resolved quotations at most6,000. Combining-mark graphemes cannot bypass these bounds. Facts still equal their first quote; no supplied source text is normalized or repaired.
- Interpretations require a substantive standalone may/could/might/possible, exact qualifier, <=1,500 code points and no Unicode numeric scalar. Qualifier-only answers refuse. Python-style word boundaries preserve accepted combining-mark cases and Unicode case-insensitive variants of these English words.

## Checks

The focused compiled Foundation runner passed139 assertions. Added cases cover actual backend-form scientific/zero cost receipts, exponent/precision/length edges, NFC/NFD text/identity/citation distinctions, exact repeated facts, 2,001-code-point quotation rejection, exact6,000 acceptance/6,001 rejection despite tiny grapheme counts, common Unicode numeric classes, qualifier-only/unqualified prose and Python uncertainty-boundary variants. All fixtures are authored; in-memory URLProtocol calls are not live HTTP/model calls.

The earlier actual backend-authored JSON reproduction was replayed against the changed native model: scientific cost ACCEPTED, equivalent plain cost ACCEPTED, NFC-altered fact REJECTED. Backend independently rejects that altered fact too. No backend logic or receipts were changed to make native pass.

An exhaustive numeric-scalar comparison was also run across all Unicode scalar values. Python3.14's Unicode16.0.0 reports2,002 numeric code points; this installed Swift SDK reports2,023. It misses NONE of Python's numeric scalars, and additionally classifies21 newer/reclassified numeric scalars. Accordingly the platform-property check is conservative for those21 characters, rather than a claim of exact behavior across differing Unicode database versions. Common ASCII/Arabic/fullwidth digits, superscripts, fractions, Roman and CJK numerics align. Runtime Unicode tables can vary with SDK/OS; this limitation is explicit rather than hidden by hardcoded exclusions.

Swift-only numeric values in this environment: U+11DE0–U+11DE9, U+12038,U+12039,U+12079,U+12226,U+1222B,U+1230B,U+1230D,U+12399,U+16FF4–U+16FF6. A future fully pinned Unicode policy should be versioned with the backend; this patch does not change that policy.

`git diff --check` passed. This is Foundation/wire validation, not an iPhone UI, real authenticated-HTTP or live model-quality test. Root/Claude retain UI ownership and must integrate this scoped handoff before further native edits.
