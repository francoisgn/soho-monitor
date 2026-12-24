# Header and social preview

Sources of the two repository images:

| Source | Image | Size | Used |
|---|---|---|---|
| `banner.svg` | `docs/assets/banner.png` | 2560 × 720 (1280 × 360 at 2x), transparent corners | README banner |
| `social-preview.html` | `docs/assets/social-preview.png` | 1280 × 640, under 1 MB | GitHub social preview |

Both are hand-written and share one motif: the app icon (the three gauges of `Resources/AppIcon.icon`), the five
cards of the desktop panel (CPU, memory, disk, Claude, NAS) and the palette (the icon's night blue → indigo
gradient, Apple system colours). The banner lays the cards out in two rows; the social preview stacks them as the
panel does. The cards are drawings, not screenshots: their figures and names are invented (the real cards are in
`docs/images/`). The block between `motif:begin` and `motif:end` must stay identical in both files: change it in
both, the render script refuses to run otherwise.

Fonts, in `fonts/`, loaded by relative URL (no network at render time, no font to install): Inter for text and
Nunito for the rounded figures, latin subsets of the variable fonts as packaged by Fontsource, both under the SIL
Open Font License 1.1 (`fonts/Inter-OFL.txt`, `fonts/Nunito-OFL.txt`). The app itself uses the system fonts; they
are not redistributed here.

## Render

Headless Chrome, then [pngquant](https://pngquant.org) (`brew install pngquant`; the committed PNGs were made with
pngquant 3.0.3, 256 colours, `--quality 80-98 --speed 1`), from the repository root:

```sh
docs/assets/src/render-visuals.sh        # CHROME=/path/to/chrome and PNGQUANT=/path/to/pngquant to override
```

Look at both PNGs afterwards, and at the social preview shrunk to 400 × 200: the name, the line under it and the
chips must stay readable. No count, version or feature list in the images: they stay in every link already shared.

Then upload `docs/assets/social-preview.png` in the repository's Settings › General › Social preview (GitHub has no
API for it).
