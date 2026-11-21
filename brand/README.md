# Kea brand kit

Kea is a private investing research assistant for iPhone. Its identity is built around the kea’s hooked bill, alert eye and flash of orange under the wing. The mark sits alongside a custom outlined wordmark. **See what changed.** is the short line for brand materials.

![Kea identity, app icon and palette](assets/kea-brand-preview.png)

## Production assets

| Surface | Files |
| --- | --- |
| Bird mark | [On light](assets/kea-mark-on-light.svg), [on dark](assets/kea-mark-on-dark.svg), [single-color ink](assets/kea-mark-ink.svg), [single-color ivory](assets/kea-mark-ivory.svg). Transparent 448 px PNGs are available for both color variants. |
| Wordmark and bird | [On light](assets/kea-wordmark-on-light.svg), [on dark](assets/kea-wordmark-on-dark.svg), [single-color ink](assets/kea-wordmark-ink.svg), [single-color ivory](assets/kea-wordmark-ivory.svg). Transparent PNGs are available for both color variants. |
| iPhone | [Vector master](assets/kea-app-icon.svg) and [1024 px default, dark and tinted variants](../App/Assets.xcassets/AppIcon.appiconset). iOS applies the Home Screen corner mask. |
| Web | [SVG favicon](../web/assets/favicon.svg), [32 px PNG favicon](../web/assets/favicon.png) and [180 px Apple touch icon](../web/assets/apple-touch-icon.png). |
| Social and documents | [1200 × 630 social card](assets/kea-social.png), [social SVG](assets/kea-social.svg) and [identity board](assets/kea-brand-preview.png). |

## Color and type

| Color | Hex | Usage |
| --- | --- | --- |
| Evergreen | `#0C2119` | Base for icons and brand materials, wordmark on light |
| Moss | `#BFD358` | Bird on dark |
| Underwing | `#FE8756` | Bird accent on dark |
| Ivory | `#F6F1E5` | Wordmark on dark, light brand surfaces |
| Deep moss | `#405624` | Bird on light |
| Deep ember | `#BA421D` | Bird accent on light |

Use the full lockup from 68 pt or CSS px wide and the isolated bird at smaller sizes. Preserve the artwork's aspect ratio and leave room around the bill and tail. Supply “Kea” as the accessible name if the logo is the only label. Use system sans for product text and Avenir Next for the exported presentation graphics. Financial signs, citations and interface feedback retain the app’s semantics and [reading palette](../docs/BRAND-AND-UX.md).

Robinhood’s use of a compact symbol informed the scale target. Firefox’s identity evolution informed how the same animal motif can carry across formats. The kea’s profile and coloring came from New Zealand’s species references. The production paths are original drawings. [Robinhood’s identity](https://robinhood.com/newsroom/a-new-visual-identity/), [Firefox’s identity evolution](https://blog.mozilla.org/opendesign/firefox-the-evolution-of-a-brand/), [New Zealand Birds Online](https://www.nzbirdsonline.org.nz/species/kea).

Regenerate exports from the repository root on macOS with `xcrun swift scripts/render_brand.swift`. The Swift source contains the SVG paths, colors and layout. No font file, stock image or competitor mark is bundled.
