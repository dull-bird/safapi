import {searchRoute,searchSummary} from './safari-public-search.mjs';
// Host-only bounded public-title discovery; no model, implicit page access or browser tabs.
const key=Symbol.for('safapi.originalSearch.v1');
const state=globalThis[key] ||= {job:null};
export function installOriginalSearch(pi,publicWeb){
  pi.registerCommand('safapi-original-search',{description:'Host-owned one-shot public YouTube source discovery',handler:async(raw,ctx)=>{
    if(raw.startsWith('cancel ')){
      const nonce=raw.slice(7).trim();if(state.job?.nonce===nonce)state.job.controller.abort();return;
    }
    const data=JSON.parse(raw);
    if(typeof data.title!=='string'||!data.title.trim()||data.title.length>160||typeof data.nonce!=='string'||!/^[0-9a-f-]{36}$/i.test(data.nonce))throw Error('Invalid source search');
    if(state.job)throw Error('Source search already running');
    const controller=new AbortController(),job={controller,nonce:data.nonce};state.job=job;
    const scopes=globalThis[Symbol.for('safapi.scopes.v1')],scope=scopes.active,epoch=scopes.epoch;
    const signal=AbortSignal.any([controller.signal,AbortSignal.timeout(23000)]);
    try{
      const query=data.title.trim().replace(/\s+/g,' ')+' YouTube original video';
      const route=searchRoute({query,provider:'exa',index:'web'});
      const result=searchSummary(await publicWeb(route.args,signal),route);
      signal.throwIfAborted();
      if(state.job!==job||scopes.active!==scope||scopes.epoch!==epoch)throw Error('source_changed');
      // Discovery only. Native code canonicalizes IDs, rejects ambiguity and revalidates source before GET.
      ctx.ui.notify(JSON.stringify({protocol:'safapi-original-search/1',nonce:data.nonce,scope,status:'ok',urls:result.results.map(r=>r.url).filter(Boolean).slice(0,5)}),'info');
    }catch{
      ctx.ui.notify(JSON.stringify({protocol:'safapi-original-search/1',nonce:data.nonce,scope,status:signal.aborted?'cancelled':'unavailable',urls:[]}),'info');
    }finally{if(state.job===job)state.job=null;}
  }});
}
