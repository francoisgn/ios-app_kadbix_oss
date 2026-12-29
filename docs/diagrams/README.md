# Diagram sources

| Diagram | Source to edit | Follows |
|---|---|---|
| `functional`, `functional-dark` (README) | `gen.py` | `App/Kadbix/Library/VaultSession*.swift`, `App/Kadbix/Model/UnlockModel*.swift`, `Packages/KDBXKit/Sources/KDBXKit/Storage/VaultWriter.swift` |
| `architecture`, `architecture-dark` (README, [ARCHITECTURE.md](../ARCHITECTURE.md)) | `gen.py` | the folders of `App/` and `Packages/KDBXKit/Sources/KDBXKit/`, `Package.swift`, `.github/workflows/` |
| `flow-unlock-autofill`, `flow-save-sync` (ARCHITECTURE.md) | their `.json` | the target flows; [tooling/diagrams](../../tooling/diagrams/README.md) exports them |

Update a diagram in the same PR as the change it describes. Never edit a `.excalidraw` or `.svg` by hand: the next run
overwrites it.

`render.py` needs a folder that is not committed, with `excalidraw.bundle.js` (Excalidraw 0.18's `exportToSvg`, built
with esbuild) and `fonts/Excalifont/`. Build it from the root of the repository, with the versions and `overrides` of
[the exporter](../../tooling/diagrams/package.json):

```sh
tools="$HOME/.cache/kadbix-diagram-tools"
mkdir -p "$tools" && rm -rf "$tools/node_modules" "$tools/package-lock.json" &&
cp tooling/diagrams/package.json "$tools/" &&
(
  set -e
  cd "$tools"
  npm install --no-fund --no-audit
  printf '%s\n' 'export { exportToSvg } from "@excalidraw/excalidraw";' >entry.js
  npx esbuild entry.js --bundle --minify --format=iife --global-name=ExcalidrawLib \
    --define:process.env.NODE_ENV='"production"' --define:import.meta.env='{}' \
    --define:import.meta.url='"http://localhost/"' --loader:.css=empty \
    --outfile=excalidraw.bundle.js
  mkdir -p fonts && cp -R node_modules/@excalidraw/excalidraw/dist/prod/fonts/Excalifont fonts/
)
```

Then, from the root of the repository (`CHROME`: path of Chrome or Chromium, default the macOS one):

```sh
names="functional functional-dark architecture architecture-dark"
python3 docs/diagrams/gen.py
EXCALIDRAW_TOOLS=$HOME/.cache/kadbix-diagram-tools python3 docs/diagrams/render.py docs/diagrams $names
for n in $names; do python3 .harness/scripts/diagrams-render.py --stamp $n; done   # CI checks this stamp
python3 .harness/scripts/diagrams-render.py --check
rm docs/diagrams/*.png   # previews: look at them, do not commit them
```
