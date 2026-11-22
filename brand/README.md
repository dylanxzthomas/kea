# Kea brand kit

Kea is a private investing research assistant for iPhone. The swept bird has a hooked bill and a single feather cut. A custom lowercase k echoes that cut in the wordmark. The 16 px mark uses the same contour and a continuous tail.

![Kea identity, app icon, and typography](assets/kea-brand-preview.png)

## Production assets

| Surface | Files |
| --- | --- |
| Bird | [Ink](assets/kea-mark-ink.svg), [ice white](assets/kea-mark-ice.svg), [ultramarine](assets/kea-mark-ultramarine.svg), [16 px ink](assets/kea-mark-micro-black.svg), and [16 px ice white](assets/kea-mark-micro-ice.svg). The light and dark files have transparent PNG exports. |
| Wordmark | [On light](assets/kea-wordmark-on-light.svg), [on dark](assets/kea-wordmark-on-dark.svg), and [ultramarine](assets/kea-wordmark-ultramarine.svg), with transparent PNG exports for light and dark. |
| iPhone | [Standard](assets/kea-app-icon.svg) and [dark](assets/kea-app-icon-dark.svg) vector icons, [1024 px icon catalog](../App/Assets.xcassets/AppIcon.appiconset), [launch mark](../App/Assets.xcassets/KeaLaunchMark.imageset/LaunchMark.png), [launch layout](../App/LaunchScreen.storyboard), and the ultramarine field for [launch](../App/Assets.xcassets/KeaLaunchField.imageset/LaunchField.png) and [Welcome](../App/Assets.xcassets/KeaWelcomeField.imageset/WelcomeField.svg). |
| Web | [SVG favicon](../web/assets/favicon.svg), [32 px PNG](../web/assets/favicon.png), [16 px PNG](../web/assets/favicon-16.png), and [Apple touch icon](../web/assets/apple-touch-icon.png). |
| Social and presentation | [1200 × 630 social card](assets/kea-social.png), [editable card](assets/kea-social.svg), [ultramarine field](assets/kea-ultramarine-field.svg), and [approved iPhone concept](assets/kea-iphone-preview.png). |

## Color and type

| Color | Hex | Usage |
| --- | --- | --- |
| Ultramarine | `#121F9B` | Solid blue mark and wordmark |
| Ice cyan | `#24C5FA` | Edge light on the brand field |
| Blue shadow | `#040525` | Deep center of the brand field |
| Ice white | `#F1F8FF` | Mark and wordmark on dark |
| Ink | `#0B0C0F` | Mark and wordmark on light |

The cyan light sits at the edges of the ultramarine field. Use the field on Welcome, icon tiles, and the support hero. Light and dark reading surfaces use flat near-white and near-black with blue for source links and selection. Helvetica Neue display titles scale with their native text styles. Body and data text use the native system fonts, with light tabular figures where a number leads.

Use the full wordmark on navigation surfaces. Use the bird alone in the app icon, launch screen, and favicon. Supply “Kea” as the accessible name when the mark is the only label. Use **Kea** in text and metadata. Lowercase lettering is specific to the drawn wordmark.

Regenerate the standalone marks, icons, brand field, and native and web assets from the repository root with `xcrun swift scripts/render_brand.swift`. The brand board, social card, and iPhone concept are approved presentation artwork. The app, target, Xcode scheme, and repository use Kea. The existing bundle identifier carries device saves and connection settings into the update.

The lighting treatment follows the approved blue-to-ice reference. [Cosmos](https://www.cosmos.so/e/1576300471).
