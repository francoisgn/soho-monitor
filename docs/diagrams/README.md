# Diagram sources

| Diagram | Shows | Follows |
|---|---|---|
| `functional*.svg` | From your configuration to the cards, with the checks on the way | `AppModel.swift`, `SohoMonitorApp.swift`, `PanelStack.swift`, `PanelDemand.swift`, `Disk/ScanSchedule.swift` |
| `architecture*.svg` | What the app is made of and what it talks to | `Package.swift`, the folders of `Sources/`, `Helpers/`, `Tests/`, `scripts/bundle-app.sh`, `.github/workflows/` |
| `claude-usage.svg` | Data flow of the Claude card | `Helpers/claude-usage/usage.mjs`, `Claude/ClaudeUsageProvider.swift`, [ADR 0001](../adr/0001-claude-usage-source.md) |

Update a diagram in the same pull request as the change it describes. Generic labels only: no hostname, IP address,
serial number or account.

## `functional` and `architecture` (light and dark)

`gen.py` holds the layout as code and writes the four `.excalidraw` scenes; `render.py` exports them to
self-contained SVG files (Excalifont embedded). Edit `gen.py`, never the generated files. The scenes also open on
excalidraw.com for a quick look.

`render.py` needs Chrome (`$CHROME`, default: the macOS location) and a tools folder that is not committed
(`$EXCALIDRAW_TOOLS`). Build it once, outside the repository (Node.js and npm required):

```sh
tools=$HOME/.cache/soho-monitor/diagram-tools && mkdir -p "$tools" && cd "$tools"
npm init -y >/dev/null
npm install --no-fund --no-audit --save-exact \
  @excalidraw/excalidraw@0.18.0 react@18.3.1 react-dom@18.3.1 esbuild@0.25.12
printf '%s\n' 'export { exportToSvg } from "@excalidraw/excalidraw";' >entry.js
npx esbuild entry.js --bundle --minify --format=iife --global-name=ExcalidrawLib \
  --define:process.env.NODE_ENV='"production"' --define:import.meta.env='{}' \
  --define:import.meta.url='"http://localhost/"' --loader:.css=empty \
  --outfile=excalidraw.bundle.js
mkdir -p fonts && cp -R node_modules/@excalidraw/excalidraw/dist/prod/fonts/Excalifont fonts/
```

Then, from the root of the repository:

```sh
python3 docs/diagrams/gen.py
EXCALIDRAW_TOOLS=$HOME/.cache/soho-monitor/diagram-tools python3 docs/diagrams/render.py docs/diagrams \
  functional functional-dark architecture architecture-dark
rm docs/diagrams/*.png   # 2x previews: look at them, do not commit them
```

## `claude-usage`

Edited by hand on excalidraw.com, then exported with the repository's script. Always name the scene: without an
argument the script exports every scene on a white background, which breaks the dark variants.

```sh
scripts/export-diagrams.sh docs/diagrams/claude-usage.excalidraw
```
