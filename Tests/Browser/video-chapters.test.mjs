import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { JSDOM } from 'jsdom';
import {
  videoChaptersSystemPrompt,
  parseChaptersJSON,
  sanitizeTimelineSummary,
  validateVideoChapters,
  buildChaptersInputPayload,
  installVideoChapters,
} from '../../Resources/safari-video-chapters.mjs';

const pageScript = readFileSync(new URL('../../Resources/safari-page.js', import.meta.url), 'utf8');

test('parseChaptersJSON handles clean, fenced, and rejects malformed or oversized payloads', () => {
  const clean = parseChaptersJSON('{"chapters":[{"start":0,"title":"开场","summary":"说明主题"}]}');
  assert.equal(clean.chapters.length, 1);

  const fenced = parseChaptersJSON('```json\n{"chapters":[{"start":10,"title":"重点","summary":"核心结论"}]}\n```');
  assert.equal(fenced.chapters[0].start, 10);

  assert.throws(() => parseChaptersJSON('x'.repeat(24001)), /reply_budget/);
  assert.throws(() => parseChaptersJSON('not json'), /invalid_json/);
  assert.equal(sanitizeTimelineSummary(''), '');
  assert.equal(sanitizeTimelineSummary('```markdown\n[00:00 - 01:00] 概括整段核心脉络与结论\n```'), '[00:00 - 01:00] 概括整段核心脉络与结论');
});

test('validateVideoChapters sorts, snaps opening start, parses timestamps, strips dots, and rejects weak sets', () => {
  const validated = validateVideoChapters([
    { start: '02:15', title: 'Part·Two • Details', summary: '解释核心机制·细节' },
    { start: 6, title: 'Opening Hook', summary: '抛出关键问题' },
    { start: 18, title: 'Too Close Duplicate', summary: 'Should merge away within minGap' },
    { start: 9999, title: 'Past Duration', summary: 'Should be ignored' },
    { start: '1:05:00', title: 'Beyond Duration Hour', summary: 'Should also be ignored' },
  ], 600);

  assert.equal(validated.length, 2);
  assert.equal(validated[0].start, 0);
  assert.equal(validated[0].end, 135);
  assert.equal(validated[0].title, 'Opening Hook');
  assert.equal(validated[1].start, 135);
  assert.equal(validated[1].end, 600);
  assert.equal(validated[1].title, 'Part Two Details');
  assert.equal(validated[1].summary, '解释核心机制 细节');

  assert.throws(() => validateVideoChapters([{ start: 0, title: 'Only One', summary: 'Too few' }], 600), /invalid_chapters/);
  assert.equal(validateVideoChapters([{ start: 0, title: 'Short Clip', summary: 'Allowed under 90s' }], 45).length, 1);
});

test('buildChaptersInputPayload bounds oversized digests cleanly', () => {
  const { payload, encoded } = buildChaptersInputPayload({
    url: 'https://www.bilibili.com/video/BV1xx411c7mD',
    title: 'Long Lecture',
    duration: 3600,
    language: 'zh',
    transcriptComplete: false,
    transcriptDigest: 'line\n'.repeat(5000),
  });
  assert.equal(payload.language, 'zh');
  assert.ok(encoded.length <= 14000);
});

test('installVideoChapters executes prepare cleanly, enforces scope, and supports cancellation', async () => {
  const scopes = { active: 'topic-a', epoch: 1 };
  globalThis[Symbol.for('safapi.scopes.v1')] = scopes;
  globalThis[Symbol.for('safapi.chapters.v1')] = { job: null };

  const notifications = [];
  const handlers = {};
  let commandHandler;
  let finishStream;
  let streamBegun;
  const startedPromise = new Promise(resolve => { streamBegun = resolve; });
  const streamPromise = new Promise(resolve => { finishStream = resolve; });

  const pi = {
    on: (name, fn) => { handlers[name] = fn; },
    registerCommand: (_name, def) => { commandHandler = def.handler; },
  };
  const model = { id: 'gpt-6.1-terra', provider: 'openai-hkrc', name: 'Terra' };
  const ctx = {
    isIdle: () => true,
    model,
    ui: { notify: body => notifications.push(JSON.parse(body)) },
    modelRegistry: {
      find: () => model,
      streamSimple: (_m, context) => {
        assert.ok(context.systemPrompt.includes('Language requirement') || context.systemPrompt === videoChaptersSystemPrompt);
        streamBegun();
        return { result: () => streamPromise };
      },
    },
  };

  installVideoChapters(pi, async (_ctx, op, _args, signal) => {
    signal.throwIfAborted();
    assert.equal(op, 'video_chapters_context');
    return {
      scope: 'topic-a',
      url: 'https://www.bilibili.com/video/BV1xx411c7mD',
      documentId: 'doc-1',
      title: 'Test Video',
      duration: 300,
      language: 'zh',
      transcriptComplete: true,
      transcriptDigest: '[0:00] Intro\n[2:00] Deep dive',
    };
  });

  const nonce = '44444444-4444-4444-8444-444444444444';
  const running = commandHandler(`prepare ${nonce}`, ctx);
  await startedPromise;
  finishStream({
    stopReason: 'stop',
    content: [{
      type: 'text',
      text: JSON.stringify({
        chapters: [
          { start: 0, title: '开场概览', summary: '引入核心问题' },
          { start: 120, title: '深入原理', summary: '展开关键原因与案例' },
        ],
        timelineSummary: '一句话主线：先抛出核心问题，再深入拆解关键原理与案例。',
      }),
    }],
  });
  await running;

  assert.equal(notifications.length, 1);
  assert.equal(notifications[0].protocol, 'safapi-video-chapters/1');
  assert.equal(notifications[0].status, 'ok');
  assert.equal(notifications[0].chapters.length, 2);
  assert.equal(notifications[0].chapters[0].end, 120);
  assert.equal(notifications[0].chapters[1].end, 300);
  assert.ok(notifications[0].timelineSummary.includes('一句话主线'));
  assert.equal(notifications[0].model, 'Terra');

  // Cancellation case
  notifications.length = 0;
  let abortResolve;
  const abortPromise = new Promise(resolve => { abortResolve = resolve; });
  const pi2 = { on: (n, f) => { handlers[n] = f; }, registerCommand: (_n, d) => { commandHandler = d.handler; } };
  let begun2;
  const started2 = new Promise(resolve => { begun2 = resolve; });
  const ctx2 = {
    isIdle: () => true,
    model,
    ui: { notify: body => notifications.push(JSON.parse(body)) },
    modelRegistry: {
      find: () => model,
      streamSimple: () => { begun2(); return { result: () => abortPromise }; },
    },
  };
  installVideoChapters(pi2, async () => ({
    scope: 'topic-a',
    url: 'https://www.bilibili.com/video/BV1xx411c7mD',
    documentId: 'doc-1',
    title: 'Test Video',
    duration: 300,
    language: 'en',
    transcriptComplete: true,
    transcriptDigest: '[0:00] Hello\n[2:00] Details',
  }));
  const nonce2 = '55555555-5555-4555-8555-555555555555';
  const run2 = commandHandler(`prepare ${nonce2}`, ctx2);
  await started2;
  await commandHandler(`cancel ${nonce2}`, ctx2);
  abortResolve({ stopReason: 'stop', content: [] });
  await run2;
  assert.equal(notifications[0].status, 'cancelled');
});

test('safari-page video_seek clamps safely and preserves playback identity check', () => {
  const dom = new JSDOM('<div class="bpx-player-video-wrap"><video></video></div>', {
    url: 'https://www.bilibili.com/video/BV1xx411c7mD',
    runScripts: 'outside-only',
  });
  const w = dom.window;
  const video = w.document.querySelector('video');
  let seekedTo = 0;
  Object.defineProperty(video, 'currentSrc', { get: () => 'https://cdn.example.com/v.mp4' });
  Object.defineProperty(video, 'duration', { get: () => 180 });
  Object.defineProperty(video, 'currentTime', {
    get: () => seekedTo,
    set: v => { seekedTo = v; },
  });
  Object.defineProperty(video, 'paused', { get: () => false });
  const run = req => JSON.parse(w.eval(`(${pageScript})(${JSON.stringify(req)})`));

  const status = run({ operation: 'playback_status', allowGeneric: false });
  const expectedPlayback = {
    url: status.url,
    documentId: status.documentId,
    source: status.source,
    playerID: status.playerID,
  };
  const seekRes = run({ operation: 'video_seek', seconds: 95, expectedPlayback });
  assert.equal(seekRes.currentTime, 95);
  assert.equal(seekRes.duration, 180);

  const clampedRes = run({ operation: 'video_seek', seconds: 999, expectedPlayback });
  assert.equal(clampedRes.currentTime, 179.5);
  w.close();
});
