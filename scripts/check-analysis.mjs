// Explicit opt-in paid smoke of the production bounded module + actual SDK registry.
// Synthetic host only: this does not certify native UI/admission or semantic superiority.
import { readFile, mkdtemp, chmod, copyFile, writeFile, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { createHash } from 'node:crypto';
import { dirname, join, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';
import { fileURLToPath } from 'node:url';
import { installAnalysis } from '../Resources/safari-analysis.mjs';
if (process.argv.length !== 3 || process.argv[2] !== '--live') {
  console.error('Explicit --live required: one synthetic GPT-6.2 Sol high request, <=75s/6000 output tokens, no retries.');
  process.exit(64);
}
const root = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const sdkURL = pathToFileURL('/opt/homebrew/Cellar/pi-coding-agent/1.5.0/libexec/lib/node_modules/@earendil-works/pi-coding-agent/dist/index.js');
const sdk = await import(sdkURL.href);
const { loadExtensions } = await import(new URL('./core/extensions/loader.js', sdkURL).href);
const settingsPath = join(sdk.getAgentDir(), 'settings.json');
const hash = async () => createHash('sha256').update(await readFile(settingsPath)).digest('hex');
const originalSettings = await hash();
const staging = await mkdtemp(join(tmpdir(), 'safapi-analysis-smoke-')); await chmod(staging, 0o700);
try {
  const providerBytes = await readFile(join(sdk.getAgentDir(), 'extensions/openai-hkrc.ts'));
  if (providerBytes.length !== 9150 || createHash('sha256').update(providerBytes).digest('hex') !== '70002b47ec9f8fdb0454aed15bd8858009e24878139f0adb1fee89bf244e557b') throw new Error('Provider audit mismatch; no fallback');
  await copyFile(join(root, 'Resources/safari-hkrc-provider.ts'), join(staging, 'safari-hkrc-provider.ts'));
  await chmod(join(staging, 'safari-hkrc-provider.ts'), 0o600);
  await writeFile(join(staging, 'provider-openai-hkrc.ts'), providerBytes, { mode: 0o600 });
  const runtime = await sdk.ModelRuntime.create({ allowModelNetwork: false });
  const loaded = await loadExtensions([join(staging, 'safari-hkrc-provider.ts')], staging);
  if (loaded.errors.length || loaded.runtime.pendingProviderRegistrations.length || loaded.runtime.pendingVirtualModelRegistrations.length) throw new Error('Fixed provider load failed');
  for (const { provider } of loaded.runtime.pendingNativeProviderRegistrations) {
    if (provider.id !== 'openai-hkrc') throw new Error('Unexpected provider; no fallback');
    runtime.registerNativeProvider(provider);
  }
  await runtime.refresh({ allowNetwork: false });
  const registry = new sdk.ModelRegistry(runtime);
  const scopes = { active: 'synthetic-analysis-smoke', epoch: 1 };
  globalThis[Symbol.for('safapi.scopes.v1')] = scopes;
  globalThis[Symbol.for('safapi.runtime.v1')] = { session: {} };
  const data = { enabled: true, scope: scopes.active, turnID: 'synthetic-manual-turn', documentId: null };
  let definition, requests = 0;
  const ctx = {
    model: registry.find('openai-hkrc', 'gpt-6.1-terra'),
    modelRegistry: { find: (...args) => registry.find(...args), streamSimple: (model, context, options) => {
      if (++requests !== 1 || model.provider !== 'openai-hkrc' || model.id !== 'gpt-6.2-sol' || options.reasoning !== 'high' || options.maxRetries !== 0 || context.tools.length || options.toolChoice !== 'none') throw new Error('Inference contract mismatch');
      return registry.streamSimple(model, context, options);
    } },
    ui: { notify() {} },
  };
  installAnalysis({ on() {}, registerCommand() {}, registerTool(tool) { definition = tool; } }, async (_ctx, operation, args, signal) => {
    signal.throwIfAborted();
    if (operation === 'analysis_context') return data;
    if (operation !== 'analysis_validate') throw new Error('Unexpected operation');
    return { valid: args.scope === data.scope && args.turnID === data.turnID && args.documentId === null };
  }, { type: 'object' });
  const output = await definition.execute('synthetic-analysis-call', {
    question: 'Two independent fair coin tosses: what is the probability of at least one head? Give a concise final answer and one verification, without private reasoning.',
    evidence: 'Synthetic public arithmetic fixture only: each toss independently has head probability 1/2. No personal documents, browsing history or user profile.',
  }, undefined, undefined, ctx);
  const result = JSON.parse(output.content[0].text);
  if (result.status !== 'ready' || requests !== 1 || !result.answer) throw new Error('Advisor result '+result.status+'/'+(result.errorCode ?? 'missing'));
  if (ctx.model?.id !== 'gpt-6.1-terra') throw new Error('Daily model changed');
  console.log('ANALYSIS_CALL_OK module + actual SDK registry, synthetic host, one fixed openai-hkrc/gpt-6.2-sol high request, no fallback');
  console.log('ANALYSIS_ANSWER', result.answer.slice(0, 1600));
  console.log('ANALYSIS_USAGE', JSON.stringify({ tokens: result.tokens, cost: result.cost, costKind: result.usage?.cost?.kind ?? 'unknown' }));
} finally {
  await rm(staging, { recursive: true });
  if (await hash() !== originalSettings) throw new Error('Global settings changed');
  console.log('GLOBAL_SETTINGS_UNCHANGED');
}
