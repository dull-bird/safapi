// Fixed-resource Pi SDK host. Never enumerate global packages/extensions.
// ModelRuntime alone uses the existing production credential store.
import {pathToFileURL} from 'node:url';
import {dirname} from 'node:path';
const args=process.argv.slice(2);
const value=flag=>args[args.indexOf(flag)+1];
process.env.PI_OFFLINE='1';
try {
  const sdkURL=pathToFileURL(value('--sdk'));
  const sdk=await import(sdkURL.href);
  // Pi 1.5's explicit path loader; unlike DefaultResourceLoader it performs no
  // package discovery (even noExtensions=true can enumerate package manifests).
  const {loadExtensions}=await import(new URL('./core/extensions/loader.js',sdkURL).href);
  const {SettingsManager,ModelRuntime,getAgentDir,createAgentSessionRuntime,createAgentSessionFromServices,SessionManager,runRpcMode}=sdk;
  const bridge=value('--extension');const sessions=value('--session-dir');const cwd=dirname(bridge);
  const saved=SettingsManager.create(cwd,getAgentDir()).getGlobalSettings();
  const hasProvider=args.includes('--app-provider'),hasModel=args.includes('--app-model');
  if(hasProvider!==hasModel)throw new Error('Incomplete App model selection; no fallback');
  const selected={
    provider:hasProvider?value('--app-provider'):saved.defaultProvider,
    model:hasModel?value('--app-model'):saved.defaultModel,
    thinking:args.includes('--app-thinking')?value('--app-thinking'):saved.defaultThinkingLevel
  };
  if((hasProvider&&(!selected.provider||!selected.model||selected.provider.length>128||selected.model.length>256||/[\s\x00-\x1f]/.test(selected.provider+selected.model)))||
     (args.includes('--app-thinking')&&!['off','minimal','low','medium','high','xhigh','max'].includes(selected.thinking)))throw new Error('Invalid App model selection; no fallback');
  const settings=SettingsManager.inMemory({defaultProvider:selected.provider,defaultModel:selected.model,
    defaultThinkingLevel:selected.thinking,packages:[],extensions:[],skills:[],prompts:[],themes:[],retry:{enabled:false}});
  const modelRuntime=await ModelRuntime.create({allowModelNetwork:false});
  globalThis[Symbol.for('safapi.models.v1')]=modelRuntime;
  const paths=[bridge,...(args.includes('--provider-extension')?[value('--provider-extension')]:[]),...(args.includes('--decision-extension')?[value('--decision-extension')]:[])];
  const make=async ({cwd,sessionManager,sessionStartEvent})=>{
    const scopes=globalThis[Symbol.for('safapi.scopes.v1')];
    if(scopes?.pending){sessionManager=SessionManager.inMemory(cwd,undefined,scopes.pending);scopes.pending=null;}
    const extensions=await loadExtensions(paths,cwd);
    if(extensions.errors.length) throw new Error('Fixed Safari extension load failed: '+extensions.errors.map(e=>e.error).join('; '));
    if(extensions.runtime.pendingProviderRegistrations.length || extensions.runtime.pendingVirtualModelRegistrations.length) throw new Error('Unexpected non-native provider registration');
    for(const {provider} of extensions.runtime.pendingNativeProviderRegistrations) {
      if(!['openai-hkrc','openai-decision'].includes(provider.id)) throw new Error('Unexpected provider identity');
      modelRuntime.registerNativeProvider(provider);
    }
    extensions.runtime.pendingNativeProviderRegistrations=[];
    await modelRuntime.refresh({allowNetwork:false});
    const loader={getExtensions:()=>extensions,getSkills:()=>({skills:[],diagnostics:[]}),getPrompts:()=>({prompts:[],diagnostics:[]}),
      getThemes:()=>({themes:[],diagnostics:[]}),getAgentsFiles:()=>({agentsFiles:[]}),getSystemPrompt:()=>value('--system-prompt'),
      getSystemPromptSource:()=>undefined,getAppendSystemPrompt:()=>[],getAppendSystemPromptSources:()=>[],extendResources:()=>{},reload:async()=>{}};
    const services={cwd,agentDir:cwd,modelRuntime,settingsManager:settings,resourceLoader:loader,diagnostics:[]};
    const provider=settings.getDefaultProvider(),modelID=settings.getDefaultModel();
    const requested=provider&&modelID?modelRuntime.getModel(provider,modelID):undefined;
    if(provider&&modelID&&!requested) throw new Error('Configured model unavailable; no provider fallback');
    const created=await createAgentSessionFromServices({services,sessionManager,sessionStartEvent,model:requested,
      thinkingLevel:settings.getDefaultThinkingLevel(),noTools:'builtin',tools:value('--tools').split(',')});
    return {...created,services,diagnostics:[]};
  };
  const manager=args.includes('--no-session')?SessionManager.inMemory(cwd):SessionManager.create(cwd,sessions);
  if(args.includes('--scope-fixture-test')){
    manager.appendMessage({role:'user',content:'SAFAPI_SYNTHETIC_SCOPE_FIXTURE',timestamp:1});
    manager.appendMessage({role:'assistant',content:[{type:'text',text:'SAFAPI_SYNTHETIC_SCOPE_ACK'}],api:'openai-responses',provider:'openai',model:'synthetic-fixture',usage:{input:0,output:0,cacheRead:0,cacheWrite:0,totalTokens:0,cost:{input:0,output:0,cacheRead:0,cacheWrite:0,total:0}},stopReason:'stop',timestamp:2});
  }
  const runtime=await createAgentSessionRuntime(make,{cwd,agentDir:cwd,sessionManager:manager});
  globalThis[Symbol.for('safapi.runtime.v1')]=runtime;
  process.stderr.write('SafaPi runtime: isolated RPC ready\n');
  await runRpcMode(runtime);
} catch(error) {
  console.error('SafaPi runtime startup failed: '+String(error?.message||error).slice(0,2000));
  process.exit(1);
}
