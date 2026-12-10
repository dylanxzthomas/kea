# Use the personal research pilot

> **Stale (December 10, 2026).** Describes the November five-company pilot. Current behaviour is in the [system overview](design/system-overview.md). Status of every doc: [docs index](README.md).

Updated November 22, 2026. Kea watches NVDA, ANT, AAPL, TSM and GOOG on the private Mac service. Use the iPhone to read what changed, ask a cited follow-up and recover the exact research you saved. See the installed and prepared build status. [Build status](BUILD-STATUS.md)

## Open and connect

1. Open **Kea** on the iPhone. From Today choose **Private desk**. Keep fictional sample mode off for real research.
2. If disconnected, import the private connection file through Connection. The iPhone reaches the Mac over the existing private Tailscale route. **Remember new connection on this iPhone** stores the verified connection in Keychain. After relaunch choose **Reconnect to** the displayed address. **Forget** removes the remembered item. **Disconnect** also ends the current session. [Connection recovery](REMEMBERED-OWNER-CONNECTION.md)
3. Open a company and its current brief. With the private desk connected, Overview shows the latest reported revenue when Kea can verify it. Tap the figure to open its period in **Financials**. Use **Switch company** to keep the selected section and the Financials metric and period. The page also shows market availability, sourced About information and an exact brief action. **Sources** can open up to three SEC filings retained by the verified watch before the filing index and investor relations links. Quotes appear when a market feed is configured.

The normal public Today feed is separate and has no published real corpus. Use the Private desk for this pilot. The source/model service must be running on the same Mac. A physical iPhone does not reach that Mac through127.0.0.1.

## Research and ask

Open the qualified interpretation and supporting source chips. The complete unchanged quote is available on demand. **Done** returns to the reader. Source statements, issuer-attributed explanations and possible AI interpretations have different labels. Private briefs and answers are unreviewed and unpublished.

**Ask about this brief** opens an editor for that exact version's acquired evidence. **Explain this brief** prefills an editable question; nothing is sent until you tap **Ask**. Each question stands alone: earlier conversation is not sent. The server can answer only from the selected excerpts, so an insufficient-evidence answer is useful information. It offers existing sources and an editable next question. It does not search the web, predict a price, calculate your position's P&L or prove that a selected excerpt represents the entire filing.

In build 7, open **Updates → What changed** for the automatic filing check time, recent SEC filings and ready Kea briefs. A quiet check shows its own time above earlier research. Tap **Open brief** to open the exact version from that filing. **Periods and SEC sources** explains the revenue comparison when available. If Updates is disconnected, it offers **Reconnect** next to the remembered server or **Connect** to open the connection sheet. The Mac checks approximately every 30 minutes while awake and catches up after a restart. **Check SEC filings manually** remains available for a separate on-demand check. [Filing watch](FILING-WATCH.md)

The company/filing **Create research** action submits one bounded job. It acquires a supported prepared/curated source selection and may generate a new private version. An unsupported layout reports that source selection is needed; it never substitutes fictional content or guesses a passage. Waiting, recovery and replay retain the same request identity. Do not repeatedly create new requests to work around an unknown result. New filing, changed snapshot, new brief version and unchanged are provenance states, not proof that the business or investment thesis materially changed.

Ask, Create and automatic filing briefs share the original $20 ceiling, including previous charges and unresolved holds. The remaining allowance stays available until spent. When it cannot fund a new brief, Updates shows the budget state and continues to show filing notices and retained briefs.

## Save and return

Save a useful version. **Continue** opens the newest readable saved version, and a saved checkpoint resumes its section. After quit/reopen, saved research can remain readable offline subject to its original source access. New research does not rewrite an old save or its save timestamp. The return indicator distinguishes a newly available server version from one actually read; it is not background monitoring. On-device question history is held for the current connection and is not restored after relaunch. The private service retains request and result records for job recovery; closing the app does not delete those server records.

## Current examples and limits

- **GOOG:** the newer packet includes management’s quarterly Cloud revenue/cost explanation and distinguishes consolidated quarterly operating growth from the adverse investment-related other-income swing. Quarter and nine-month trends differ; do not combine them. The selected passages explain these reported Cloud drivers, but do not establish their future durability or explain every consolidated operating driver.
- **AAPL:** operations and expense excerpts support an investor follow-up about gross-profit dollars versus operating expenses. Older saved versions retain their original wording and limitations; they are not silently corrected by a new brief.
- **NVDA:** the current release and future outlook are separate periods. Preserve the range, extra-week and China data-center-compute qualifications.
- **TSM:** the selected operating table uses TWD thousands and multiple duration/percentage columns. It does not establish USD ADR results, net income, EPS or cash flow.
- **ANT:** selected operations distinguish operating loss from other expense and net loss. Accounting loss is not automatically cash burn; additional evidence is needed.

The watcher generates briefs for verified layouts and links other filings directly to the SEC. Broker import, licensed news and calls, cloud sync and push alerts are future integrations. The private market connector stays optional. [Research connectors](CORE-JOBS-AND-CONNECTORS.md)

If reload/check fails, retained rows and original clocks remain; retry explicitly. If disconnected, read saved research or reconnect for server versions. The system picker remains slow in the simulator. Prior real gestures verified saved reading/source return, but the latest question/create/return surfaces and final presentation still need a real touch walkthrough. A generic build or native HTTP test does not close that gap.
