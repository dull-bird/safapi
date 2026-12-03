const APP_ID = 'com.dullbird.safari-pi';
const MENU_ID = 'safapi-quote-selection';
const LAUNCH_GENERATION = (globalThis.crypto && typeof globalThis.crypto.randomUUID === 'function')
  ? globalThis.crypto.randomUUID()
  : `${Date.now().toString(16)}-0000-4000-8000-${Math.random().toString(16).slice(2, 14).padEnd(12, '0')}`;

let activeProfileID = 'default';
let syncTimer = null;
let activePollTimer = null;
let activePollUntil = 0;
let quoteNavigationEpoch = 0;

function bumpActivePoll(durationMs = 60000) {
  activePollUntil = Math.max(activePollUntil, Date.now() + durationMs);
  if (activePollTimer) return;
  activePollTimer = setInterval(() => {
    if (Date.now() >= activePollUntil) {
      clearInterval(activePollTimer);
      activePollTimer = null;
      return;
    }
    void pollCommands();
  }, 1500);
}

function sameDocumentURL(a, b) {
  if (typeof a !== 'string' || typeof b !== 'string' || !a || !b) return false;
  try {
    const ua = new URL(a);
    const ub = new URL(b);
    ua.hash = '';
    ub.hash = '';
    return ua.href === ub.href;
  } catch {
    return a.split('#')[0] === b.split('#')[0];
  }
}

function isPublicWebURL(raw) {
  if (typeof raw !== 'string' || !raw) return false;
  try {
    const u = new URL(raw);
    if (u.protocol !== 'http:' && u.protocol !== 'https:') return false;
    if (u.username || u.password) return false;
    const host = u.hostname.toLowerCase();
    if (!host || host === 'localhost' || host.endsWith('.localhost') || host.endsWith('.local')) return false;
    return true;
  } catch {
    return false;
  }
}

async function sendNative(payload) {
  try {
    return await browser.runtime.sendNativeMessage(APP_ID, payload);
  } catch {
    return null;
  }
}

async function syncTabsNow() {
  try {
    const tabs = await browser.tabs.query({});
    const compact = tabs.slice(0, 250).map((t) => ({
      tabID: typeof t.id === 'number' ? t.id : -1,
      windowID: typeof t.windowId === 'number' ? t.windowId : -1,
      index: typeof t.index === 'number' ? t.index : 0,
      url: t.incognito ? '' : String(t.url || ''),
      title: t.incognito ? '' : String(t.title || ''),
      active: Boolean(t.active),
      pinned: Boolean(t.pinned),
      incognito: Boolean(t.incognito),
      status: typeof t.status === 'string' ? t.status : undefined,
    })).filter((t) => t.tabID > 0);

    const reply = await sendNative({
      type: 'sync_tabs',
      launchGeneration: LAUNCH_GENERATION,
      tabs: compact,
    });
    if (reply && typeof reply.profileID === 'string' && reply.profileID) {
      activeProfileID = reply.profileID;
    }
    if (reply && reply.command) {
      await executeNativeCommand(reply.command);
    }
  } catch {
    // Non-fatal; next Safari tab event or alarm retries cleanly.
  }
}

function scheduleSync(delayMs = 120) {
  bumpActivePoll(60000);
  if (syncTimer) clearTimeout(syncTimer);
  syncTimer = setTimeout(() => {
    syncTimer = null;
    void syncTabsNow();
  }, delayMs);
}

async function executeNativeCommand(cmd) {
  if (!cmd || typeof cmd !== 'object' || typeof cmd.id !== 'string') return;
  const respond = (payload) => sendNative({
    type: 'command_result',
    commandID: cmd.id,
    launchGeneration: LAUNCH_GENERATION,
    profileID: activeProfileID,
    ...payload,
  });

  try {
    if (cmd.action === 'sync_now') {
      await syncTabsNow();
      await respond({ ok: true });
      return;
    }

    if (cmd.action === 'open_owned_temp_tab' || cmd.action === 'close_owned_temp_tab') {
      // No mutation without a verified native-window binding, document/edit proof
      // and lifecycle-safe transport. Never interpret URL/index as ownership.
      await respond({ ok: false, closed: false, error: '标签创建与自动清理尚未通过安全验收，未修改任何标签' });
      return;
    }

    await respond({ ok: false, error: '未知扩展指令' });
  } catch (err) {
    await respond({ ok: false, closed: false, error: String(err && err.message ? err.message : '扩展执行失败').slice(0, 200) });
  }
}

async function pollCommands() {
  const reply = await sendNative({ type: 'poll_command' });
  if (reply && typeof reply.profileID === 'string' && reply.profileID) {
    activeProfileID = reply.profileID;
  }
  if (reply && reply.command) {
    await executeNativeCommand(reply.command);
  }
}

function registerContextMenu() {
  try {
    browser.contextMenus.removeAll().catch(() => {}).finally(() => {
      try {
        browser.contextMenus.create({
          id: MENU_ID,
          title: '引用到 SafaPi',
          contexts: ['selection'],
        });
      } catch {
        // Already registered
      }
    });
  } catch {
    // contextMenus unavailable
  }
}

browser.runtime.onInstalled.addListener(() => {
  registerContextMenu();
  scheduleSync(50);
});

browser.runtime.onStartup.addListener(() => {
  registerContextMenu();
  scheduleSync(50);
});

// Fixed activeTab-only evidence read; never executes page/model supplied code.
function captureSelectionEvidence() {
  const selection = window.getSelection();
  const selector = 'input, textarea, select, [contenteditable], [role="textbox"]';
  const editable = (node) => {
    const element = node?.nodeType === 1 ? node : node?.parentElement;
    return Boolean(element?.closest(selector));
  };
  let isEditable = String(document.designMode).toLowerCase() === 'on'
    || !selection || selection.rangeCount !== 1
    || editable(document.activeElement) || editable(selection?.anchorNode) || editable(selection?.focusNode);
  // Endpoints outside an editor do not prove the selected range excludes its draft.
  // Reject mixed/document-wide selections intersecting any editable/form element.
  if (!isEditable) {
    try {
      const nodes = document.querySelectorAll(selector);
      if (nodes.length > 256) isEditable = true;
      else {
        const range = selection.getRangeAt(0);
        isEditable = Array.from(nodes).some(node => range.intersectsNode(node));
      }
    } catch { isEditable = true; }
  }
  return { url: location.href, quote: String(selection || '').trim(), isEditable };
}

browser.contextMenus.onClicked.addListener(async (info, tab) => {
  if (info.menuItemId !== MENU_ID || info.editable) return;
  if (!tab || tab.incognito || typeof tab.id !== 'number' || tab.id <= 0) return;
  // Subframe attribution requires independent frame/document identity; reject for now.
  if ((info.frameId !== undefined && info.frameId !== 0) || (info.frameUrl && info.frameUrl !== info.pageUrl)) return;
  const quote = String(info.selectionText || '').trim();
  const url = String(info.pageUrl || '').trim();
  if (!quote || quote.length > 8000 || !isPublicWebURL(url)) return;
  if (!browser.scripting?.executeScript) return;
  const navigationEpoch = quoteNavigationEpoch;
  try {
    const before = await browser.tabs.get(tab.id);
    if (before.incognito || before.url !== url) return;
    const results = await browser.scripting.executeScript({
      target: { tabId: tab.id, frameIds: [0] },
      func: captureSelectionEvidence,
    });
    const evidence = results?.length === 1 && results[0].frameId === 0 ? results[0].result : null;
    const documentID = results?.[0]?.documentId;
    if (!evidence || evidence.isEditable !== false || evidence.url !== url || evidence.quote !== quote) return;
    // If Safari does not supply document identity, continuity is unproven: do not persist a receipt.
    if (typeof documentID !== 'string' || !documentID || documentID.length > 256) return;
    const confirmation = await browser.scripting.executeScript({
      target: { tabId: tab.id, frameIds: [0] },
      func: captureSelectionEvidence,
    });
    if (confirmation?.length !== 1 || confirmation[0].documentId !== documentID
        || confirmation[0].frameId !== 0 || confirmation[0].result?.isEditable !== false
        || confirmation[0].result?.url !== url || confirmation[0].result?.quote !== quote) return;
    const after = await browser.tabs.get(tab.id);
    if (after.incognito || after.url !== url || navigationEpoch !== quoteNavigationEpoch) return;
    await sendNative({
      type: 'quote_selection',
      launchGeneration: LAUNCH_GENERATION,
      tabID: tab.id,
      url,
      title: String(after.title || '').slice(0, 240),
      quote,
      isEditable: false,
      selectionVerified: true,
      documentID,
    });
  } catch {
    // Missing activeTab permission, navigation or closed tab: do not expand permissions/retry.
  }
});

browser.tabs.onCreated.addListener(() => scheduleSync(120));
browser.tabs.onRemoved.addListener(() => { quoteNavigationEpoch += 1; scheduleSync(120); });
browser.tabs.onActivated.addListener(() => scheduleSync(60));
browser.tabs.onMoved.addListener(() => scheduleSync(120));
browser.tabs.onAttached.addListener(() => scheduleSync(120));
browser.tabs.onDetached.addListener(() => scheduleSync(120));
browser.tabs.onUpdated.addListener((_tabId, changeInfo) => {
  if (changeInfo.url || changeInfo.status === 'loading') quoteNavigationEpoch += 1;
  if (changeInfo.url || changeInfo.title || changeInfo.pinned !== undefined || changeInfo.status === 'complete') {
    scheduleSync(120);
  }
});

if (browser.alarms) {
  browser.alarms.create('safapi-poll', { periodInMinutes: 0.25 });
  browser.alarms.onAlarm.addListener((alarm) => {
    if (alarm.name === 'safapi-poll') {
      void pollCommands();
      void syncTabsNow();
    }
  });
}

registerContextMenu();
scheduleSync(80);

if (typeof globalThis.__safapiExport === 'function') {
  globalThis.__safapiExport({
    LAUNCH_GENERATION,
    MENU_ID,
    sameDocumentURL,
    isPublicWebURL,
    syncTabsNow,
    executeNativeCommand,
    pollCommands,
    registerContextMenu,
    captureSelectionEvidence,
    stopTimers() {
      if (syncTimer) { clearTimeout(syncTimer); syncTimer = null; }
      if (activePollTimer) { clearInterval(activePollTimer); activePollTimer = null; }
      activePollUntil = 0;
    },
  });
}
