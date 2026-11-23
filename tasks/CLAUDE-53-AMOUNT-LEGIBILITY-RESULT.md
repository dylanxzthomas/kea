# CLAUDE-53 result: the reported amount stays legible at the largest text size

Actual Claude Fable 5.2, November 22, 2026, included allowance only. Branch `claude/kea-amount-legibility-53` from `27679c2`. Fix commit `a9410b1`, `App/CompanyLatestReportView.swift` only. No paid calls, credentials, private service, upstream requests or model calls.

## The problem and the fix

At the largest text size (AX5) a long Reported revenue amount split a digit group across lines: "1,077,000,0" then "00".

The displayed string now carries an invisible break opportunity (a zero-width space) after each of the locale's grouping separators, so a long amount wraps between digit groups and never inside one.

- The amount is the same exact, locale-formatted value. No digit, separator, size or font changes.
- Where it fits on one line nothing changes at all.
- The spoken label still uses the unmodified amount with its currency.
- It still goes through `FinancialNumberText` with the same value and context, so the number animation and Reduce Motion behavior are as before.
- The same helper is applied to the earnings-release amount in the same file.

## Checks, by real taps

Xcode UI testing on my own simulator "Fable13 iPhone 17" (iPhone 17, iOS 27), from a temporary copy outside the repository, with an authored, invented thirteen-digit amount (1,077,000,000,000 USD) from an injected financial-history loader.

| Check | Largest text (AX5), Reduce Motion, Dark | Default text, Dark |
|---|---|---|
| How the amount appears | Two lines, "1,077,000," then "000,000": broken at a grouping boundary, both lines whole | One line, "1,077,000,000,000", as before |
| Exact spoken label | "1,077,000,000,000 USD"; the card as a whole reads "Reported revenue, 1,077,000,000,000 USD" | The same |
| Within the screen | Yes (x 34 to 280 of 402) | Yes |
| The card still opens Financials | Yes, Financials selected | Yes |

I looked at both screenshots. They are in my scratchpad, not the repository. The scratch test build is disposable; the branch itself is at the tested commit.

## Not verified

- The earnings-release amount path. It uses the same helper but my fixture did not produce that card.
- A locale whose grouping separator is not a comma. The helper reads the locale's own separator; I only ran en_US.
- The number animation on an actual value change. The first display showed the final value; I did not drive a change.
- A Release build. Disk space was down to about 1.3 GB and the task did not ask for one; the Debug build compiled.
- VoiceOver speech itself (the label was read through the accessibility hierarchy), iPad and the physical iPhone.

## Also seen in passing in CLAUDE-52, still open

"Microsoft" hyphenates as "Mi-crosoft" in the Companies list at AX5. It is outside this task's file.
