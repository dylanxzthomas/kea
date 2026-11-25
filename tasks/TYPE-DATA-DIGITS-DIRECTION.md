# Typography direction: data text is Geist with aligned digits

Decided by the user on November 25, 2026. It applies to both lanes and supersedes the Geist Mono part of `tasks/CLAUDE-108-GEIST-TYPEFACE-RESULT.md`.

## Decision

The user doesn't want slashed zeros. Claude compared 30 open-license monospace faces glyph by glyph:
- Geist Mono, Martian Mono and Fragment Mono have a slashed zero. None of Geist Mono's alternates removes it.
- IBM Plex Mono and JetBrains Mono have a dotted zero.
- Azeret Mono, Chivo Mono and B612 Mono have a plain zero.

The user reviewed the options on real Kea screens ([comparison page](https://claude.ai/artifact/R1njpjKuP6qRaB7S3hFfNH), private to the user). They chose **Geist with aligned (tabular) digits** for all data text. They found Chivo Mono's spacing too loose.

## What changed in code

- **`Font.mono(_:weight:)`** in `App/DesignSystem.swift` now returns `Font.kea(style, weight:).monospacedDigit()`, which is Geist with tabular figures and a plain zero.
  - Every one of the roughly 115 existing `.mono(...)` call sites (tickers, kickers, figures, accession numbers, CIKs) changes with it; no call site was edited.
  - Weights follow Geist's mapping: Medium renders as SemiBold.
- **`KeaType.monoFace`** is removed, along with its assertions in `kea_type_check.swift`.

## House rules from now on

- **Figures, tickers, IDs and kickers:** keep using `.mono(...)`. It now means "data text": Geist with aligned digits. Don't add Geist Mono, SF Mono or `.system(design: .monospaced)` anywhere.
- **Body text** is `.kea(...)`; headings and large figures are `.display(...)`, with large figures in Light.
- **Kickers** keep their tracking and uppercase. Without a mono face they now read as Geist caps.

## For root (Codex)

- **`App/Fonts/GeistMono[wght].ttf` is no longer used.** It is still listed in `UIAppFonts` by `scripts/generate_project.py`, which root owns. Remove the file, its OFL text and the generator entry when convenient.
- **`docs/BRAND-AND-UX.md`** should change "mono labels in Geist Mono" to "data text in Geist with tabular figures".

## Verified

- **Checks:** iPhone source typecheck (zero errors or warnings) and `check_kea_type.py` passed.
- **Simulator:** the AAPL, NVDA and Anthropic statements were checked with the new data text. Other screens (Today, Updates, Portfolio, the screener) inherit it through `.mono(...)` but were not re-checked in the simulator.
