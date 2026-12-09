// Screenshot every state × viewport size, run automatic checks, build a contact sheet.
// Called from verify-ui.sh. Reads env: BASE_URL, STATES, VIEWPORTS, FAIL_ON, EVIDENCE_DIR.
// Playwright is loaded from the project's node_modules (cwd), not from the directory of this file.
import { createRequire } from 'node:module';
import fs from 'node:fs';
import path from 'node:path';
import { pathToFileURL } from 'node:url';

const req = createRequire(path.join(process.cwd(), 'noop.js'));
let pw;
for (const name of ['playwright', '@playwright/test']) {
  try { pw = req(name); break; } catch { /* try the next name */ }
}
if (!pw) { console.log('FAIL project has no Playwright (npm i -D playwright)'); process.exit(1); }

const base = (process.env.BASE_URL || '').replace(/\/$/, '');
const out = process.env.EVIDENCE_DIR || 'evidence';
const failOn = new Set((process.env.FAIL_ON || 'console,load,hscroll').split(','));
const pairs = (s) => (s || '').trim().split(/\s+/).filter(Boolean).map((x) => x.split('='));
const states = pairs(process.env.STATES);
const viewports = pairs(process.env.VIEWPORTS).map(([n, wh]) => { const [w, h] = wh.split('x').map(Number); return { n, w, h }; });
fs.mkdirSync(out, { recursive: true });

let fail = false;
const report = (kind, msg) => {
  const isFail = failOn.has(kind);
  if (isFail) fail = true;
  console.log(`${isFail ? 'FAIL' : 'WARN'} ${msg}`);
};

const browser = await pw.chromium.launch();
const shots = [];
for (const vp of viewports) {
  const touch = vp.w < 768;
  for (const [st, p] of states) {
    const tag = `${st}@${vp.n}`;
    const ctx = await browser.newContext({ viewport: { width: vp.w, height: vp.h }, deviceScaleFactor: 1, hasTouch: touch });
    const page = await ctx.newPage();
    const errors = [];
    page.on('console', (m) => { if (m.type() === 'error') errors.push(m.text()); });
    page.on('pageerror', (e) => errors.push(e.message));
    const resp = await page.goto(base + p, { waitUntil: 'networkidle', timeout: 20000 }).catch((e) => ({ err: e.message }));
    if (!resp || resp.err || (resp.ok && !resp.ok())) {
      report('load', `${tag} could not load ${p}: ${resp?.err || resp?.status?.() || 'no response'}`);
      await ctx.close();
      continue;
    }
    await page.waitForTimeout(300);
    const file = path.join(out, `${st}--${vp.n}.png`);
    await page.screenshot({ path: file, fullPage: true });
    shots.push({ st, vp: vp.n, file });

    const m = await page.evaluate((isTouch) => {
      const desc = (el) => {
        const t = (el.textContent || '').trim().replace(/\s+/g, ' ').slice(0, 30);
        return `${el.tagName.toLowerCase()}${el.id ? '#' + el.id : ''}${t ? ` "${t}"` : ''}`;
      };
      const visible = (el) => { const r = el.getBoundingClientRect(); const cs = getComputedStyle(el); return r.width > 0 && r.height > 0 && cs.visibility !== 'hidden' && cs.display !== 'none'; };
      const hscroll = document.documentElement.scrollWidth > window.innerWidth + 1;
      const clipped = [];
      for (const el of document.querySelectorAll('body *')) {
        if (!visible(el) || !(el.textContent || '').trim()) continue;
        const cs = getComputedStyle(el);
        const hidesX = ['hidden', 'clip'].includes(cs.overflowX);
        const hidesY = ['hidden', 'clip'].includes(cs.overflowY);
        if ((hidesX && el.scrollWidth > el.clientWidth + 1) || (hidesY && el.scrollHeight > el.clientHeight + 1)) clipped.push(desc(el));
      }
      const small = [];
      if (isTouch) {
        for (const el of document.querySelectorAll('a,button,input,select,textarea,[role=button],[onclick]')) {
          if (!visible(el)) continue;
          const r = el.getBoundingClientRect();
          if (r.width < 44 || r.height < 44) small.push(`${desc(el)} ${Math.round(r.width)}x${Math.round(r.height)}`);
        }
      }
      return { hscroll, clipped, small };
    }, touch);

    let ok = true;
    if (errors.length) { ok = false; report('console', `${tag} ${errors.length} console error(s), first: ${errors[0].slice(0, 120)}`); }
    if (m.hscroll) { ok = false; report('hscroll', `${tag} page scrolls horizontally (content wider than the viewport)`); }
    if (m.clipped.length) { ok = false; report('clip', `${tag} ${m.clipped.length} clipped text spot(s): ${m.clipped.slice(0, 3).join('; ')}`); }
    if (m.small.length) { ok = false; report('tap', `${tag} ${m.small.length} tap target(s) < 44px: ${m.small.slice(0, 3).join('; ')}`); }
    if (ok) console.log(`PASS ${tag}`);
    await ctx.close();
  }
}

// Contact sheet: one row per state, one column per viewport size, scaled-down images.
if (shots.length) {
  const rows = states.map(([st]) => {
    const cells = viewports.map((vp) => {
      const s = shots.find((x) => x.st === st && x.vp === vp.n);
      return `<td>${s ? `<img src="${pathToFileURL(path.resolve(s.file)).href}">` : '<i>none</i>'}</td>`;
    }).join('');
    return `<tr><th>${st}</th>${cells}</tr>`;
  }).join('');
  const head = viewports.map((vp) => `<th>${vp.n} ${vp.w}×${vp.h}</th>`).join('');
  const html = `<!doctype html><meta charset="utf-8"><style>
    body{margin:12px;font:13px -apple-system,system-ui,sans-serif;background:#eee}
    table{border-collapse:separate;border-spacing:10px}th{text-align:left;vertical-align:top}
    td{vertical-align:top;background:#fff;padding:4px}img{max-height:420px;max-width:520px;display:block}
  </style><table><tr><th></th>${head}</tr>${rows}</table>`;
  const htmlFile = path.join(out, 'contact.html');
  fs.writeFileSync(htmlFile, html);
  const ctx = await browser.newContext({ viewport: { width: 1200, height: 800 }, deviceScaleFactor: 1 });
  const page = await ctx.newPage();
  await page.goto(pathToFileURL(path.resolve(htmlFile)).href);
  await page.waitForLoadState('load');
  await page.screenshot({ path: path.join(out, 'contact.png'), fullPage: true });
  await ctx.close();
  console.log(`INFO ${shots.length} images, contact sheet: ${path.join(out, 'contact.png')}`);
}
await browser.close();
process.exit(fail ? 1 : 0);
