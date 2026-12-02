// SPDX-License-Identifier: MPL-2.0
const { chromium } = require('playwright'); const fs = require('fs'); const path = require('path');
(async () => {
  const dir = process.argv[2], out = process.argv[3];
  const assets = 'file://' + path.join(__dirname, 'node_modules/@excalidraw/excalidraw/dist/prod/');
  const html = path.join(__dirname, 'page.html');
  // nosemgrep: javascript.lang.security.audit.unknown-value-with-script-tag.unknown-value-with-script-tag -- value is a local path built from __dirname and JSON-encoded
  fs.writeFileSync(html, `<html><head><script>window.EXCALIDRAW_ASSET_PATH=${JSON.stringify(assets)};</script><script src="bundle.js"></script></head><body></body></html>`);
  const b = await chromium.launch({ args: ['--allow-file-access-from-files'] }); const p = await b.newPage();
  const blocked = [];
  await p.route('**/*', r => { const u = r.request().url(); if (u.startsWith('file://')) return r.continue(); blocked.push(u); return r.abort(); });
  p.on('console', m => { if (m.type() === 'error') console.error('page:', m.text().slice(0, 200)); });
  // nosemgrep: javascript.playwright.security.audit.playwright-goto-injection.playwright-goto-injection -- fixed local file written above, never user input
  await p.goto('file://' + html); await p.waitForFunction('window.kadbixReady === true');
  for (const f of fs.readdirSync(dir).filter(f => f.endsWith('.excalidraw'))) {
    const scene = JSON.parse(fs.readFileSync(path.join(dir, f), 'utf8'));
    const svg = await p.evaluate(s => window.kadbixExport(s), scene);
    fs.writeFileSync(path.join(out, f.replace('.excalidraw', '.svg')), svg);
    console.log(f, svg.length, 'marker:', svg.includes('svg-source:excalidraw'), 'excalifont:', /Excalifont/.test(svg), 'embedded:', /data:font|base64/.test(svg));
  }
  console.log('blocked remote requests:', blocked.length, blocked.slice(0, 3).join(' '));
  await b.close();
})().catch(e => { console.error(e); process.exit(1); });
