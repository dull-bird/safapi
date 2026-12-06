import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { JSDOM } from 'jsdom';

const source = readFileSync(new URL('../../Resources/safari-page.js', import.meta.url), 'utf8');

function mountPage({ url, html }) {
  const dom = new JSDOM(html, { url, runScripts: 'outside-only' });
  const w = dom.window;
  Object.defineProperty(w.HTMLElement.prototype, 'innerText', {
    get() { return this.textContent; },
    configurable: true,
  });
  w.HTMLElement.prototype.getClientRects = function () {
    return this.hidden ? [] : [{ width: 120, height: 22 }];
  };
  const run = request => JSON.parse(w.eval(`(${source})(${JSON.stringify(request)})`));
  return { w, run };
}

test('SITE_ADAPTERS enforces strict hostname isolation for built-in Bilibili and YouTube adapters', () => {
  const { run: biliRun } = mountPage({ url: 'https://www.bilibili.com/video/BV1xx411c7mD', html: '<title>B</title>' });
  const biliInfo = biliRun({ operation: 'list_site_adapters' });
  assert.deepEqual(biliInfo.adapters.map(a => a.id), ['bilibili', 'youtube']);
  assert.equal(biliInfo.activeAdapterId, 'bilibili');

  const { run: ytRun } = mountPage({ url: 'https://www.youtube.com/watch?v=abcdefghijk', html: '<title>Y</title>' });
  assert.equal(ytRun({ operation: 'list_site_adapters' }).activeAdapterId, 'youtube');

  const { run: neutralRun } = mountPage({ url: 'https://example.com/article', html: '<title>E</title>' });
  assert.equal(neutralRun({ operation: 'list_site_adapters' }).activeAdapterId, null);
});

test('declarative siteExtract reads safe fields, respects root/excludes, and blocks form values', () => {
  const { run } = mountPage({
    url: 'https://leetcode.example.com/problems/two-sum',
    html: `
      <title>Two Sum</title>
      <div class="meta">
        <span class="diff">Medium</span>
        <span class="tag">Array</span>
        <span class="tag">Hash Table</span>
      </div>
      <section class="problem-body">
        <p>Given an array of integers nums, find two numbers adding to target.</p>
        <div class="promo-ad"><p>Subscribe now for unlimited mock interviews!</p></div>
      </section>
      <form>
        <input id="secret-token" value="should-never-leak" />
        <input type="password" value="pw-123" />
        <textarea>private-note</textarea>
      </form>
    `,
  });

  const siteExtract = {
    rootSelector: '.problem-body',
    excludeSelectors: ['.promo-ad', ':::invalid-css:::'],
    fields: {
      difficulty: '.diff',
      tags: '.tag',
      attemptFormLeak: 'input, textarea',
      badSelector: '[unclosed',
    },
  };

  const prepared = run({ operation: 'prepare_reading', siteExtract });
  assert.equal(prepared.blocks.some(b => b.text.includes('two numbers adding to target')), true);
  assert.equal(prepared.blocks.some(b => b.text.includes('Subscribe now')), false);
  assert.deepEqual(prepared.siteFields, {
    difficulty: 'Medium',
    tags: 'Array; Hash Table',
  });
  assert.equal(JSON.stringify(prepared).includes('should-never-leak'), false);
  assert.equal(JSON.stringify(prepared).includes('private-note'), false);
  assert.equal(JSON.stringify(prepared).includes('pw-123'), false);

  const inspected = run({ operation: 'inspect', siteExtract });
  assert.deepEqual(inspected.siteFields, {
    difficulty: 'Medium',
    tags: 'Array; Hash Table',
  });
  assert.equal(inspected.siteFields.attemptFormLeak, undefined);
  assert.equal(JSON.stringify(inspected).includes('pw-123'), false);
});
