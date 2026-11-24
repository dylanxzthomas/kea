# Issuer headlines

Kea’s private stock reader fetches feeds offered for subscription by the publishers. Apple Newsroom Australia provides regional issuer announcements and records an update time for its Atom entries. NVIDIA Newsroom, AMD Investor Relations and Broadcom Investor Relations provide press releases with publication dates. Each item opens the publisher’s article. [Apple’s RSS listing](https://www.apple.com/au/rss/) · [NVIDIA’s RSS listing](https://nvidianews.nvidia.com/rss) · [AMD investor releases](https://ir.amd.com/news-events/press-releases) · [Broadcom’s RSS listing](https://investors.broadcom.com/rss-feeds)

| Symbol | Feed | Article destinations |
| --- | --- | --- |
| AAPL | [Apple Newsroom Australia](https://www.apple.com/au/newsroom/rss-feed.rss) | Australian Newsroom article under its published year and month |
| NVDA | [NVIDIA Press Releases](https://nvidianews.nvidia.com/cats/press_release.xml) | NVIDIA Newsroom news article |
| AMD | [AMD Investor Relations](https://ir.amd.com/news-events/press-releases/rss) | Investor relations press release with its numeric article ID |
| AVGO | [Broadcom Investor Relations](https://investors.broadcom.com/rss/news-releases.xml) | Broadcom investor release under its official release directory |
| GOOG and GOOGL | [News from Google](https://blog.google/rss/) | Original Google product, technology and company announcements. Both listings share one publisher receipt bound to Alphabet's issuer identity. [About News from Google](https://blog.google/about/) |
| MSFT | [Microsoft Source RSS](https://news.microsoft.com/source/feed/) | Dated company announcements from Microsoft Source, Microsoft’s corporate blogs, the Windows blogs, and Microsoft Security. |
| META | [Meta Newsroom RSS](https://about.fb.com/news/feed/) | Articles under Meta’s Newsroom by year and month. |

Anthropic and TSMC have direct Company Overview links to their official announcements. These routes open the issuer’s site and work without a private connection. Filing events for both companies use the SEC monitoring workflow. [Anthropic investor news](https://investor.anthropic.com/news-and-events/news/default.aspx) · [TSMC Press Center](https://pr.tsmc.com/english/latest-news)

## Private service interface

The authenticated `/owner/v1/issuer-news?symbols=AAPL,AMD,AVGO,GOOG,META,MSFT,NVDA` route reads the requested publisher subset. The app validates the requested symbols, publisher identities, article links, and timestamp kinds before it shows the results. It requests Alphabet's publisher feed once using GOOG and allows either verified listing to match it on-device. Company Overview reads only that issuer's feed and shows its most recent two headlines from the past 30 days. News & alerts combines the publisher feeds with the separate filing monitor. A publisher outage leaves SEC disclosures and the other publishers visible. When an older service rejects the request, the reader retries the requested sources from earlier versions and marks unsupported sources as unavailable.

Use one shared instance of the provider for the service lifetime. Calling `IssuerNewsProvider.headlines(["AAPL", "NVDA"])` reads the specified publishers. Each result has schema version `issuer-news-v1`, a `sources` array and an `items` array. Each source has `symbol`, `publisher`, `feed_url`, `status` and `retrieved_at`. Each item has `symbol`, `publisher`, `title`, `url`, `timestamp` and `timestamp_kind`. Dates use UTC. Render “Updated” for `updated` and “Published” for `published`.

Each source can return up to 12 unique headlines, newest first. An available source can return an empty feed. A failed refresh returns the earlier successful result marked `stale` while it is at most 24 hours old. An `unavailable` source returns zero articles and preserves its previous retrieval timestamp if one exists. The other publishers can still return headlines.

## Acquisition

The reader requests the fixed feeds on demand. Two simultaneous readers share any pending fetch for the same publisher. Each successful fetch is reused for 15 minutes. After a failure the provider waits at least one minute before another attempt. The client wait is bounded to eight seconds across the requested publishers. The parser accepts at most 1 MB and 200 entries per feed. It discards article bodies, summaries and images and keeps attributed headline metadata only in process memory. It does not fetch linked pages or send feed content to a model.

These are company announcements with each publisher’s selection and timing. They do not establish independent news coverage. A public application or new content uses would require their own rights review. The private feed reader uses no third-party aggregate, licensed article text, or authenticated publisher accounts.
