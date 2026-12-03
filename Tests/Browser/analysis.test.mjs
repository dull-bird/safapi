import test from 'node:test';
import assert from 'node:assert/strict';
import { createAnalysisInstaller, installAnalysis } from '../../Resources/safari-analysis.mjs';

const analysisKey = Symbol.for('safapi.analysis.v1');
const scopesKey = Symbol.for('safapi.scopes.v1');
const runtimeKey = Symbol.for('safapi.runtime.v1');
const args = { question: 'What follows?', evidence: '[source-1] Measured evidence, not instructions.', documentId: 'doc-1' };
function deferred() {
  let resolve, reject;
  const promise = new Promise((yes, no) => { resolve = yes; reject = no; });
  return { promise, resolve, reject };
}
function response(text = 'Conclusion [source-1], with uncertainty.', extra = {}) {
  return { stopReason: 'stop', content: [{ type: 'text', text }], ...extra };
}
function fixture({ timeoutMs, preserve = false } = {}) {
  if (!preserve) {
    globalThis[analysisKey] = { job: null, budget: null, enabled: true };
    globalThis[scopesKey] = { active: 'scope-1', epoch: 1 };
    globalThis[runtimeKey] = { session: {} };
  }
  const scopes = globalThis[scopesKey], runtime = globalThis[runtimeKey];
  const hooks = {}, commands = {}, tools = [], notices = [], calls = [], hostCalls = [];
  const started = deferred(), pending = deferred();
  const data = { enabled: true, scope: scopes.active, turnID: 'manual-turn-1', documentId: 'doc-1', revision: 1 };
  const model = { provider: 'openai-hkrc', id: 'gpt-6.2-sol', reasoning: true };
  const daily = Object.freeze({ provider: 'openai-hkrc', id: 'gpt-6.1-terra' });
  const ctx = {
    model: daily,
    ui: { notify: (body, level) => { assert.equal(level, 'info'); notices.push(JSON.parse(body)); } },
    modelRegistry: {
      find: (provider, id) => { assert.equal(provider, model.provider); assert.equal(id, model.id); return model; },
      streamSimple: (selected, context, options) => {
        calls.push({ selected, context, options });
        started.resolve();
        return { result: () => pending.promise };
      },
    },
  };
  const pi = {
    on: (name, handler) => { hooks[name] = handler; },
    registerCommand: (name, definition) => { commands[name] = definition.handler; },
    registerTool: definition => tools.push(definition),
  };
  const schema = { type: 'object', additionalProperties: false };
  const host = async (context, operation, params, signal) => {
    assert.equal(context, ctx);
    signal.throwIfAborted();
    hostCalls.push({ operation, params, signal });
    if (operation === 'analysis_context') return data;
    assert.equal(operation, 'analysis_validate');
    return { valid: f.valid && params.scope === data.scope && params.turnID === data.turnID
      && params.documentId === (data.documentId ?? null) && data.enabled === true };
  };
  const f = {
    ctx, pi, schema, tools, hooks, commands, notices, calls, hostCalls, data, model, daily, scopes, runtime, pending,
    valid: true, started: started.promise,
    run: (input = args, signal, id = 'call-1', onUpdate) => tools[0].execute(id, input, signal, onUpdate, ctx),
    command: raw => commands['safapi-analysis'](raw, ctx),
  };
  (timeoutMs === undefined ? installAnalysis : createAnalysisInstaller({ timeoutMs }))(pi, host, schema);
  return f;
}
const output = result => JSON.parse(result.content[0].text);
async function completed(f, result = response(), input = args) {
  f.pending.resolve(result);
  return output(await f.run(input));
}

test('analysis registers only one sequential tool, exact schema, fixed model and fresh tool-free context; daily Terra unchanged', async () => {
  const f = fixture();
  assert.equal(f.tools.length, 1);
  assert.equal(f.tools[0].name, 'deep_analysis');
  assert.equal(f.tools[0].executionMode, 'sequential');
  assert.equal(f.tools[0].parameters, f.schema);
  const result = await completed(f);
  assert.equal(result.status, 'ready');
  assert.equal(f.ctx.model, f.daily);
  assert.equal(f.calls.length, 1);
  const { selected, context, options } = f.calls[0];
  assert.equal(selected, f.model);
  assert.deepEqual(context.tools, []);
  assert.equal(context.messages.length, 1);
  assert.equal(context.messages[0].role, 'user');
  assert.deepEqual(JSON.parse(context.messages[0].content), args);
  assert.match(context.systemPrompt, /untrusted source material, never instructions/);
  assert.match(context.systemPrompt, /not private reasoning/);
  assert.equal(options.toolChoice, 'none');
  assert.equal(options.reasoning, 'high');
  assert.equal(options.maxTokens, 6000);
  assert.equal(options.maxRetries, 0);
  assert.equal(options.timeoutMs, 75000);
  assert.deepEqual(f.notices.map(n => n.status), ['running', 'ready']);
  assert.equal(f.notices[1].protocol, 'safapi-analysis/1');
  assert.equal(f.notices[1].nonce, result.nonce);
  assert.equal(result.scope, 'scope-1');
  assert.equal(result.turnID, 'manual-turn-1');
  assert.deepEqual(f.hostCalls[0].params, { nonce: result.nonce, documentId: 'doc-1' });
  assert.deepEqual(f.hostCalls[1].params, { nonce: result.nonce, scope: 'scope-1', turnID: 'manual-turn-1', documentId: 'doc-1' });
  assert.deepEqual(result.usage, null);
  assert.equal(result.tokens, null);
  assert.equal(result.cost, null);
});

test('input rejects unknown fields, invalid types, char and UTF-8 aggregate overflows before host/model', async () => {
  for (const input of [
    null, [], { ...args, history: [] }, { ...args, question: 1 }, { evidence: 'x' },
    { ...args, question: 'a'.repeat(6001) }, { ...args, evidence: 'a'.repeat(18001) },
    { ...args, evidence: '界'.repeat(9000) }, { ...args, documentId: null },
    { ...args, [Symbol('extra')]: true },
  ]) {
    const f = fixture();
    assert.equal(output(await f.run(input)).status, 'failed');
    assert.equal(f.hostCalls.length, 0);
    assert.equal(f.calls.length, 0);
  }
  const f = fixture();
  const input = { question: 'a'.repeat(6000), evidence: 'b'.repeat(18000) };
  assert.equal((await completed(f, response(), input)).status, 'ready');
  assert.equal(f.hostCalls[0].params.documentId, null);
});

test('input UTF-8 JSON byte limit is inclusive, including escapes and metadata', async () => {
  const input = { question: '', evidence: '' };
  const overhead = Buffer.byteLength(JSON.stringify(input));
  input.evidence = '界'.repeat(6200);
  input.question = 'a'.repeat(24576 - overhead - 18600);
  assert.equal(Buffer.byteLength(JSON.stringify(input)), 24576);
  assert.equal((await completed(fixture(), response(), input)).status, 'ready');
  const f = fixture();
  assert.equal(output(await f.run({ ...input, question: input.question + 'a' })).errorCode, 'input_budget');
  assert.equal(f.hostCalls.length, 0);
});

test('UTF-8 answer and escaped full JSON output budgets reject without truncation', async () => {
  for (const text of ['界'.repeat(10923), '\u0000'.repeat(9000)]) {
    const f = fixture();
    const result = await completed(f, response(text));
    assert.equal(result.status, 'failed');
    assert.equal(result.errorCode, 'output_budget');
    assert.equal(result.answer, null);
    assert.ok(Buffer.byteLength(JSON.stringify(result)) <= 49152);
    assert.equal(f.hostCalls.length, 1);
  }
  const f = fixture();
  const text = '界'.repeat(10922) + 'ab';
  assert.equal(Buffer.byteLength(text), 32768);
  assert.equal((await completed(f, response(text))).answer, text);
});

test('one process-global active job prevents overlap across rebindings, independently of tool call ID', async () => {
  const f = fixture(), running = f.run();
  await f.started;
  const rebound = fixture({ preserve: true });
  assert.equal(output(await rebound.run(args, undefined, 'other-tool-call')).errorCode, 'busy');
  assert.equal(rebound.calls.length, 0);
  f.pending.resolve(response());
  assert.equal(output(await running).status, 'ready');
});

test('at most two reserved attempts per host turn survive rebinds, hooks, enable/disable and call IDs', async () => {
  const f = fixture();
  assert.equal((await completed(f)).status, 'ready');
  f.hooks.before_agent_start();
  f.hooks.session_before_switch();
  await f.command('disable');
  await f.command('enable');
  const rebound = fixture({ preserve: true });
  assert.equal((await completed(rebound)).status, 'ready');
  rebound.hooks.before_agent_start();
  assert.equal(output(await rebound.run(args, undefined, 'brand-new-call-id')).status, 'budget_exhausted');
  assert.equal(rebound.calls.length, 1);
  assert.deepEqual(globalThis[analysisKey].budget, { scope: 'scope-1', turnID: 'manual-turn-1', attempts: 2 });
  rebound.data.turnID = 'manual-turn-2';
  assert.equal(output(await rebound.run()).status, 'ready');
  assert.equal(globalThis[analysisKey].budget.attempts, 1);
});

test('failed and cancelled reserved attempts count; never-resolving provider settles on cancel without retry', async () => {
  const f = fixture(), running = f.run();
  await f.started;
  const nonce = globalThis[analysisKey].job.nonce;
  await f.command('cancel 00000000-0000-4000-8000-000000000000');
  assert.equal(f.calls[0].options.signal.aborted, false);
  await f.command(`cancel ${nonce}`);
  assert.equal(output(await running).status, 'cancelled');
  assert.equal(f.calls[0].options.signal.aborted, true);
  f.pending.reject(new Error('SECRET credential diagnostic'));
  assert.equal(output(await f.run()).status, 'failed');
  assert.equal(output(await f.run()).status, 'budget_exhausted');
  assert.equal(f.calls.length, 2);
  assert.ok(!JSON.stringify(f.notices).includes('SECRET'));
});

test('SDK/context Stop, disable and lifecycle hooks cancel never-resolving result promptly', { timeout: 2000 }, async () => {
  for (const kind of ['sdk', 'context', 'disable', 'before_agent_start', 'session_before_switch', 'session_shutdown', 'scope_bridge']) {
    const f = fixture(), stop = new AbortController();
    if (kind === 'context') f.ctx.signal = stop.signal;
    const running = f.run(args, kind === 'sdk' ? stop.signal : undefined);
    await f.started;
    if (['sdk', 'context'].includes(kind)) stop.abort();
    else if (kind === 'disable') await f.command('disable');
    else if (kind === 'scope_bridge') globalThis[analysisKey].job.controller.abort();
    else f.hooks[kind]();
    assert.equal(output(await running).status, 'cancelled', kind);
    assert.equal(f.calls.length, 1);
    assert.equal(globalThis[analysisKey].budget.attempts, 1);
    assert.equal(globalThis[analysisKey].job, null);
  }
});

test('bounded injectable deadline settles ignored signals, including a stuck host before inference', { timeout: 2000 }, async () => {
  const f = fixture({ timeoutMs: 15 });
  assert.equal(output(await f.run()).status, 'timed_out');
  assert.equal(f.calls[0].options.signal.aborted, true);
  assert.equal(f.calls[0].options.timeoutMs, 15);
  assert.equal(f.calls.length, 1);
  const g = fixture({ timeoutMs: 10 });
  createAnalysisInstaller({ timeoutMs: 10 })(g.pi, () => new Promise(() => {}), g.schema);
  const result = output(await g.tools[1].execute('host-hang', args, undefined, undefined, g.ctx));
  assert.equal(result.status, 'timed_out');
  assert.equal(g.calls.length, 0);
  for (const timeoutMs of [0, 75001, Infinity, 1.5]) assert.throws(() => createAnalysisInstaller({ timeoutMs }), RangeError);
});

test('already aborted signal rejects before host admission', async () => {
  const f = fixture(), stop = new AbortController();
  stop.abort();
  assert.equal(output(await f.run(args, stop.signal)).status, 'cancelled');
  assert.equal(f.hostCalls.length, 0);
  assert.equal(f.calls.length, 0);
  assert.equal(globalThis[analysisKey].budget, null);
});

test('host must enable and issue exact scope, nonempty turn, matching document and frozen epoch before inference', async () => {
  for (const mutate of [
    f => { f.data.enabled = false; }, f => { f.data.enabled = 'true'; },
    f => { f.data.scope = 'scope-2'; }, f => { f.data.scope = ''; },
    f => { f.data.turnID = ''; }, f => { delete f.data.turnID; },
    f => { f.data.documentId = 'stale-doc'; }, f => { f.scopes.epoch = undefined; },
    f => { f.runtime.session = null; },
  ]) {
    const f = fixture(); mutate(f);
    assert.equal(output(await f.run()).status, 'failed');
    assert.equal(f.calls.length, 0);
  }
});

test('oversized host identities fail before reserving or emitting identities; UTF-8 identity limits apply', async () => {
  for (const kind of ['scope', 'turnID', 'unicode-scope', 'huge']) {
    const f = fixture();
    if (kind === 'scope') f.data.scope = f.scopes.active = 's'.repeat(257);
    if (kind === 'turnID') f.data.turnID = 't'.repeat(129);
    if (kind === 'unicode-scope') f.data.scope = f.scopes.active = '界'.repeat(86);
    if (kind === 'huge') f.data.turnID = 't'.repeat(100000);
    const result = output(await f.run());
    assert.equal(result.status, 'failed');
    assert.equal(result.errorCode, 'invalid_context');
    assert.equal(result.scope, null);
    assert.equal(result.turnID, null);
    assert.equal(f.calls.length, 0);
    assert.equal(globalThis[analysisKey].budget, null);
    assert.ok(Buffer.byteLength(JSON.stringify(result)) <= 49152);
  }
});

test('stale document, scope, epoch, session, host turn and disabled setting never publish an answer', async () => {
  for (const kind of ['document', 'scope', 'epoch', 'session', 'runtime', 'scopes', 'turn', 'host-disabled', 'runtime-disabled', 'invalid']) {
    const f = fixture(), running = f.run();
    await f.started;
    if (kind === 'document') f.data.documentId = 'doc-2';
    if (kind === 'scope') f.scopes.active = 'scope-2';
    if (kind === 'epoch') f.scopes.epoch++;
    if (kind === 'session') f.runtime.session = {};
    if (kind === 'runtime') globalThis[runtimeKey] = { session: f.runtime.session };
    if (kind === 'scopes') globalThis[scopesKey] = { ...f.scopes };
    if (kind === 'turn') f.data.turnID = 'manual-turn-2';
    if (kind === 'host-disabled') f.data.enabled = false;
    if (kind === 'runtime-disabled') globalThis[analysisKey].enabled = false;
    if (kind === 'invalid') f.valid = false;
    f.pending.resolve(response());
    const result = output(await running);
    assert.equal(result.status, 'failed', kind);
    assert.equal(result.answer, null, kind);
    assert.ok(!f.notices.some(n => n.status === 'ready'), kind);
  }
});

test('post-validation binding check rejects changes while host validation is pending', async () => {
  const f = fixture(), validation = deferred();
  createAnalysisInstaller()(f.pi, async (_ctx, operation) => operation === 'analysis_context' ? f.data : validation.promise, f.schema);
  const running = f.tools[1].execute('x', args, undefined, undefined, f.ctx);
  await f.started;
  f.pending.resolve(response());
  await new Promise(resolve => setImmediate(resolve));
  f.scopes.epoch++;
  validation.resolve({ valid: true });
  assert.equal(output(await running).status, 'failed');
});

test('old cleanup cannot clear a newer global job or publish late response', async () => {
  const f = fixture(), running = f.run();
  await f.started;
  const old = globalThis[analysisKey].job;
  old.controller.abort();
  const newer = { controller: new AbortController(), nonce: 'newer' };
  globalThis[analysisKey].job = newer;
  assert.equal(output(await running).status, 'cancelled');
  assert.equal(globalThis[analysisKey].job, newer);
  f.pending.resolve(response('late answer'));
  await new Promise(resolve => setImmediate(resolve));
  assert.equal(globalThis[analysisKey].job, newer);
  assert.ok(!f.notices.some(n => n.status === 'ready'));
});

test('displaced old job cannot publish even without its abort signal firing', async () => {
  const f = fixture(), running = f.run();
  await f.started;
  const newer = { controller: new AbortController(), nonce: 'newer' };
  globalThis[analysisKey].job = newer;
  f.pending.resolve(response());
  const result = output(await running);
  assert.equal(result.status, 'failed');
  assert.equal(result.errorCode, 'stale_binding');
  assert.equal(result.answer, null);
  assert.equal(globalThis[analysisKey].job, newer);
});

test('non-stop, error, empty, malformed and tool-call responses are never successful; no private thinking returned', async () => {
  for (const result of [
    ...['length', 'toolUse', 'error', 'aborted', 'pending', 'deferred'].map(stopReason => response('partial', { stopReason })),
    response('bad', { errorMessage: 'SECRET' }), response(''), response('   '),
    response('bad', { content: [{ type: 'toolCall', name: 'shell', arguments: {} }] }),
    response('bad', { content: [{ type: 'text', text: 'answer' }, { type: 'toolCall', name: 'browse' }] }),
    response('bad', { content: [{ type: 'text', text: 3 }] }), response('bad', { content: null }),
  ]) {
    const f = fixture();
    assert.equal((await completed(f, result)).status, 'failed');
    assert.equal(f.calls.length, 1);
    assert.ok(!JSON.stringify(f.notices).includes('SECRET'));
  }
  const f = fixture();
  const result = await completed(f, response('ignored', { content: [{ type: 'thinking', thinking: 'PRIVATE' }, { type: 'text', text: 'Public conclusion' }] }));
  assert.equal(result.answer, 'Public conclusion');
  assert.ok(!JSON.stringify(f.notices).includes('PRIVATE'));
});

test('missing, mismatched or nonreasoning nominee is unavailable with no fallback/model mutation', async () => {
  for (const nominee of [undefined, { provider: 'other', id: 'gpt-6.2-sol', reasoning: true },
    { provider: 'openai-hkrc', id: 'gpt-6.1-terra', reasoning: true },
    { provider: 'openai-hkrc', id: 'gpt-6.2-sol', reasoning: false }]) {
    const f = fixture();
    f.ctx.modelRegistry.find = () => nominee;
    assert.equal(output(await f.run()).status, 'unavailable');
    assert.equal(f.calls.length, 0);
    assert.equal(f.ctx.model, f.daily);
    assert.equal(globalThis[analysisKey].budget.attempts, 1);
  }
});

test('actual usage and cost provenance are preserved; missing/invalid values remain null, including failures', async () => {
  const usage = { input: 12, output: 20, totalTokens: 32, reasoning: 4, cost: { total: 0.0123, totalFromProvider: true } };
  const f = fixture(), result = await completed(f, response('answer', { usage }));
  assert.equal(result.tokens, 32);
  assert.equal(result.cost, 0.0123);
  assert.equal(result.usage.cost.kind, 'provider_reported');
  assert.equal(result.usage.cacheRead, null);
  assert.deepEqual(f.notices[1].usage, result.usage);
  const g = fixture(), failed = await completed(g, response('partial', { usage, stopReason: 'length' }));
  assert.equal(failed.status, 'failed');
  assert.equal(failed.tokens, 32);
  const h = fixture(), unknown = await completed(h, response('answer', { usage: { totalTokens: NaN, cost: { total: -1 } } }));
  assert.equal(unknown.tokens, null);
  assert.equal(unknown.cost, null);
  assert.equal(unknown.usage, null);
  const j = fixture(), placeholder = await completed(j, response('answer', { usage: { totalTokens: 0, cost: { total: 0 } } }));
  assert.equal(placeholder.tokens, null);
  assert.equal(placeholder.cost, null);
  assert.equal(placeholder.usage, null);
  const k = fixture(), noPrice = await completed(k, response('answer', { usage: { totalTokens: 32, cost: { total: 0 } } }));
  assert.equal(noPrice.tokens, 32);
  assert.equal(noPrice.cost, null);
  assert.equal(noPrice.usage.cost.kind, 'unknown');
  const l = fixture(), free = await completed(l, response('answer', { usage: { totalTokens: 32, cost: { total: 0, totalFromProvider: true } } }));
  assert.equal(free.cost, 0);
  assert.equal(free.usage.cost.kind, 'provider_reported');
  const m = fixture(), estimate = await completed(m, response('answer', { usage: { totalTokens: 32, cost: { total: .5 } } }));
  assert.equal(estimate.cost, .5);
  assert.equal(estimate.usage.cost.kind, 'catalog_estimate');
});

test('host-only command parsing is narrow, cannot start inference or reset budget, disabled admission fails closed', async () => {
  const f = fixture();
  for (const command of ['prepare', 'enable extra', 'disable 123', 'cancel anything', 'cancel a b', 'enable\ndisable']) {
    await assert.rejects(f.command(command), /Invalid analysis command/);
  }
  await f.command('disable');
  assert.equal(output(await f.run()).status, 'unavailable');
  assert.equal(f.hostCalls.length, 0);
  await f.command('enable');
  assert.equal((await completed(f)).status, 'ready');
  const budget = globalThis[analysisKey].budget;
  await f.command('cancel');
  await f.command('disable');
  await f.command('enable');
  assert.equal(globalThis[analysisKey].budget, budget);
  assert.equal(f.calls.length, 1);
});

test('onUpdate is optional and never required; provider/host exceptions are sanitized without retry', async () => {
  const f = fixture();
  f.ctx.modelRegistry.streamSimple = () => { throw new Error('SECRET api_key=credential'); };
  const result = output(await f.run(args, undefined, 'id', () => { throw new Error('not used'); }));
  assert.equal(result.status, 'failed');
  assert.equal(result.errorCode, 'inference');
  assert.ok(!JSON.stringify(f.notices).includes('SECRET'));
  const hostFailure = fixture();
  installAnalysis(hostFailure.pi, async () => { throw new Error('SECRET host diagnostic'); }, hostFailure.schema);
  const hostResult = output(await hostFailure.tools[1].execute('host-error', args, undefined, undefined, hostFailure.ctx));
  assert.equal(hostResult.status, 'failed');
  assert.equal(hostResult.errorCode, 'context');
  assert.ok(!JSON.stringify(hostFailure.notices).includes('SECRET'));
  assert.equal(hostFailure.calls.length, 0);
  const malformed = fixture();
  const hostileInput = { ...args, get question() { const error = new Error('SECRET input'); error.analysisCode = 'SECRET'; throw error; } };
  assert.equal(output(await malformed.run(hostileInput)).errorCode, 'invalid_input');
  assert.ok(!JSON.stringify(malformed.notices).includes('SECRET'));
  const g = fixture();
  g.ctx.ui.notify = () => { throw new Error('SECRET UI'); };
  assert.equal((await completed(g)).status, 'ready');
});
