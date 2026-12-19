# StayPlay — brand icons

Glyph: a padlock with a play triangle cut into its body, meaning "locked play". It still reads as a lock at 16 px.
Shape: macOS Big Sur+ grid, with an 824×824 continuous-corner squircle (superellipse corners, n≈4.2) centred on a 1024 canvas and a soft drop shadow.

## Files
| Path | Purpose |
|---|---|
| `source/app-icon.svg` | Master app icon (1024 grid, with SVG drop-shadow filters) |
| `source/menubar.svg` | Menu bar template glyph, 18×18 pt, black on transparent |
| `source/generate_icons.py`, `source/generate_og.py` | Generators. Need `pip install cairosvg pillow numpy` |
| `icon_16x16.png` … `icon_512x512@2x.png` | macOS AppIcon set, 10 PNGs (16–1024 px) |
| `StayPlay.icns` | macOS icon bundle |
| `menubar.png` / `menubar@2x.png` | 18 / 36 px template image, pure black + alpha |
| `web/favicon.svg` | Vector favicon. Adds a light ring in dark mode (`prefers-color-scheme`) |
| `web/favicon.ico` | 16 / 32 / 48 |
| `web/apple-touch-icon.png` | 180, full-bleed, opaque |
| `web/icon-192.png`, `web/icon-512.png` | PWA icons, with squircle and transparent margin |
| `web/maskable-512.png` | PWA maskable icon, full-bleed, glyph inside the 80% safe zone |
| `web/og-image.png` | 1200×630 social card |
| `palette.json` | Brand tokens, machine-readable |

Copies:
- `app/Resources/Assets.xcassets/AppIcon.appiconset/` (with Contents.json, mac idiom)
- `app/Resources/Assets.xcassets/MenuBarIcon.imageset/` (`template-rendering-intent: template`)
- `landing/assets/` (web files plus `app-icon.svg` and `app-icon-512.png`), and `landing/site.webmanifest`

## Palette
| Token | Hex | Use |
|---|---|---|
| ink | `#0B0A1A` | Page background, theme_color |
| surface | `#15122B` | Cards |
| surface2 | `#1E1A3A` | Raised cards, borders |
| indigo | `#2E1A86` | Gradient stop 0% |
| violet | `#6D3BF5` | Gradient stop 42%, primary accent |
| lavender | `#B9A6FF` | Highlights, outlines, links |
| pink | `#F0508F` | Gradient stop 74% |
| coral | `#FF8A65` | Gradient stop 100%, warm accent ("Always.") |
| textPrimary | `#FFFFFF` | |
| textSecondary | `#C9C3E6` | |
| glyphTint | `#F1EAFF` | Bottom of the lock's white gradient |

Brand gradient: `linear-gradient(135deg, #2E1A86 0%, #6D3BF5 42%, #F0508F 74%, #FF8A65 100%)`

Fonts: Inter Display Bold for headlines, Inter 400–600 for body text. System fallback: `-apple-system, BlinkMacSystemFont, "SF Pro Display", system-ui, sans-serif`.

## HTML head snippet
```html
<link rel="icon" href="assets/favicon.svg" type="image/svg+xml">
<link rel="icon" href="assets/favicon.ico" sizes="32x32">
<link rel="apple-touch-icon" href="assets/apple-touch-icon.png">
<link rel="manifest" href="site.webmanifest">
<meta name="theme-color" content="#0B0A1A">
<meta property="og:image" content="assets/og-image.png">
<meta property="og:image:width" content="1200"><meta property="og:image:height" content="630">
<meta name="twitter:card" content="summary_large_image">
```
