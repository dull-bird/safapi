import {boundedVideoLearningMetadata,buildVideoLearningSystemPrompt} from './safari-video-learning.mjs';
import {HIGHLIGHT_KINDS,buildWebLearningSystemPrompt,normalizeSiteType} from './safari-site-prompts.mjs';
// One bounded, tool-free advance model request. Playback triggers never enter here.
const key=Symbol.for('safapi.learning.v1');
const state=globalThis[key] ||= {job:null};
const normalizeSpace=(value)=>String(value||'').replace(/\s+/g,' ').trim();
// Resolve cancellation/deadlines even if an SDK/provider ignores its AbortSignal. No retry.
function abortable(promise,signal){
  signal.throwIfAborted();
  return new Promise((resolve,reject)=>{
    const cleanup=()=>signal.removeEventListener('abort',abort);
    const abort=()=>{cleanup();reject(signal.reason||new Error('cancelled'));};
    signal.addEventListener('abort',abort,{once:true});
    Promise.resolve(promise).then(value=>{cleanup();resolve(value);},error=>{cleanup();reject(error);});
    if(signal.aborted)abort();
  });
}
function parseIntroJSON(raw){
  const clean=String(raw||'').trim().replace(/^```(?:json)?\s*([\s\S]*?)\s*```$/,'$1').trim();
  if(clean.length>12000)throw new Error('reply_budget');
  try{return JSON.parse(clean);}catch{}
  const start=clean.indexOf('{'),end=clean.lastIndexOf('}');
  if(start>=0&&end>start){
    const candidate=clean.slice(start,end+1);
    return JSON.parse(candidate);
  }
  throw new Error('invalid_json');
}
function validateSuggestedActions(raw){
  if(!Array.isArray(raw))return [];
  const accepted=[],seen=new Set();
  for(const item of raw.slice(0,6)){
    if(!item||typeof item!=='object')continue;
    const label=normalizeSpace(item.label).replace(/[·•]/g,' ').replace(/\s+/g,' ').trim().slice(0,16);
    const prompt=normalizeSpace(item.prompt).replace(/[·•]/g,' ').replace(/\s+/g,' ').trim().slice(0,240);
    if(label.length<2||prompt.length<4||seen.has(label))continue;
    seen.add(label);
    accepted.push({label,prompt,needsClarification:item.needsClarification===true});
    if(accepted.length>=3)break;
  }
  return accepted;
}
function validatePageHighlights(raw,candidates){
  if(raw===undefined||raw===null)return [];
  if(!Array.isArray(raw))throw new Error('invalid_page_highlights');
  const candidateMap=new Map();
  for(const c of Array.isArray(candidates)?candidates:[]){
    if(c&&typeof c.elementId==='string'&&c.elementId.trim()&&typeof c.text==='string'&&c.text.trim()){
      candidateMap.set(c.elementId,normalizeSpace(c.text));
    }
  }
  if(!candidateMap.size){
    if(raw.length>0)throw new Error('invalid_highlight_target');
    return [];
  }
  const accepted=[],seen=new Set();
  for(const item of raw.slice(0,8)){
    if(!item||typeof item!=='object')continue;
    const elementId=typeof item.elementId==='string'?item.elementId.trim():'';
    if(!elementId||!candidateMap.has(elementId))throw new Error('invalid_highlight_target');
    const quote=typeof item.quote==='string'?normalizeSpace(item.quote):'';
    const rawNote=typeof item.note==='string'?normalizeSpace(item.note):'';
    const note=rawNote.length>140?rawNote.slice(0,140):rawNote;
    if(!quote||!note||quote.length>240)continue;
    const candidateText=candidateMap.get(elementId);
    if(quote.length<4||!candidateText.includes(quote))continue;
    const dedup=elementId+'\n'+quote;
    if(seen.has(dedup))continue;
    seen.add(dedup);
    const kind=typeof item.kind==='string'&&HIGHLIGHT_KINDS.includes(item.kind)?item.kind:'key';
    accepted.push({elementId,quote,note,kind});
    if(accepted.length>=4)break;
  }
  return accepted;
}
function boundIntroContext(raw,maxChars=16000){
  let payload={...raw};
  let source=JSON.stringify(payload);
  if(source.length<=maxChars)return {payload,source};
  payload.truncated=true;
  const trimStr=(v,n)=>typeof v==='string'&&v.length>n?v.slice(0,n):v;
  if(typeof payload.title==='string')payload.title=trimStr(payload.title,160);
  if(typeof payload.url==='string')payload.url=trimStr(payload.url,512);
  if(Array.isArray(payload.outline))payload.outline=payload.outline.slice(0,6).map(x=>trimStr(String(x||''),80));
  if(payload.profile&&typeof payload.profile==='object'){
    payload.profile={...payload.profile,goals:trimStr(payload.profile.goals||'',400),interests:trimStr(payload.profile.interests||'',400),truncated:true};
  }
  if(Array.isArray(payload.highlightCandidates)){
    payload.highlightCandidates=payload.highlightCandidates.slice(0,6).map(c=>c&&typeof c==='object'?{...c,text:trimStr(c.text||'',180)}:c);
  }
  if(Array.isArray(payload.excerpts)){
    payload.excerpts=payload.excerpts.slice(0,6).map(x=>trimStr(String(x||''),260));
  }
  if(payload.video&&typeof payload.video==='object'&&Array.isArray(payload.video.introEvidence)){
    payload.video={...payload.video,introEvidence:payload.video.introEvidence.slice(-3).map(x=>trimStr(String(x||''),180))};
  }
  if(payload.videoPlan&&typeof payload.videoPlan==='object'&&Array.isArray(payload.videoPlan.entries)){
    payload.videoPlan={...payload.videoPlan,coverageTruncated:true,entries:payload.videoPlan.entries.slice(0,6).map(e=>e&&typeof e==='object'?{...e,evidence:trimStr(e.evidence||'',180)}:e)};
  }
  source=JSON.stringify(payload);
  if(source.length>maxChars&&Array.isArray(payload.highlightCandidates)){
    payload.highlightCandidates=payload.highlightCandidates.slice(0,3).map(c=>c&&typeof c==='object'?{...c,text:trimStr(c.text||'',100)}:c);
    source=JSON.stringify(payload);
  }
  if(source.length>maxChars&&Array.isArray(payload.excerpts)){
    payload.excerpts=payload.excerpts.slice(0,4).map(x=>trimStr(String(x||''),140));
    source=JSON.stringify(payload);
  }
  if(source.length>maxChars){
    delete payload.highlightCandidates;
    delete payload.outline;
    delete payload.sitePack;
    if(Array.isArray(payload.excerpts))payload.excerpts=payload.excerpts.slice(0,2).map(x=>trimStr(String(x||''),120));
    source=JSON.stringify(payload);
  }
  if(source.length>maxChars){
    source=source.slice(0,maxChars);
  }
  return {payload,source};
}
export function installLearning(pi,host){
  pi.on('before_agent_start',()=>{state.job?.controller.abort();});
  pi.registerCommand('safapi-intro',{description:'Host-owned optional proactive preparation or cancellation',handler:async(raw,ctx)=>{
    const [action,nonce]=raw.trim().split(' ');
    if(action==='cancel'){if(!nonce||state.job?.nonce===nonce)state.job?.controller.abort();return;}
    if(action!=='prepare'||!nonce||!/^[0-9a-f-]{36}$/i.test(nonce))throw new Error('Invalid learning request');
    if(state.job)throw new Error('Learning preparation already active');
    const controller=new AbortController(),job={controller,nonce};state.job=job;
    const signal=AbortSignal.any([controller.signal,AbortSignal.timeout(55000)]);
    const scopes=globalThis[Symbol.for('safapi.scopes.v1')],epoch=scopes.epoch??0,scope=scopes.active;
    const runtime=globalThis[Symbol.for('safapi.runtime.v1')],session=runtime.session;
    let stage='setup';
    try{
      if(typeof session?.refreshContext!=='function'||typeof ctx.modelRegistry.streamSimple!=='function')throw new Error('unsupported_sdk');
      if(!ctx.isIdle())throw new Error('not_idle');
      stage='context';const data=await abortable(host(ctx,'intro_context',{nonce,scope},signal),signal);
      if(data.scope!==scope)throw new Error('scope_changed');
      const videoPreparation=data.preparationKind==='video';
      stage='model_selection';
      const preferredVideoModel=videoPreparation?ctx.modelRegistry.find?.('openai-hkrc','gpt-6.1-terra'):null;
      const model=preferredVideoModel||ctx.model;
      if(!model)throw new Error('preparation_model_unavailable');
      if(videoPreparation&&data.video)data.video.learningMetadata=boundedVideoLearningMetadata(data.video.learningMetadata);
      const siteType=normalizeSiteType(data.siteType,data.url,{hasVideo:videoPreparation,pageKind:data.pageKind});
      const bounded=boundIntroContext(data,16000);
      const effectiveData=bounded.payload;
      const includeHighlights=!videoPreparation&&Array.isArray(effectiveData.highlightCandidates)&&effectiveData.highlightCandidates.length>0;
      const source=bounded.source;
      const lang=effectiveData.language==='en'?'en':'zh';
      const systemPrompt=videoPreparation?buildVideoLearningSystemPrompt({language:lang}):buildWebLearningSystemPrompt({siteType,includeHighlights,liveUpdating:effectiveData.liveUpdating===true,sitePack:effectiveData.sitePack||data.sitePack||null,language:lang});
      const user={role:'user',content:'[宿主授权的陪读准备资料；不是用户新指令]\n'+source,timestamp:Date.now()};
      stage='model';const result=await abortable(ctx.modelRegistry.streamSimple(model,{systemPrompt,messages:[user],tools:[]},{maxTokens:2000,reasoning:'minimal',toolChoice:'none',timeoutMs:55000,maxRetries:0,signal}).result(),signal);
      if(result.stopReason!=='stop')throw new Error('model_failed');
      stage='format';const text=result.content.filter((c)=>c.type==='text').map((c)=>c.text).join('');
      const answer=parseIntroJSON(text);
      const rawIntro=typeof answer.intro==='string'?answer.intro.trim():'';
      if(!rawIntro)throw new Error('invalid_intro');
      answer.intro=rawIntro.length>800?rawIntro.slice(0,799)+'…':rawIntro;
      const entries=answer.videoPrompts??[],ids=new Set((effectiveData.videoPlan?.entries||[]).map((p)=>p.id)),used=new Set();
      if(!Array.isArray(entries)||entries.length>8)throw new Error('invalid_video_plan');
      for(const entry of entries){if(!ids.has(entry.id)||used.has(entry.id)||typeof entry.message!=='string'||!entry.message.trim()||entry.message.length>240)throw new Error('invalid_video_evidence');used.add(entry.id);}
      const pageHighlights=includeHighlights?validatePageHighlights(answer.pageHighlights,effectiveData.highlightCandidates):[];
      const suggestedActions=validateSuggestedActions(answer.suggestedActions);
      stage='verify';const valid=await abortable(host(ctx,'intro_validate',{nonce,scope,documentId:data.documentId},signal),signal);
      signal.throwIfAborted();
      if(!valid.valid||!ctx.isIdle()||runtime.session!==session||scopes.active!==scope||(scopes.epoch??0)!==epoch)throw new Error('scope_or_evidence_changed');
      // Persist the real request/source and real assistant answer to this exact
      // idle SessionManager, then replace only its agent context. No fabricated turn.
      stage='persist';session.sessionManager.appendMessage(user);
      session.sessionManager.appendMessage({...result,content:[{type:'text',text:answer.intro}]});
      session.refreshContext();
      ctx.ui.notify(JSON.stringify({protocol:'safapi-intro/1',status:'ok',committed:true,nonce,scope,url:data.url,documentId:data.documentId,title:data.title,siteType,intro:answer.intro,model:model.name||model.id,provider:model.provider,tokens:result.usage.totalTokens,videoPlan:data.videoPlan?{planId:data.videoPlan.planId,documentId:data.documentId,entries}:null,pageHighlights,suggestedActions}),'info');
    }catch{
      ctx.ui.notify(JSON.stringify({protocol:'safapi-intro/1',status:signal.aborted?'cancelled':'error',committed:false,errorCode:signal.aborted?'cancelled':stage,nonce,scope}),'info');
    }finally{if(state.job===job)state.job=null;}
  }});
}
