# Designs for features not yet built

Each design states why the feature is needed, the design itself, what it depends on, and how it will be tested. Nothing here is implemented unless the design says so.

| Design | Summary | Main blocker |
|---|---|---|
| **[Analyst v2](analyst-v2.md)** | A deeper, broader and more personal analyst. Sector playbooks, base rates, a case library and company memory make up the "training". About 12 tested strategies feed a house view that blends value with signals about change. Research agents with tools, a specialist challenger panel, and a valuation suite that includes a fix for loss-makers. Three coverage tiers up to about 3,000 companies. A personal layer within a stated regulatory boundary. Chat with tools and checked numbers. A point-in-time data platform and an evaluation ladder | Licensed prices and estimates; analyst budget; legal review for personalization |
| [Data for members and a hosted worker](member-data-and-hosted-worker.md) | Prices, financials, filings and brokerage for members through Supabase. A cloud research worker so analyses don't depend on the Mac | Price licence; hosting; SnapTrade commercial tier |
| [Push notifications](push-notifications.md) | APNs through a Supabase outbox and dispatcher, covering analysis ready, call changed, new filing and breached condition | Paid Apple Developer team |
| [Kea on the web](web-app.md) | A static web app on the same Supabase accounts and data: calls, memos, chat, requests, onboarding and invites in a browser, with a desktop three-pane layout and shared fixtures so iPhone and web read data the same way | A domain; framework decision |

Smaller planned items are tracked in their design docs' "Known issues" or "Not built" sections:
- [iOS app](../design/ios-app.md#known-issues)
- [Supabase](../design/supabase-and-launch-serving.md#known-issues-and-next-steps)
- [accounts](../design/accounts-analytics-growth.md#intended-versus-actual)
- [portfolio](../design/portfolio-and-brokerage.md#not-built)

**Order.** Analyst v2 Phase 0 and the member price licence share the same data purchase, so they should be decided together. Push notifications only need the Apple team, so they can proceed in parallel. The web app needs nothing from the others for its first four phases; its domain also unblocks invite links and the custom email sender.
