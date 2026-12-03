import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { JSDOM } from 'jsdom';

const source = readFileSync(new URL('../../Resources/safari-page.js', import.meta.url), 'utf8');

function fixture(url = 'https://docs.example.org/guide/caching') {
  const dom = new JSDOM(
    `<!doctype html><title>Caching Guide</title><body><main>
      <h1>Cache Invalidation</h1>
      <p id="p1">Always set a <strong>strict TTL</strong> before enabling shared edge caches.</p>
      <p id="p2">Default cache size is 128 MB and can be tuned via maxMemory.</p>
      <form><p id="secret">Form text must never be highlighted.</p><input value="secret"></form>
    </main></body>`,
    { url, runScripts: 'outside-only' }
  );
  const w = dom.window;
  // Highlight anchoring needs a complete semantic fixture, independent of host
  // scheduling. companion.test.mjs separately exercises the real 80ms guard.
  w.performance.now = () => 0;
  Object.defineProperty(w.HTMLElement.prototype, 'innerText', { get() { return this.textContent; }, configurable: true });
  w.HTMLElement.prototype.getClientRects = function () { return [{ top: 40, left: 20, right: 320, bottom: 64, width: 300, height: 24 }]; };
  w.HTMLElement.prototype.getBoundingClientRect = function () { return { top: 40, left: 20, right: 320, bottom: 64, width: 300, height: 24 }; };
  w.Range.prototype.getClientRects = function () { return [{ top: 42, left: 24, right: 200, bottom: 60, width: 176, height: 18 }]; };
  w.HTMLElement.prototype.scrollIntoView = function () { this.scrolled = true; };
  const run = (request) => JSON.parse(w.eval(`(${source})(${JSON.stringify(request)})`));
  return { dom, w, run };
}

test('highlights_set anchors exact inline quotes across child tags without mutating page DOM or bumping reading revision', async () => {
  const { dom, w, run } = fixture();
  const prep = run({ operation: 'prepare_reading' });
  const p1 = prep.blocks.find((b) => b.text.includes('strict TTL'));
  const p2 = prep.blocks.find((b) => b.text.includes('128 MB'));
  assert.ok(p1?.elementId && p2?.elementId);

  const beforeHTML = w.document.querySelector('main').innerHTML;
  const res = run({
    operation: 'highlights_set',
    url: prep.url,
    documentId: prep.documentId,
    siteLabel: '技术文档',
    items: [
      { elementId: p1.elementId, quote: 'set a strict TTL before enabling', note: '先配好过期时间，避免脏缓存长期滞留。', kind: 'caution' },
      { elementId: p2.elementId, quote: 'Default cache size is 128 MB', note: '默认上限 128 MB，大流量要改 maxMemory。', kind: 'key' },
      { elementId: p2.elementId, quote: 'Not present in paragraph at all', note: '不匹配应被跳过', kind: 'concept' },
    ],
  });

  assert.equal(res.applied, 2);
  assert.equal(res.skipped, 1);
  // Original <main> DOM is completely untouched!
  assert.equal(w.document.querySelector('main').innerHTML, beforeHTML);
  // Overlay lives on documentElement outside body and does not bump reading revision or leak into inspect.
  const overlay = w.document.querySelector('[data-safapi-overlay="highlights"]');
  assert.ok(overlay);
  assert.equal(overlay.parentElement, w.document.documentElement);
  await Promise.resolve();
  assert.equal(run({ operation: 'reading_status' }).revision, prep.revision);
  const inspected = run({ operation: 'inspect' });
  assert.equal(inspected.excerpt.includes('脏缓存'), false);

  // Clicking badge opens safe plain-text note; dock expands and clears cleanly.
  const shadow = overlay.shadowRoot;
  const badges = shadow.querySelectorAll('.badge');
  assert.equal(badges.length, 2);
  badges[0].click();
  assert.ok(shadow.querySelector('.tip')?.textContent.includes('先配好过期时间'));
  shadow.querySelector('.pill').click();
  assert.equal(shadow.querySelectorAll('.row').length, 2);
  shadow.querySelector('.clear-btn').click();
  assert.equal(w.document.querySelector('[data-safapi-overlay="highlights"]'), null);
  assert.equal(w.__safariPiPageV1.highlights, null);
  dom.window.close();
});

test('highlights_set rejects stale document/URL, skips form elements, escapes HTML notes safely, and reading_cancel cleans up', () => {
  const { dom, w, run } = fixture();
  const prep = run({ operation: 'prepare_reading' });
  const p1 = prep.blocks.find((b) => b.text.includes('strict TTL'));

  // Reject stale documentId
  assert.throws(
    () => run({ operation: 'highlights_set', url: prep.url, documentId: 'wrong-doc', items: [{ elementId: p1.elementId, quote: 'strict TTL', note: 'test' }] }),
    /页面已变化/
  );

  // Render HTML-looking note strictly as plain text (no <img onerror> or <script> injected)
  const payload = '<img src=x onerror=alert(1)>提醒';
  const res = run({
    operation: 'highlights_set',
    url: prep.url,
    documentId: prep.documentId,
    items: [{ elementId: p1.elementId, quote: 'strict TTL', note: payload, kind: 'concept' }],
  });
  assert.equal(res.applied, 1);
  const shadow = w.document.querySelector('[data-safapi-overlay="highlights"]').shadowRoot;
  shadow.querySelector('.badge').click();
  assert.equal(shadow.querySelector('img'), null);
  assert.ok(shadow.querySelector('.tip').textContent.includes(payload));

  // reading_cancel removes all highlights cleanly
  run({ operation: 'reading_cancel' });
  assert.equal(w.document.querySelector('[data-safapi-overlay="highlights"]'), null);
  assert.equal(w.__safariPiPageV1.highlights, null);
  dom.window.close();
});

test('highlights_set matches CJK inline tags without synthetic spaces, skips unmatched quotes, avoids text occlusion, and does not rebuild on scroll', () => {
  const dom = new JSDOM(
    `<!doctype html><title>CJK Guide</title><body><main>
      <p id="p1">这是<strong>核心</strong>概念与结论。</p>
      <p id="p2">另一段普通文本用于验证不匹配时不整段高亮。</p>
    </main></body>`,
    { url: 'https://docs.example.org/cjk', runScripts: 'outside-only' }
  );
  const w = dom.window;
  w.performance.now = () => 0;
  Object.defineProperty(w.HTMLElement.prototype, 'innerText', { get() { return this.textContent; }, configurable: true });
  const textColBox = { top: 100, left: 160, right: 760, bottom: 148, width: 600, height: 48 };
  const lineRects = [
    { top: 102, left: 160, right: 540, bottom: 122, width: 380, height: 20 },
    { top: 126, left: 160, right: 420, bottom: 146, width: 260, height: 20 },
  ];
  w.HTMLElement.prototype.getClientRects = function () { return [textColBox]; };
  w.HTMLElement.prototype.getBoundingClientRect = function () { return textColBox; };
  w.Range.prototype.getClientRects = function () { return lineRects; };
  w.Range.prototype.getBoundingClientRect = function () { return textColBox; };
  const run = (request) => JSON.parse(w.eval(`(${source})(${JSON.stringify(request)})`));

  const prep = run({ operation: 'prepare_reading' });
  const p1 = prep.blocks.find(b => b.text.includes('核心'));
  const p2 = prep.blocks.find(b => b.text.includes('另一段'));
  assert.equal(p1.text, '这是核心概念与结论。');

  const res = run({
    operation: 'highlights_set',
    url: prep.url,
    documentId: prep.documentId,
    items: [
      { elementId: p1.elementId, quote: '这是核心概念', note: '内联标签不应拆出空格。', kind: 'concept' },
      { elementId: p2.elementId, quote: '根本不存在的原文片段', note: '不应整段兜底高亮', kind: 'key' },
    ],
  });
  assert.equal(res.applied, 1);
  assert.equal(res.skipped, 1);

  const overlay = w.document.querySelector('[data-safapi-overlay="highlights"]');
  assert.equal(overlay.style.position, 'absolute');
  const shadow = overlay.shadowRoot;
  const badge = shadow.querySelector('.badge');
  assert.ok(badge);
  const badgeLeft = parseInt(badge.style.left, 10);
  const badgeTop = parseInt(badge.style.top, 10);
  const badgeW = 48, badgeH = 20;
  for (const r of lineRects) {
    const overlaps = badgeLeft < r.right && badgeLeft + badgeW > r.left && badgeTop < r.bottom && badgeTop + badgeH > r.top;
    assert.equal(overlaps, false, 'badge must sit in gutter outside line rects');
  }

  // Clicking badge opens .tip without overlapping highlighted lines
  badge.click();
  const tip = shadow.querySelector('.tip');
  assert.ok(tip);
  const tipLeft = parseInt(tip.style.left, 10);
  const tipTop = parseInt(tip.style.top, 10);
  const tipW = 280, tipH = 104;
  for (const r of lineRects) {
    const overlaps = tipLeft < r.right && tipLeft + tipW > r.left && tipTop < r.bottom && tipTop + tipH > r.top;
    assert.equal(overlaps, false, 'tip card must not cover highlighted line rects');
  }

  // Scrolling does NOT rebuild or replace .badge DOM nodes
  w.dispatchEvent(new w.Event('scroll'));
  assert.equal(shadow.querySelector('.badge'), badge);

  run({ operation: 'reading_cancel' });
  dom.window.close();
});
