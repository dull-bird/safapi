// Narrow native Decisions adapter, based on the local pi-openai-decision 0.1.1
// provider. No global discovery, CUA hooks, chat provider, or subscription fallback.
import { createProvider } from '@earendil-works/pi-ai/models';
import { builtinProviders, getBuiltinClassifierModels } from '@earendil-works/pi-ai/providers/all';
const ID='openai-decision', MODEL='gpt-6-luna';
const stateKey=Symbol.for('safapi.decision.v1');
const state=(globalThis as any)[stateKey] ||= {attempts:0,inFlight:false,last:null};
const smoke={state:{synthetic:true,automatic_saving:false},questions:{phase:{type:'choice',instructions:'Judge only the synthetic setting. Is changing it necessary?',criteria:{needs_change:'Automatic saving is false.',appears_done:'Automatic saving is true.',unknown:'The setting is unknown.'}}}};
function errorCode(error:unknown){
  const text=String(error);
  if(/401|unauthor|incorrect.{0,20}key|authentication/i.test(text))return 'authentication_failed';
  if(/quota|billing|429|insufficient/i.test(text))return 'quota_or_billing';
  if(/timeout|timed out|abort/i.test(text))return 'timeout';
  return 'request_failed';
}
export default function decision(pi:any){
  const model=getBuiltinClassifierModels('openai').find((m:any)=>m.id===MODEL&&m.api==='openai-decisions');
  const upstream=builtinProviders().find((p:any)=>p.id==='openai');
  if(!model||!upstream?.classify)throw new Error('Pi has no native Decisions implementation');
  pi.registerProvider(createProvider({id:ID,name:'OpenAI Decision (independent API key)',baseUrl:model.baseUrl,models:[{...model,provider:ID}],
    auth:{apiKey:{name:'Decision API key',async login(interaction:any){
      interaction.signal.throwIfAborted();const key=(await interaction.prompt({type:'secret',message:'Decision API key'})).trim();
      interaction.signal.throwIfAborted();if(!key||key.length>4096||/\s/.test(key))throw new Error('invalid_decision_key');
      return {type:'api_key',key};
    },async resolve({credential,ctx,signal}:any){
      signal.throwIfAborted();const key=credential?.key??await ctx.env('OPENAI_DECISION_API_KEY');
      return key?{auth:{apiKey:key},source:credential?.key?'stored Decision API key':'OPENAI_DECISION_API_KEY'}:undefined;
    }}},classifiers:{'openai-decisions':{classify:(m:any,c:any,o:any)=>upstream.classify!(m,c,{...o,maxRetries:0,timeoutMs:15000})}}}));
  pi.registerCommand('safapi-decision',{description:'Host-owned Decision configuration/status/synthetic connection test; never uses chat subscription',handler:async(raw:string,ctx:any)=>{
    const [action='status',nonce]=raw.trim().split(' ');
    const runtime=(globalThis as any)[Symbol.for('safapi.models.v1')];
    const notify=()=>ctx.ui.notify(JSON.stringify({protocol:'safapi-decision/1',moduleLoaded:true,provider:ID,model:MODEL,keyConfigured:ctx.modelRegistry.getProviderAuthStatus(ID).configured,attempts:state.attempts,maxAttempts:20,last:state.last}),'info');
    if(action==='save'){
      if(!nonce||!/^[0-9a-f-]{36}$/i.test(nonce))throw new Error('Invalid settings request');
      // Secret travels only as the response to a host-intercepted UI request.
      // It never enters prompt text, session entries, status, or stdout.
      let key=await ctx.ui.input(JSON.stringify({protocol:'safapi-decision-key/1',nonce}),{timeout:15000});
      if(key===undefined){state.last={status:'cancelled',called:false};notify();return;}
      try{
        await runtime.login(ID,'api_key',{signal:AbortSignal.timeout(15000),prompt:async()=>key});
        state.last=null;
      }catch{state.last={status:'error',called:false,errorCode:'save_failed'};}
      finally{key=undefined;}
      notify();return;
    }
    if(action==='test'){
      if(state.inFlight){state.last={status:'skipped',called:false,errorCode:'busy'};notify();return;}
      if(state.attempts>=20){state.last={status:'skipped',called:false,errorCode:'call_limit'};notify();return;}
      if(!ctx.modelRegistry.getProviderAuthStatus(ID).configured){state.last={status:'skipped',called:false,errorCode:'missing_key'};notify();return;}
      state.inFlight=true;const start=Date.now();let called=false;
      try{
        const selected=ctx.modelRegistry.getModelOfType('classifier',ID,MODEL);
        if(!selected)throw new Error('model_unavailable');
        state.attempts++;called=true;
        const result=await ctx.modelRegistry.classify(selected,smoke,{signal:AbortSignal.timeout(15000),maxRetries:0});
        const answer=result.answers?.phase;
        if(result.stopReason==='error')throw new Error(result.errorMessage||'request_failed');
        if(result.stopReason!=='stop'||answer?.type!=='choice'||answer.choice!=='needs_change'||!Number.isFinite(answer.confidence)||answer.confidence<0||answer.confidence>1){
          state.last={status:'error',called:true,errorCode:'invalid_answer',elapsedMs:Date.now()-start};
        }else state.last={status:'ok',called:true,choice:answer.choice,confidence:answer.confidence,elapsedMs:Date.now()-start,tokens:result.usage?.totalTokens??null,testedAt:new Date().toISOString()};
      }catch(error){state.last={status:'error',called,errorCode:errorCode(error),elapsedMs:Date.now()-start};}
      finally{state.inFlight=false;}
      notify();return;
    }
    if(action!=='status')throw new Error('Unsupported Decision settings action');
    notify();
  }});
}
