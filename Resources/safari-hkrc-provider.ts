// Same provider-only boundary audited for Zotero Pi. The source is NOT shipped
// in this repository: native host verifies exact local bytes before staging it.
import hkrc from './provider-openai-hkrc.ts';
export default async function safariHKRC(pi) {
  const facade = Object.freeze({
    registerProvider(configuration) {
      if (!configuration || configuration.id !== 'openai-hkrc') throw new Error('Unexpected provider identity');
      const {refreshModels, ...provider} = configuration;
      pi.registerProvider(provider);
    },
    registerCommand() { /* no terminal management UI in Safari */ },
  });
  await hkrc(facade);
}
