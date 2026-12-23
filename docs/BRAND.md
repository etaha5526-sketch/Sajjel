# Brand

The visual identity of the app: direction "the mark", chosen by the owner on 2026-12-23. The name is still temporary (CLAUDE.md §0); see [RENAME.md](RENAME.md) for what a new name changes.

## Logo
- The wordmark is the Arabic name. The shadda over the third letter is drawn as a check mark; alone, it is the symbol.
- Sources, as outlined SVG files: `docs/brand/`. The letters come from Alexandria (SIL Open Font License); no font is needed to use them.

| File | Use |
|---|---|
| `logo-color`, `logo-english-color` | On light backgrounds |
| `logo-on-dark`, `logo-english-on-dark` | On the brand green |
| `logo-black`, `logo-white` | One color: thermal receipts, stamps |
| `mark-green`, `mark-gold`, `mark-white` | The symbol alone |
| `app-icon`, `app-icon-admin`, `profile-picture` | Icons; the admin app has its colors swapped, so the two are told apart |

- Keep free space around the logo of at least the height of the mark. Smallest width: 24 mm in print, 80 px on a screen; below that, use the symbol.
- Never recolor, stretch or tilt it, and never put it on a background that hides the mark.

## Colors
Tokens: `app/lib/core/theme/app_colors.dart`.

| Token | Value | Use |
|---|---|---|
| `primary` | `#0B3D33` | Top bar, buttons, headings |
| `accent` | `#E3C27E` | On green only, and the floating button. Never text on a light background |
| (logo only) | `#A97B2A` | The mark on a light background; not for text (3.5:1) |
| `surface`, `white` | `#F3F6F3`, `#FFFFFF` | Screens, cards |
| `line`, `tint` | `#CFDAD4`, `#DCE9E3` | Card edges, selected items |
| `onSurface`, `neutral` | `#10201C`, `#4A5B56` | Text, secondary text |
| `success`, `warning`, `error`, `info` | `#1B7F4B`, `#8A5200`, `#B3261E`, `#1F5FA8` | States, always with a word or an icon |
| `chartFirst`, `chartSecond` | `#0E7F66`, `#C8811A` | The two series of a chart, checked together for color blindness |

`info` is blue on purpose: with a green brand, "already recorded" must not look like "recorded".

## Accents
Tokens: `app/lib/core/theme/app_accents.dart`. One color per kind of place, on its icon, so it is found again quickly. Never for a state, never without its label.

| Accent | Places |
|---|---|
| green | The center, attendance |
| gold | Money |
| blue | Studies, teachers |
| violet | Students, exams, people |
| coral | What needs a look |

## Movement
Tokens and widgets: `app/lib/core/widgets/motion.dart`. Things fade and rise into place once, figures count up, buttons give way a little, and loading shows the shape of what is coming. Nothing repeats after loading, nothing delays a tap, and everything stops when the phone asks for less motion.

## Font
IBM Plex Sans Arabic, bundled (ADR-0008).

## Copies outside the tokens
- Android: `app/android/app/src/{main,admin}/res/values/brand_colors.xml`, `mipmap-*/ic_launcher.png`, `main/res/drawable/ic_mark.xml`, `launch_mark.xml`.
- iOS: `AppIcon.appiconset`, `LaunchImage.imageset`, the background in `LaunchScreen.storyboard`. The admin icon is missing there until iOS flavors exist.
- In the app: `app/assets/brand/logo_ar.png`, `logo_en.png` with their 2x, 3x and 4x copies.
- Student card: `AppBranding.markSvg` is the gold mark, a copy of `docs/brand/mark-gold.svg`. The card (`cards_pdf.dart`) is green on top with a gold line; the English name in capitals stands beside the mark (chosen by the owner, 2026-12-23), so a rename changes new cards only; the QR stays black on white with its white margin.
