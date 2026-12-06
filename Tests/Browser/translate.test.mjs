import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { JSDOM } from 'jsdom';
import {
  buildTranslationInputPayload,
  extractRawTranslations,
  installTranslation,
  parseTranslationJSON,
  selectTranslationModel,
  validateTranslations,
} from '../../Resources/safari-translate.mjs';

const pageSource = readFileSync(new URL('../../Resources/safari-page.js', import.meta.url), 'utf8');

function fixture(url = 'https://example.org/paper') {
  const dom = new JSDOM(
    `<!doctype html><title>Sample Paper</title><body><main>
      <h1 id="h1">Liquid Glass Design</h1>
      <p id="p1">Safari keeps memory footprint small while rendering smoothly on <code>macOS</code>.</p>
      <p id="p2">Notice nested span stays intact <strong>without breaking</strong> the layout.</p>
      <form><p id="formP">Never translate private form text</p></form>
      <pre id="codeBlock">const x = 42;</pre>
    </main></body>`,
    { url, runScripts: 'outside-only' }
  );
  const w = dom.window;
  Object.defineProperty(w.HTMLElement.prototype, 'innerText', { get() { return this.textContent; }, configurable: true });
  w.HTMLElement.prototype.getClientRects = function () { return [{ top: 80, left: 30, right: 430, bottom: 110, width: 400, height: 30 }]; };
  w.HTMLElement.prototype.getBoundingClientRect = function () { return { top: 80, left: 30, right: 430, bottom: 110, width: 400, height: 30 }; };
  w.getComputedStyle = () => ({ fontSize: '16px', lineHeight: '24px', color: 'rgb(17, 24, 39)', fontWeight: '400', letterSpacing: '0px', display: 'block', visibility: 'visible' });
  const run = (request) => JSON.parse(w.eval(`(${pageSource})(${JSON.stringify(request)})`));
  return { dom, w, run };
}

test('safari-page translate collects leaf content blocks cleanly and supports bilingual, lossless replace, and off modes without changing revision', async () => {
  const { dom, w, run } = fixture();
  const prep = run({ operation: 'prepare_reading' });

  const collected = run({ operation: 'translate_collect', targetLang: 'zh-Hans' });
  assert.equal(collected.url, 'https://example.org/paper');
  assert.equal(collected.blocks.length, 3);
  assert.equal(collected.blocks.some(b => /private form/i.test(b.text)), false);
  assert.equal(collected.blocks.some(b => /const x = 42/.test(b.text)), false);

  const items = collected.blocks.map(b => ({
    elementId: b.elementId,
    text: '中文译文: ' + b.text.slice(0, 20),
  }));

  const applied = run({
    operation: 'translate_apply',
    url: collected.url,
    documentId: collected.documentId,
    targetLang: 'zh-Hans',
    mode: 'bilingual',
    items,
  });
  assert.equal(applied.applied, 3);

  const p1 = w.document.getElementById('p1');
  assert.equal(p1.getAttribute('data-safapi-tx-mode'), 'bilingual');
  assert.ok(p1.querySelector('safapi-tx[data-safapi-overlay="translation"]'));
  // Original HTML nodes (including <code>macOS</code>) are preserved cleanly!
  assert.ok(p1.querySelector('code'));

  // 0ms mode switch to replace preserves original DOM nodes while switching attribute
  const replaced = run({ operation: 'translate_set_mode', targetLang: 'zh-Hans', mode: 'replace' });
  assert.equal(replaced.mode, 'replace');
  assert.equal(replaced.restoredCount, 3);
  assert.equal(p1.getAttribute('data-safapi-tx-mode'), 'replace');
  assert.ok(p1.querySelector('code'));

  // Turning off hides injected nodes while retaining cache for instant re-enable
  const turnedOff = run({ operation: 'translate_set_mode', targetLang: 'zh-Hans', mode: 'off' });
  assert.equal(turnedOff.mode, 'off');
  assert.equal(p1.hasAttribute('data-safapi-tx-mode'), false);
  assert.equal(p1.querySelector('safapi-tx'), null);

  // Instant re-enable via cache with 0 LLM calls
  const reEnabled = run({ operation: 'translate_set_mode', targetLang: 'zh-Hans', mode: 'bilingual' });
  assert.equal(reEnabled.restoredCount, 3);
  assert.equal(p1.getAttribute('data-safapi-tx-mode'), 'bilingual');

  // Verify overlays never dirty reading revision
  await Promise.resolve();
  assert.equal(run({ operation: 'reading_status' }).revision, prep.revision);

  const cleared = run({ operation: 'translate_clear' });
  assert.equal(cleared.cleared, true);
  assert.equal(w.document.querySelector('safapi-tx'), null);
  dom.window.close();
});

test('safari-translate helpers validate JSON, bound payloads, and installTranslation emits safapi-translate/1', async () => {
  const parsed = parseTranslationJSON('```json\n{"translations":[{"id":"b1","text":"你好世界"}]}\n```');
  const validated = validateTranslations(parsed.translations, new Set(['b1', 'b2']));
  assert.deepEqual(validated, [{ id: 'b1', text: '你好世界' }]);
  assert.throws(() => validateTranslations([{ id: 'evil', text: 'x' }], new Set(['b1'])));

  const bounded = buildTranslationInputPayload({
    url: 'https://example.org',
    title: 'Example',
    targetLanguage: 'Simplified Chinese (简体中文)',
    blocks: [{ elementId: 'e1', kind: 'p', text: 'Hello world' }],
  });
  assert.equal(bounded.payload.blocks.length, 1);

  const scopeSym = Symbol.for('safapi.scopes.v1');
  globalThis[scopeSym] = { active: 'scope-1', epoch: 0 };
  const commands = {};
  const notifications = [];
  const pi = { registerCommand(name, def) { commands[name] = def; } };
  const host = async (_ctx, op, args) => {
    assert.equal(op, 'translate_batch_context');
    return {
      scope: args.scope,
      url: 'https://example.org',
      documentId: 'doc-1',
      targetLanguage: 'Simplified Chinese (简体中文)',
      blocks: [{ elementId: 'e1', kind: 'p', text: 'Hello world' }],
    };
  };
  installTranslation(pi, host);
  const ctx = {
    model: { id: 'fast-model', name: 'Fast' },
    modelRegistry: {
      streamSimple() {
        return {
          async result() {
            return {
              stopReason: 'stop',
              content: [{ type: 'text', text: '{"translations":[{"id":"e1","text":"你好世界"}]}' }],
            };
          },
        };
      },
    },
    ui: {
      notify(msg) { notifications.push(JSON.parse(msg)); },
    },
  };
  await commands['safapi-translate'].handler('batch 12345678-1234-4123-8123-123456789abc', ctx);
  assert.equal(notifications.length, 1);
  assert.equal(notifications[0].protocol, 'safapi-translate/1');
  assert.equal(notifications[0].status, 'ok');
  assert.deepEqual(notifications[0].translations, [{ id: 'e1', text: '你好世界' }]);
});

test('translate_collect respects viewportOnly, nearViewport, compact {"t":{...}} format, and selectTranslationModel tiers', async () => {
  const dom = new JSDOM(
    `<!doctype html><title>Long Page</title><body><main>
      <p id="v1">Visible paragraph inside the initial viewport.</p>
      <p id="n1">Buffer paragraph slightly below the fold.</p>
      <p id="f1">Far paragraph well outside viewport buffer.</p>
    </main></body>`,
    { url: 'https://example.org/long', runScripts: 'outside-only' }
  );
  const w = dom.window;
  Object.defineProperty(w.HTMLElement.prototype, 'innerText', { get() { return this.textContent; }, configurable: true });
  Object.defineProperty(w, 'innerHeight', { value: 800, configurable: true });
  const rectById = {
    v1: { top: 100, left: 20, right: 500, bottom: 140, width: 480, height: 40 },
    n1: { top: 1200, left: 20, right: 500, bottom: 1240, width: 480, height: 40 },
    f1: { top: 3200, left: 20, right: 500, bottom: 3240, width: 480, height: 40 },
  };
  w.HTMLElement.prototype.getClientRects = function () { return [rectById[this.id] || rectById.v1]; };
  w.HTMLElement.prototype.getBoundingClientRect = function () { return rectById[this.id] || rectById.v1; };
  w.getComputedStyle = () => ({ display: 'block', visibility: 'visible', opacity: '1' });
  const run = (request) => JSON.parse(w.eval(`(${pageSource})(${JSON.stringify(request)})`));

  const visOnly = run({ operation: 'translate_collect', targetLang: 'zh-Hans', viewportOnly: true });
  assert.equal(visOnly.totalUntranslated, 3);
  assert.equal(visOnly.viewportHeight, 800);
  assert.equal(visOnly.blocks.length, 2);
  assert.ok(visOnly.blocks.some(b => /Visible paragraph/.test(b.text) && b.inViewport === true && b.nearViewport === true));
  assert.ok(visOnly.blocks.some(b => /Buffer paragraph/.test(b.text) && b.inViewport === false && b.nearViewport === true));

  const full = run({ operation: 'translate_collect', targetLang: 'zh-Hans', viewportOnly: false });
  assert.equal(full.blocks.length, 3);
  dom.window.close();

  const models = [
    { provider: 'ag', id: 'gemini-4-pro', name: 'Gemini 4 Pro' },
    { provider: 'ag', id: 'gemini-2-flash-lite-deprecated', name: 'Gemini 2 Flash Lite (Deprecated)' },
    { provider: 'ag', id: 'claude-haiku-4', name: 'Claude Haiku 4' },
    { provider: 'ag', id: 'gemini-3-flash-lite', name: 'Gemini 3 Flash Lite' },
  ];
  assert.equal(selectTranslationModel(models, 'follow', models[0]).id, 'gemini-4-pro');
  assert.equal(selectTranslationModel(models, 'auto', models[0]).id, 'gemini-3-flash-lite');
  assert.equal(selectTranslationModel(models, 'ag/gemini-4-pro', models[0]).id, 'gemini-4-pro');
  assert.equal(selectTranslationModel(models, 'claude-haiku-4', models[0]).id, 'claude-haiku-4');

  const compact = parseTranslationJSON('{"t":{"b1":"快速翻译","b2":"保持流畅"}}');
  assert.deepEqual(
    validateTranslations(extractRawTranslations(compact), new Set(['b1'])),
    [{ id: 'b1', text: '快速翻译' }]
  );

  // Verify installTranslation passes reasoning:'off', preferredModel selection, and parses {"t":{...}}
  const scopeSym = Symbol.for('safapi.scopes.v1');
  globalThis[scopeSym] = { active: 'scope-fast', epoch: 0 };
  const commands = {};
  const notices = [];
  let seenModelId = null;
  let seenReasoning = null;
  installTranslation({ registerCommand(n, d) { commands[n] = d; } }, async () => ({
    scope: 'scope-fast',
    url: 'https://example.org/long',
    documentId: 'doc-fast',
    targetLanguage: 'Simplified Chinese (简体中文)',
    preferredModel: 'auto',
    blocks: [{ elementId: 'e1', kind: 'p', text: 'Visible paragraph' }],
  }));
  await commands['safapi-translate'].handler('batch aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee', {
    model: models[0],
    modelRegistry: {
      getAvailable: () => models,
      streamSimple(model, _input, opts) {
        seenModelId = model.id;
        seenReasoning = opts.reasoning;
        return {
          async result() {
            return { stopReason: 'stop', content: [{ type: 'text', text: '{"t":{"e1":"可见段落"}}' }] };
          },
        };
      },
    },
    ui: { notify(msg) { notices.push(JSON.parse(msg)); } },
  });
  assert.equal(seenModelId, 'gemini-3-flash-lite');
  assert.equal(seenReasoning, 'off');
  assert.equal(notices[0].status, 'ok');
  assert.deepEqual(notices[0].translations, [{ id: 'e1', text: '可见段落' }]);
});
