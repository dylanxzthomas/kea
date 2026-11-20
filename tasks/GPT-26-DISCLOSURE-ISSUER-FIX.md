# Bind a present metadata issuer claim

Independent review reproduced a wrong-CIK metadata payload accepted/labeled as a selected company's filing by the new disclosure checker. The existing normalizer constructs curated issuer/URL labels; without checking a present payload.cik claim first, injected/misfiled cached data could produce a misleading metadata notice. This is a new strict-checker fix, not a change to all legacy reader parsing.

The checker now rejects present mismatched or malformed CIK before select_recent/normalization. Allowed representations are positive integer values or1–10 ASCII decimal digits, normalized to ten digits and compared with the exact curated CIK. Booleans, float/coercion forms, signs/whitespace/exponents, nondecimal/Unicode digits, null/containers, zero/negative and oversized values fail. An absent legacy CIK remains explicitly limited request/registry-bound compatibility.

Issuer CIK is not the accession prefix: a valid filing agent can differ. No exact company-name/ticker requirement is added; GOOG/GOOGL aliases remain one issuer. Failure returns no filing descriptors and preserves the exact prior baseline. DTO fields, source/model/use rights and existing publication controls remain unchanged.

Three new test methods cover16 malformed/mismatched cases with a normalization-not-called assertion, valid integer/numeric-string/absent forms, exact failed baseline, ANT's different filing-agent accession, and Alphabet aliases/name. All26 focused checker/deadline tests pass. Full-suite result below. No live source/model/key/credential access occurred; root owns the separate real metadata check.

Full verification:491 offline Python tests and7 reader v1 contract fixtures passed; staged whitespace check passed.
