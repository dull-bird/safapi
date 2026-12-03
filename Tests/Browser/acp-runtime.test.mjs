import { test } from 'node:test';
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = resolve(fileURLToPath(new URL('../..', import.meta.url)));
const RUNTIME = join(ROOT, 'Resources/safari-acp-runtime.mjs');
const MCP_SERVER = join(ROOT, 'Resources/safari-mcp-server.mjs');

function createMockAcpScript(dir) {
  const path = join(dir, 'mock-acp.mjs');
  writeFileSync(path, `
import { spawn } from 'node:child_process';

let sessionSeq = 0;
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
      options: [
        { value: 'gemini-4-neon', name: 'Gemini 4 Neon' },
        { value: 'claude-sonnet-5-5', name: 'Claude Sonnet 5.5' },
      ],
    },
    {
      id: 'thought_level',
      name: 'Thinking Level',
      category: 'thought_level',
      type: 'select',
      currentValue: currentThought,
      options: [
        { value: 'low', name: 'Low' },
        { value: 'medium', name: 'Medium' },
        { value: 'high', name: 'High' },
        { value: 'xhigh', name: 'Extra' },
      ],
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

    send({ jsonrpc: '2.0', method: 'session/update', params: { sessionId: sid, update: { sessionUpdate: 'agent_thought_chunk', content: { type: 'text', text: 'Checking active tab.' } } } });
    send({ jsonrpc: '2.0', method: 'session/update', params: { sessionId: sid, update: { sessionUpdate: 'tool_call', toolCallId: 'tc-good', name: 'mcp_safapi_safari_current_tab', title: 'Run mcp_safapi_safari_current_tab', rawInput: { includeContent: false, toolSummary: 'Get tab' } } } });
    const mcpResult = await callMcp('tools/call', { name: 'safari_current_tab', arguments: { includeContent: false, toolSummary: 'Get tab' } });
    send({ jsonrpc: '2.0', method: 'session/update', params: { sessionId: sid, update: { sessionUpdate: 'tool_call_update', toolCallId: 'tc-good', status: 'completed', content: mcpResult.content } } });

    const replyText = 'shellRejected=' + shellRejected + ',foreignRejected=' + foreignRejected + ',agyTabAllowed=' + agyTabAllowed + ',tabAllowed=' + tabAllowed + ',tab=' + mcpResult.content[0].text;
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
    assert.equal(capPayload.tools.length, 18);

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
