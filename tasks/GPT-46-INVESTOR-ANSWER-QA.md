# Actual GOOG and AAPL investor-answer usefulness

Report only. Read exactly the four Root-authorized credential-free DTO files in
Root's `.cache/assistant-review20`; no other private data, source/model request,
credential, operator file, app container or code/schema/prompt/cap mutation.

| Artifact | SHA-256 |
|---|---|
| `goog-investor-01.result.json` | `3af75ced0c4d85d415ed53c1de514fe20ccf7b13bc0550ddd9637819a800ddae` |
| `goog-focused-01.draft.json` | `f07a10367c56cbfafd822b456cf2cf7b385073ddc9ba2bc3c588e8510c901a41` |
| `aapl-investor-01.result.json` | `a64b08fe7dc8fd2c6a77944cc5a9c13364589bacf8ea6b5734a3148f3b42bb95` |
| `aapl-focused-01.draft.json` | `819c5b097b64bfa11d8fb43961164a00c6e77206c1f7b6fc71b5224d68b06196` |

## Overall assessment

Both answers provide a useful qualified financial bridge within their exact
selected excerpts. This conclusion comes from period/metric/attribution review
and independent Decimal arithmetic, separately from successful structural
validation. It is not human approval, semantic certification, whole-filing audit,
an investment recommendation or evidence that every future answer will be sound.

Both question job receipts are `succeeded`/`answered`, with one supporting fact
and one interpretation. Each receipt/result version ID matches its corresponding
source draft exactly. Every cited quotation is byte-exact, uses the matching
source version and retains the complete source excerpt. Fact text equals its first
quote. Drafts remain `unpublished`/`not_verified` with excerpt/derivative display
flags false. Reported question costs are0.0163175 for GOOG and0.016055 for AAPL;
these are retained receipt values, not a new billing-account verification.

## AAPL: useful gross-profit versus operating-expense bridge

The question asks why operating income rises while operating expenses take more
of annual sales. The answer uses the fiscal2026 and2025 columns under **Years
Ended**, rather than confusing an interim period or treating percentage changes
as dollar amounts. Both citations retain the complete statement/unit headers and
operating-expense table/narrative context.

Independent arithmetic, in the statements' reported millions:

- Gross-profit amount:233,602−195,201 = **38,401** increase.
- Operating expenses:75,539−62,151 = **13,388** increase.
- The difference is **25,013**, exactly158,063−133,050 operating income.
- Operating expenses/sales rise from about14.934% to15.776%, consistent with the
  source's rounded15%→16%. This does not contradict the dollar bridge.

The answer therefore explains the apparent tension correctly: a larger gross-profit
**amount** increase can outweigh the increase in operating expenses even when
operating expenses grow faster than sales. It avoids the prior rejected response's
ambiguous sales-versus-expense-growth inference and does not call the SG&A increase
itself insignificant. It presents a qualified synthesis, without claiming that
management explicitly supplied the overall arithmetic bridge or proving the return
on R&D/AI spending.

Minor wording limit: “gross margin increased ... that increase was larger” means
the reported dollar gross-profit amount, not a faster percentage growth rate.
Operating-expense percentage growth is faster. The table/answer context supports
the dollar reading; this is a precision caveat rather than a blocking unsupported
claim. No wording/schema change is proposed in this report.

## GOOG: correct selected-quarter bridge and attribution

The answer explicitly says **selected quarter**. It uses the first2025/2026
three-month columns in the two excerpts, keeping them separate from the later
nine-month columns with an opposite other-income direction.

Independent arithmetic, in the statements' reported millions:

- Operating income:40,576−31,228 = **9,348** increase.
- Other income/expense:−8,221−12,759 = **−20,980**.
- Together they produce pretax change **−11,632**.
- Tax provision falls3,121, leaving net-income change **−8,511**, exactly
  26,468−34,979. The answer's “before taxes” phrasing is appropriate; omitting this
  secondary tax offset does not reverse its explanation of the main divergence.

Management explicitly attributes the quarterly other-income deterioration
**primarily** to unrealized marketable-equity losses **largely** from SpaceX and
lower unrealized nonmarketable-equity gains **largely** from a private company.
The answer retains both categories and those qualifications. It attributes that
other-income explanation to management, while keeping the overall income-statement
bridge as qualified synthesis. It does not claim SpaceX is the sole cause, confuse
net income with income available to common shareholders, or predict recurrence.

The same source reports a nine-month other-income increase of127,478−26,604 =
**100,874**, approximately100.9billion, with a different positive-gain explanation.
That YTD explanation is not incorrectly used as the quarterly driver. The draft's
separate watch question concerns the YTD private-company valuation event and labels
that duration explicitly; it is distinct from this quarterly user question.

## Product implication and limits

The stored source-only briefs still contain two large extractive facts and no
interpretation. These question answers supply the missing direct explanation in
one focused paragraph. The AAPL/GOOG examples therefore demonstrate actual private
question usefulness, not proof that first-open briefs already deliver the same
insight without asking. Their questions, prompt paths and reasoning settings also
differ from earlier evaluations; no single-factor causal improvement is established.

The excerpts establish accounting bridges and attributed management statements,
not current price expectations, valuation, cash conversion, investment suitability
or complete business coverage. No automatic extra model run or policy adjustment
is warranted by this report. Root retains the planned controlled execution scope.
