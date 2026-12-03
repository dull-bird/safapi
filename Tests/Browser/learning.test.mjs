import test from 'node:test';
import assert from 'node:assert/strict';
import {installLearning} from '../../Resources/safari-learning.mjs';
function fixture(video=false){
 const scopes={active:'topic-a',epoch:1};globalThis[Symbol.for('safapi.scopes.v1')]=scopes;
 const messages=[],notifications=[],hooks={};let command,calls=0,options,finish,ready;
 const begun=new Promise(r=>ready=r),answer=new Promise(r=>finish=r);
 const session={sessionManager:{appendMessage:m=>messages.push(m)},refreshContext:()=>{session.refreshed=true;}};
 globalThis[Symbol.for('safapi.runtime.v1')]={session};
 const pi={on:(name,callback)=>{hooks[name]=callback},registerCommand:(name,definition)=>{command=definition.handler}};
 const model={id:'chosen',provider:'selected-provider',name:'Selected model'};
 let selectedModel,lastSystemPrompt;
 const terra={id:'gpt-6.1-terra',provider:'openai-hkrc',name:'Terra'};
 const ctx={isIdle:()=>true,model,ui:{notify:body=>notifications.push(JSON.parse(body))},modelRegistry:{find:(provider,id)=>{assert.equal(provider,'openai-hkrc');assert.equal(id,'gpt-6.1-terra');return terra},streamSimple:(selected,context,opts)=>{assert.equal(selected,video?(ctx.modelRegistry.find?.('openai-hkrc','gpt-6.1-terra')||model):model);selectedModel=selected;lastSystemPrompt=context.systemPrompt;calls++;options=opts;ready();return {result:()=>answer};}}};
 const data={scope:'topic-a',url:'https://example.org/article',documentId:'doc',title:'Fixture',excerpts:['Some source evidence'],videoPlan:{planId:'plan',entries:[{id:'cue_1',start:100,evidence:'真实字幕依据'}]}};
 if(video){data.preparationKind='video';data.video={introEvidence:[]};delete data.excerpts;}
 let valid=true;
 installLearning(pi,async(_ctx,op,_args,signal)=>{signal.throwIfAborted();return op==='intro_context'?data:{valid};});
 const result=payload=>({stopReason:'stop',content:[{type:'text',text:JSON.stringify(payload)}],usage:{totalTokens:20},timestamp:1});
 return {scopes,session,ctx,notifications,messages,hooks,begun,run:()=>command('prepare 33333333-3333-4333-8333-333333333333',ctx),cancel:()=>command('cancel 33333333-3333-4333-8333-333333333333',ctx),cancelStale:()=>command('cancel 22222222-2222-4222-8222-222222222222',ctx),data,finish:payload=>finish(result(payload)),invalidate:()=>{valid=false},get calls(){return calls},get options(){return options},get systemPrompt(){return lastSystemPrompt}};
}
test('advance preparation is one selected-model request with fixed budgets and real session commit',async()=>{
 const f=fixture(),running=f.run();await f.begun;
 assert.equal(f.options.maxTokens,2000);assert.equal(f.options.maxRetries,0);assert.equal(f.options.reasoning,'minimal');
 f.finish({intro:'先区分已知量和待解释的变化。',videoPrompts:[{id:'cue_1',message:'用这一句真实字幕核对因果关系。'}]});await running;
 assert.equal(f.calls,1);assert.equal(f.messages.length,2);assert.equal(f.session.refreshed,true);
 assert.equal(f.messages[1].content[0].text,'先区分已知量和待解释的变化。');
 assert.equal(f.notifications[0].committed,true);
 assert.equal(f.notifications[0].videoPlan.entries[0].id,'cue_1');
});
test('manual turn, explicit cancellation and scope replacement discard in-flight output without retries',async()=>{
 for(const mode of ['manual','cancel','scope']){
  const f=fixture(),running=f.run();await f.begun;
  if(mode==='manual')f.hooks.before_agent_start();
  if(mode==='cancel')await f.cancel();
  if(mode==='scope'){f.scopes.active='topic-b';f.scopes.epoch++;}
  f.finish({intro:'This must not cross a boundary.',videoPrompts:[]});await running;
  assert.equal(f.messages.length,0);assert.equal(f.calls,1);assert.equal(f.notifications[0].committed,false);
 }
});
test('stale page evidence and invented cue IDs never become committed messages or playback plans',async()=>{
 for(const invalid of ['stale','cue']){
  const f=fixture(),running=f.run();await f.begun;
  if(invalid==='stale')f.invalidate();
  f.finish({intro:'Uncommitted response',videoPrompts:invalid==='cue'?[{id:'invented',message:'Bad timing'}]:[]});await running;
  assert.equal(f.messages.length,0);assert.equal(f.calls,1);assert.equal(f.notifications[0].committed,false);
 }
});
test('cancellation settles promptly even if a provider never resolves result',async()=>{
 const f=fixture(),running=f.run();await f.begun;
 await f.cancel();await running;
 assert.equal(f.notifications[0].status,'cancelled');assert.equal(f.messages.length,0);
});
test('stale cancel cannot cancel a new preparation and a title-only video can proactively speak',async()=>{
 const f=fixture(true);delete f.data.videoPlan;
 const running=f.run();await f.begun;await f.cancelStale();
 assert.equal(f.options.signal.aborted,false);
 f.finish({intro:'从标题看，这段视频可以同时留意观点与表达。',videoPrompts:[]});await running;
 assert.equal(f.notifications[0].committed,true);assert.equal(f.notifications[0].videoPlan,null);
 assert.equal(f.messages.length,2);
});
test('unsupported SDK is rejected before any model request',async()=>{
 const f=fixture();f.session.refreshContext=undefined;await f.run();
 assert.equal(f.calls,0);assert.equal(f.notifications[0].errorCode,'setup');
});

test('video preparation explicitly selects registered Terra minimal without changing daily model',async()=>{
 const f=fixture(true),daily=f.ctx.model,running=f.run();await f.begun;
 assert.equal(f.options.reasoning,'minimal');assert.equal(f.ctx.model,daily);
 f.finish({intro:'根据标题开始观察。',videoPrompts:[]});await running;
 assert.equal(f.calls,1);assert.equal(f.notifications[0].provider,'openai-hkrc');assert.equal(f.notifications[0].model,'Terra');
});
test('missing optional override uses selected daily model, and missing both fails closed',async()=>{
 const f=fixture(true);f.ctx.modelRegistry.find=()=>undefined;
 const fallbackRun=f.run();await f.begun;
 f.finish({intro:'用当前已选模型完成视频导读。',videoPrompts:[]});await fallbackRun;
 assert.equal(f.calls,1);assert.equal(f.notifications[0].committed,true);assert.equal(f.notifications[0].provider,'selected-provider');

 const fNone=fixture(true);fNone.ctx.modelRegistry.find=()=>undefined;fNone.ctx.model=undefined;
 await fNone.run();
 assert.equal(fNone.calls,0);assert.equal(fNone.messages.length,0);assert.equal(fNone.notifications[0].errorCode,'model_selection');
});

test('site-specific prompt selects tailored guidance and validates grounded pageHighlights strictly',async()=>{
 const f=fixture();
 f.data.url='https://www.google.com/search?q=NASA+wing+lift';
 f.data.siteType='search';
 delete f.data.videoPlan;
 f.data.highlightCandidates=[
  {elementId:'e10',text:'NASA Beginner Guide: Incorrect Lift Theory debunks the equal transit time claim.'},
  {elementId:'e11',text:'Popular blog repeats the longer-path myth without aerodynamic proof.'},
 ];
 const running=f.run();await f.begun;
 assert.ok(f.systemPrompt.includes('搜索结果页（search）'));
 assert.ok(f.systemPrompt.includes('pageHighlights'));
 f.finish({
  intro:'这页里 NASA 那条直接拆穿了常见的“等时到达”误区，想看一手解释优先点它最省事。',
  videoPrompts:[],
  pageHighlights:[
   {elementId:'e10',quote:'Incorrect Lift Theory debunks the equal transit time claim',note:'NASA 官方一手资料，直接反驳常见误区。',kind:'takeaway'},
   {elementId:'e11',quote:'这段话根本不在原文里，必须被过滤掉',note:'不应该通过校验',kind:'caution'},
  ],
 });
 await running;
 assert.equal(f.notifications[0].committed,true);
 assert.equal(f.notifications[0].siteType,'search');
 assert.equal(f.notifications[0].pageHighlights.length,1);
 assert.equal(f.notifications[0].pageHighlights[0].elementId,'e10');
 assert.equal(f.notifications[0].pageHighlights[0].kind,'takeaway');
});

test('invented highlight elementId fails closed and never commits',async()=>{
 const f=fixture();
 delete f.data.videoPlan;
 f.data.highlightCandidates=[{elementId:'e10',text:'Verified candidate text for highlight testing.'}];
 const running=f.run();await f.begun;
 f.finish({
  intro:'合法导读',
  videoPrompts:[],
  pageHighlights:[{elementId:'e999',quote:'Verified candidate text',note:'假元素 ID',kind:'key'}],
 });
 await running;
 assert.equal(f.notifications[0].committed,false);
 assert.equal(f.notifications[0].errorCode,'format');
 assert.equal(f.messages.length,0);
});

test('abnormally oversized page payload is cleanly truncated instead of failing',async()=>{
 const f=fixture();
 delete f.data.videoPlan;
 f.data.excerpts=Array.from({length:20},(_,i)=>`第${i}段`+'超长网页内容'.repeat(400));
 f.data.highlightCandidates=Array.from({length:12},(_,i)=>({elementId:`e${i}`,text:'候选原文'.repeat(200)}));
 const running=f.run();await f.begun;
 f.finish({intro:'这页内容非常长，已截取核心部分：先抓最关键的几段。',videoPrompts:[],pageHighlights:[]});
 await running;
 assert.equal(f.notifications[0].committed,true);
 assert.equal(f.messages.length,2);
 assert.ok(f.messages[0].content.length<=16100);
 assert.ok(f.messages[0].content.includes('"truncated":true'));
});

test('overlong highlight note is clamped cleanly without failing a valid intro',async()=>{
 const f=fixture();
 delete f.data.videoPlan;
 f.data.highlightCandidates=[{elementId:'e10',text:'Verified candidate text for highlight note clamping.'}];
 const running=f.run();await f.begun;
 f.finish({
  intro:'这页的核心信息很清楚。',
  videoPrompts:[],
  pageHighlights:[{elementId:'e10',quote:'Verified candidate text',note:'很长的解释'.repeat(45),kind:'key'}],
 });
 await running;
 assert.equal(f.notifications[0].committed,true);
 assert.equal(f.notifications[0].pageHighlights.length,1);
 assert.equal(f.notifications[0].pageHighlights[0].note.length,140);
});

test('suggestedActions are sanitized, bounded to 3 items and preserve needsClarification',async()=>{
 const f=fixture();
 delete f.data.videoPlan;
 const running=f.run();await f.begun;
 f.finish({
  intro:'这页整理了论文的核心实验。',
  videoPrompts:[],
  suggestedActions:[
   {label:'总结全文',prompt:'用大白话总结这篇论文的痛点、方法和结论。',needsClarification:false},
   {label:'起草评审意见',prompt:'先概括论文亮点与短板，再问我评审侧重点和严厉程度，确认后再写。',needsClarification:true},
   {label:'总结全文',prompt:'重复项应被忽略'},
   {label:'拆解公式',prompt:'拆解核心推导步骤。'},
   {label:'多余第四项',prompt:'超出 3 条应截断'},
  ],
 });
 await running;
 assert.equal(f.notifications[0].committed,true);
 assert.equal(f.notifications[0].suggestedActions.length,3);
 assert.equal(f.notifications[0].suggestedActions[0].label,'总结全文');
 assert.equal(f.notifications[0].suggestedActions[1].needsClarification,true);
 assert.equal(f.notifications[0].suggestedActions[2].label,'拆解公式');
});
