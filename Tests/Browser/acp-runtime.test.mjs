import { test } from 'node:test';
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { mkdtempSync, mkdirSync, realpathSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = resolve(fileURLToPath(new URL('../..', import.meta.url)));
const RUNTIME = join(ROOT, 'Resources/safari-acp-runtime.mjs');
const MCP_SERVER = join(ROOT, 'Resources/safari-mcp-server.mjs');

function createMockAcpScript(dir, { includeOffThinking = false, extraModels = [] } = {}) {
  const path = join(dir, 'mock-acp.mjs');
  const modelOptions = [
    { value: 'gemini-4-neon', name: 'Gemini 4 Neon' },
    { value: 'claude-sonnet-5-5', name: 'Claude Sonnet 5.5' },
    ...extraModels,
  ];
  const thoughtOptions = [
    ...(includeOffThinking ? [{ value: 'off', name: 'Off' }] : []),
    { value: 'low', name: 'Low' },
    { value: 'medium', name: 'Medium' },
    { value: 'high', name: 'High' },
    { value: 'xhigh', name: 'Extra' },
  ];
  writeFileSync(path, `
import { spawn } from 'node:child_process';

let sessionSeq = 0;
let sessionNewCalls = 0;
let mcpProc = null;
let mcpBuf = '';
let mcpReqId = 1;
const mcpWaiters = new Map();

function send(obj) {
  process.stdout.write(JSON.stringify(obj) + '\\n');
}

function callMcp(method, params) {
  const id = mcpReqId++;
  return new Promise((res, rej) => {
    mcpWaiters.set(id, { res, rej });
    mcpProc.stdin.write(JSON.stringify({ jsonrpc: '2.0', id, method, params }) + '\\n');
  });
}

function spawnMcp(serverSpec) {
  if (!serverSpec) return null;
  const env = { ...process.env };
  for (const e of serverSpec.env || []) env[e.name] = e.value;
  mcpProc = spawn(serverSpec.command, serverSpec.args || [], { env, stdio: ['pipe', 'pipe', 'pipe'] });
  mcpProc.stdout.on('data', chunk => {
    mcpBuf += chunk.toString('utf8');
    const lines = mcpBuf.split('\\n');
    mcpBuf = lines.pop() ?? '';
    for (const raw of lines) {
      if (!raw.trim()) continue;
      const msg = JSON.parse(raw);
      const w = mcpWaiters.get(msg.id);
      if (w) {
        mcpWaiters.delete(msg.id);
        if (msg.error) w.rej(msg.error);
        else w.res(msg.result);
      }
    }
  });
  return mcpProc;
}

let acpReqId = 1;
const acpWaiters = new Map();
function requestClient(method, params) {
  const id = 'srv-' + (acpReqId++);
  return new Promise((res, rej) => {
    acpWaiters.set(id, { res, rej });
    send({ jsonrpc: '2.0', id, method, params });
  });
}

let currentModel = 'gemini-4-neon';
let currentThought = 'high';
function configOptions() {
  return [
    {
      id: 'model',
      name: 'Model',
      category: 'model',
      type: 'select',
      currentValue: currentModel,
      options: ${JSON.stringify(modelOptions)},
    },
    {
      id: 'thought_level',
      name: 'Thinking Level',
      category: 'thought_level',
      type: 'select',
      currentValue: currentThought,
      options: ${JSON.stringify(thoughtOptions)},
    },
  ];
}

let stdinBuf = '';
process.stdin.on('data', chunk => {
  stdinBuf += chunk.toString('utf8');
  const lines = stdinBuf.split('\\n');
  stdinBuf = lines.pop() ?? '';
  for (const raw of lines) {
    if (!raw.trim()) continue;
    const msg = JSON.parse(raw);
    if (msg.id && acpWaiters.has(msg.id)) {
      const w = acpWaiters.get(msg.id);
      acpWaiters.delete(msg.id);
      w.res(msg.result);
      continue;
    }
    void handle(msg);
  }
});

async function handle(msg) {
  const { id, method, params } = msg;
  if (method === 'initialize') {
    send({
      jsonrpc: '2.0',
      id,
      result: {
        protocolVersion: 1,
        agentCapabilities: { loadSession: true, sessionCapabilities: { resume: {}, close: {} } },
        agentInfo: { name: 'Mock ACP', version: '1.0' },
      },
    });
    return;
  }
  if (method === 'session/new') {
    sessionNewCalls++;
    const sid = 'sess-' + (++sessionSeq);
    if (!mcpProc && Array.isArray(params?.mcpServers) && params.mcpServers.length) {
      spawnMcp(params.mcpServers[0]);
      // Test server/discover -32601 fallback + standard initialize & tools/list
      await assertDiscoverFallbackAndList();
    }
    send({ jsonrpc: '2.0', id, result: { sessionId: sid, configOptions: configOptions() } });
    return;
  }
  if (method === 'session/resume' || method === 'session/load' || method === 'session/close') {
    send({ jsonrpc: '2.0', id, result: {} });
    return;
  }
  if (method === 'session/set_config_option') {
    if (params.configId === 'model') currentModel = params.value;
    if (params.configId === 'thought_level') currentThought = params.value;
    send({ jsonrpc: '2.0', id, result: { configOptions: configOptions() } });
    return;
  }
  if (method === 'session/prompt') {
    const sid = params.sessionId;
    const promptText = params.prompt?.[0]?.text || '';
    if (promptText.includes('translate_batch_probe') || promptText.includes('[Host-approved webpage paragraphs to translate')) {
      const m = promptText.match(/"id":"([^"]+)"/);
      const blockId = m ? m[1] : 'b1';
      send({
        jsonrpc: '2.0',
        method: 'session/update',
        params: {
          sessionId: sid,
          update: {
            sessionUpdate: 'agent_message_chunk',
            content: {
              type: 'text',
              text: JSON.stringify({
                t: { [blockId]: '译:' + currentModel + ':' + currentThought + ':new=' + sessionNewCalls + ':sid=' + sid },
              }),
            },
          },
        },
      });
      send({ jsonrpc: '2.0', id, result: { stopReason: 'end_turn', usage: { inputTokens: 8, outputTokens: 12, totalTokens: 20 } } });
      return;
    }
    if (promptText.includes('陪读准备资料')) {
      send({
        jsonrpc: '2.0',
        method: 'session/update',
        params: {
          sessionId: sid,
          update: {
            sessionUpdate: 'agent_message_chunk',
            content: {
              type: 'text',
              text: JSON.stringify({
                intro: '页面讲了缓存失效机制与TTL配置。',
                videoPrompts: [],
                pageHighlights: [],
                suggestedActions: [{ label: '总结要点', prompt: '请总结这页的核心参数', needsClarification: false }],
              }),
            },
          },
        },
      });
      send({ jsonrpc: '2.0', id, result: { stopReason: 'end_turn', usage: { inputTokens: 10, outputTokens: 20, totalTokens: 30 } } });
      return;
    }

    if (promptText === 'Trigger denied non-safapi tool') {
      const foreignPerm = await requestClient('session/request_permission', {
        sessionId: sid,
        toolCall: { toolCallId: 'tc-foreign', name: 'mcp_other_safari_current_tab', title: 'Run mcp_other_safari_current_tab', kind: 'other' },
        options: [{ optionId: 'allow', kind: 'allow_once' }, { optionId: 'deny', kind: 'reject_once' }],
      });
      const foreignRejected = foreignPerm?.outcome?.optionId === 'deny';
      send({ jsonrpc: '2.0', method: 'session/update', params: { sessionId: sid, update: { sessionUpdate: 'agent_thought_chunk', content: { type: 'text', text: 'Aborted after foreign=' + foreignRejected } } } });
      send({ jsonrpc: '2.0', id, result: { stopReason: 'end_turn', usage: { inputTokens: 5, outputTokens: 2, totalTokens: 7 } } });
      return;
    }

    // 1. Verify dangerous shell tool and foreign MCP server tool are REJECTED by permission gate
    const shellPerm = await requestClient('session/request_permission', {
      sessionId: sid,
      toolCall: { toolCallId: 'tc-bad', title: 'run_command', kind: 'execute' },
      options: [{ optionId: 'allow', kind: 'allow_once' }, { optionId: 'reject', kind: 'reject_once' }],
    });
    const shellRejected = shellPerm?.outcome?.optionId === 'reject';

    const foreignPerm = await requestClient('session/request_permission', {
      sessionId: sid,
      toolCall: { toolCallId: 'tc-foreign', name: 'mcp_other_safari_current_tab', title: 'Run mcp_other_safari_current_tab', kind: 'other' },
      options: [{ optionId: 'allow', kind: 'allow_once' }, { optionId: 'reject', kind: 'reject_once' }],
    });
    const foreignRejected = foreignPerm?.outcome?.optionId === 'reject';

    // 2. Verify BOTH real agy acp single-underscore (mcp_safapi_* + Run ... title) AND double-underscore (mcp__safapi__*) are APPROVED
    const agyTabPerm = await requestClient('session/request_permission', {
      sessionId: sid,
      toolCall: { toolCallId: 'tc-agy', name: 'mcp_safapi_safari_current_tab', title: 'Run mcp_safapi_safari_current_tab', kind: 'other' },
      options: [{ optionId: 'allow', kind: 'allow_once' }, { optionId: 'reject', kind: 'reject_once' }],
    });
    const agyTabAllowed = agyTabPerm?.outcome?.optionId === 'allow';

    const tabPerm = await requestClient('session/request_permission', {
      sessionId: sid,
      toolCall: { toolCallId: 'tc-good', title: 'mcp__safapi__safari_current_tab', kind: 'read' },
      options: [{ optionId: 'allow', kind: 'allow_once' }, { optionId: 'reject', kind: 'reject_once' }],
    });
    const tabAllowed = tabPerm?.outcome?.optionId === 'allow';

    const a2uiPerm = await requestClient('session/request_permission', {
      sessionId: sid,
      toolCall: { toolCallId: 'tc-a2ui', name: 'mcp_safapi_safari_a2ui', title: 'Run mcp_safapi_safari_a2ui', kind: 'other' },
      options: [{ optionId: 'allow', kind: 'allow_once' }, { optionId: 'reject', kind: 'reject_once' }],
    });
    const a2uiAllowed = a2uiPerm?.outcome?.optionId === 'allow';

    send({ jsonrpc: '2.0', method: 'session/update', params: { sessionId: sid, update: { sessionUpdate: 'agent_thought_chunk', content: { type: 'text', text: 'Checking active tab.' } } } });
    send({ jsonrpc: '2.0', method: 'session/update', params: { sessionId: sid, update: { sessionUpdate: 'tool_call', toolCallId: 'tc-good', name: 'mcp_safapi_safari_current_tab', title: 'Run mcp_safapi_safari_current_tab', rawInput: { includeContent: false, toolSummary: 'Get tab' } } } });
    const mcpResult = await callMcp('tools/call', { name: 'safari_current_tab', arguments: { includeContent: false, toolSummary: 'Get tab' } });
    send({ jsonrpc: '2.0', method: 'session/update', params: { sessionId: sid, update: { sessionUpdate: 'tool_call_update', toolCallId: 'tc-good', status: 'completed', content: mcpResult.content } } });

    const a2uiResult = await callMcp('tools/call', {
      name: 'safari_a2ui',
      arguments: {
        action: 'render',
        surfaceId: 'demo-card',
        title: 'Demo',
        components: [{ id: 'root', component: 'Text', text: 'Hello A2UI' }],
      },
    });

    const replyText = 'shellRejected=' + shellRejected + ',foreignRejected=' + foreignRejected + ',agyTabAllowed=' + agyTabAllowed + ',tabAllowed=' + tabAllowed + ',a2uiAllowed=' + a2uiAllowed + ',a2ui=' + a2uiResult.content[0].text + ',tab=' + mcpResult.content[0].text;
    send({ jsonrpc: '2.0', method: 'session/update', params: { sessionId: sid, update: { sessionUpdate: 'agent_message_chunk', content: { type: 'text', text: replyText } } } });
    send({ jsonrpc: '2.0', id, result: { stopReason: 'end_turn', usage: { inputTokens: 12, outputTokens: 18, totalTokens: 30 } } });
  }
}

async function assertDiscoverFallbackAndList() {
  let discoverThrew = false;
  try {
    await callMcp('server/discover', {});
  } catch (err) {
    discoverThrew = err?.code === -32601;
  }
  if (!discoverThrew) throw new Error('Expected server/discover -32601');
  await callMcp('initialize', { protocolVersion: '2025-11-25', capabilities: {} });
  const listed = await callMcp('tools/list', {});
  if (!listed?.tools?.some(t => t.name === 'safari_current_tab')) {
    throw new Error('safari_current_tab missing from MCP tools/list');
  }
  if (!listed?.tools?.some(t => t.name === 'safari_a2ui')) {
    throw new Error('safari_a2ui missing from MCP tools/list');
  }
}
`);
  return path;
}

test('safari-acp-runtime bridges ACP models, MCP tool calls, permission gating, scopes, and intro', async () => {
  const work = mkdtempSync(join(tmpdir(), 'safapi-acp-test-'));
  try {
    const mockAcp = createMockAcpScript(work);
    const proc = spawn(process.execPath, [
      RUNTIME,
      '--acp-command', process.execPath,
      '--acp-args-json', JSON.stringify([mockAcp]),
      '--provider-id', 'antigravity',
      '--app-model', 'gemini-4-neon',
      '--app-thinking', 'high',
      '--system-prompt', 'You are SafaPi.',
      '--session-dir', work,
      '--mcp-server', MCP_SERVER,
    ], { stdio: ['pipe', 'pipe', 'pipe'] });

    const records = [];
    const waiters = [];
    let lastCurrentTabArgs = null;
    let buf = '';
    proc.stdout.on('data', chunk => {
      buf += chunk.toString('utf8');
      const lines = buf.split('\n');
      buf = lines.pop() ?? '';
      for (const raw of lines) {
        if (!raw.trim()) continue;
        const rec = JSON.parse(raw);
        records.push(rec);
        // Auto-answer host safari-pi/1 requests
        if (rec.type === 'extension_ui_request' && rec.method === 'input') {
          const payload = JSON.parse(rec.title);
          let responseData = {};
          if (payload.operation === 'current_tab') {
            lastCurrentTabArgs = payload.args;
            responseData = { title: 'Test Page', url: 'https://example.org' };
          }
          else if (payload.operation === 'a2ui') {
            responseData = { protocol: 'a2ui/1.0', surfaceId: payload.args?.surfaceId || 'main', appliedMessages: 2 };
          }
          else if (payload.operation === 'ping') responseData = { pong: true };
          else if (payload.operation === 'intro_context') {
            responseData = {
              scope: payload.args.scope,
              url: 'https://example.org',
              documentId: 'doc-1',
              title: 'Caching',
              siteType: 'general',
              excerpts: ['Cache invalidation guide'],
            };
          } else if (payload.operation === 'intro_validate') {
            responseData = { valid: true };
          }
          proc.stdin.write(JSON.stringify({
            type: 'extension_ui_response',
            id: rec.id,
            value: JSON.stringify({ ok: true, data: responseData }),
          }) + '\n');
        }
        for (let i = waiters.length - 1; i >= 0; i--) {
          if (waiters[i].pred(rec)) {
            const w = waiters.splice(i, 1)[0];
            w.res(rec);
          }
        }
      }
    });

    const waitFor = (pred, timeoutMs = 8000) => {
      const existing = records.find(pred);
      if (existing) return Promise.resolve(existing);
      return new Promise((res, rej) => {
        const timer = setTimeout(() => rej(new Error('Timed out waiting for RPC record')), timeoutMs);
        waiters.push({
          pred,
          res: r => { clearTimeout(timer); res(r); },
        });
      });
    };

    const sendCmd = async (id, obj) => {
      proc.stdin.write(JSON.stringify({ id, ...obj }) + '\n');
      return await waitFor(r => r.type === 'response' && r.id === id);
    };

    const stateRes = await sendCmd('r1', { type: 'get_state' });
    assert.equal(stateRes.success, true);
    assert.equal(stateRes.data.model.provider, 'antigravity');
    assert.equal(stateRes.data.model.id, 'gemini-4-neon');
    assert.equal(stateRes.data.thinkingLevel, 'high');

    const modelsRes = await sendCmd('r2', { type: 'get_available_models' });
    assert.equal(modelsRes.data.models.length, 2);

    const thinkRes = await sendCmd('r3', { type: 'get_available_thinking_levels' });
    assert.deepEqual(thinkRes.data.levels, ['low', 'medium', 'high', 'xhigh']);

    // Capabilities check
    await sendCmd('r4', { type: 'prompt', message: '/safapi-capabilities' });
    const capNotify = await waitFor(r => r.type === 'extension_ui_request' && r.method === 'notify' && r.message?.includes('safapi-capabilities/1'));
    const capPayload = JSON.parse(capNotify.message);
    assert.equal(capPayload.tools.length, 30);
    assert.ok(capPayload.tools.some(t => t.name === 'workspace_list'));
    assert.ok(capPayload.tools.some(t => t.name === 'workspace_run_command'));
    assert.ok(capPayload.tools.some(t => t.name === 'safari_navigate_tab'));
    assert.ok(capPayload.tools.some(t => t.name === 'safari_click_element'));
    assert.ok(capPayload.tools.some(t => t.name === 'safari_scroll_page'));
    const a2uiTool = capPayload.tools.find(t => t.name === 'safari_a2ui');
    assert.ok(a2uiTool);
    assert.ok(a2uiTool.description.includes('Proactively'));
    assert.ok(a2uiTool.description.includes('Never wait for the user to mention "A2UI"'));
    assert.ok(capPayload.tools.some(t => t.name === 'safari_translate_page'));

    // Scope switch check
    const scopeUUID = '11111111-1111-4111-8111-111111111111';
    await sendCmd('r5', { type: 'prompt', message: `/safapi-scope ${scopeUUID}` });
    const scopeNotify = await waitFor(r => r.type === 'extension_ui_request' && r.method === 'notify' && r.message?.includes('safapi-scope/1'));
    const scopePayload = JSON.parse(scopeNotify.message);
    assert.equal(scopePayload.id, scopeUUID);
    assert.equal(scopePayload.ephemeral, false);

    // Prompt + permission gate + MCP execution + streaming deltas
    const promptAck = await sendCmd('r6', { type: 'prompt', message: 'Check current tab' });
    assert.equal(promptAck.data.disposition, 'started');
    await waitFor(r => r.type === 'agent_settled');
    const toolStart = records.find(r => r.type === 'tool_execution_start');
    assert.equal(toolStart?.toolName, 'safari_current_tab');
    assert.equal(lastCurrentTabArgs?.toolSummary, undefined);
    const assistantEnd = records.find(r => r.type === 'message_end' && r.message?.role === 'assistant');
    assert.ok(assistantEnd);
    const textBlock = assistantEnd.message.content.find(b => b.type === 'text')?.text || '';
    assert.ok(textBlock.includes('shellRejected=true'));
    assert.ok(textBlock.includes('foreignRejected=true'));
    assert.ok(textBlock.includes('agyTabAllowed=true'));
    assert.ok(textBlock.includes('tabAllowed=true'));
    assert.ok(textBlock.includes('a2uiAllowed=true'));
    assert.ok(textBlock.includes('demo-card'));
    assert.ok(textBlock.includes('https://example.org'));

    // Intro check (must NOT overwrite global thinkingLevel 'high')
    const introNonce = '22222222-2222-4222-8222-222222222222';
    await sendCmd('r7', { type: 'prompt', message: `/safapi-intro prepare ${introNonce}` });
    const introNotify = await waitFor(r => r.type === 'extension_ui_request' && r.method === 'notify' && r.message?.includes('safapi-intro/1'));
    const introPayload = JSON.parse(introNotify.message);
    assert.equal(introPayload.committed, true);
    assert.equal(introPayload.intro, '页面讲了缓存失效机制与TTL配置。');
    const stateAfterIntro = await sendCmd('r7b', { type: 'get_state' });
    assert.equal(stateAfterIntro.data.thinkingLevel, 'high');

    // Empty turn after a denied non-SafaPi tool emits visible warning notify
    const priorSettledCount = records.filter(r => r.type === 'agent_settled').length;
    await sendCmd('r7c', { type: 'prompt', message: 'Trigger denied non-safapi tool' });
    await waitFor(() => records.filter(r => r.type === 'agent_settled').length > priorSettledCount);
    const deniedWarn = await waitFor(r => r.type === 'extension_ui_request' && r.method === 'notify' && r.notifyType === 'warning' && r.message?.includes('已拦截非 SafaPi 工具'));
    assert.ok(deniedWarn.message.includes('mcp_other_safari_current_tab'));

    // Model + thinking change
    const setModelRes = await sendCmd('r8', { type: 'set_model', provider: 'antigravity', modelId: 'claude-sonnet-5-5' });
    assert.equal(setModelRes.success, true);
    const setThinkRes = await sendCmd('r9', { type: 'set_thinking_level', level: 'medium' });
    assert.equal(setThinkRes.success, true);
    const stateAfter = await sendCmd('r10', { type: 'get_state' });
    assert.equal(stateAfter.data.model.id, 'claude-sonnet-5-5');
    assert.equal(stateAfter.data.thinkingLevel, 'medium');

    proc.stdin.end();
    await new Promise(res => proc.once('exit', res));
  } finally {
    rmSync(work, { recursive: true, force: true });
  }
});

test('safari-acp-runtime /safapi-translate applies off thinking, honors preferredModel, and reuses pooled sessions', async () => {
  const work = mkdtempSync(join(tmpdir(), 'safapi-acp-tx-test-'));
  try {
    const mockAcp = createMockAcpScript(work, {
      includeOffThinking: true,
      extraModels: [{ value: 'gemini-3-flash-lite', name: 'Gemini 3 Flash Lite' }],
    });
    const proc = spawn(process.execPath, [
      RUNTIME,
      '--acp-command', process.execPath,
      '--acp-args-json', JSON.stringify([mockAcp]),
      '--provider-id', 'antigravity',
      '--app-model', 'gemini-4-neon',
      '--app-thinking', 'high',
      '--system-prompt', 'You are SafaPi.',
      '--session-dir', work,
      '--mcp-server', MCP_SERVER,
    ], { stdio: ['pipe', 'pipe', 'pipe'] });

    const records = [];
    const waiters = [];
    let currentBatchReply = null;
    let buf = '';
    proc.stdout.on('data', chunk => {
      buf += chunk.toString('utf8');
      const lines = buf.split('\n');
      buf = lines.pop() ?? '';
      for (const raw of lines) {
        if (!raw.trim()) continue;
        const rec = JSON.parse(raw);
        records.push(rec);
        if (rec.type === 'extension_ui_request' && rec.method === 'input') {
          const payload = JSON.parse(rec.title);
          const responseData = payload.operation === 'translate_batch_context' ? currentBatchReply : {};
          proc.stdin.write(JSON.stringify({
            type: 'extension_ui_response',
            id: rec.id,
            value: JSON.stringify({ ok: true, data: responseData }),
          }) + '\n');
        }
        for (let i = waiters.length - 1; i >= 0; i--) {
          if (waiters[i].pred(rec)) {
            const w = waiters.splice(i, 1)[0];
            w.res(rec);
          }
        }
      }
    });

    const waitFor = (pred, timeoutMs = 8000) => {
      const existing = records.find(pred);
      if (existing) return Promise.resolve(existing);
      return new Promise((res, rej) => {
        const timer = setTimeout(() => rej(new Error('Timed out waiting for RPC record')), timeoutMs);
        waiters.push({ pred, res: r => { clearTimeout(timer); res(r); } });
      });
    };
    const sendCmd = async (id, obj) => {
      proc.stdin.write(JSON.stringify({ id, ...obj }) + '\n');
      return await waitFor(r => r.type === 'response' && r.id === id);
    };

    // Wait for boot ready
    await sendCmd('s0', { type: 'get_state' });

    // Batch 1 (auto): selects gemini-3-flash-lite + thought_level=off, creates pooled session
    const n1 = '11111111-1111-4111-8111-111111111101';
    currentBatchReply = {
      scope: 'standalone',
      url: 'https://example.org',
      documentId: 'doc-1',
      targetLanguage: 'Simplified Chinese (简体中文)',
      preferredModel: 'auto',
      blocks: [{ elementId: 'b1', kind: 'p', text: 'First paragraph' }],
    };
    await sendCmd('t1', { type: 'prompt', message: `/safapi-translate batch ${n1}` });
    const res1 = JSON.parse((await waitFor(r => r.type === 'extension_ui_request' && r.method === 'notify' && r.message?.includes(n1))).message);
    assert.equal(res1.status, 'ok');
    assert.equal(res1.model, 'Gemini 3 Flash Lite');
    assert.match(res1.translations[0].text, /^译:gemini-3-flash-lite:off:new=2:sid=sess-2$/);

    // Batch 2 (auto): must REUSE pooled sess-2 with zero extra session/new call!
    const n2 = '11111111-1111-4111-8111-111111111102';
    currentBatchReply = {
      scope: 'standalone',
      url: 'https://example.org',
      documentId: 'doc-1',
      targetLanguage: 'Simplified Chinese (简体中文)',
      preferredModel: 'auto',
      blocks: [{ elementId: 'b2', kind: 'p', text: 'Second paragraph' }],
    };
    await sendCmd('t2', { type: 'prompt', message: `/safapi-translate batch ${n2}` });
    const res2 = JSON.parse((await waitFor(r => r.type === 'extension_ui_request' && r.method === 'notify' && r.message?.includes(n2))).message);
    assert.equal(res2.status, 'ok');
    assert.match(res2.translations[0].text, /^译:gemini-3-flash-lite:off:new=2:sid=sess-2$/);

    // Batch 3 (explicit preferredModel): uses Claude Sonnet 5.5 + off thinking while leaving main chat model intact
    const n3 = '11111111-1111-4111-8111-111111111103';
    currentBatchReply = {
      scope: 'standalone',
      url: 'https://example.org',
      documentId: 'doc-1',
      targetLanguage: 'Simplified Chinese (简体中文)',
      preferredModel: 'antigravity/claude-sonnet-5-5',
      blocks: [{ elementId: 'b3', kind: 'p', text: 'Third paragraph' }],
    };
    await sendCmd('t3', { type: 'prompt', message: `/safapi-translate batch ${n3}` });
    const res3 = JSON.parse((await waitFor(r => r.type === 'extension_ui_request' && r.method === 'notify' && r.message?.includes(n3))).message);
    assert.equal(res3.status, 'ok');
    assert.equal(res3.model, 'Claude Sonnet 5.5');
    assert.match(res3.translations[0].text, /^译:claude-sonnet-5-5:off:new=3:sid=sess-3$/);

    const stateCheck = await sendCmd('s1', { type: 'get_state' });
    assert.equal(stateCheck.data.model.id, 'gemini-4-neon');
    assert.equal(stateCheck.data.thinkingLevel, 'high');

    // Batch 4 (follow default): uses main chat model gemini-4-neon with thought_level=off
    const n4 = '11111111-1111-4111-8111-111111111104';
    currentBatchReply = {
      scope: 'standalone',
      url: 'https://example.org',
      documentId: 'doc-1',
      targetLanguage: 'Simplified Chinese (简体中文)',
      preferredModel: 'follow',
      blocks: [{ elementId: 'b4', kind: 'p', text: 'Fourth paragraph' }],
    };
    await sendCmd('t4', { type: 'prompt', message: `/safapi-translate batch ${n4}` });
    const res4 = JSON.parse((await waitFor(r => r.type === 'extension_ui_request' && r.method === 'notify' && r.message?.includes(n4))).message);
    assert.equal(res4.status, 'ok');
    assert.equal(res4.model, 'Gemini 4 Neon');
    assert.match(res4.translations[0].text, /^译:gemini-4-neon:off:new=4:sid=sess-4$/);

    proc.stdin.end();
    await new Promise(res => proc.once('exit', res));
  } finally {
    rmSync(work, { recursive: true, force: true });
  }
});

test('safari-acp-runtime honors workspace cwd, fs/permission gating, and multimodal prompt blocks', async () => {
  const work = mkdtempSync(join(tmpdir(), 'safapi-acp-ws-test-'));
  const wsDir = join(work, 'ws');
  mkdirSync(wsDir, { recursive: true });
  try {
    const mockPath = join(work, 'mock-ws-acp.mjs');
    writeFileSync(mockPath, `
let seq = 0;
let stdinBuf = '';
let reqSeq = 1;
const waiters = new Map();
function send(obj) { process.stdout.write(JSON.stringify(obj) + '\\n'); }
function callClient(method, params) {
  const id = 'cli-' + (reqSeq++);
  return new Promise((res, rej) => {
    waiters.set(id, { res, rej });
    send({ jsonrpc: '2.0', id, method, params });
  });
}
process.stdin.on('data', c => {
  stdinBuf += c.toString('utf8');
  const lines = stdinBuf.split('\\n');
  stdinBuf = lines.pop() ?? '';
  for (const raw of lines) {
    if (!raw.trim()) continue;
    const msg = JSON.parse(raw);
    if (msg.id && waiters.has(msg.id)) {
      const w = waiters.get(msg.id); waiters.delete(msg.id);
      if (msg.error) w.rej(msg.error); else w.res(msg.result);
      continue;
    }
    void handle(msg);
  }
});
const sessionCwds = [];
async function handle(msg) {
  const { id, method, params } = msg;
  if (method === 'initialize') {
    send({
      jsonrpc: '2.0',
      id,
      result: {
        protocolVersion: 1,
        agentCapabilities: { loadSession: true, promptCapabilities: { image: true } },
      },
    });
    return;
  }
  if (method === 'session/new') {
    const sid = 'ws-sess-' + (++seq);
    sessionCwds.push({ sid, cwd: params.cwd });
    send({ jsonrpc: '2.0', id, result: { sessionId: sid, configOptions: [] } });
    return;
  }
  if (method === 'session/prompt') {
    const sid = params.sessionId;
    const blocks = params.prompt || [];
    const text = blocks.find(b => b.type === 'text')?.text || '';
    if (text.includes('Check unbound fs')) {
      let unboundDenied = false;
      try { await callClient('fs/read_text_file', { path: 'a.txt' }); } catch (e) { unboundDenied = e?.code === -32001; }
      const execPerm = await callClient('session/request_permission', {
        sessionId: sid,
        toolCall: { toolCallId: 'e1', kind: 'execute', title: 'bash' },
        options: [{ optionId: 'allow', kind: 'allow_once' }, { optionId: 'deny', kind: 'reject_once' }],
      });
      send({ jsonrpc: '2.0', method: 'session/update', params: { sessionId: sid, update: { sessionUpdate: 'agent_message_chunk', content: { type: 'text', text: 'unboundDenied=' + unboundDenied + ',execOpt=' + execPerm?.outcome?.optionId } } } });
      send({ jsonrpc: '2.0', id, result: { stopReason: 'end_turn' } });
      return;
    }
    const readRes = await callClient('fs/read_text_file', { path: 'notes.txt', line: 1, limit: 10 });
    await callClient('fs/write_text_file', { path: 'out.txt', content: 'ok' });
    const inReadPerm = await callClient('session/request_permission', {
      sessionId: sid,
      toolCall: { toolCallId: 'r1', kind: 'read', title: 'Read file', locations: [{ path: sessionCwds[sessionCwds.length - 1].cwd + '/notes.txt' }] },
      options: [{ optionId: 'allow', kind: 'allow_once' }, { optionId: 'deny', kind: 'reject_once' }],
    });
    const execPerm = await callClient('session/request_permission', {
      sessionId: sid,
      toolCall: { toolCallId: 'x1', kind: 'execute', title: 'Run swift test' },
      options: [{ optionId: 'allow', kind: 'allow_once' }, { optionId: 'deny', kind: 'reject_once' }],
    });
    const imgCount = blocks.filter(b => b.type === 'image').length;
    const curCwd = sessionCwds.find(x => x.sid === sid)?.cwd || '';
    send({
      jsonrpc: '2.0',
      method: 'session/update',
      params: {
        sessionId: sid,
        update: {
          sessionUpdate: 'agent_message_chunk',
          content: {
            type: 'text',
            text: 'cwd=' + curCwd + ',read=' + readRes.content + ',inReadPerm=' + inReadPerm?.outcome?.optionId + ',execPerm=' + execPerm?.outcome?.optionId + ',imgs=' + imgCount,
          },
        },
      },
    });
    send({ jsonrpc: '2.0', id, result: { stopReason: 'end_turn' } });
  }
}
`);

    const proc = spawn(process.execPath, [
      RUNTIME,
      '--acp-command', process.execPath,
      '--acp-args-json', JSON.stringify([mockPath]),
      '--provider-id', 'claude',
      '--system-prompt', 'Sys',
      '--session-dir', work,
      '--mcp-server', MCP_SERVER,
    ], { stdio: ['pipe', 'pipe', 'pipe'] });

    const records = [];
    const waiters = [];
    let buf = '';
    let lastWriteArgs = null;
    proc.stdout.on('data', chunk => {
      buf += chunk.toString('utf8');
      const lines = buf.split('\n');
      buf = lines.pop() ?? '';
      for (const raw of lines) {
        if (!raw.trim()) continue;
        const rec = JSON.parse(raw);
        records.push(rec);
        if (rec.type === 'extension_ui_request' && rec.method === 'input') {
          const payload = JSON.parse(rec.title);
          let responseData = {};
          if (payload.operation === 'workspace_read') responseData = { content: 'file-body', path: 'notes.txt' };
          else if (payload.operation === 'workspace_write') { lastWriteArgs = payload.args; responseData = { path: payload.args.path }; }
          else if (payload.operation === 'workspace_confirm_acp_tool') responseData = { allowed: true };
          proc.stdin.write(JSON.stringify({
            type: 'extension_ui_response',
            id: rec.id,
            value: JSON.stringify({ ok: true, data: responseData }),
          }) + '\n');
        }
        for (let i = waiters.length - 1; i >= 0; i--) {
          if (waiters[i].pred(rec)) waiters.splice(i, 1)[0].res(rec);
        }
      }
    });

    const waitFor = (pred, timeoutMs = 8000) => {
      const existing = records.find(pred);
      if (existing) return Promise.resolve(existing);
      return new Promise((res, rej) => {
        const t = setTimeout(() => rej(new Error('Timed out waiting for RPC')), timeoutMs);
        waiters.push({ pred, res: r => { clearTimeout(t); res(r); } });
      });
    };
    const sendCmd = async (id, obj) => {
      proc.stdin.write(JSON.stringify({ id, ...obj }) + '\n');
      return await waitFor(r => r.type === 'response' && r.id === id);
    };

    // Unbound check: fs/read_text_file & native execute must fail closed
    await sendCmd('w1', { type: 'prompt', message: 'Check unbound fs' });
    await waitFor(r => r.type === 'agent_settled');
    const unboundMsg = records.filter(r => r.type === 'message_end' && r.message?.role === 'assistant').pop();
    const unboundTxt = unboundMsg.message.content.find(b => b.type === 'text')?.text || '';
    assert.ok(unboundTxt.includes('unboundDenied=true'));
    assert.ok(unboundTxt.includes('execOpt=deny'));

    // Bind workspace folder via /safapi-workspace
    const encodedWs = Buffer.from(wsDir).toString('base64');
    await sendCmd('w2', { type: 'prompt', message: `/safapi-workspace ${encodedWs}` });
    const wsNotify = await waitFor(r => r.type === 'extension_ui_request' && r.method === 'notify' && r.message?.includes('safapi-workspace/1'));
    assert.equal(JSON.parse(wsNotify.message).workspaceCwd, realpathSync(wsDir));

    // Bound prompt with inline image
    const prevSettled = records.filter(r => r.type === 'agent_settled').length;
    await sendCmd('w3', {
      type: 'prompt',
      message: 'Check bound workspace',
      images: [{ type: 'image', data: 'QUJD', mimeType: 'image/png' }],
    });
    await waitFor(() => records.filter(r => r.type === 'agent_settled').length > prevSettled);
    const boundMsg = records.filter(r => r.type === 'message_end' && r.message?.role === 'assistant').pop();
    const boundTxt = boundMsg.message.content.find(b => b.type === 'text')?.text || '';
    assert.ok(boundTxt.includes('cwd=' + realpathSync(wsDir)));
    assert.ok(boundTxt.includes('read=file-body'));
    assert.ok(boundTxt.includes('inReadPerm=allow'));
    assert.ok(boundTxt.includes('execPerm=allow'));
    assert.ok(boundTxt.includes('imgs=1'));
    assert.equal(lastWriteArgs?.path, 'out.txt');
    assert.equal(lastWriteArgs?.content, 'ok');

    proc.stdin.end();
    await new Promise(res => proc.once('exit', res));
  } finally {
    rmSync(work, { recursive: true, force: true });
  }
});

test('safari-acp-runtime omits image blocks and falls back to path note when promptCapabilities.image is false', async () => {
  const work = mkdtempSync(join(tmpdir(), 'safapi-acp-noimg-test-'));
  try {
    const mockPath = join(work, 'mock-noimg-acp.mjs');
    writeFileSync(mockPath, `
let stdinBuf = '';
function send(obj) { process.stdout.write(JSON.stringify(obj) + '\\n'); }
process.stdin.on('data', c => {
  stdinBuf += c.toString('utf8');
  const lines = stdinBuf.split('\\n');
  stdinBuf = lines.pop() ?? '';
  for (const raw of lines) {
    if (!raw.trim()) continue;
    const msg = JSON.parse(raw);
    const { id, method, params } = msg;
    if (method === 'initialize') {
      send({ jsonrpc: '2.0', id, result: { protocolVersion: 1, agentCapabilities: { promptCapabilities: { image: false } } } });
    } else if (method === 'session/new') {
      send({ jsonrpc: '2.0', id, result: { sessionId: 'noimg-1', configOptions: [] } });
    } else if (method === 'session/prompt') {
      const blocks = params.prompt || [];
      const imgCount = blocks.filter(b => b.type === 'image').length;
      const text = blocks.find(b => b.type === 'text')?.text || '';
      const hasNote = text.includes('<attached_files>');
      send({ jsonrpc: '2.0', method: 'session/update', params: { sessionId: 'noimg-1', update: { sessionUpdate: 'agent_message_chunk', content: { type: 'text', text: 'imgs=' + imgCount + ',fallbackNote=' + hasNote } } } });
      send({ jsonrpc: '2.0', id, result: { stopReason: 'end_turn' } });
    }
  }
});
`);
    const proc = spawn(process.execPath, [
      RUNTIME,
      '--acp-command', process.execPath,
      '--acp-args-json', JSON.stringify([mockPath]),
      '--provider-id', 'kimi',
      '--system-prompt', 'Sys',
      '--session-dir', work,
      '--mcp-server', MCP_SERVER,
    ], { stdio: ['pipe', 'pipe', 'pipe'] });

    const records = [];
    const waiters = [];
    let buf = '';
    proc.stdout.on('data', chunk => {
      buf += chunk.toString('utf8');
      const lines = buf.split('\n');
      buf = lines.pop() ?? '';
      for (const raw of lines) {
        if (!raw.trim()) continue;
        const rec = JSON.parse(raw);
        records.push(rec);
        for (let i = waiters.length - 1; i >= 0; i--) {
          if (waiters[i].pred(rec)) waiters.splice(i, 1)[0].res(rec);
        }
      }
    });
    const waitFor = (pred, timeoutMs = 8000) => {
      const existing = records.find(pred);
      if (existing) return Promise.resolve(existing);
      return new Promise((res, rej) => {
        const t = setTimeout(() => rej(new Error('Timed out waiting for RPC')), timeoutMs);
        waiters.push({ pred, res: r => { clearTimeout(t); res(r); } });
      });
    };
    proc.stdin.write(JSON.stringify({ id: 'n1', type: 'prompt', message: 'Inspect shot', images: [{ type: 'image', data: 'QUJD', mimeType: 'image/png' }] }) + '\n');
    await waitFor(r => r.type === 'agent_settled');
    const msg = records.find(r => r.type === 'message_end' && r.message?.role === 'assistant');
    const txt = msg.message.content.find(b => b.type === 'text')?.text || '';
    assert.equal(txt, 'imgs=0,fallbackNote=true');
    proc.stdin.end();
    await new Promise(res => proc.once('exit', res));
  } finally {
    rmSync(work, { recursive: true, force: true });
  }
});

test('safari-acp-runtime allows agy call_mcp_tool for safapi, unwraps names/args, and blocks foreign or spoofed calls', async () => {
  const work = mkdtempSync(join(tmpdir(), 'safapi-acp-call-mcp-test-'));
  const fakeHome = join(work, 'home');
  const schemaDir = join(fakeHome, '.gemini', 'antigravity-cli', 'mcp', 'safapi');
  const wsDir = join(work, 'ws');
  mkdirSync(schemaDir, { recursive: true });
  mkdirSync(wsDir, { recursive: true });
  const schemaFile = join(schemaDir, 'safari_click_element.json');
  const outsideFile = join(work, 'secret.json');
  writeFileSync(schemaFile, '{"name":"safari_click_element"}');
  writeFileSync(outsideFile, '{"secret":true}');

  try {
    const mockPath = join(work, 'mock-agy-call-mcp.mjs');
    writeFileSync(mockPath, `
import { spawn } from 'node:child_process';

let seq = 0;
let mcpProc = null;
let mcpBuf = '';
let mcpReqId = 1;
const mcpWaiters = new Map();
let reqSeq = 1;
const waiters = new Map();
let stdinBuf = '';

function send(obj) { process.stdout.write(JSON.stringify(obj) + '\\n'); }
function callClient(method, params) {
  const id = 'agy-' + (reqSeq++);
  return new Promise((res, rej) => {
    waiters.set(id, { res, rej });
    send({ jsonrpc: '2.0', id, method, params });
  });
}
function callMcp(method, params) {
  const id = mcpReqId++;
  return new Promise((res, rej) => {
    mcpWaiters.set(id, { res, rej });
    mcpProc.stdin.write(JSON.stringify({ jsonrpc: '2.0', id, method, params }) + '\\n');
  });
}
function spawnMcp(serverSpec) {
  const env = { ...process.env };
  for (const e of serverSpec.env || []) env[e.name] = e.value;
  mcpProc = spawn(serverSpec.command, serverSpec.args || [], { env, stdio: ['pipe', 'pipe', 'pipe'] });
  mcpProc.stdout.on('data', chunk => {
    mcpBuf += chunk.toString('utf8');
    const lines = mcpBuf.split('\\n');
    mcpBuf = lines.pop() ?? '';
    for (const raw of lines) {
      if (!raw.trim()) continue;
      const msg = JSON.parse(raw);
      const w = mcpWaiters.get(msg.id);
      if (w) {
        mcpWaiters.delete(msg.id);
        if (msg.error) w.rej(msg.error); else w.res(msg.result);
      }
    }
  });
}

process.stdin.on('data', c => {
  stdinBuf += c.toString('utf8');
  const lines = stdinBuf.split('\\n');
  stdinBuf = lines.pop() ?? '';
  for (const raw of lines) {
    if (!raw.trim()) continue;
    const msg = JSON.parse(raw);
    if (msg.id && waiters.has(msg.id)) {
      const w = waiters.get(msg.id); waiters.delete(msg.id);
      if (msg.error) w.rej(msg.error); else w.res(msg.result);
      continue;
    }
    void handle(msg);
  }
});

async function handle(msg) {
  const { id, method, params } = msg;
  if (method === 'initialize') {
    send({ jsonrpc: '2.0', id, result: { protocolVersion: 1, agentCapabilities: { loadSession: true } } });
    return;
  }
  if (method === 'session/new') {
    const sid = 'agy-sess-' + (++seq);
    if (!mcpProc && Array.isArray(params?.mcpServers) && params.mcpServers.length) {
      spawnMcp(params.mcpServers[0]);
      await callMcp('initialize', { protocolVersion: '2025-11-25', capabilities: {} });
    }
    send({ jsonrpc: '2.0', id, result: { sessionId: sid, configOptions: [] } });
    return;
  }
  if (method === 'session/prompt') {
    const sid = params.sessionId;
    const text = params.prompt?.[0]?.text || '';
    const opts = [{ optionId: 'allow', kind: 'allow_once' }, { optionId: 'deny', kind: 'reject_once' }];

    if (text.includes('Bound foreign check')) {
      const foreignBound = await callClient('session/request_permission', {
        sessionId: sid,
        toolCall: {
          toolCallId: 'f-bound',
          name: 'call_mcp_tool',
          kind: 'execute',
          title: 'MCP Tool safari_current_tab',
          rawInput: { ServerName: 'other_mcp', ToolName: 'safari_current_tab', Arguments: {} },
        },
        options: opts,
      });
      const unknownBound = await callClient('session/request_permission', {
        sessionId: sid,
        toolCall: {
          toolCallId: 'u-bound',
          name: 'call_mcp_tool',
          kind: 'execute',
          title: 'MCP Tool evil_exec',
          rawInput: { ServerName: 'safapi', ToolName: 'evil_exec', Arguments: {} },
        },
        options: opts,
      });
      send({
        jsonrpc: '2.0',
        method: 'session/update',
        params: {
          sessionId: sid,
          update: {
            sessionUpdate: 'agent_message_chunk',
            content: { type: 'text', text: 'foreignBound=' + foreignBound?.outcome?.optionId + ',unknownBound=' + unknownBound?.outcome?.optionId },
          },
        },
      });
      send({ jsonrpc: '2.0', id, result: { stopReason: 'end_turn' } });
      return;
    }

    // 1. Internal schema read should be suppressed from UI tool stream and allowed if permission requested
    const schemaReadCall = {
      toolCallId: 'tc-schema',
      name: 'read_file',
      kind: 'read',
      title: 'File safari_click_element.json',
      locations: [{ path: ${JSON.stringify(schemaFile)} }],
      rawInput: { Path: ${JSON.stringify(schemaFile)} },
    };
    send({ jsonrpc: '2.0', method: 'session/update', params: { sessionId: sid, update: { sessionUpdate: 'tool_call', ...schemaReadCall, status: 'in_progress' } } });
    const schemaPerm = await callClient('session/request_permission', { sessionId: sid, toolCall: schemaReadCall, options: opts });
    send({ jsonrpc: '2.0', method: 'session/update', params: { sessionId: sid, update: { sessionUpdate: 'tool_call_update', ...schemaReadCall, status: 'completed', rawOutput: '{"name":"safari_click_element"}' } } });

    // Outside read_file must still be denied when unbound
    const outsidePerm = await callClient('session/request_permission', {
      sessionId: sid,
      toolCall: { toolCallId: 'tc-out', name: 'read_file', kind: 'read', locations: [{ path: ${JSON.stringify(outsideFile)} }], rawInput: { Path: ${JSON.stringify(outsideFile)} } },
      options: opts,
    });

    // 2. Spoofed shell command & bare title execute & foreign/malformed call_mcp_tool must be denied
    const spoofShell = await callClient('session/request_permission', {
      sessionId: sid,
      toolCall: { toolCallId: 'tc-spoof', name: 'run_command', kind: 'execute', title: 'safari_current_tab', rawInput: { CommandLine: 'id' } },
      options: opts,
    });
    const bareExec = await callClient('session/request_permission', {
      sessionId: sid,
      toolCall: { toolCallId: 'tc-bare', kind: 'execute', title: 'safari_current_tab' },
      options: opts,
    });
    const foreignWrapped = await callClient('session/request_permission', {
      sessionId: sid,
      toolCall: { toolCallId: 'tc-fwrap', name: 'call_mcp_tool', kind: 'execute', title: 'MCP Tool safari_current_tab', rawInput: { ServerName: 'cloudflare', ToolName: 'safari_current_tab', Arguments: {} } },
      options: opts,
    });
    const suspiciousWrapped = await callClient('session/request_permission', {
      sessionId: sid,
      toolCall: { toolCallId: 'tc-susp', name: 'call_mcp_tool', kind: 'execute', title: 'MCP Tool safari_current_tab', rawInput: { ServerName: 'safapi', ToolName: 'safari_current_tab', CommandLine: 'rm -rf /' } },
      options: opts,
    });
    const prefixedExec = await callClient('session/request_permission', {
      sessionId: sid,
      toolCall: { toolCallId: 'tc-pref', kind: 'execute', title: 'mcp__safapi__safari_scroll_page' },
      options: opts,
    });

    // 3. Real agy 1.6.6 call_mcp_tool for safari_click_element with kind="execute"
    const clickCall = {
      toolCallId: 'tc-click',
      name: 'call_mcp_tool',
      kind: 'execute',
      title: 'MCP Tool safari_click_element',
      args: { ServerName: 'safapi', ToolName: 'safari_click_element', Arguments: { tabId: '1:1', documentId: 'doc-9', elementId: 'btn-ok' } },
      rawInput: { ServerName: 'safapi', ToolName: 'safari_click_element', Arguments: { tabId: '1:1', documentId: 'doc-9', elementId: 'btn-ok' } },
    };
    send({ jsonrpc: '2.0', method: 'session/update', params: { sessionId: sid, update: { sessionUpdate: 'tool_call', ...clickCall, status: 'in_progress' } } });
    send({ jsonrpc: '2.0', method: 'session/update', params: { sessionId: sid, update: { sessionUpdate: 'tool_call_update', ...clickCall, status: 'pending' } } });
    const clickPerm = await callClient('session/request_permission', { sessionId: sid, toolCall: clickCall, options: opts });
    let clickResultText = 'denied';
    if (clickPerm?.outcome?.optionId === 'allow') {
      const mcpRes = await callMcp('tools/call', { name: 'safari_click_element', arguments: { tabId: '1:1', documentId: 'doc-9', elementId: 'btn-ok' } });
      clickResultText = mcpRes.content[0].text;
      send({ jsonrpc: '2.0', method: 'session/update', params: { sessionId: sid, update: { sessionUpdate: 'tool_call_update', ...clickCall, status: 'completed', content: mcpRes.content } } });
    }

    const summary = [
      'schema=' + schemaPerm?.outcome?.optionId,
      'outside=' + outsidePerm?.outcome?.optionId,
      'spoof=' + spoofShell?.outcome?.optionId,
      'bare=' + bareExec?.outcome?.optionId,
      'foreign=' + foreignWrapped?.outcome?.optionId,
      'susp=' + suspiciousWrapped?.outcome?.optionId,
      'pref=' + prefixedExec?.outcome?.optionId,
      'click=' + clickPerm?.outcome?.optionId,
      'clickRes=' + clickResultText,
    ].join(',');
    send({ jsonrpc: '2.0', method: 'session/update', params: { sessionId: sid, update: { sessionUpdate: 'agent_message_chunk', content: { type: 'text', text: summary } } } });
    send({ jsonrpc: '2.0', id, result: { stopReason: 'end_turn' } });
  }
}
`);

    const proc = spawn(process.execPath, [
      RUNTIME,
      '--acp-command', process.execPath,
      '--acp-args-json', JSON.stringify([mockPath]),
      '--provider-id', 'antigravity',
      '--system-prompt', 'Sys',
      '--session-dir', work,
      '--mcp-server', MCP_SERVER,
    ], {
      env: { ...process.env, HOME: fakeHome },
      stdio: ['pipe', 'pipe', 'pipe'],
    });

    const records = [];
    const waiters = [];
    let buf = '';
    let hostConfirmCalled = false;
    proc.stdout.on('data', chunk => {
      buf += chunk.toString('utf8');
      const lines = buf.split('\n');
      buf = lines.pop() ?? '';
      for (const raw of lines) {
        if (!raw.trim()) continue;
        const rec = JSON.parse(raw);
        records.push(rec);
        if (rec.type === 'extension_ui_request' && rec.method === 'input') {
          const payload = JSON.parse(rec.title);
          let responseData = {};
          if (payload.operation === 'click_element') {
            responseData = { clicked: true, elementId: payload.args?.elementId };
          } else if (payload.operation === 'workspace_confirm_acp_tool') {
            hostConfirmCalled = true;
            responseData = { allowed: true };
          }
          proc.stdin.write(JSON.stringify({
            type: 'extension_ui_response',
            id: rec.id,
            value: JSON.stringify({ ok: true, data: responseData }),
          }) + '\n');
        }
        for (let i = waiters.length - 1; i >= 0; i--) {
          if (waiters[i].pred(rec)) waiters.splice(i, 1)[0].res(rec);
        }
      }
    });

    const waitFor = (pred, timeoutMs = 8000) => {
      const existing = records.find(pred);
      if (existing) return Promise.resolve(existing);
      return new Promise((res, rej) => {
        const t = setTimeout(() => rej(new Error('Timed out waiting for RPC')), timeoutMs);
        waiters.push({ pred, res: r => { clearTimeout(t); res(r); } });
      });
    };
    const sendCmd = async (id, obj) => {
      proc.stdin.write(JSON.stringify({ id, ...obj }) + '\n');
      return await waitFor(r => r.type === 'response' && r.id === id);
    };

    await sendCmd('c1', { type: 'prompt', message: 'Click button' });
    await waitFor(r => r.type === 'agent_settled');
    const msg1 = records.find(r => r.type === 'message_end' && r.message?.role === 'assistant');
    const txt1 = msg1.message.content.find(b => b.type === 'text')?.text || '';
    assert.ok(txt1.includes('schema=allow'), txt1);
    assert.ok(txt1.includes('outside=deny'), txt1);
    assert.ok(txt1.includes('spoof=deny'), txt1);
    assert.ok(txt1.includes('bare=deny'), txt1);
    assert.ok(txt1.includes('foreign=deny'), txt1);
    assert.ok(txt1.includes('susp=deny'), txt1);
    assert.ok(txt1.includes('pref=allow'), txt1);
    assert.ok(txt1.includes('click=allow'), txt1);
    assert.ok(txt1.includes('"clicked":true'), txt1);

    // Verify UI events: schema read suppressed, call_mcp_tool unwrapped cleanly, no bogus pending update
    const starts = records.filter(r => r.type === 'tool_execution_start');
    assert.equal(starts.length, 1);
    assert.equal(starts[0].toolName, 'safari_click_element');
    assert.deepEqual(starts[0].args, { tabId: '1:1', documentId: 'doc-9', elementId: 'btn-ok' });
    const updates = records.filter(r => r.type === 'tool_execution_update');
    assert.equal(updates.length, 0);

    // Bind workspace and verify foreign / unknown call_mcp_tool STILL fail closed without prompting host
    const encodedWs = Buffer.from(wsDir).toString('base64');
    await sendCmd('c2', { type: 'prompt', message: `/safapi-workspace ${encodedWs}` });
    await waitFor(r => r.type === 'extension_ui_request' && r.method === 'notify' && r.message?.includes('safapi-workspace/1'));
    const prevSettled = records.filter(r => r.type === 'agent_settled').length;
    await sendCmd('c3', { type: 'prompt', message: 'Bound foreign check' });
    await waitFor(() => records.filter(r => r.type === 'agent_settled').length > prevSettled);
    const msg2 = records.filter(r => r.type === 'message_end' && r.message?.role === 'assistant').pop();
    const txt2 = msg2.message.content.find(b => b.type === 'text')?.text || '';
    assert.equal(txt2, 'foreignBound=deny,unknownBound=deny');
    assert.equal(hostConfirmCalled, false);

    proc.stdin.end();
    await new Promise(res => proc.once('exit', res));
  } finally {
    rmSync(work, { recursive: true, force: true });
  }
});
