# Explicit uncertainty instruction: bounded provider check

NVDA04's otherwise supported analysis failed the existing rule requiring uncertainty in the interpretation prose, even though its separate qualifier field was correct. The instruction now states that requirement explicitly. The core validator, saved versions and source packet rules are unchanged.

An additional provider-schema prose regex was tried on NVDA05 and NVDA06. Both returned an empty draft, with zero input/output tokens in the provider's usage receipt, and were rejected without creating a research version. NVDA06 preserved the actual response envelope: HTTP200, status `incomplete`, reason `max_output_tokens`, no output. This establishes the observed failure, not its underlying cause. No quotation or generated interpretation was repaired.

The extra regex has been removed. The standard text schema remains in use, the prompt requests explicit uncertainty, and the existing core continues to enforce it. The authored regression verifies that a label alone fails while supported qualified prose with a quoted numeric amount still passes. Synthetic input-capacity padding was recalibrated without changing the real default12K/explicit16K limits or omitting packet fields.

The two incomplete attempts added no reported usage. The canonical ledger remains $0.180901 settled plus the unresolved older $0.05 hold, or $0.230901 committed within the user's $20 total cap. These figures describe the receipts at this checkpoint, not a refund inferred from a timeout. A single named follow-up with the standard schema is prepared separately, capped at $0.20, with the actual response envelope retained privately for diagnosis.
