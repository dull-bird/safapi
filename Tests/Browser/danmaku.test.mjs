import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { JSDOM } from 'jsdom';

const source = readFileSync(new URL('../../Resources/safari-page.js', import.meta.url), 'utf8');

async function fixture({ url = 'https://www.bilibili.com/video/BV1xx411c7mD', rows = [], paused = false } = {}) {
  const dom = new JSDOM(
    `<!doctype html><title>Aero Lesson</title><body><main><div class="bpx-player-video-area" style="position:relative;width:800px;height:450px;"><div class="bpx-player-video-wrap"><video src="https://cdn.example/video.mp4"></video></div></div></main></body>`,
    { url, runScripts: 'outside-only' }
  );
  const w = dom.window;
  const video = w.document.querySelector('video');
  let time = 0;
  let isPaused = paused;
  let clock = 100000;
  let network = 0;
  Object.defineProperties(video, {
    currentTime: { get: () => time, set: (v) => { time = v; } },
    paused: { get: () => isPaused },
    ended: { get: () => false },
    seeking: { get: () => false },
    readyState: { get: () => 4 },
    played: { get: () => ({ length: 1 }) },
    currentSrc: { get: () => 'https://cdn.example/video.mp4' },
    textTracks: { value: [{ cues: rows.map((r) => ({ startTime: r.start, endTime: r.start + 4, text: r.text })) }] },
  });
  w.HTMLElement.prototype.getClientRects = function () { return [{ top: 0, left: 0, width: 800, height: 450 }]; };
  w.HTMLElement.prototype.getBoundingClientRect = function () { return { top: 0, left: 0, width: 800, height: 450, right: 800, bottom: 450 }; };
  w.Date.now = () => clock;
  w.fetch = () => { network++; throw new Error('No network allowed for local danmaku'); };
  const run = (request) => JSON.parse(w.eval(`(${source})(${JSON.stringify(request)})`));
  const status = run({ operation: 'playback_status' });
  if (rows.length) {
    run({ operation: 'caption_start' });
    await w.__safariPiPageV1.captions.task;
  }
  return {
    dom, w, video, run, status,
    get network() { return network; },
    setPaused(v) {
      isPaused = v;
      video.dispatchEvent(new w.Event(v ? 'pause' : 'play'));
    },
    advance(ms) { clock += ms; },
    at(v) { time = v; video.dispatchEvent(new w.Event('timeupdate')); },
  };
}

test('timeline auto-launches local AI danmaku strictly at revealAt, syncs pause/play, uses top lanes only, and never makes network calls', async () => {
  const f = await fixture({
    rows: [
      { start: 10, text: '重点：升力来自机翼把气流整体向下偏转。' },
      { start: 60, text: '注意：迎角过大会导致气流分离失速。' },
    ],
  });
  const started = f.run({ operation: 'timeline_start', danmakuEnabled: true });
  assert.equal(started.status, 'ready');
  const plan = f.run({ operation: 'timeline_plan', danmakuEnabled: true });
  assert.equal(plan.entries.length, 2);

  f.run({
    operation: 'timeline_set',
    planId: plan.planId,
    documentId: plan.documentId,
    danmakuEnabled: true,
    entries: [{ id: plan.entries[0].id, message: '关键直觉：机翼把空气往下压，空气把机翼往上顶！' }],
  });

  // Before revealAt (14s), zero danmaku emitted (no spoilers!)
  f.at(9);
  f.at(12);
  assert.equal(f.w.document.querySelector('[data-safapi-overlay="danmaku"]'), null);

  // Reach revealAt (14s): danmaku appears inside .bpx-player-video-area Shadow DOM!
  f.at(14);
  const host = f.w.document.querySelector('[data-safapi-overlay="danmaku"]');
  assert.ok(host);
  assert.equal(host.parentElement.className, 'bpx-player-video-area');
  const styleText = host.shadowRoot.querySelector('style').textContent;
  assert.ok(styleText.includes('font-size:24px'));
  const stage = host.shadowRoot.querySelector('.stage');
  const items = stage.querySelectorAll('.item');
  assert.equal(items.length, 1);
  assert.ok(items[0].textContent.includes('机翼把空气往下压'));
  // Top half only (never covers bottom captions)
  const topPct = parseFloat(items[0].style.top);
  assert.ok(topPct >= 0 && topPct <= 45);
  assert.equal(stage.classList.contains('paused'), false);

  // Pausing video freezes danmaku stage; playing resumes it
  f.setPaused(true);
  assert.equal(stage.classList.contains('paused'), true);
  f.setPaused(false);
  assert.equal(stage.classList.contains('paused'), false);

  // Disabling danmaku via timeline_poll clears overlay immediately
  f.run({ operation: 'timeline_poll', danmakuEnabled: false });
  assert.equal(f.w.document.querySelector('[data-safapi-overlay="danmaku"]'), null);
  assert.equal(f.network, 0);
  f.dom.window.close();
});

test('danmaku_send validates document/playback identity, safely escapes HTML, handles paused playback visibly, and clears cleanly', async () => {
  const f = await fixture({ paused: true });
  const docId = f.status.documentId;

  // Reject stale documentId
  assert.throws(
    () => f.run({ operation: 'danmaku_send', url: f.status.url, documentId: 'wrong-doc', items: [{ text: 'hello' }] }),
    /页面已变化/
  );
  // Reject mismatched playback identity
  assert.throws(
    () => f.run({
      operation: 'danmaku_send',
      url: f.status.url,
      documentId: docId,
      expectedPlayback: { url: f.status.url, documentId: docId, source: 'https://other/video.mp4', playerID: f.status.playerID },
      items: [{ text: 'hello' }],
    }),
    /视频来源已变化/
  );
  // Reject oversized batch or >60 char message
  assert.throws(
    () => f.run({ operation: 'danmaku_send', url: f.status.url, documentId: docId, items: Array.from({ length: 7 }, () => ({ text: 'x' })) }),
    /1 到 6 条/
  );
  assert.throws(
    () => f.run({ operation: 'danmaku_send', url: f.status.url, documentId: docId, items: [{ text: 'a'.repeat(61) }] }),
    /1 到 60 字/
  );

  // Valid explicit send while paused renders visible top-mode plain text (no XSS)
  const payload = '<script>alert(1)</script>这里切入很妙';
  const res = f.run({
    operation: 'danmaku_send',
    url: f.status.url,
    documentId: docId,
    items: [{ text: payload, style: 'vocab', mode: 'scroll', delayMs: 0 }],
  });
  assert.equal(res.sent, 1);
  assert.equal(res.localOnly, true);
  const shadow = f.w.document.querySelector('[data-safapi-overlay="danmaku"]').shadowRoot;
  assert.equal(shadow.querySelector('script'), null);
  const item = shadow.querySelector('.item');
  assert.ok(item.classList.contains('top'));
  assert.ok(item.classList.contains('force-play'));
  assert.ok(item.textContent.includes(payload));

  // Clear disposes cleanly
  assert.equal(f.run({ operation: 'danmaku_clear' }).cleared, true);
  assert.equal(f.w.document.querySelector('[data-safapi-overlay="danmaku"]'), null);
  assert.equal(f.w.__safariPiPageV1.danmaku, null);
  assert.equal(f.network, 0);
  f.dom.window.close();
});

test('timeline never floats unedited plain subtitles or robotic prefixes onto danmaku overlay', async () => {
  const f = await fixture({
    rows: [
      { start: 10, text: '今天天气不错我们一起看看这个例子吧' },
    ],
  });
  f.run({ operation: 'timeline_start', danmakuEnabled: true });
  const plan = f.run({ operation: 'timeline_plan', danmakuEnabled: true });
  assert.equal(plan.entries.length, 1);
  assert.equal(plan.entries[0].message.includes('这一段的字幕'), false);
  f.at(14);
  assert.equal(f.w.document.querySelector('[data-safapi-overlay="danmaku"]'), null);
  f.dom.window.close();
});
