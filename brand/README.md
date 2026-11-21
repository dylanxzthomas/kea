# Kea brand kit

Kea is a private investing research assistant for iPhone. The mark puts the kea’s swept crown and hooked bill above a vermilion underwing. A diagonal gap keeps the two shapes distinct at small sizes. The mark sits alongside the existing outlined Kea wordmark. **See what changed.** is the short line for brand materials.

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
| Carbon black | `#0A0A0A` | Base for standard icons and brand materials, bird and wordmark on light |
| Black | `#000000` | Dark iOS icon background |
| Warm white | `#F4F1EA` | Bird and wordmark on dark, light brand surfaces |
| Vermilion | `#F04A23` | Underwing on dark |
| Deep vermilion | `#B82F19` | Underwing on light |
| Ash | `#B3B0AA` | Secondary text on dark brand materials |

Use carbon black and warm white for the large shapes. Reserve vermilion for the underwing in the logo. The darker light-surface accent keeps the mark clear against white and warm white. The one-color exports suit uses where an accent would compete with the surrounding content.

Use the full lockup from 68 pt or CSS px wide and the isolated bird at smaller sizes. Preserve the artwork's aspect ratio and leave room around the bill and tail. Supply “Kea” as the accessible name if the logo is the only label. Use system sans for product text and Avenir Next for the exported presentation graphics. Financial signs, citations and interface feedback retain the app’s semantics and [reading palette](../docs/BRAND-AND-UX.md).

The supplied Kea reference set the direction for the two-piece silhouette. The hooked bill and warm underwing draw from the bird’s profile and plumage. Leica’s red badge on black and Teenage Engineering’s orange detail on neutral hardware informed how much color to use. The production paths are original drawings. [New Zealand Birds Online](https://www.nzbirdsonline.org.nz/species/kea), [Leica Q3](https://leica-camera.com/en-int/photography/cameras/q/q3-black), [Teenage Engineering EP–133](https://teenage.engineering/guides/ep-133/power-on).

Regenerate exports from the repository root on macOS with `xcrun swift scripts/render_brand.swift`. The Swift source contains the SVG paths, colors and layout. No font file, stock image or competitor mark is bundled.
