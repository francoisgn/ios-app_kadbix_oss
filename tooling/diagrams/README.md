# Diagram export (Excalidraw, offline)

Turns each `docs/diagrams/<name>.excalidraw` scene into the SVG Excalidraw itself exports: sketch style, Excalifont
subset embedded, `svg-source:excalidraw` marker. Runs locally from the npm packages; the page loads only local
files (every non-`file://` request is aborted and counted).

```bash
cd tooling/diagrams
rm -rf node_modules package-lock.json && npm install
npm run build                    # bundles Excalidraw's exportToSvg (bundle.js, git-ignored)
npm run export                   # needs Playwright + Chromium (preinstalled in cloud sessions)
cd ../..
git restore docs/diagrams/functional*.svg docs/diagrams/architecture*.svg   # not made here
for n in flow-unlock-autofill flow-save-sync; do python3 .harness/scripts/diagrams-render.py --stamp $n; done
python3 .harness/scripts/diagrams-render.py --check
```

Install once, and again after `package.json` changes. The export rewrites every scene of the folder: `functional` and `architecture` have their own generator
([docs/diagrams/README.md](../../docs/diagrams/README.md)), so restore their SVGs.

`overrides` in `package.json` forces the patched releases of transitive dependencies (#342). After a version change
there, check `npm audit` and that the SVGs do not change. The recipe in
[docs/diagrams/README.md](../../docs/diagrams/README.md) copies this `package.json`.

Edit a flow diagram: change its `.json` source, run `python3 .harness/scripts/diagrams-render.py --engine builtin <name>`
to regenerate the scene, then export and stamp as above.
