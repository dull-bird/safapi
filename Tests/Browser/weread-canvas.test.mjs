import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { JSDOM } from 'jsdom';

const source = readFileSync(new URL('../../Resources/safari-page.js', import.meta.url), 'utf8');

function wereadFixture({ taintedRight = false } = {}) {
  const dom = new JSDOM(
    `<!doctype html><title>我们为什么要睡觉？-微信读书</title>
    <body class="wr_macOS wr_Desktop wr_page_reader">
      <div class="wr_horizontalReader">
        <div class="readerTopBar">
          <span class="readerTopBar_title_link">我们为什么要睡觉？</span>
        </div>
        <div class="readerChapterContent">
          <div class="wr_canvasContainer">
            <canvas id="c0" width="1440" height="2200" data-safapi-test-fp="page2-left" data-safapi-test-image="data:image/jpeg;base64,AAAA"></canvas>
            <canvas id="c1" width="1440" height="2200" data-safapi-test-fp="${taintedRight ? 'TAINTED' : 'page2-right'}" data-safapi-test-image="${taintedRight ? 'TAINTED' : 'data:image/jpeg;base64,BBBB'}"></canvas>
          </div>
          <div class="renderTargetPageInfo_header">
            <span class="renderTargetPageInfo_header_chapterTitle">第 02 章 咖啡因与褪黑激素</span>
          </div>
          <div class="renderTarget_pager">
            <button id="prevBtn" class="renderTarget_pager_button">上一页</button>
            <button id="nextBtn" class="renderTarget_pager_button renderTarget_pager_button_right">下一页</button>
          </div>
        </div>
        <ul class="readerCatalog">
          <li class="readerCatalog_list_item">第 01 章 睡眠</li>
          <li class="readerCatalog_list_item readerCatalog_list_item_selected">第 02 章 咖啡因与褪黑激素</li>
          <li class="readerCatalog_list_item">第 03 章 梦境</li>
        </ul>
      </div>
    </body>`,
    { url: 'https://weread.qq.com/web/reader/abc123def', runScripts: 'outside-only' }
  );
  const w = dom.window;
  w.performance.now = () => 0;
  Object.defineProperty(w, 'innerWidth', { value: 1800, configurable: true });
  Object.defineProperty(w, 'innerHeight', { value: 1200, configurable: true });
  Object.defineProperty(w.HTMLElement.prototype, 'innerText', { get() { return this.textContent; }, configurable: true });

  const c0 = w.document.getElementById('c0');
  const c1 = w.document.getElementById('c1');
  const leftRect = { left: 160, top: 70, right: 880, bottom: 1170, width: 720, height: 1100 };
  const rightRect = { left: 920, top: 70, right: 1640, bottom: 1170, width: 720, height: 1100 };

  w.HTMLElement.prototype.getClientRects = function () { return [{ left: 20, top: 20, right: 120, bottom: 44, width: 100, height: 24 }]; };
  w.HTMLElement.prototype.getBoundingClientRect = function () { return { left: 20, top: 20, right: 120, bottom: 44, width: 100, height: 24 }; };
  c0.getClientRects = () => [leftRect];
  c0.getBoundingClientRect = () => leftRect;
  c1.getClientRects = () => [rightRect];
  c1.getBoundingClientRect = () => rightRect;

  let nextClicks = 0, prevClicks = 0;
  w.document.getElementById('nextBtn').addEventListener('click', () => {
    nextClicks++;
    c0.setAttribute('data-safapi-test-fp', 'page3-left');
    c1.setAttribute('data-safapi-test-fp', 'page3-right');
  });
  w.document.getElementById('prevBtn').addEventListener('click', () => {
    prevClicks++;
    c0.setAttribute('data-safapi-test-fp', 'page1-left');
    c1.setAttribute('data-safapi-test-fp', 'page1-right');
  });

  const run = (request) => JSON.parse(w.eval(`(${source})(${JSON.stringify(request)})`));
  return { dom, w, c0, c1, run, counts: () => ({ nextClicks, prevClicks }) };
}

test('WeRead inspect, canvas_capture, and canvas_chapter_step report dual-page metadata, catalog, and tainted state cleanly', () => {
  const { dom, run, counts } = wereadFixture({ taintedRight: true });
  const inspected = run({ operation: 'inspect' });
  assert.equal(inspected.blocks.length, 0);
  assert.equal(inspected.canvasReader?.site, 'weread');
  assert.equal(inspected.canvasReader?.bookTitle, '我们为什么要睡觉？');
  assert.equal(inspected.canvasReader?.chapterTitle, '第 02 章 咖啡因与褪黑激素');
  assert.equal(inspected.canvasReader?.chapterIndex, 1);
  assert.equal(inspected.canvasReader?.catalog?.length, 3);
  assert.equal(inspected.canvasReader?.layoutMode, 'horizontal');
  assert.equal(inspected.canvasReader?.surfaces?.length, 2);
  assert.equal(inspected.canvasReader?.hasNextPage, true);
  assert.equal(inspected.canvasReader?.hasPrevPage, true);

  const captured = run({ operation: 'canvas_capture', url: inspected.url, documentId: inspected.documentId });
  assert.equal(captured.surfaces.length, 2);
  assert.equal(captured.surfaces[0].tainted, false);
  assert.equal(captured.surfaces[0].dataURL, 'data:image/jpeg;base64,AAAA');
  assert.equal(captured.surfaces[1].tainted, true);
  assert.equal(captured.surfaces[1].dataURL, null);
  assert.equal(captured.canvasReader.tainted, false);

  const step = run({ operation: 'canvas_chapter_step', url: inspected.url, documentId: inspected.documentId, action: 'next' });
  assert.equal(step.stepped, true);
  assert.equal(counts().nextClicks, 1);
  assert.notEqual(step.canvasReader.fingerprint, inspected.canvasReader.fingerprint);

  // Stale documentId fails closed on chapter step.
  assert.throws(
    () => run({ operation: 'canvas_chapter_step', url: inspected.url, documentId: 'wrong', action: 'next' }),
    /页面已变化/
  );
  dom.window.close();
});

test('Canvas highlights anchor to left/right book margins, handle clicks, reject stale fingerprints, and auto-clear on page flip', async () => {
  const { dom, w, c0, c1, run } = wereadFixture();
  const inspected = run({ operation: 'inspect' });
  const fp = inspected.canvasReader.fingerprint;
  const leftSurfaceId = inspected.canvasReader.surfaces[0].surfaceId;
  const rightSurfaceId = inspected.canvasReader.surfaces[1].surfaceId;

  // Reject stale canvasFingerprint before painting anything.
  assert.throws(
    () => run({
      operation: 'highlights_set',
      url: inspected.url,
      documentId: inspected.documentId,
      canvasFingerprint: 'wr_stale_0000',
      items: [{
        elementId: 'canvas_p1',
        surfaceId: leftSurfaceId,
        rects: [{ left: 80, top: 140, width: 420, height: 24 }],
        canvasSize: { width: 720, height: 1100 },
        quote: '咖啡因会阻断腺苷受体',
        note: '屏蔽困意不等于消除疲劳',
        kind: 'concept',
      }],
    }),
    /书页已翻页/
  );

  // Apply one highlight on the left page and one on the right page.
  const res = run({
    operation: 'highlights_set',
    url: inspected.url,
    documentId: inspected.documentId,
    canvasFingerprint: fp,
    siteLabel: '微信读书',
    items: [
      {
        elementId: 'canvas_p1',
        surfaceId: leftSurfaceId,
        rects: [{ left: 80, top: 140, width: 420, height: 24 }],
        canvasSize: { width: 720, height: 1100 },
        quote: '咖啡因会阻断腺苷受体',
        note: '屏蔽困意不等于消除疲劳',
        kind: 'concept',
      },
      {
        elementId: 'canvas_p2',
        surfaceId: rightSurfaceId,
        rects: [{ left: 90, top: 220, width: 460, height: 24 }],
        canvasSize: { width: 720, height: 1100 },
        quote: '褪黑激素负责发出入睡信号',
        note: '<script>alert(1)</script>发令枪而非安眠药',
        kind: 'key',
      },
    ],
  });
  assert.equal(res.applied, 2);
  const overlay = w.document.querySelector('[data-safapi-overlay="highlights"]');
  assert.ok(overlay);
  const shadow = overlay.shadowRoot;
  const badges = [...shadow.querySelectorAll('.badge')];
  assert.equal(badges.length, 2);
  // Left page badge sits in left outer margin (< 160); right page badge sits in right outer margin (> 1640).
  assert.ok(parseInt(badges[0].style.left, 10) < 160, 'left page badge should sit in left margin');
  assert.ok(parseInt(badges[1].style.left, 10) >= 1640, 'right page badge should sit in right margin');

  // Clicking right-page badge renders plain-text note without executing HTML.
  badges[1].click();
  assert.equal(shadow.querySelector('script'), null);
  assert.ok(shadow.querySelector('.tip')?.textContent.includes('发令枪而非安眠药'));

  // Canvas locate works on matching fingerprint.
  const loc = run({
    operation: 'locate',
    url: inspected.url,
    documentId: inspected.documentId,
    elementId: 'canvas_p1',
    surfaceId: leftSurfaceId,
    rects: [{ left: 80, top: 140, width: 420, height: 24 }],
    canvasFingerprint: fp,
    quote: '咖啡因会阻断腺苷受体',
  });
  assert.equal(loc.located, true);
  assert.ok(w.document.querySelector('[data-safapi-overlay="locate-pulse"]'));

  // Flip page via ArrowRight + canvas content mutation -> highlights MUST auto-clear!
  c0.setAttribute('data-safapi-test-fp', 'page3-left');
  c1.setAttribute('data-safapi-test-fp', 'page3-right');
  w.document.dispatchEvent(new w.KeyboardEvent('keydown', { key: 'ArrowRight', bubbles: true }));
  await new Promise((resolve) => setTimeout(resolve, 220));
  assert.equal(w.document.querySelector('[data-safapi-overlay="highlights"]'), null);
  assert.equal(w.__safariPiPageV1.highlights, null);

  // Locate with old fingerprint now fails closed after page flip.
  assert.throws(
    () => run({
      operation: 'locate',
      url: inspected.url,
      documentId: inspected.documentId,
      elementId: 'canvas_p1',
      surfaceId: leftSurfaceId,
      rects: [{ left: 80, top: 140, width: 420, height: 24 }],
      canvasFingerprint: fp,
      quote: '咖啡因会阻断腺苷受体',
    }),
    /书页已翻页/
  );

  dom.window.close();
});
