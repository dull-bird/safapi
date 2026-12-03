// Generic ACP-to-Pi-RPC bridge runtime for SafaPi.
// Drives any ACP CLI (e.g. `agy acp`, `claude-code-acp`, `codex-acp`, `kimi acp`)
// with a private Safari MCP server and strict tool permission gating.
import { spawn } from 'node:child_process';
import { randomBytes, randomUUID } from 'node:crypto';
import { chmodSync, existsSync, mkdirSync, readFileSync, realpathSync, unlinkSync, writeFileSync } from 'node:fs';
import { createServer } from 'node:net';
import { tmpdir } from 'node:os';
import { dirname, join, resolve, sep } from 'node:path';
import { ALLOWED_SAFAPI_TOOL_NAMES, SAFARI_TOOL_BY_NAME, SAFARI_TOOL_DEFS } from './safari-tool-defs.mjs';
import { searchRoute, searchSummary, publicURL, publicWeb } from './safari-public-search.mjs';
import { HIGHLIGHT_KINDS, buildWebLearningSystemPrompt, normalizeSiteType } from './safari-site-prompts.mjs';
import { boundedVideoLearningMetadata, videoLearningSystemPrompt } from './safari-video-learning.mjs';

const argv = process.argv.slice(2);
const argValue = flag => {
  const i = argv.indexOf(flag);
  return i >= 0 && i + 1 < argv.length ? argv[i + 1] : undefined;
};

const acpCommand = argValue('--acp-command');
const acpArgsJSON = argValue('--acp-args-json') || '[]';
const providerId = argValue('--provider-id') || 'antigravity';
const requestedModel = argValue('--app-model');
const requestedThinking = argValue('--app-thinking');
const systemPrompt = argValue('--system-prompt') || '';
const sessionDir = argValue('--session-dir');
const mcpServerPath = argValue('--mcp-server') || join(dirname(new URL(import.meta.url).pathname), 'safari-mcp-server.mjs');
const noSession = argv.includes('--no-session');

if (!acpCommand || !sessionDir) {
  process.stderr.write('SafaPi ACP runtime missing required --acp-command or --session-dir\n');
  process.exit(1);
}

let acpArgs = [];
try {
  acpArgs = JSON.parse(acpArgsJSON);
  if (!Array.isArray(acpArgs)) throw new Error('not array');
} catch {
  process.stderr.write('SafaPi ACP runtime invalid --acp-args-json\n');
  process.exit(1);
}

const normalizeSpace = v => String(v || '').replace(/\s+/g, ' ').trim();

function writeRPC(obj) {
  process.stdout.write(JSON.stringify(obj) + '\n');
}

function sendResponse(id, command, success, data = undefined, error = undefined) {
  const payload = { type: 'response', id, command, success };
  if (data !== undefined) payload.data = data;
  if (error !== undefined) payload.error = error;
  writeRPC(payload);
}

function sendNotify(message, notifyType = 'info') {
  writeRPC({
    type: 'extension_ui_request',
    id: randomUUID(),
    method: 'notify',
    message: typeof message === 'string' ? message : JSON.stringify(message),
    notifyType,
  });
}

// --- Host bridge requests (extension_ui_request input -> extension_ui_response) ---
const pendingHostInputs = new Map();
function requestHost(operation, args, timeoutMs = 25000) {
  const id = randomUUID();
  return new Promise((resolveReq, rejectReq) => {
    const timer = setTimeout(() => {
      if (pendingHostInputs.delete(id)) {
        rejectReq(new Error(`SafaPi host ${operation} timed out`));
      }
    }, timeoutMs);
    pendingHostInputs.set(id, {
      resolve: raw => {
        clearTimeout(timer);
        try {
          const parsed = JSON.parse(raw);
          if (parsed?.ok !== true) rejectReq(new Error(parsed?.error || `SafaPi ${operation} failed`));
          else resolveReq(parsed.data);
        } catch (err) {
          rejectReq(err);
        }
      },
      reject: err => {
        clearTimeout(timer);
        rejectReq(err);
      },
    });
    writeRPC({
      type: 'extension_ui_request',
      id,
      method: 'input',
      title: JSON.stringify({ protocol: 'safari-pi/1', operation, args: args || {} }),
      placeholder: '',
      timeout: timeoutMs,
    });
  });
}

// --- Private Unix socket for safari-mcp-server.mjs ---
mkdirSync(sessionDir, { recursive: true, mode: 0o700 });
const acpCwd = join(sessionDir, 'acp-cwd');
mkdirSync(acpCwd, { recursive: true, mode: 0o700 });
const mcpToken = randomBytes(32).toString('hex');
const preferredSock = join(sessionDir, `mcp-${process.pid}-${randomBytes(4).toString('hex')}.sock`);
const socketPath = Buffer.byteLength(preferredSock) <= 95
  ? preferredSock
  : join(tmpdir(), `safapi-mcp-${process.pid}-${randomBytes(4).toString('hex')}.sock`);
try { unlinkSync(socketPath); } catch {}

const mcpServer = createServer(conn => {
  let buf = '';
  conn.on('data', chunk => {
    buf += chunk.toString('utf8');
    const nl = buf.indexOf('\n');
    if (nl < 0) return;
    const raw = buf.slice(0, nl).trim();
    buf = buf.slice(nl + 1);
    void (async () => {
      let req;
      try { req = JSON.parse(raw); } catch { conn.end(JSON.stringify({ ok: false, error: 'Malformed MCP IPC payload' }) + '\n'); return; }
      if (req?.token !== mcpToken) {
        conn.end(JSON.stringify({ ok: false, error: 'Unauthorized MCP IPC caller' }) + '\n');
        return;
      }
      const name = typeof req.name === 'string' ? req.name : '';
      const def = SAFARI_TOOL_BY_NAME.get(name);
      if (!def) {
        conn.end(JSON.stringify({ ok: false, error: `Unknown tool: ${name}` }) + '\n');
        return;
      }
      try {
        if (name === 'web_search') {
          const route = searchRoute(req.arguments || {});
          const data = searchSummary(await publicWeb(route.args), route);
          conn.end(JSON.stringify({ ok: true, data }) + '\n');
          return;
        }
        if (name === 'web_read') {
          const data = await publicWeb(['contents', publicURL(req.arguments?.url)]);
          conn.end(JSON.stringify({ ok: true, data }) + '\n');
          return;
        }
        const data = await requestHost(def.operation, req.arguments || {});
        conn.end(JSON.stringify({ ok: true, data }) + '\n');
      } catch (err) {
        conn.end(JSON.stringify({ ok: false, error: String(err?.message || err) }) + '\n');
      }
    })();
  });
});

await new Promise((res, rej) => {
  mcpServer.once('error', rej);
  mcpServer.listen(socketPath, () => res());
});
try {
  chmodSync(socketPath, 0o600);
} catch {}

// --- ACP child process & JSON-RPC transport ---
const acpProc = spawn(acpCommand, acpArgs, {
  cwd: acpCwd,
  stdio: ['pipe', 'pipe', 'pipe'],
});

let acpExiting = false;
function cleanupAndExit(code = 0) {
  if (acpExiting) return;
  acpExiting = true;
  try { mcpServer.close(); } catch {}
  try { unlinkSync(socketPath); } catch {}
  if (acpProc.exitCode === null) {
    try { acpProc.kill('SIGTERM'); } catch {}
    setTimeout(() => {
      if (acpProc.exitCode === null) {
        try { acpProc.kill('SIGKILL'); } catch {}
      }
      process.exit(code);
    }, 350).unref();
  } else {
    process.exit(code);
  }
}

process.on('SIGTERM', () => cleanupAndExit(0));
process.on('SIGINT', () => cleanupAndExit(0));

let acpNextId = 1;
const acpPending = new Map();
function acpCall(method, params, timeoutMs = 600000) {
  const id = acpNextId++;
  return new Promise((resolveCall, rejectCall) => {
    const timer = setTimeout(() => {
      if (acpPending.delete(id)) rejectCall(new Error(`ACP request timed out: ${method}`));
    }, timeoutMs);
    acpPending.set(id, {
      resolve: result => { clearTimeout(timer); resolveCall(result); },
      reject: err => { clearTimeout(timer); rejectCall(err); },
    });
    acpProc.stdin.write(JSON.stringify({ jsonrpc: '2.0', id, method, params }) + '\n');
  });
}

function acpNotify(method, params) {
  acpProc.stdin.write(JSON.stringify({ jsonrpc: '2.0', method, params }) + '\n');
}

function acpReply(id, result) {
  acpProc.stdin.write(JSON.stringify({ jsonrpc: '2.0', id, result }) + '\n');
}

// Strict permission gate: ONLY SafaPi's own MCP tools are allowed.
function normalizeSafapiToolName(raw) {
  if (typeof raw !== 'string') return '';
  const cleaned = raw.trim().replace(/^(?:Run|Call)\s+/i, '');
  const token = cleaned.split(/[\s(]/)[0] || '';
  return token
    .replace(/^mcp_+safapi_+/, '')
    .replace(/^safapi[/:.]/, '');
}

function toolCallRawCandidates(obj) {
  if (!obj || typeof obj !== 'object') return [];
  return [
    obj.name,
    obj.toolName,
    obj._meta?.toolName,
    obj._meta?.mcpToolName,
    obj.title,
  ].filter(v => typeof v === 'string' && v.trim());
}

function isAllowedSafapiToolCall(toolCall) {
  if (!toolCall || typeof toolCall !== 'object') return false;
  const kind = String(toolCall.kind || '').toLowerCase();
  if (kind === 'execute' || kind === 'delete') return false;
  for (const raw of toolCallRawCandidates(toolCall)) {
    const normalized = normalizeSafapiToolName(raw);
    if (ALLOWED_SAFAPI_TOOL_NAMES.has(normalized)) return true;
  }
  return false;
}

function extractMcpToolName(update) {
  const candidates = toolCallRawCandidates(update);
  for (const raw of candidates) {
    const normalized = normalizeSafapiToolName(raw);
    if (ALLOWED_SAFAPI_TOOL_NAMES.has(normalized)) return normalized;
  }
  return normalizeSafapiToolName(candidates[0] || 'tool') || 'tool';
}

// --- Session & streaming state ---
let agentCapabilities = {};
let availableModels = [];
let availableThinkingLevels = ['off'];
let modelConfigOptionId = null;
let thoughtConfigOptionId = null;
let hasLegacyModelList = false;
let currentModel = { provider: providerId, id: requestedModel || 'default', name: requestedModel || 'default', reasoning: false, contextWindow: null };
let currentThinking = requestedThinking || 'off';
let activeScope = 'standalone';
let activeSessionId = null;
let activeSessionFile = null;
const scopeSessions = new Map();
let isStreaming = false;
let activeTurn = null;
const tempIntroSessions = new Map();
const stats = { userMessages: 0, assistantMessages: 0, toolCalls: 0, totalTokens: 0, contextUsed: null, contextWindow: 1048576 };
let originalSearchJob = null;
let introJob = null;

function sessionMcpServers() {
  return [{
    name: 'safapi',
    command: process.execPath,
    args: [mcpServerPath, '--socket', socketPath],
    env: [{ name: 'SAFAPI_MCP_TOKEN', value: mcpToken }],
  }];
}

function sessionMeta() {
  if (providerId === 'antigravity' && systemPrompt) {
    return { antigravity: { systemPrompt: { append: systemPrompt } } };
  }
  return undefined;
}

function buildUserPromptPrefix() {
  if (providerId !== 'antigravity' && systemPrompt && activeTurnCountForSession(activeSessionId) === 0) {
    return `[SafaPi 系统规范]\n${systemPrompt}\n\n`;
  }
  return '';
}

const sessionTurnCounts = new Map();
function activeTurnCountForSession(sid) {
  return sessionTurnCounts.get(sid) || 0;
}

function ingestSessionMetadata(res) {
  const opts = Array.isArray(res?.configOptions) ? res.configOptions : [];
  const modelOpt = opts.find(c => c.category === 'model' || c.id === 'model');
  const thoughtOpt = opts.find(c => c.category === 'thought_level' || c.id === 'thought_level');
  if (modelOpt && Array.isArray(modelOpt.options) && modelOpt.options.length) {
    modelConfigOptionId = modelOpt.id || 'model';
    thoughtConfigOptionId = thoughtOpt?.id || null;
    availableThinkingLevels = thoughtOpt && Array.isArray(thoughtOpt.options) && thoughtOpt.options.length
      ? thoughtOpt.options.map(o => String(o.value))
      : ['off'];
    const reasoning = availableThinkingLevels.some(l => l !== 'off');
    availableModels = modelOpt.options.map(o => ({
      provider: providerId,
      id: String(o.value),
      name: String(o.name || o.value),
      reasoning,
      contextWindow: stats.contextWindow,
    }));
    const curId = String(modelOpt.currentValue || availableModels[0].id);
    currentModel = availableModels.find(m => m.id === curId) || availableModels[0];
    currentThinking = thoughtOpt?.currentValue ? String(thoughtOpt.currentValue) : availableThinkingLevels[0];
  } else if (Array.isArray(res?.models?.availableModels) && res.models.availableModels.length) {
    hasLegacyModelList = true;
    availableModels = res.models.availableModels.map(m => ({
      provider: providerId,
      id: String(m.modelId),
      name: String(m.name || m.modelId),
      reasoning: false,
      contextWindow: stats.contextWindow,
    }));
    availableThinkingLevels = ['off'];
    const curId = String(res.models.currentModelId || availableModels[0].id);
    currentModel = availableModels.find(m => m.id === curId) || availableModels[0];
    currentThinking = 'off';
  } else {
    availableModels = [{
      provider: providerId,
      id: requestedModel || 'default',
      name: requestedModel || providerId,
      reasoning: false,
      contextWindow: null,
    }];
    availableThinkingLevels = [requestedThinking || 'off'];
    currentModel = availableModels[0];
    currentThinking = availableThinkingLevels[0];
  }
}

async function applyModelAndThinking(sid, targetModelId, targetThinking, { persistState = true } = {}) {
  if (modelConfigOptionId) {
    if (targetModelId && targetModelId !== 'default') {
      const matched = availableModels.find(m => m.id === targetModelId);
      if (!matched) throw new Error(`Configured model unavailable: ${providerId}/${targetModelId}`);
      if (!persistState || currentModel.id !== matched.id) {
        await acpCall('session/set_config_option', { sessionId: sid, configId: modelConfigOptionId, value: matched.id }, 15000);
        if (persistState) currentModel = matched;
      }
    }
    if (thoughtConfigOptionId && targetThinking && targetThinking !== 'off') {
      if (!availableThinkingLevels.includes(targetThinking)) {
        throw new Error(`Configured thinking level unavailable: ${targetThinking}`);
      }
      if (!persistState || currentThinking !== targetThinking) {
        await acpCall('session/set_config_option', { sessionId: sid, configId: thoughtConfigOptionId, value: targetThinking }, 15000);
        if (persistState) currentThinking = targetThinking;
      }
    }
  } else if (hasLegacyModelList && targetModelId && targetModelId !== 'default') {
    const exact = availableModels.find(m => m.id === targetModelId)
      || (targetThinking ? availableModels.find(m => m.id === `${targetModelId}-${targetThinking}`) : undefined);
    if (!exact) throw new Error(`Configured model unavailable: ${providerId}/${targetModelId}`);
    if (!persistState || currentModel.id !== exact.id) {
      await acpCall('session/set_model', { sessionId: sid, modelId: exact.id }, 15000);
      if (persistState) currentModel = exact;
    }
  }
}

function handleSessionUpdate(params) {
  const sid = params?.sessionId;
  const update = params?.update;
  if (!sid || !update) return;

  if (tempIntroSessions.has(sid)) {
    const introRun = tempIntroSessions.get(sid);
    if (update.sessionUpdate === 'agent_message_chunk' && update.content?.type === 'text') {
      introRun.text += String(update.content.text || '');
    }
    return;
  }

  if (sid !== activeSessionId) return;

  switch (update.sessionUpdate) {
    case 'usage_update': {
      if (typeof update.used === 'number') stats.contextUsed = update.used;
      if (typeof update.size === 'number' && update.size > 0) {
        stats.contextWindow = update.size;
        availableModels = availableModels.map(m => ({ ...m, contextWindow: update.size }));
        currentModel = { ...currentModel, contextWindow: update.size };
      }
      break;
    }
    case 'config_option_update': {
      ingestSessionMetadata({ configOptions: update.configOptions });
      break;
    }
    case 'agent_thought_chunk': {
      const chunk = update.content?.type === 'text' ? String(update.content.text || '') : '';
      if (!chunk || !activeTurn) break;
      if (activeTurn.textStarted && !activeTurn.textEnded) {
        writeRPC({ type: 'message_update', assistantMessageEvent: { type: 'text_end', contentIndex: activeTurn.textIndex, content: activeTurn.textAcc } });
        activeTurn.textEnded = true;
      }
      if (!activeTurn.thinkingStarted) {
        activeTurn.thinkingIndex = activeTurn.nextContentIndex++;
        activeTurn.thinkingStarted = true;
        activeTurn.thinkingEnded = false;
        writeRPC({ type: 'message_update', assistantMessageEvent: { type: 'thinking_start', contentIndex: activeTurn.thinkingIndex } });
      }
      activeTurn.thinkingAcc += chunk;
      writeRPC({ type: 'message_update', assistantMessageEvent: { type: 'thinking_delta', contentIndex: activeTurn.thinkingIndex, delta: chunk } });
      break;
    }
    case 'agent_message_chunk': {
      const chunk = update.content?.type === 'text' ? String(update.content.text || '') : '';
      if (!chunk || !activeTurn) break;
      if (activeTurn.thinkingStarted && !activeTurn.thinkingEnded) {
        writeRPC({ type: 'message_update', assistantMessageEvent: { type: 'thinking_end', contentIndex: activeTurn.thinkingIndex, content: activeTurn.thinkingAcc } });
        activeTurn.thinkingEnded = true;
      }
      if (!activeTurn.textStarted) {
        activeTurn.textIndex = activeTurn.nextContentIndex++;
        activeTurn.textStarted = true;
        activeTurn.textEnded = false;
        writeRPC({ type: 'message_update', assistantMessageEvent: { type: 'text_start', contentIndex: activeTurn.textIndex } });
      }
      activeTurn.textAcc += chunk;
      writeRPC({ type: 'message_update', assistantMessageEvent: { type: 'text_delta', contentIndex: activeTurn.textIndex, delta: chunk } });
      break;
    }
    case 'tool_call': {
      if (!activeTurn) break;
      const callId = String(update.toolCallId || randomUUID());
      const toolName = extractMcpToolName(update);
      activeTurn.toolNames.set(callId, toolName);
      stats.toolCalls++;
      writeRPC({
        type: 'tool_execution_start',
        toolCallId: callId,
        toolName,
        args: update.rawInput ?? {},
      });
      break;
    }
    case 'tool_call_update': {
      if (!activeTurn) break;
      const callId = String(update.toolCallId || '');
      const toolName = activeTurn.toolNames.get(callId) || extractMcpToolName(update);
      const status = String(update.status || '');
      const textOut = Array.isArray(update.content)
        ? update.content.map(c => c?.content?.text || c?.text || '').filter(Boolean).join('\n')
        : (typeof update.rawOutput === 'string' ? update.rawOutput : JSON.stringify(update.rawOutput ?? ''));
      if (status === 'completed' || status === 'failed') {
        writeRPC({
          type: 'tool_execution_end',
          toolCallId: callId,
          toolName,
          result: textOut ? { content: [{ type: 'text', text: textOut }] } : {},
          isError: status === 'failed',
        });
      } else if (textOut) {
        writeRPC({
          type: 'tool_execution_update',
          toolCallId: callId,
          toolName,
          partialResult: { content: [{ type: 'text', text: textOut }] },
        });
      }
      break;
    }
    default:
      break;
  }
}

let acpStdoutBuf = '';
acpProc.stdout.on('data', chunk => {
  acpStdoutBuf += chunk.toString('utf8');
  const lines = acpStdoutBuf.split('\n');
  acpStdoutBuf = lines.pop() ?? '';
  for (const raw of lines) {
    const line = raw.trim();
    if (!line) continue;
    let msg;
    try { msg = JSON.parse(line); } catch { continue; }
    if (msg.id !== undefined && (msg.result !== undefined || msg.error !== undefined) && !msg.method) {
      const waiter = acpPending.get(msg.id);
      if (waiter) {
        acpPending.delete(msg.id);
        if (msg.error) waiter.reject(new Error(msg.error.message || JSON.stringify(msg.error)));
        else waiter.resolve(msg.result);
      }
      continue;
    }
    if (msg.method === 'session/request_permission' && msg.id !== undefined) {
      const allowed = isAllowedSafapiToolCall(msg.params?.toolCall);
      const options = Array.isArray(msg.params?.options) ? msg.params.options : [];
      if (allowed) {
        const allowOpt = options.find(o => o.kind === 'allow_once') || options.find(o => o.kind === 'allow_always') || options[0];
        acpReply(msg.id, allowOpt ? { outcome: { outcome: 'selected', optionId: allowOpt.optionId } } : { outcome: { outcome: 'cancelled' } });
      } else {
        if (msg.params?.sessionId === activeSessionId && activeTurn) {
          const deniedName = extractMcpToolName(msg.params?.toolCall);
          activeTurn.deniedTools.push(deniedName);
        }
        const rejectOpt = options.find(o => o.kind === 'reject_once') || options.find(o => o.kind === 'reject_always');
        acpReply(msg.id, rejectOpt ? { outcome: { outcome: 'selected', optionId: rejectOpt.optionId } } : { outcome: { outcome: 'cancelled' } });
      }
      continue;
    }
    if (msg.method === 'session/update') {
      handleSessionUpdate(msg.params);
      continue;
    }
    if (msg.id !== undefined && msg.method) {
      acpProc.stdin.write(JSON.stringify({ jsonrpc: '2.0', id: msg.id, error: { code: -32601, message: `Unsupported client RPC: ${msg.method}` } }) + '\n');
    }
  }
});

let acpStderrBuf = '';
acpProc.stderr.on('data', chunk => {
  acpStderrBuf += chunk.toString('utf8');
  const lines = acpStderrBuf.split('\n');
  acpStderrBuf = lines.pop() ?? '';
  for (const line of lines) {
    const clean = line.trim();
    if (clean) process.stderr.write(`[acp] ${clean}\n`);
  }
});

acpProc.on('exit', code => {
  for (const [, waiter] of acpPending) waiter.reject(new Error(`ACP process exited (${code})`));
  acpPending.clear();
  if (!acpExiting) {
    process.stderr.write(`ACP child exited unexpectedly (${code})\n`);
    cleanupAndExit(code || 1);
  }
});

// --- Initialize ACP & create initial session ---
try {
  const initRes = await acpCall('initialize', {
    protocolVersion: 1,
    clientCapabilities: { fs: { readTextFile: false, writeTextFile: false }, terminal: false },
    clientInfo: { name: 'SafaPi', version: '0.7.5' },
  }, 25000);
  agentCapabilities = initRes?.agentCapabilities || {};

  const sessRes = await acpCall('session/new', {
    cwd: acpCwd,
    mcpServers: sessionMcpServers(),
    ...(sessionMeta() ? { _meta: sessionMeta() } : {}),
  }, 25000);
  activeSessionId = sessRes.sessionId;
  scopeSessions.set(activeScope, activeSessionId);
  ingestSessionMetadata(sessRes);
  await applyModelAndThinking(activeSessionId, requestedModel, requestedThinking);
  process.stderr.write('SafaPi runtime: isolated ACP ready\n');
} catch (err) {
  process.stderr.write('SafaPi runtime startup failed: ' + String(err?.message || err).slice(0, 2000) + '\n');
  cleanupAndExit(1);
}

// --- Scope & slash command handlers ---
function scopeBookmarkPath(id) {
  return join(sessionDir, `acp-scope-${id}.json`);
}

function writeScopeBookmark(id, sid) {
  if (noSession) return null;
  const path = scopeBookmarkPath(id);
  writeFileSync(path, JSON.stringify({ scope: id, sessionId: sid, updatedAt: Date.now() }), { mode: 0o600 });
  return path;
}

function readScopeBookmark(path) {
  try {
    const parsed = JSON.parse(readFileSync(path, 'utf8'));
    return typeof parsed?.sessionId === 'string' && parsed.sessionId ? parsed.sessionId : null;
  } catch {
    return null;
  }
}

async function handleSafapiScope(rawArgs) {
  const [id, encodedPath] = rawArgs.trim().split(/\s+/);
  let restoredFile;
  if (encodedPath) {
    if (encodedPath.length > 8192) throw new Error('Invalid session bookmark');
    const candidate = Buffer.from(encodedPath, 'base64').toString('utf8');
    const root = realpathSync(sessionDir);
    const resolvedPath = realpathSync(candidate);
    if (!resolvedPath.startsWith(root + sep) || (!resolvedPath.endsWith('.json') && !resolvedPath.endsWith('.jsonl'))) {
      throw new Error('Session bookmark is outside the private sessions directory');
    }
    restoredFile = resolvedPath;
  }
  if (id !== 'standalone' && !/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(id || '')) {
    throw new Error('Invalid conversation scope');
  }
  if (activeScope === id && !restoredFile && activeSessionId) {
    if (!noSession && !activeSessionFile) activeSessionFile = writeScopeBookmark(id, activeSessionId);
    sendNotify(JSON.stringify({ protocol: 'safapi-scope/1', id, sessionFile: noSession ? null : activeSessionFile, ephemeral: noSession }));
    return;
  }

  let targetSessionId = restoredFile ? readScopeBookmark(restoredFile) : scopeSessions.get(id);
  let bound = false;
  if (targetSessionId) {
    if (targetSessionId === activeSessionId) {
      bound = true;
    } else if (agentCapabilities?.sessionCapabilities?.resume || agentCapabilities?.session_capabilities?.resume) {
      try {
        await acpCall('session/resume', { sessionId: targetSessionId, cwd: acpCwd, mcpServers: sessionMcpServers() }, 15000);
        bound = true;
      } catch {
        bound = false;
      }
    } else if (agentCapabilities?.loadSession || agentCapabilities?.load_session) {
      try {
        await acpCall('session/load', { sessionId: targetSessionId, cwd: acpCwd, mcpServers: sessionMcpServers() }, 15000);
        bound = true;
      } catch {
        bound = false;
      }
    }
  }
  if (!bound) {
    const created = await acpCall('session/new', {
      cwd: acpCwd,
      mcpServers: sessionMcpServers(),
      ...(sessionMeta() ? { _meta: sessionMeta() } : {}),
    }, 20000);
    targetSessionId = created.sessionId;
    await applyModelAndThinking(targetSessionId, currentModel.id, currentThinking);
  }
  activeScope = id;
  activeSessionId = targetSessionId;
  scopeSessions.set(id, targetSessionId);
  activeSessionFile = writeScopeBookmark(id, targetSessionId);
  sendNotify(JSON.stringify({ protocol: 'safapi-scope/1', id, sessionFile: noSession ? null : activeSessionFile, ephemeral: noSession }));
}

function parseIntroJSON(raw) {
  const clean = String(raw || '').trim().replace(/^```(?:json)?\s*([\s\S]*?)\s*```$/, '$1').trim();
  if (clean.length > 12000) throw new Error('reply_budget');
  try { return JSON.parse(clean); } catch {}
  const start = clean.indexOf('{'), end = clean.lastIndexOf('}');
  if (start >= 0 && end > start) return JSON.parse(clean.slice(start, end + 1));
  throw new Error('invalid_json');
}

function validateSuggestedActions(raw) {
  if (!Array.isArray(raw)) return [];
  const accepted = [], seen = new Set();
  for (const item of raw.slice(0, 6)) {
    if (!item || typeof item !== 'object') continue;
    const label = normalizeSpace(item.label).replace(/[·•]/g, ' ').replace(/\s+/g, ' ').trim().slice(0, 16);
    const prompt = normalizeSpace(item.prompt).replace(/[·•]/g, ' ').replace(/\s+/g, ' ').trim().slice(0, 240);
    if (label.length < 2 || prompt.length < 4 || seen.has(label)) continue;
    seen.add(label);
    accepted.push({ label, prompt, needsClarification: item.needsClarification === true });
    if (accepted.length >= 3) break;
  }
  return accepted;
}

function validatePageHighlights(raw, candidates) {
  if (raw === undefined || raw === null) return [];
  if (!Array.isArray(raw)) throw new Error('invalid_page_highlights');
  const candidateMap = new Map();
  for (const c of Array.isArray(candidates) ? candidates : []) {
    if (c && typeof c.elementId === 'string' && c.elementId.trim() && typeof c.text === 'string' && c.text.trim()) {
      candidateMap.set(c.elementId, normalizeSpace(c.text));
    }
  }
  if (!candidateMap.size) {
    if (raw.length > 0) throw new Error('invalid_highlight_target');
    return [];
  }
  const accepted = [], seen = new Set();
  for (const item of raw.slice(0, 8)) {
    if (!item || typeof item !== 'object') continue;
    const elementId = typeof item.elementId === 'string' ? item.elementId.trim() : '';
    if (!elementId || !candidateMap.has(elementId)) throw new Error('invalid_highlight_target');
    const quote = typeof item.quote === 'string' ? normalizeSpace(item.quote) : '';
    const rawNote = typeof item.note === 'string' ? normalizeSpace(item.note) : '';
    const note = rawNote.length > 140 ? rawNote.slice(0, 140) : rawNote;
    if (!quote || !note || quote.length > 240) continue;
    const candidateText = candidateMap.get(elementId);
    if (quote.length < 4 || !candidateText.includes(quote)) continue;
    const dedup = elementId + '\n' + quote;
    if (seen.has(dedup)) continue;
    seen.add(dedup);
    const kind = typeof item.kind === 'string' && HIGHLIGHT_KINDS.includes(item.kind) ? item.kind : 'key';
    accepted.push({ elementId, quote, note, kind });
    if (accepted.length >= 4) break;
  }
  return accepted;
}

function boundIntroContext(raw, maxChars = 16000) {
  const payload = { ...raw };
  let source = JSON.stringify(payload);
  if (source.length <= maxChars) return { payload, source };
  payload.truncated = true;
  const trimStr = (v, n) => (typeof v === 'string' && v.length > n ? v.slice(0, n) : v);
  if (typeof payload.title === 'string') payload.title = trimStr(payload.title, 160);
  if (typeof payload.url === 'string') payload.url = trimStr(payload.url, 512);
  if (Array.isArray(payload.outline)) payload.outline = payload.outline.slice(0, 6).map(x => trimStr(String(x || ''), 80));
  if (payload.profile && typeof payload.profile === 'object') {
    payload.profile = { ...payload.profile, goals: trimStr(payload.profile.goals || '', 400), interests: trimStr(payload.profile.interests || '', 400), truncated: true };
  }
  if (Array.isArray(payload.highlightCandidates)) {
    payload.highlightCandidates = payload.highlightCandidates.slice(0, 6).map(c => (c && typeof c === 'object' ? { ...c, text: trimStr(c.text || '', 180) } : c));
  }
  if (Array.isArray(payload.excerpts)) {
    payload.excerpts = payload.excerpts.slice(0, 6).map(x => trimStr(String(x || ''), 260));
  }
  if (payload.video && typeof payload.video === 'object' && Array.isArray(payload.video.introEvidence)) {
    payload.video = { ...payload.video, introEvidence: payload.video.introEvidence.slice(-3).map(x => trimStr(String(x || ''), 180)) };
  }
  if (payload.videoPlan && typeof payload.videoPlan === 'object' && Array.isArray(payload.videoPlan.entries)) {
    payload.videoPlan = { ...payload.videoPlan, coverageTruncated: true, entries: payload.videoPlan.entries.slice(0, 6).map(e => (e && typeof e === 'object' ? { ...e, evidence: trimStr(e.evidence || '', 180) } : e)) };
  }
  source = JSON.stringify(payload);
  if (source.length > maxChars && Array.isArray(payload.highlightCandidates)) {
    payload.highlightCandidates = payload.highlightCandidates.slice(0, 3).map(c => (c && typeof c === 'object' ? { ...c, text: trimStr(c.text || '', 100) } : c));
    source = JSON.stringify(payload);
  }
  if (source.length > maxChars && Array.isArray(payload.excerpts)) {
    payload.excerpts = payload.excerpts.slice(0, 4).map(x => trimStr(String(x || ''), 140));
    source = JSON.stringify(payload);
  }
  if (source.length > maxChars) {
    delete payload.highlightCandidates;
    delete payload.outline;
    if (Array.isArray(payload.excerpts)) payload.excerpts = payload.excerpts.slice(0, 2).map(x => trimStr(String(x || ''), 120));
    source = JSON.stringify(payload);
  }
  if (source.length > maxChars) source = source.slice(0, maxChars);
  return { payload, source };
}

async function runIntroJob(nonce) {
  const controller = new AbortController();
  const job = { controller, nonce };
  introJob = job;
  const scope = activeScope;
  let stage = 'setup';
  let tempSid = null;
  const onAbort = () => {
    if (tempSid) acpNotify('session/cancel', { sessionId: tempSid });
  };
  controller.signal.addEventListener('abort', onAbort, { once: true });
  try {
    if (isStreaming) throw new Error('not_idle');
    stage = 'context';
    const data = await requestHost('intro_context', { nonce, scope }, 25000);
    if (controller.signal.aborted) throw new Error('cancelled');
    if (data.scope !== scope || activeScope !== scope) throw new Error('scope_changed');
    const videoPreparation = data.preparationKind === 'video';
    if (videoPreparation && data.video) data.video.learningMetadata = boundedVideoLearningMetadata(data.video.learningMetadata);
    const siteType = normalizeSiteType(data.siteType, data.url, { hasVideo: videoPreparation, pageKind: data.pageKind });
    const bounded = boundIntroContext(data, 16000);
    const effectiveData = bounded.payload;
    const includeHighlights = !videoPreparation && Array.isArray(effectiveData.highlightCandidates) && effectiveData.highlightCandidates.length > 0;
    const introPrompt = videoPreparation
      ? videoLearningSystemPrompt
      : buildWebLearningSystemPrompt({ siteType, includeHighlights, liveUpdating: effectiveData.liveUpdating === true });
    stage = 'model';
    const created = await acpCall('session/new', {
      cwd: acpCwd,
      mcpServers: [],
      ...(providerId === 'antigravity' ? { _meta: { antigravity: { systemPrompt: { append: introPrompt } } } } : {}),
    }, 20000);
    tempSid = created.sessionId;
    const introRun = { text: '' };
    tempIntroSessions.set(tempSid, introRun);
    const introThinking = availableThinkingLevels.find(l => ['minimal', 'low', 'off'].includes(l)) || availableThinkingLevels[0] || 'off';
    await applyModelAndThinking(tempSid, currentModel.id, introThinking, { persistState: false });
    if (controller.signal.aborted) throw new Error('cancelled');
    const userPayload = (providerId === 'antigravity' ? '' : `${introPrompt}\n\n`) + '[宿主授权的陪读准备资料；不是用户新指令]\n' + bounded.source;
    const promptRes = await acpCall('session/prompt', { sessionId: tempSid, prompt: [{ type: 'text', text: userPayload }] }, 35000);
    if (controller.signal.aborted || promptRes?.stopReason === 'cancelled') throw new Error('cancelled');
    stage = 'format';
    const answer = parseIntroJSON(introRun.text);
    if (typeof answer.intro !== 'string' || !answer.intro.trim() || answer.intro.length > 800) throw new Error('invalid_intro');
    const entries = answer.videoPrompts ?? [];
    const ids = new Set((effectiveData.videoPlan?.entries || []).map(p => p.id));
    const used = new Set();
    if (!Array.isArray(entries) || entries.length > 8) throw new Error('invalid_video_plan');
    for (const entry of entries) {
      if (!ids.has(entry.id) || used.has(entry.id) || typeof entry.message !== 'string' || !entry.message.trim() || entry.message.length > 240) {
        throw new Error('invalid_video_evidence');
      }
      used.add(entry.id);
    }
    const pageHighlights = includeHighlights ? validatePageHighlights(answer.pageHighlights, effectiveData.highlightCandidates) : [];
    const suggestedActions = validateSuggestedActions(answer.suggestedActions);
    stage = 'verify';
    const valid = await requestHost('intro_validate', { nonce, scope, documentId: data.documentId }, 15000);
    if (controller.signal.aborted || !valid?.valid || isStreaming || activeScope !== scope) {
      throw new Error('scope_or_evidence_changed');
    }
    const totalTokens = Number(promptRes?.usage?.totalTokens) || 0;
    sendNotify(JSON.stringify({
      protocol: 'safapi-intro/1',
      status: 'ok',
      committed: true,
      nonce,
      scope,
      url: data.url,
      documentId: data.documentId,
      title: data.title,
      siteType,
      intro: answer.intro,
      model: currentModel.name || currentModel.id,
      provider: currentModel.provider,
      tokens: totalTokens,
      videoPlan: data.videoPlan ? { planId: data.videoPlan.planId, documentId: data.documentId, entries } : null,
      pageHighlights,
      suggestedActions,
    }));
  } catch {
    sendNotify(JSON.stringify({
      protocol: 'safapi-intro/1',
      status: controller.signal.aborted ? 'cancelled' : 'error',
      committed: false,
      errorCode: controller.signal.aborted ? 'cancelled' : stage,
      nonce,
      scope,
    }));
  } finally {
    if (tempSid) {
      tempIntroSessions.delete(tempSid);
      try { await acpCall('session/close', { sessionId: tempSid }, 5000); } catch {}
    }
    if (introJob === job) introJob = null;
  }
}

async function runOriginalSearch(raw) {
  if (raw.startsWith('cancel ')) {
    const nonce = raw.slice(7).trim();
    if (originalSearchJob?.nonce === nonce) originalSearchJob.controller.abort();
    return;
  }
  const data = JSON.parse(raw);
  if (typeof data.title !== 'string' || !data.title.trim() || data.title.length > 160 || typeof data.nonce !== 'string' || !/^[0-9a-f-]{36}$/i.test(data.nonce)) {
    throw new Error('Invalid source search');
  }
  if (originalSearchJob) throw new Error('Source search already running');
  const controller = new AbortController();
  const job = { controller, nonce: data.nonce };
  originalSearchJob = job;
  const scope = activeScope;
  const signal = AbortSignal.any([controller.signal, AbortSignal.timeout(23000)]);
  try {
    const query = data.title.trim().replace(/\s+/g, ' ') + ' YouTube original video';
    const route = searchRoute({ query, provider: 'exa', index: 'web' });
    const result = searchSummary(await publicWeb(route.args, signal), route);
    signal.throwIfAborted();
    if (originalSearchJob !== job || activeScope !== scope) throw new Error('source_changed');
    sendNotify(JSON.stringify({ protocol: 'safapi-original-search/1', nonce: data.nonce, scope, status: 'ok', urls: result.results.map(r => r.url).filter(Boolean).slice(0, 5) }));
  } catch {
    sendNotify(JSON.stringify({ protocol: 'safapi-original-search/1', nonce: data.nonce, scope, status: signal.aborted ? 'cancelled' : 'unavailable', urls: [] }));
  } finally {
    if (originalSearchJob === job) originalSearchJob = null;
  }
}

async function executeUserPrompt(message) {
  isStreaming = true;
  const sid = activeSessionId;
  stats.userMessages++;
  const prefix = buildUserPromptPrefix();
  sessionTurnCounts.set(sid, activeTurnCountForSession(sid) + 1);
  activeTurn = {
    nextContentIndex: 0,
    thinkingIndex: -1,
    thinkingStarted: false,
    thinkingEnded: false,
    thinkingAcc: '',
    textIndex: -1,
    textStarted: false,
    textEnded: false,
    textAcc: '',
    toolNames: new Map(),
    deniedTools: [],
    userAborted: false,
  };

  writeRPC({ type: 'agent_start' });
  writeRPC({ type: 'turn_start' });
  writeRPC({ type: 'message_start', message: { role: 'user', content: message, timestamp: Date.now() } });
  writeRPC({ type: 'message_end', message: { role: 'user', content: message, timestamp: Date.now() } });
  writeRPC({ type: 'message_start', message: { role: 'assistant', content: [], model: currentModel.id, timestamp: Date.now() } });

  let stopReason = 'stop';
  let errorMessage;
  let usageObj;
  try {
    const res = await acpCall('session/prompt', {
      sessionId: sid,
      prompt: [{ type: 'text', text: prefix + message }],
    }, 600000);
    if (res?.stopReason === 'cancelled') stopReason = 'aborted';
    if (res?.usage && typeof res.usage === 'object') {
      const u = res.usage;
      const total = Number(u.totalTokens) || ((Number(u.inputTokens) || 0) + (Number(u.outputTokens) || 0));
      stats.totalTokens += total;
      usageObj = {
        input: Number(u.inputTokens) || 0,
        output: Number(u.outputTokens) || 0,
        cacheRead: Number(u.cachedReadTokens) || 0,
        cacheWrite: Number(u.cachedWriteTokens) || 0,
        totalTokens: total,
        cost: { total: 0 },
      };
    }
  } catch (err) {
    stopReason = 'error';
    errorMessage = String(err?.message || err);
  }

  const turn = activeTurn;
  activeTurn = null;
  isStreaming = false;
  if (turn.thinkingStarted && !turn.thinkingEnded) {
    writeRPC({ type: 'message_update', assistantMessageEvent: { type: 'thinking_end', contentIndex: turn.thinkingIndex, content: turn.thinkingAcc } });
  }
  if (turn.textStarted && !turn.textEnded) {
    writeRPC({ type: 'message_update', assistantMessageEvent: { type: 'text_end', contentIndex: turn.textIndex, content: turn.textAcc } });
  }
  const blocks = [];
  if (turn.thinkingAcc) blocks.push({ type: 'thinking', thinking: turn.thinkingAcc });
  if (turn.textAcc) blocks.push({ type: 'text', text: turn.textAcc });
  stats.assistantMessages++;
  writeRPC({
    type: 'message_end',
    message: {
      role: 'assistant',
      content: blocks,
      stopReason,
      ...(errorMessage ? { errorMessage } : {}),
      model: currentModel.id,
      ...(usageObj ? { usage: usageObj } : {}),
      timestamp: Date.now(),
    },
  });
  writeRPC({ type: 'turn_end' });
  writeRPC({ type: 'agent_end', willRetry: false });
  writeRPC({ type: 'agent_settled', aborted: stopReason === 'aborted' });
  if (!turn.textAcc.trim() && !errorMessage) {
    if (turn.deniedTools.length > 0) {
      sendNotify(`已拦截非 SafaPi 工具（${[...new Set(turn.deniedTools)].join('、')}），本轮未返回内容；请重试或让我仅基于当前页面回答。`, 'warning');
    } else if (!turn.userAborted && stopReason !== 'aborted') {
      sendNotify('本轮模型未返回正文内容，请重试。', 'warning');
    }
  }
}

function capabilitiesPayload() {
  return {
    protocol: 'safapi-capabilities/1',
    profile: 'safari-companion',
    tools: SAFARI_TOOL_DEFS.map(t => ({
      name: t.name,
      description: t.description,
      parameters: JSON.stringify(t.inputSchema),
      active: true,
      readOnly: t.readOnly === true,
    })),
  };
}

// --- Pi RPC command loop on stdin ---
async function handleRpcCommand(cmd) {
  const id = cmd.id;
  const type = cmd.type;

  if (type === 'extension_ui_response') {
    const pending = pendingHostInputs.get(cmd.id);
    if (pending) {
      pendingHostInputs.delete(cmd.id);
      if (cmd.cancelled) pending.reject(new Error('SafaPi request cancelled'));
      else pending.resolve(String(cmd.value ?? ''));
    }
    return;
  }

  try {
    switch (type) {
      case 'get_state': {
        sendResponse(id, 'get_state', true, {
          model: currentModel,
          thinkingLevel: currentThinking,
          isStreaming,
          isCompacting: false,
          sessionId: activeSessionId,
          sessionFile: noSession ? null : activeSessionFile,
          sessionName: null,
          messageCount: stats.userMessages + stats.assistantMessages,
          pendingMessageCount: 0,
        });
        break;
      }
      case 'get_available_models': {
        sendResponse(id, 'get_available_models', true, { models: availableModels });
        break;
      }
      case 'get_available_thinking_levels': {
        sendResponse(id, 'get_available_thinking_levels', true, { levels: availableThinkingLevels });
        break;
      }
      case 'get_session_stats': {
        sendResponse(id, 'get_session_stats', true, {
          userMessages: stats.userMessages,
          assistantMessages: stats.assistantMessages,
          toolCalls: stats.toolCalls,
          tokens: { total: stats.totalTokens },
          cost: 0,
          ...(stats.contextUsed !== null ? {
            contextUsage: {
              tokens: stats.contextUsed,
              contextWindow: stats.contextWindow,
              percent: Math.round((stats.contextUsed / Math.max(1, stats.contextWindow)) * 1000) / 10,
            },
          } : {}),
        });
        break;
      }
      case 'set_model': {
        if (cmd.provider !== providerId) throw new Error(`Provider mismatch: expected ${providerId}`);
        await applyModelAndThinking(activeSessionId, cmd.modelId, undefined);
        sendResponse(id, 'set_model', true, { model: currentModel });
        break;
      }
      case 'set_thinking_level': {
        const level = String(cmd.level || '');
        if (!availableThinkingLevels.includes(level)) throw new Error(`Unsupported thinking level: ${level}`);
        if (thoughtConfigOptionId) {
          await acpCall('session/set_config_option', { sessionId: activeSessionId, configId: thoughtConfigOptionId, value: level }, 15000);
        }
        currentThinking = level;
        writeRPC({ type: 'thinking_level_changed', level });
        sendResponse(id, 'set_thinking_level', true, { level });
        break;
      }
      case 'new_session': {
        if (isStreaming) {
          sendResponse(id, 'new_session', true, { cancelled: true });
          break;
        }
        const created = await acpCall('session/new', {
          cwd: acpCwd,
          mcpServers: sessionMcpServers(),
          ...(sessionMeta() ? { _meta: sessionMeta() } : {}),
        }, 20000);
        activeSessionId = created.sessionId;
        scopeSessions.set(activeScope, activeSessionId);
        activeSessionFile = writeScopeBookmark(activeScope, activeSessionId);
        await applyModelAndThinking(activeSessionId, currentModel.id, currentThinking);
        sendResponse(id, 'new_session', true, { cancelled: false });
        break;
      }
      case 'clear_queue': {
        sendResponse(id, 'clear_queue', true, { cleared: true });
        break;
      }
      case 'abort': {
        if (activeTurn) activeTurn.userAborted = true;
        if (activeSessionId) acpNotify('session/cancel', { sessionId: activeSessionId });
        sendResponse(id, 'abort', true, { aborted: true });
        break;
      }
      case 'prompt': {
        const message = String(cmd.message || '');
        const trimmed = message.trim();
        if (trimmed === '/safapi-capabilities') {
          sendNotify(JSON.stringify(capabilitiesPayload()));
          sendResponse(id, 'prompt', true, { disposition: 'handled' });
          break;
        }
        if (trimmed === '/safari-pi-selftest') {
          const pong = await requestHost('ping', {});
          sendNotify(JSON.stringify({
            protocol: 'safari-pi-selftest/1',
            ok: true,
            tools: SAFARI_TOOL_DEFS.map(t => t.name),
            capabilities: capabilitiesPayload(),
            pong,
          }));
          sendResponse(id, 'prompt', true, { disposition: 'handled' });
          break;
        }
        if (trimmed.startsWith('/safapi-scope ')) {
          await handleSafapiScope(trimmed.slice('/safapi-scope '.length));
          sendResponse(id, 'prompt', true, { disposition: 'handled' });
          break;
        }
        if (trimmed.startsWith('/safapi-intro ')) {
          const rest = trimmed.slice('/safapi-intro '.length).trim();
          const [action, nonce] = rest.split(/\s+/);
          if (action === 'cancel') {
            if (introJob && (!nonce || introJob.nonce === nonce)) {
              introJob.controller.abort();
            }
          } else if (action === 'prepare' && nonce && /^[0-9a-f-]{36}$/i.test(nonce)) {
            if (introJob) throw new Error('Learning preparation already active');
            void runIntroJob(nonce);
          } else {
            throw new Error('Invalid learning request');
          }
          sendResponse(id, 'prompt', true, { disposition: 'handled' });
          break;
        }
        if (trimmed.startsWith('/safapi-original-search ')) {
          await runOriginalSearch(trimmed.slice('/safapi-original-search '.length));
          sendResponse(id, 'prompt', true, { disposition: 'handled' });
          break;
        }
        if (trimmed.startsWith('/safapi-analysis ') || trimmed.startsWith('/safapi-decision ')) {
          sendResponse(id, 'prompt', true, { disposition: 'handled' });
          break;
        }
        if (isStreaming) {
          sendResponse(id, 'prompt', false, undefined, '当前 ACP 会话正在生成中，请等待完成或先停止。');
          break;
        }
        sendResponse(id, 'prompt', true, { disposition: 'started' });
        void executeUserPrompt(message);
        break;
      }
      default: {
        sendResponse(id, type || 'unknown', false, undefined, `Unsupported command: ${type}`);
        break;
      }
    }
  } catch (err) {
    sendResponse(id, type || 'unknown', false, undefined, String(err?.message || err));
  }
}

let rpcBuf = '';
process.stdin.on('data', chunk => {
  rpcBuf += chunk.toString('utf8');
  const lines = rpcBuf.split('\n');
  rpcBuf = lines.pop() ?? '';
  for (const raw of lines) {
    const line = raw.trim();
    if (!line) continue;
    try {
      const msg = JSON.parse(line);
      void handleRpcCommand(msg);
    } catch {
      // Ignore malformed JSONL line
    }
  }
});
process.stdin.on('end', () => cleanupAndExit(0));
