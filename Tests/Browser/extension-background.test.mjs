import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import path from 'node:path';
import test from 'node:test';
import vm from 'node:vm';
import { JSDOM } from 'jsdom';

const BG_PATH = path.resolve('Extension/SafaPiExtension/Resources/background.js');

function loadExtensionHarness(initialTabs = []) {
  const tabs = initialTabs.map((t) => ({ ...t }));
  const nativeMessages = [];
  const createdMenus = [];
  const removedTabIds = [];
  const listeners = {
    onInstalled: [],
    onStartup: [],
    onMenuClicked: [],
    onCreated: [],
    onRemoved: [],
    onActivated: [],
    onMoved: [],
    onAttached: [],
    onDetached: [],
    onUpdated: [],
    onAlarm: [],
  };

  let nextTabId = 900;
  let nextNativeReply = { ok: true, profileID: 'profile-1' };
  let evidence = { url: 'https://example.org/paper', quote: 'Important finding', isEditable: false };
  let failScript = false;
  let documentID = 'document-1';
  let scriptHook = null;
  let scriptCount = 0;

  const browser = {
    runtime: {
      onInstalled: { addListener: (fn) => listeners.onInstalled.push(fn) },
      onStartup: { addListener: (fn) => listeners.onStartup.push(fn) },
      async sendNativeMessage(appId, payload) {
        nativeMessages.push({ appId, payload });
        if (typeof nextNativeReply === 'function') return nextNativeReply(payload);
        return nextNativeReply;
      },
    },
    contextMenus: {
      async removeAll() {},
      create(item) { createdMenus.push(item); },
      onClicked: { addListener: (fn) => listeners.onMenuClicked.push(fn) },
    },
    windows: {
      async getLastFocused() { return { id: 7, incognito: false }; },
    },
    scripting: {
      async executeScript(options) {
        assert.equal(typeof options.func, 'function');
        assert.equal(options.target.frameIds[0], 0);
        if (failScript) throw new Error('activeTab permission denied');
        const result = [{ frameId: 0, documentId: documentID, result: evidence }];
        if (scriptHook) scriptHook(++scriptCount);
        return result;
      },
    },
    tabs: {
      async query() { return tabs.map((t) => ({ ...t })); },
      async get(id) {
        const found = tabs.find((t) => t.id === id);
        if (!found) throw new Error('No tab with id ' + id);
        return { ...found };
      },
      async create(opts) {
        const tab = {
          id: nextTabId++,
          windowId: opts.windowId ?? 7,
          index: tabs.length,
          url: opts.url,
          title: '',
          active: Boolean(opts.active),
          pinned: false,
          incognito: false,
          status: 'loading',
        };
        tabs.push(tab);
        return { ...tab };
      },
      async remove(id) {
        const idx = tabs.findIndex((t) => t.id === id);
        if (idx >= 0) tabs.splice(idx, 1);
        removedTabIds.push(id);
      },
      onCreated: { addListener: (fn) => listeners.onCreated.push(fn) },
      onRemoved: { addListener: (fn) => listeners.onRemoved.push(fn) },
      onActivated: { addListener: (fn) => listeners.onActivated.push(fn) },
      onMoved: { addListener: (fn) => listeners.onMoved.push(fn) },
      onAttached: { addListener: (fn) => listeners.onAttached.push(fn) },
      onDetached: { addListener: (fn) => listeners.onDetached.push(fn) },
      onUpdated: { addListener: (fn) => listeners.onUpdated.push(fn) },
    },
    alarms: {
      create() {},
      onAlarm: { addListener: (fn) => listeners.onAlarm.push(fn) },
    },
  };

  let exported = null;
  const sandbox = {
    browser,
    URL,
    Date,
    Math,
    Boolean,
    String,
    crypto: globalThis.crypto,
    setTimeout,
    clearTimeout,
    setInterval,
    clearInterval,
    __safapiExport(api) { exported = api; },
  };
  sandbox.globalThis = sandbox;
  vm.createContext(sandbox);
  vm.runInContext(readFileSync(BG_PATH, 'utf8'), sandbox, { filename: BG_PATH });
  assert.ok(exported, 'Expected background.js test export');

  return {
    api: exported,
    tabs,
    nativeMessages,
    createdMenus,
    removedTabIds,
    listeners,
    setNativeReply(r) { nextNativeReply = r; },
    setEvidence(value) { evidence = value; },
    denyScript() { failScript = true; },
    setDocumentID(value) { documentID = value; },
    onScript(fn) { scriptHook = fn; scriptCount = 0; },
    useDocument(window) { sandbox.window = window; sandbox.document = window.document; sandbox.location = window.location; },
    cleanup() { exported.stopTimers(); },
  };
}

test('background registers selection context menu and redacts incognito tabs during sync', async () => {
  const h = loadExtensionHarness([
    { id: 10, windowId: 1, index: 0, url: 'https://example.org/pub', title: 'Public', active: true, pinned: false, incognito: false },
    { id: 11, windowId: 2, index: 0, url: 'https://secret.example.org/private', title: 'Private', active: true, pinned: false, incognito: true },
  ]);
  try {
    await new Promise((r) => setTimeout(r, 20));
    assert.ok(h.createdMenus.some((m) => m.id === h.api.MENU_ID && m.title === '引用到 SafaPi' && m.contexts.includes('selection')));

    h.nativeMessages.length = 0;
    await h.api.syncTabsNow();
    const sync = h.nativeMessages.find((m) => m.payload.type === 'sync_tabs');
    assert.ok(sync);
    assert.equal(sync.appId, 'com.dullbird.safari-pi');
    assert.equal(sync.payload.tabs.length, 2);
    const priv = sync.payload.tabs.find((t) => t.tabID === 11);
    assert.equal(priv.incognito, true);
    assert.equal(priv.url, '');
    assert.equal(priv.title, '');
  } finally {
    h.cleanup();
  }
});

test('context menu quote rejects editable fields, incognito tabs, and private URLs', async () => {
  const h = loadExtensionHarness([{ id: 15, incognito: false, url: 'https://example.org/paper', title: 'Paper' }]);
  try {
    h.nativeMessages.length = 0;
    const handler = h.listeners.onMenuClicked[0];
    assert.ok(handler);

    // Editable field rejected
    await handler(
      { menuItemId: h.api.MENU_ID, editable: true, selectionText: 'draft', pageUrl: 'https://example.org/a' },
      { id: 10, incognito: false, url: 'https://example.org/a', title: 'A' }
    );
    // Incognito rejected
    await handler(
      { menuItemId: h.api.MENU_ID, editable: false, selectionText: 'secret', pageUrl: 'https://example.org/a' },
      { id: 11, incognito: true, url: 'https://example.org/a', title: 'A' }
    );
    // Localhost rejected
    await handler(
      { menuItemId: h.api.MENU_ID, editable: false, selectionText: 'local', pageUrl: 'http://localhost:8080/a' },
      { id: 12, incognito: false, url: 'http://localhost:8080/a', title: 'Local' }
    );
    assert.equal(h.nativeMessages.filter((m) => m.payload.type === 'quote_selection').length, 0);

    // Valid public selection delivers quote_selection receipt
    await handler(
      { menuItemId: h.api.MENU_ID, editable: false, selectionText: '  Important finding  ', pageUrl: 'https://example.org/paper' },
      { id: 15, incognito: false, url: 'https://example.org/paper', title: 'Paper' }
    );
    const quoteMsg = h.nativeMessages.find((m) => m.payload.type === 'quote_selection');
    assert.ok(quoteMsg);
    assert.equal(quoteMsg.payload.tabID, 15);
    assert.equal(quoteMsg.payload.quote, 'Important finding');
    assert.equal(quoteMsg.payload.isEditable, false);
    assert.equal(quoteMsg.payload.launchGeneration, h.api.LAUNCH_GENERATION);
  } finally {
    h.cleanup();
  }
});

test('fixed selection probe distinguishes document text from editable selection', () => {
  const h = loadExtensionHarness();
  const dom = new JSDOM('<p>Public finding</p><div contenteditable="true">Unsaved draft</div>', { url: 'https://example.org/paper' });
  try {
    h.useDocument(dom.window);
    for (const [selector, expectedEditable] of [['p', false], ['div', true]]) {
      const range = dom.window.document.createRange();
      range.selectNodeContents(dom.window.document.querySelector(selector));
      dom.window.getSelection().removeAllRanges();
      dom.window.getSelection().addRange(range);
      const evidence = h.api.captureSelectionEvidence();
      assert.equal(evidence.url, 'https://example.org/paper');
      assert.equal(evidence.isEditable, expectedEditable);
      assert.equal(evidence.quote, expectedEditable ? 'Unsaved draft' : 'Public finding');
    }
    // Both endpoints are noneditable body, but the range includes an embedded draft.
    const mixed = dom.window.document.createRange();
    mixed.selectNodeContents(dom.window.document.body);
    dom.window.getSelection().removeAllRanges();
    dom.window.getSelection().addRange(mixed);
    assert.equal(h.api.captureSelectionEvidence().isEditable, true);
    const ordinary = dom.window.document.createRange();
    ordinary.selectNodeContents(dom.window.document.querySelector('p'));
    dom.window.getSelection().removeAllRanges();
    dom.window.getSelection().addRange(ordinary);
    dom.window.document.designMode = 'on';
    assert.equal(h.api.captureSelectionEvidence().isEditable, true);
  } finally { h.cleanup(); dom.window.close(); }
});

test('extension mutations are denied even for inactive same-URL tabs or forged ownership', async () => {
  const h = loadExtensionHarness([
    { id: 23, windowId: 7, index: 3, url: 'https://example.org/temp', active: false, pinned: false, incognito: false },
  ]);
  try {
    await h.api.syncTabsNow();
    const originalCount = h.tabs.length;
    for (const action of ['open_owned_temp_tab', 'close_owned_temp_tab']) {
      await h.api.executeNativeCommand({
        id: 'cmd-' + action, action, tabID: 23, url: 'https://example.org/temp',
        expectedGeneration: h.api.LAUNCH_GENERATION, expectedProfile: 'profile-1',
        expectedURL: 'https://example.org/temp',
      });
      assert.equal(h.nativeMessages.at(-1).payload.ok, false);
      assert.equal(h.nativeMessages.at(-1).payload.closed, false);
    }
    assert.equal(h.tabs.length, originalCount);
    assert.deepEqual(h.removedTabIds, []);
  } finally { h.cleanup(); }
});

test('quote read fails closed on frames, changed selection, navigation, editable evidence and denied permission', async () => {
  const h = loadExtensionHarness([
    { id: 15, incognito: false, url: 'https://example.org/paper', title: 'Paper' },
  ]);
  try {
    const click = h.listeners.onMenuClicked[0];
    const info = { menuItemId: h.api.MENU_ID, editable: false, selectionText: 'Important finding', pageUrl: 'https://example.org/paper' };
    const tab = { ...h.tabs[0] };
    for (const variant of [
      { ...info, frameId: 2 },
      { ...info, frameUrl: 'https://other.example/frame' },
    ]) await click(variant, tab);
    for (const evidence of [
      { url: info.pageUrl, quote: 'Changed selection', isEditable: false },
      { url: info.pageUrl, quote: info.selectionText, isEditable: true },
      { url: 'https://example.org/new', quote: info.selectionText, isEditable: false },
    ]) {
      h.setEvidence(evidence);
      await click(info, tab);
    }
    h.setEvidence({ url: info.pageUrl, quote: info.selectionText, isEditable: false });
    h.tabs[0].url = 'https://example.org/elsewhere';
    await click(info, tab);
    h.tabs[0].url = info.pageUrl;
    h.denyScript();
    await click(info, tab);
    assert.equal(h.nativeMessages.filter(m => m.payload.type === 'quote_selection').length, 0);
  } finally { h.cleanup(); }
});

test('quote rejects missing document identity, document replacement and observed same-URL reload', async () => {
  const h = loadExtensionHarness([{ id: 15, incognito: false, url: 'https://example.org/paper', title: 'Paper' }]);
  try {
    const click = h.listeners.onMenuClicked[0];
    const info = { menuItemId: h.api.MENU_ID, editable: false, selectionText: 'Important finding', pageUrl: 'https://example.org/paper' };
    const tab = { ...h.tabs[0] };
    h.setDocumentID(undefined);
    await click(info, tab);
    h.setDocumentID('document-1');
    h.onScript(count => { if (count === 1) h.setDocumentID('replacement-document'); });
    await click(info, tab);
    h.setDocumentID('document-1');
    h.onScript(count => { if (count === 1) h.listeners.onUpdated[0](15, { status: 'loading' }); });
    await click(info, tab);
    assert.equal(h.nativeMessages.filter(m => m.payload.type === 'quote_selection').length, 0);
  } finally { h.cleanup(); }
});
