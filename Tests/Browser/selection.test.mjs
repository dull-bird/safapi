import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { JSDOM } from 'jsdom';

const source = readFileSync(new URL('../../Resources/safari-page.js', import.meta.url), 'utf8');

function fixture(url = 'https://example.org/guide') {
  const dom = new JSDOM(
    `<!doctype html><title>Aero Guide</title><body><main>
      <p id="p1">Airfoil lift comes from turning airflow downward and pressure difference.</p>
      <form><p id="secret">Secret form paragraph</p><textarea id="ta">Private draft</textarea></form>
    </main></body>`,
    { url, runScripts: 'outside-only' }
  );
  const w = dom.window;
  Object.defineProperty(w.HTMLElement.prototype, 'innerText', { get() { return this.textContent; }, configurable: true });
  w.HTMLElement.prototype.getClientRects = function () { return [{ top: 80, left: 30, right: 330, bottom: 102, width: 300, height: 22 }]; };
  w.HTMLElement.prototype.getBoundingClientRect = function () { return { top: 80, left: 30, right: 330, bottom: 102, width: 300, height: 22 }; };
  w.Range.prototype.getBoundingClientRect = function () { return { top: 80, left: 30, right: 260, bottom: 100, width: 230, height: 20 }; };
  const run = (request) => JSON.parse(w.eval(`(${source})(${JSON.stringify(request)})`));
  return { dom, w, run };
}

test('selection assist captures visible non-form selection via pill or live take without mutating page DOM or bumping revision', async () => {
  const { dom, w, run } = fixture();
  const prep = run({ operation: 'prepare_reading' });
  const beforeHTML = w.document.querySelector('main').innerHTML;

  const textNode = w.document.getElementById('p1').firstChild;
  const range = w.document.createRange();
  range.setStart(textNode, 0);
  range.setEnd(textNode, 39);
  const sel = w.getSelection();
  sel.removeAllRanges();
  sel.addRange(range);

  // Live capture works directly
  const live = run({ operation: 'selection_take', includeLive: true });
  assert.equal(live.found, true);
  assert.equal(live.source, 'live');
  assert.equal(live.text, 'Airfoil lift comes from turning airflow');
  assert.equal(live.title, 'Aero Guide');

  // Floating pill updates, clicks cleanly, and selection_take consumes once
  w.__safariPiPageV1.selectionAssist.update();
  const overlay = w.document.querySelector('[data-safapi-overlay="selection"]');
  assert.ok(overlay);
  assert.equal(overlay.parentElement, w.document.documentElement);
  const btn = overlay.shadowRoot.querySelector('.btn');
  assert.ok(btn.classList.contains('show'));
  btn.click();

  const claimed = run({ operation: 'selection_take', includeLive: false });
  assert.equal(claimed.found, true);
  assert.equal(claimed.source, 'pill');
  assert.equal(claimed.text, 'Airfoil lift comes from turning airflow');
  // Consumed atomically: second read returns found: false
  assert.equal(run({ operation: 'selection_take', includeLive: false }).found, false);

  assert.equal(w.document.querySelector('main').innerHTML, beforeHTML);
  await Promise.resolve();
  assert.equal(run({ operation: 'reading_status' }).revision, prep.revision);
  run({ operation: 'reading_cancel' });
  assert.equal(w.document.querySelector('[data-safapi-overlay="selection"]'), null);
  dom.window.close();
});

test('selection assist ignores form fields and discards stale pending selection after navigation', () => {
  const { dom, w, run } = fixture();
  run({ operation: 'prepare_reading' });

  // Selecting inside <form> is ignored by both pill and live capture
  const secretNode = w.document.getElementById('secret').firstChild;
  const formRange = w.document.createRange();
  formRange.selectNodeContents(secretNode);
  const sel = w.getSelection();
  sel.removeAllRanges();
  sel.addRange(formRange);
  w.__safariPiPageV1.selectionAssist.update();
  assert.equal(w.document.querySelector('[data-safapi-overlay="selection"]').shadowRoot.querySelector('.btn').classList.contains('show'), false);
  assert.equal(run({ operation: 'selection_take', includeLive: true }).found, false);

  // Pending selection is rejected after SPA navigation
  const okNode = w.document.getElementById('p1').firstChild;
  const okRange = w.document.createRange();
  okRange.setStart(okNode, 0);
  okRange.setEnd(okNode, 12);
  sel.removeAllRanges();
  sel.addRange(okRange);
  w.__safariPiPageV1.selectionAssist.update();
  w.document.querySelector('[data-safapi-overlay="selection"]').shadowRoot.querySelector('.btn').click();
  w.history.pushState({}, '', '/other-page');
  assert.equal(run({ operation: 'selection_take', includeLive: false }).found, false);

  run({ operation: 'selection_clear' });
  assert.equal(w.document.querySelector('[data-safapi-overlay="selection"]'), null);
  dom.window.close();
});

test('selection assist uses document coordinates, defers while pointer is down, stays outside multi-line rects, and survives document scroll', async () => {
  const { dom, w, run } = fixture();
  run({ operation: 'prepare_reading' });

  const lineRects = [
    { top: 120, left: 100, right: 420, bottom: 142, width: 320, height: 22 },
    { top: 146, left: 100, right: 360, bottom: 168, width: 260, height: 22 },
  ];
  w.Range.prototype.getClientRects = function () { return lineRects; };
  w.Range.prototype.getBoundingClientRect = function () {
    return { top: 120, left: 100, right: 420, bottom: 168, width: 320, height: 48 };
  };
  Object.defineProperty(w, 'scrollX', { value: 0, configurable: true });
  Object.defineProperty(w, 'scrollY', { value: 240, configurable: true });

  const textNode = w.document.getElementById('p1').firstChild;
  const range = w.document.createRange();
  range.setStart(textNode, 0);
  range.setEnd(textNode, 30);
  const sel = w.getSelection();
  sel.removeAllRanges();
  sel.addRange(range);

  const overlay = w.document.querySelector('[data-safapi-overlay="selection"]');
  const btn = overlay.shadowRoot.querySelector('.btn');
  assert.equal(overlay.style.position, 'absolute');

  // Pointer drag defers pill until mouseup
  w.document.dispatchEvent(new w.MouseEvent('mousedown', { bubbles: true }));
  w.document.dispatchEvent(new w.Event('selectionchange', { bubbles: true }));
  await new Promise(r => setTimeout(r, 60));
  assert.equal(btn.classList.contains('show'), false);

  w.document.dispatchEvent(new w.MouseEvent('mouseup', { bubbles: true }));
  await new Promise(r => setTimeout(r, 40));
  assert.equal(btn.classList.contains('show'), true);

  // Pill position is in document coordinates (client + scrollY=240) and does not intersect line rects
  const docLeft = parseInt(btn.style.left, 10);
  const docTop = parseInt(btn.style.top, 10);
  const clientLeft = docLeft;
  const clientTop = docTop - 240;
  const btnW = 108, btnH = 28;
  for (const r of lineRects) {
    const intersects = clientLeft < r.right && clientLeft + btnW > r.left && clientTop < r.bottom && clientTop + btnH > r.top;
    assert.equal(intersects, false, 'pill must not overlap selection line rect');
  }

  // Document scroll does NOT hide the pill
  w.dispatchEvent(new w.Event('scroll'));
  assert.equal(btn.classList.contains('show'), true);

  run({ operation: 'selection_clear' });
  dom.window.close();
});

test('selection assist supports two-phase peek/ack, ask and translate actions, SPA rebind, and isolated translation bubble', async () => {
  const { dom, w, run } = fixture('https://example.org/docs/start');
  const prep = run({ operation: 'prepare_reading', lang: 'en' });

  const textNode = w.document.getElementById('p1').firstChild;
  const range = w.document.createRange();
  range.setStart(textNode, 0);
  range.setEnd(textNode, 39);
  const sel = w.getSelection();
  sel.removeAllRanges();
  sel.addRange(range);
  w.__safariPiPageV1.selectionAssist.update();

  const overlay = w.document.querySelector('[data-safapi-overlay="selection"]');
  const askBtn = overlay.shadowRoot.querySelector('.seg-ask');
  const txBtn = overlay.shadowRoot.querySelector('.seg-tx');
  assert.ok(askBtn);
  assert.ok(txBtn);

  // Ask button sets action='ask' and peek preserves until selection_ack
  askBtn.click();
  const peeked = run({ operation: 'selection_take', includeLive: false, peek: true, ensureAssist: true, lang: 'zh' });
  assert.equal(peeked.found, true);
  assert.equal(peeked.action, 'ask');
  const peekedAgain = run({ operation: 'selection_take', includeLive: false, peek: true });
  assert.equal(peekedAgain.found, true);
  assert.equal(peekedAgain.id, peeked.id);
  const ack = run({ operation: 'selection_ack', id: peeked.id });
  assert.equal(ack.acked, true);
  assert.equal(run({ operation: 'selection_take', includeLive: false, peek: true }).found, false);

  // Translate button sets action='translate' with selection rect
  w.getSelection().removeAllRanges();
  w.getSelection().addRange(range);
  w.__safariPiPageV1.selectionAssist.update();
  txBtn.click();
  const txClaim = run({ operation: 'selection_take', includeLive: false, peek: true });
  assert.equal(txClaim.found, true);
  assert.equal(txClaim.action, 'translate');
  assert.ok(txClaim.rect);
  run({ operation: 'selection_ack', id: txClaim.id });

  // Translation bubble is isolated overlay and does not bump reading revision
  const shown = run({
    operation: 'selection_translation_show',
    sourceText: 'Airfoil lift',
    translatedText: '翼型升力源于气流下偏与压力差。',
    lang: 'zh',
    rect: txClaim.rect,
  });
  assert.equal(shown.shown, true);
  assert.ok(w.document.querySelector('[data-safapi-overlay="selection-translation"]'));
  await Promise.resolve();
  assert.equal(run({ operation: 'reading_status' }).revision, prep.revision);

  // SPA pushState rebinds assist without tearing down, while discarding prior-page pending selections
  txBtn.click();
  w.history.pushState({}, '', '/docs/next');
  w.__safariPiPageV1.selectionAssist.update();
  assert.ok(w.document.querySelector('[data-safapi-overlay="selection"]'));
  assert.equal(run({ operation: 'selection_take', includeLive: false }).found, false);

  run({ operation: 'reading_cancel' });
  assert.equal(w.document.querySelector('[data-safapi-overlay="selection-translation"]'), null);
  dom.window.close();
});
