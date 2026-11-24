# CLAUDE-97 result: the five core companies, explained the same way

Actual Claude Opus 5.5, November 23, 2026, included allowance only. Branch `claude/kea-core-company-business-model-97`, from `4640656`.

Not changed or used: call sites, shared styles, Revenue breakdown, financial content, paid models, providers, account activity or installation.

## Changes (`App/CompanyAbout.swift`)

- **Profile fields:** `CompanyAboutProfile` gains `whoPays` (customer types only) and an optional dated `currentFocus` (`Focus`: text, report, direct URL, and filed date or period end). Both default to empty or nil, so the other profiles are unchanged.
- **Shared order:** `storyOrder` is What it does, How it makes money, Who pays, Brief history, Current focus, then the listing and filing links.
- **About section:**
  - **Who pays:** shown after How it makes money.
  - **Current focus:** shown after Brief history, with its date line ("From the … annual report, filed …" or "fiscal year ended …") and a direct link to that report inline.
  - **Revenue breakdown:** the button stays in How it makes money, one tap away.
- **Content for the core companies,** in a few short lines each:
  - **NVIDIA:**
    - data center platforms that combine GPUs, CPUs, networking and software, as distinct from gaming and professional graphics;
    - buyers: cloud, consumer internet and enterprise data centers, and computer makers and distributors;
    - external wafer fabrication (existing operations fact);
    - focus: accelerated computing and AI infrastructure, from the FY2026 10-K filed Feb 25, 2026.
  - **Apple:**
    - device sales distinct from services over a device's life;
    - buyers: consumers, businesses, schools and governments, through its own stores and through carriers, retailers and resellers;
    - no current focus line.
  - **Alphabet (GOOG and GOOGL):**
    - advertising paid mostly by clicks or views; subscriptions, platforms and devices; Google Cloud billed largely by usage, plus Workspace;
    - buyers: advertisers, consumers, and businesses and developers;
    - focus: AI across Search, Cloud and infrastructure, from the FY2025 10-K filed Feb 5, 2026;
    - both classes have the identical story, and each keeps its own voting-rights listing fact.
  - **TSMC:**
    - a dedicated foundry: customers contract for wafer manufacturing on its process technologies, with advanced packaging and testing;
    - buyers: fabless design companies, and integrated device and system companies;
    - focus: leading-edge processes and advanced packaging for high-performance computing, from the FY2025 annual report, fiscal year ended Dec 31, 2025.
  - **Anthropic:**
    - direct subscriptions and metered API usage, distinct from delivery and billing through cloud partners;
    - buyers: Claude subscribers, and developers and businesses using the API;
    - no current focus line.

## Sourcing (please verify against the originals)

- **Not opened in this session:** I didn't open the filings. The new lines restate customer types and revenue mechanics that these issuers' cited annual reports and prospectus describe, plus what Kea had already captured. Each core company's About section links that exact SEC document.
- **Current focus:** included only for NVIDIA, Alphabet and TSMC. It's dated by the cited report's filing date (taken from the verified filing identities already in Kea) or by its fiscal year end.
- **Omitted for Apple and Anthropic:** I couldn't confirm a clear, dated focus statement for either, so their About sections route to the original filing and prospectus instead.
- **No invented claims:** no customer concentration, counts, percentages, subscriber numbers, analyst opinions or business changes were added.
- **Root to check:** each new line against the linked 10-K, 20-F and prospectus text before release.

## What ran

- **`python3 tests/native/check_company_about.py`: passed.** The existing rules still hold. The new core-company rules:
  - the story order;
  - one to three Who pays lines and at most three How it makes money lines;
  - no figures, years, counts or percentages, at most 140 characters per line;
  - focus links its own cited SEC report, with a real date;
  - the exact NVIDIA and TSMC date wording;
  - no focus for Apple and Anthropic;
  - identical GOOG and GOOGL stories with different listings;
  - the required distinctions for each company.
- **iPhone source typecheck:** `xcrun --sdk iphoneos swiftc -typecheck -swift-version 5 -target arm64-apple-ios17.0 App/*.swift` passed, with zero errors or warnings.
- **Not run:**
  - **Long combined suites:** not run.
  - **Simulator:** not run. A narrow-iPhone readability check of the About section is left to root.
