/* marked is a lexer only. Construct allowlisted nodes; raw HTML stays text. */
(function(root){
 'use strict';
 const lexer=new marked.Marked({gfm:true,breaks:false,extensions:[{name:'cjkStrong',level:'inline',start:s=>s.indexOf('**'),tokenizer(source){
   const m=/^\*\*([^\n*`\\]{1,2048}?)\*\*/.exec(source);if(!m)return;
   const value=m[1].trimEnd();if(/^\s/.test(value)||!/[\p{Script=Han}]/u.test(value)||!/[。！？；：，、”’）】》]$/.test(value))return;
   return {type:'cjkStrong',raw:m[0],tokens:this.lexer.inlineTokens(value),text:value};
 }}]});
 const named={amp:'&',lt:'<',gt:'>',quot:'"',apos:"'",nbsp:'\u00a0',pi:'π',alpha:'α',beta:'β',gamma:'γ',times:'×',le:'≤',ge:'≥',mdash:'—',ndash:'–',hellip:'…'};
 function decode(text){return String(text||'').replace(/&(#x[\da-f]+|#\d+|[a-z]+);/gi,(all,key)=>{
   if(key[0]!=='#')return named[key]??all;const hex=key[1].toLowerCase()==='x',n=parseInt(key.slice(hex?2:1),hex?16:10);
   return n>0&&n<=0x10ffff&&!(n>=0xd800&&n<=0xdfff)?String.fromCodePoint(n):'';
 });}
 function safeLink(raw){
   if(typeof raw!=='string'||raw.length>4096)return false;
   if(/^(?:safapi|safari-pi):\/\/cite\/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(raw))return true;
   try{const u=new URL(raw);return ['https:','http:'].includes(u.protocol)&&!u.username&&!u.password;}catch{return false;}
 }
 let copySequence=0;const copies=new Map();
 const post=value=>root.webkit?.messageHandlers?.safapiMarkdown?.postMessage(value);
 const scopedPost=(scopeKey,value)=>post(scopeKey===undefined?value:{...value,scopeKey});
 function renderMarkdownInto(element,source,options={}){
   const doc=element.ownerDocument,scopeKey=options.scopeKey,isEn=options.isEn===true;let count=0,nodeCount=0,truncated=source.length>200000;
   const protectedMath=SafaPiMath.protect(String(source).slice(0,200000));
   const tokens=lexer.lexer(protectedMath.source);
   if(options.clearCopies!==false)copies.clear();
   function node(tag,children=[]){if(++nodeCount>30000)throw Error('Render node budget');const n=doc.createElement(tag);n.append(...children);return n;}
   function walk(tokens,depth=0){
     const output=[];
     for(const t of tokens||[]){
       if(++count>20000){truncated=true;break;}
       if(depth>40){truncated=true;output.push(doc.createTextNode(t.raw||t.text||''));continue;}
       const child=()=>t.tokens?walk(t.tokens,depth+1):[doc.createTextNode(decode(t.text))];
       switch(t.type){
        case 'space':case 'def':break;
        case 'paragraph':output.push(node('p',child()));break;
        case 'heading':output.push(node('h'+Math.min(6,Math.max(1,t.depth)),child()));break;
        case 'strong':case 'cjkStrong':output.push(node('strong',child()));break;
        case 'em':case 'del':output.push(node(t.type,child()));break;
        case 'text':case 'escape':output.push(...child());break;
        case 'html':output.push(doc.createTextNode(t.raw||t.text||''));break;
        case 'br':case 'hr':output.push(node(t.type));break;
        case 'blockquote':output.push(node('blockquote',child()));break;
        case 'codespan':output.push(node('code',[doc.createTextNode(decode(t.text))]));break;
        case 'code':{
          const code=node('code',[doc.createTextNode(t.text||'')]),pre=node('pre',[code]);
          const wrapper=node('div'),bar=node('div');wrapper.className='code-block';bar.className='code-bar';
          bar.append(doc.createTextNode(String(t.lang||(isEn?'text':'文本')).slice(0,32)));
          const copy=node('button',[doc.createTextNode(isEn?'Copy':'复制')]),id=String(++copySequence);copy.type='button';copy.setAttribute('aria-label',isEn?'Copy code block':'复制代码块');copies.set(id,copy);
          copy.addEventListener('click',()=>scopedPost(scopeKey,{kind:'copy',id,text:t.text||''}));bar.append(copy);wrapper.append(bar,pre);output.push(wrapper);break;
        }
        case 'list':{
          const list=node(t.ordered?'ol':'ul');if(t.ordered&&Number.isInteger(t.start)&&t.start>0)list.start=t.start;
          for(const item of (t.items||[]).slice(0,10000)){
            if(++count>20000){truncated=true;break;}
            const li=node('li',walk(item.tokens,depth+1));if(item.task)li.prepend(doc.createTextNode(item.checked?'☑ ':'☐ '));list.append(li);
          }output.push(list);break;
        }
        case 'checkbox':output.push(doc.createTextNode(t.checked?'☑ ':'☐ '));break;
        case 'table':{
          const wrap=node('div'),table=node('table');wrap.className='table-wrap';
          const cell=(c,tag,alignment)=>{const n=node(tag,walk(c.tokens,depth+1));if(['left','right','center'].includes(alignment))n.className='align-'+alignment;return n;};
          if(t.header.length>64||t.rows.length>2000)truncated=true;
          table.append(node('thead',[node('tr',t.header.slice(0,64).map((c,i)=>cell(c,'th',t.align?.[i])))]));
          const body=node('tbody');for(const row of (t.rows||[]).slice(0,2000)){if(++count>20000){truncated=true;break;}body.append(node('tr',row.slice(0,64).map((c,i)=>cell(c,'td',t.align?.[i]))));}
          table.append(body);wrap.append(table);output.push(wrap);break;
        }
        case 'link':{
          const href=decode(t.href);if(safeLink(href)){
            const a=node('a',child());a.href=href;a.addEventListener('click',e=>{e.preventDefault();scopedPost(scopeKey,{kind:'link',url:href});});output.push(a);
          }else output.push(node('span',child()));break;
        }
        case 'image':output.push(doc.createTextNode(t.text?(isEn?'[Image: ':'[图像：')+decode(t.text)+']':(isEn?'[Image]':'[图像]')));break;
        default:output.push(doc.createTextNode(t.raw||t.text||''));
       }
     }return output;
   }
   element.replaceChildren(...walk(tokens));SafaPiMath.restore(element,protectedMath.spans,katex);
   if(truncated){const p=node('p',[doc.createTextNode(isEn?'Long content is partially shown here. Full text can still be copied.':'内容较长，这里先展示一部分。完整原文仍可复制。')]);p.className='render-note';element.append(p);}
   return {truncated,nodes:count,formulas:protectedMath.spans.length};
 }
 function render(element,source,fontSize=14,fontFamily,language){
   element.style.fontSize=Math.max(11,Math.min(24,Number(fontSize)||14))+'px';
   if(typeof fontFamily==='string'&&fontFamily.trim()&&element.ownerDocument?.documentElement){
     element.ownerDocument.documentElement.style.setProperty('--sp-font',fontFamily);
   }
   return renderMarkdownInto(element,source,{clearCopies:true,isEn:language==='en'});
 }

 /* Unified multi-turn transcript renderer (webpage-like drag selection + right-edge turn rail) */
 let transcriptScopeKey=null,turnRailEl=null,turnPreviewEl=null,jumpBottomEl=null,scrollBound=false;
 let deferredPayload=null,indicatorsScheduled=false,railSignature='',lastLangIsEn=false;
 let entryCache=new Map(),entryOrder=[];
 function makeEl(doc,tag,cls,text){
   const n=doc.createElement(tag);if(cls)n.className=cls;if(text!==undefined)n.textContent=text;return n;
 }
 function findArticle(scroller,id){
   for(const el of scroller.querySelectorAll('article.msg')){
     if(el.dataset.entryId===id)return el;
   }
   return null;
 }
 function originalCopy(doc,entry,scopeKey,isEn=false,label){
   const button=makeEl(doc,'button',null,label||(isEn?'Copy full text':'复制全文')),id=String(++copySequence);button.type='button';copies.set(id,button);
   button.addEventListener('click',()=>scopedPost(scopeKey,{kind:'copy',id,entryId:String(entry.id||'')}));return button;
 }
 function presentationNote(doc,entry,scopeKey,art,copy=false,isEn=false){
   if(!entry.presentationTruncated)return;
   art.append(makeEl(doc,'p','render-note',isEn?'Partially shown here; full message is kept on this Mac.':'此条仅展示部分内容，原消息保留在本机。'));
   if(copy&&!entry.isStreaming&&entry.hasText)art.append(originalCopy(doc,entry,scopeKey,isEn));
 }
 function plainArticle(doc,entry,scopeKey,isEn=false){
   const art=makeEl(doc,'article','msg');art.dataset.entryId=String(entry.id||'');art.dataset.role=String(entry.role||'assistant');
   const extras=[...(entry.toolFailures||[]),entry.errorMessage||''].filter(Boolean);
   art.append(makeEl(doc,'p','msg-user-text',[entry.text||entry.markdown||'',...extras].filter(Boolean).join('\n\n')));
   art.append(makeEl(doc,'p','render-note',isEn?'Complex messages in long threads are shown as plain text; text selection still works.':'长对话的复杂内容以连续纯文本展示，仍可划选复制。'));
   presentationNote(doc,entry,scopeKey,art,false,isEn);
   if(entry.navigationGroup&&entry.copyEntries?.length){
     const actions=makeEl(doc,'div','msg-actions'),pick=makeEl(doc,'select');
     pick.setAttribute('aria-label',isEn?'Choose original message in group':'选择本组原消息');
     for(const row of entry.copyEntries){const option=makeEl(doc,'option',null,row.label);option.value=row.id;pick.append(option);}
     const button=makeEl(doc,'button',null,isEn?'Copy full text':'复制全文'),id=String(++copySequence);button.type='button';copies.set(id,button);
     button.addEventListener('click',()=>{if(pick.value)scopedPost(scopeKey,{kind:'copy',id,entryId:pick.value});});
     actions.append(pick,button);art.append(actions);
   }else if(!entry.navigationGroup&&!entry.isStreaming&&(entry.hasText??Boolean(entry.plainText||entry.markdown)))art.append(originalCopy(doc,entry,scopeKey,isEn));
   return art;
 }
 function buildMessageActions(doc,entry,scopeKey,titles,isEn=false){
   const actions=makeEl(doc,'div','msg-actions');
   const copyBtn=makeEl(doc,'button',null,isEn?'Copy':'复制'),copyId=String(++copySequence);
   copyBtn.type='button';copyBtn.title=titles.copy;copyBtn.setAttribute('aria-label',titles.copy);copies.set(copyId,copyBtn);
   copyBtn.addEventListener('click',()=>scopedPost(scopeKey,{kind:'copy',id:copyId,entryId:String(entry.id||'')}));
   const quoteBtn=makeEl(doc,'button',null,isEn?'Quote':'引用');
   const quoteTitle=isEn?'Quote this message':'引用此条消息';
   quoteBtn.type='button';quoteBtn.title=quoteTitle;quoteBtn.setAttribute('aria-label',quoteTitle);
   quoteBtn.addEventListener('click',()=>scopedPost(scopeKey,{kind:'quote',entryId:String(entry.id||'')}));
   const colBtn=makeEl(doc,'button',null,entry.collapsed?(isEn?'Expand':'展开'):(isEn?'Collapse':'折叠'));
   const colLabel=entry.collapsed?titles.expand:titles.collapse;
   colBtn.type='button';colBtn.title=colLabel;colBtn.setAttribute('aria-label',colLabel);
   colBtn.addEventListener('click',()=>scopedPost(scopeKey,{kind:'toggleCollapse',entryId:String(entry.id||'')}));
   actions.append(copyBtn,quoteBtn,colBtn);
   return actions;
 }
 function buildEntryArticle(doc,entry,showProcessRecords,scopeKey,isEn=false){
   if(entry.forcePlaintext)return plainArticle(doc,entry,scopeKey,isEn);
   const art=makeEl(doc,'article','msg');
   art.dataset.entryId=String(entry.id||'');
   art.dataset.role=String(entry.role||'assistant');
   if(entry.severity)art.dataset.severity=String(entry.severity);
   if(entry.role==='notice'){
     art.textContent=String(entry.text||'');
     presentationNote(doc,entry,scopeKey,art,true,isEn);
     return art;
   }
   if(entry.role==='user'){
     const userHasText=entry.hasText??Boolean(entry.text);
     const head=makeEl(doc,'div','msg-head');
     head.append(makeEl(doc,'span','msg-author',isEn?'You':'你'));
     head.append(makeEl(doc,'span','msg-spacer'));
     if(userHasText){
       head.append(buildMessageActions(doc,entry,scopeKey,{copy:isEn?'Copy message':'复制消息',expand:isEn?'Expand this message':'展开这条消息',collapse:isEn?'Collapse this message':'折叠这条消息'},isEn));
     }
     art.append(head);
     if(entry.collapsed){
       art.append(makeEl(doc,'p','msg-collapsed',isEn?'Message collapsed':'消息已折叠'));
     }else{
       if(Array.isArray(entry.attachments)&&entry.attachments.length){
         const wrap=makeEl(doc,'div','msg-attachments');
         for(const label of entry.attachments.slice(0,20))wrap.append(makeEl(doc,'span','msg-att',String(label||'')));
         art.append(wrap);
       }
       art.append(makeEl(doc,'p','msg-user-text',String(entry.text||'')));
     }
     presentationNote(doc,entry,scopeKey,art,true,isEn);
     return art;
   }
   const head=makeEl(doc,'div','msg-head');
   head.append(makeEl(doc,'span','msg-author','SafaPi'));
   if(entry.modelName&&entry.modelName!=='unknown')head.append(makeEl(doc,'span','msg-model',String(entry.modelName)));
   head.append(makeEl(doc,'span','msg-spacer'));
   if(!entry.isStreaming&&(entry.hasText??Boolean(entry.plainText||entry.markdown))){
     head.append(buildMessageActions(doc,entry,scopeKey,{copy:isEn?'Copy response':'复制回答',expand:isEn?'Expand this response':'展开这条回答',collapse:isEn?'Collapse this response':'折叠这条回答'},isEn));
   }
   art.append(head);
   if(showProcessRecords&&Array.isArray(entry.processBlocks)&&entry.processBlocks.length){
     const details=makeEl(doc,'details','msg-process');
     details.append(makeEl(doc,'summary',null,String(entry.processSummary||(isEn?'Process records':'过程记录'))));
     for(const blk of entry.processBlocks){
       const item=makeEl(doc,'div','msg-process-item');
       item.append(makeEl(doc,'div','msg-process-title',String(blk.title||'')));
       if(blk.text)item.append(makeEl(doc,'p','msg-process-text',String(blk.text)));
       details.append(item);
     }
     art.append(details);
   }
   if(Array.isArray(entry.toolFailures)&&entry.toolFailures.length){
     for(const fail of entry.toolFailures){
       art.append(makeEl(doc,'div','msg-tool-failure',String(fail)));
     }
   }
   if(entry.collapsed){
     art.append(makeEl(doc,'p','msg-collapsed',isEn?'Response collapsed':'回答已折叠'));
   }else if(entry.markdown){
     const body=makeEl(doc,'div','msg-body');
     try{renderMarkdownInto(body,String(entry.markdown),{clearCopies:false,scopeKey,isEn});}
     catch{body.textContent=String(entry.markdown);}
     art.append(body);
   }
   presentationNote(doc,entry,scopeKey,art,false,isEn);
   if(entry.errorMessage){
     art.append(makeEl(doc,'div','msg-error',String(entry.errorMessage)));
   }
   if(!entry.isStreaming&&Number(entry.totalTokens)>0){
     art.append(makeEl(doc,'div','msg-usage',Number(entry.totalTokens).toLocaleString('en-US')+' tok'));
   }
   return art;
 }
 function ensureTranscriptChrome(scroller,isEn=false){
   const doc=scroller.ownerDocument;
   doc.documentElement.classList.add('transcript-mode');
   doc.body.classList.add('transcript-mode');
   scroller.classList.add('transcript-scroller');
   if(!turnRailEl||!turnRailEl.isConnected){
     turnRailEl=makeEl(doc,'nav','turn-rail');
     doc.body.append(turnRailEl);
   }
   turnRailEl.setAttribute('aria-label',isEn?'Jump to conversation turn':'对话快速跳转');
   if(!turnPreviewEl||!turnPreviewEl.isConnected){
     turnPreviewEl=makeEl(doc,'div','turn-preview');turnPreviewEl.hidden=true;
     doc.body.append(turnPreviewEl);
   }
   if(!jumpBottomEl||!jumpBottomEl.isConnected){
     jumpBottomEl=makeEl(doc,'button','jump-bottom',isEn?'Bottom':'回到底部');jumpBottomEl.type='button';jumpBottomEl.hidden=true;
     jumpBottomEl.addEventListener('click',()=>{scroller.scrollTop=scroller.scrollHeight;updateScrollIndicators(scroller);});
     doc.body.append(jumpBottomEl);
   }else{
     jumpBottomEl.textContent=isEn?'Bottom':'回到底部';
   }
   if(!scrollBound){
     scrollBound=true;
     scroller.addEventListener('scroll',()=>{
       if(indicatorsScheduled)return;indicatorsScheduled=true;
       requestAnimationFrame(()=>{indicatorsScheduled=false;updateScrollIndicators(scroller);});
     },{passive:true});
     doc.addEventListener('selectionchange',()=>{
       if(deferredPayload&&(!doc.getSelection()||doc.getSelection().isCollapsed)){
         const latest=deferredPayload;deferredPayload=null;renderTranscript(scroller,latest);
       }
     });
   }
 }
 function updateScrollIndicators(scroller){
   if(!scroller)return;
   const gap=scroller.scrollHeight-scroller.scrollTop-scroller.clientHeight;
   if(jumpBottomEl)jumpBottomEl.hidden=gap<90||scroller.scrollHeight<=scroller.clientHeight+40;
   if(!turnRailEl)return;
   const ticks=Array.from(turnRailEl.querySelectorAll('.turn-tick'));
   if(!ticks.length)return;
   const anchor=scroller.scrollTop+Math.min(120,scroller.clientHeight*0.28);
   let activeId=ticks[0].dataset.targetId;
   const articles=new Map(Array.from(scroller.querySelectorAll('article.msg')).map(el=>[el.dataset.entryId,el]));
   for(const tick of ticks){
     const target=articles.get(tick.dataset.targetId);
     if(target&&target.offsetTop<=anchor)activeId=tick.dataset.targetId;
   }
   if(gap<24)activeId=ticks[ticks.length-1].dataset.targetId;
   for(const tick of ticks)tick.classList.toggle('active',tick.dataset.targetId===activeId);
 }
 function rebuildTurnRail(scroller,entries,isEn=false){
   if(!turnRailEl||!turnPreviewEl)return;
   const doc=scroller.ownerDocument;
   const turns=[];
   for(const e of entries){
     if(e.role==='user'){
       turns.push({id:String(e.id),preview:String(e.text||'').replace(/\s+/g,' ').trim()||(isEn?'New question':'新提问')});
     }else if(e.role==='assistant'&&(!turns.length||e.isPreparedIntro||e.navigationGroup)){
       const txt=String(e.plainText||e.markdown||'').replace(/\s+/g,' ').trim();
       if(txt)turns.push({id:String(e.id),preview:txt,unit:e.navigationGroup?(isEn?'group':'组'):(isEn?'turn':'轮')});
     }
   }
   const signature=JSON.stringify([isEn?'en':'zh',turns]);
   if(signature===railSignature)return;
   railSignature=signature;turnPreviewEl.hidden=true;
   if(turns.length<2){turnRailEl.replaceChildren();turnRailEl.hidden=true;return;}
   turnRailEl.hidden=false;
   const nodes=[];
   const groupSize=Math.max(1,Math.ceil(turns.length/60));
   turns.filter((_,i)=>i%groupSize===0).forEach((turn,groupIdx)=>{
     const idx=groupIdx*groupSize,last=Math.min(turns.length,idx+groupSize);
     const range=last>idx+1?String(idx+1)+'–'+last:String(idx+1);
     const btn=makeEl(doc,'button','turn-tick');btn.type='button';btn.dataset.targetId=turn.id;
     const snippet=turn.preview.slice(0,32)+(turn.preview.length>32?'…':'');
     const defaultUnit=isEn?'turn':'轮';
     const ariaText=isEn?('Jump to '+(turn.unit||defaultUnit)+' '+range+': '+snippet):('跳到第 '+range+' '+(turn.unit||defaultUnit)+'：'+snippet);
     const badgeText=isEn?((turn.unit==='group'?'Group ':'Turn ')+range):('第 '+range+' '+(turn.unit||defaultUnit));
     btn.setAttribute('aria-label',ariaText);
     btn.append(makeEl(doc,'span','tick-bar'));
     btn.addEventListener('mouseenter',()=>{
       turnPreviewEl.replaceChildren(makeEl(doc,'span','turn-preview-index',badgeText),doc.createTextNode(snippet));
       const rect=btn.getBoundingClientRect();
       const top=Math.max(8,Math.min((root.innerHeight||600)-38,rect.top-6));
       turnPreviewEl.style.top=top+'px';turnPreviewEl.hidden=false;
     });
     btn.addEventListener('mouseleave',()=>{turnPreviewEl.hidden=true;});
     btn.addEventListener('click',()=>{
       const target=findArticle(scroller,turn.id);
       if(target){
         if(typeof target.scrollIntoView==='function')target.scrollIntoView({behavior:'smooth',block:'start'});
         else scroller.scrollTop=target.offsetTop||0;
         target.classList.remove('jump-highlight');void target.offsetWidth;target.classList.add('jump-highlight');
         setTimeout(()=>target.classList.remove('jump-highlight'),750);
       }
     });
     nodes.push(btn);
   });
   turnRailEl.replaceChildren(...nodes);
 }
 // Defense in depth for typed native packets: text is capped before grouping as well as natively.
 const maxTranscriptText=2000000,maxTranscriptEntries=2000;
 let entryQuota=0;
 function boundedEntry(entry,limit){
   let remaining=limit,truncated=Boolean(entry.presentationTruncated);
   const take=(value,cap=remaining)=>{const s=String(value||''),out=s.slice(0,Math.min(remaining,cap));remaining-=out.length;if(out.length<s.length)truncated=true;return out;};
   const errorMessage=take(entry.errorMessage,Math.floor(limit/3));
   const toolFailures=(entry.toolFailures||[]).slice(0,16).map(v=>take(v,Math.floor(limit/3)));
   const modelName=take(entry.modelName,128);
   const attachments=(entry.attachments||[]).slice(0,20).map(v=>take(v,720));
   const processBlocks=(entry.processBlocks||[]).slice(0,32).map(b=>({title:take(b.title,384),text:take(b.text,8000)}));
   const text=take(entry.text),markdown=take(entry.markdown||entry.plainText);
   const {plainText,...rest}=entry;
   const budgetSignature=JSON.stringify([text.length,markdown.length,modelName.length,attachments.map(v=>v.length),processBlocks.map(b=>[b.title.length,b.text.length]),toolFailures.map(v=>v.length),errorMessage.length,truncated]);
   return {...rest,text,markdown,modelName,attachments,processBlocks,toolFailures,errorMessage,presentationTruncated:truncated,budgetSignature};
 }
 function syncThinkingStatus(list,doc,liveActivity){
   const label=String(liveActivity||'').trim();
   const existingEl=Array.from(list.children).find(c=>c.classList?.contains('msg-thinking-status'));
   if(!label){if(existingEl)existingEl.remove();return false;}
   if(existingEl){
     const span=existingEl.querySelector('.msg-thinking-label');
     if(span&&span.textContent!==label)span.textContent=label;
     if(list.lastElementChild!==existingEl)list.append(existingEl);
     return false;
   }
   const row=makeEl(doc,'div','msg-thinking-status');
   row.setAttribute('role','status');row.setAttribute('aria-live','polite');
   row.append(makeEl(doc,'span','msg-thinking-spinner'),makeEl(doc,'span','msg-thinking-label',label));
   list.append(row);
   return true;
 }
 function renderTranscript(scroller,payload){
   if(payload.patch){
     if(payload.scopeKey!==transcriptScopeKey)return {ignored:true};
     if(Array.isArray(payload.order))entryOrder=payload.order.slice(-maxTranscriptEntries);
     const limit=Math.floor(maxTranscriptText/Math.max(1,entryOrder.length));
     if(limit!==entryQuota){entryCache=new Map(Array.from(entryCache,([id,e])=>[id,boundedEntry(e,limit)]));entryQuota=limit;}
     for(const entry of payload.entries||[])entryCache.set(String(entry.id),boundedEntry(entry,limit));
     const keep=new Set(entryOrder);for(const id of entryCache.keys())if(!keep.has(id))entryCache.delete(id);
     payload={...payload,patch:false,entries:entryOrder.map(id=>entryCache.get(id)).filter(Boolean)};
   }else{
     const incoming=(payload.entries||[]).slice(-maxTranscriptEntries),limit=Math.floor(maxTranscriptText/Math.max(1,incoming.length));
     entryQuota=limit;
     entryCache=new Map(incoming.map(e=>[String(e.id),boundedEntry(e,limit)]));
     entryOrder=incoming.map(e=>String(e.id));
     payload={...payload,entries:entryOrder.map(id=>entryCache.get(id))};
   }
   const doc=scroller.ownerDocument,isEn=payload.language==='en';
   lastLangIsEn=isEn;
   ensureTranscriptChrome(scroller,isEn);
   const size=Math.max(11,Math.min(24,Number(payload.fontSize)||14));
   scroller.style.fontSize=size+'px';
   if(typeof payload.fontFamily==='string'&&payload.fontFamily.trim()){
     doc.documentElement.style.setProperty('--sp-font',payload.fontFamily);
   }
   const scopeChanged=transcriptScopeKey!==null&&transcriptScopeKey!==payload.scopeKey;
   const firstRender=transcriptScopeKey===null;
   transcriptScopeKey=payload.scopeKey??'default';
   const selection=doc.getSelection?.();
   if(scopeChanged){deferredPayload=null;selection?.removeAllRanges();}
   const hasSelection=!scopeChanged&&selection&&!selection.isCollapsed&&scroller.contains(selection.anchorNode);
   const scrollRect=scroller.getBoundingClientRect();
   const visibleAnchor=Array.from(scroller.querySelectorAll('article.msg')).find(el=>el.getBoundingClientRect().bottom>scrollRect.top);
   const anchorY=visibleAnchor?.getBoundingClientRect().top;
   let list=scroller.querySelector('.transcript-list');
   if(!list){list=makeEl(doc,'div','transcript-list');scroller.replaceChildren(list);}
   let entries=Array.isArray(payload.entries)?payload.entries:[];
   if(entries.length>1000){
     const size=Math.ceil(entries.length/500),groups=[];
     for(let i=0;i<entries.length;i+=size){
       const chunk=entries.slice(i,i+size);
       const text=chunk.map(e=>(e.role==='user'?(isEn?'You':'你'):e.role==='notice'?(isEn?'Notice':'提示'):'SafaPi')+(isEn?':\n':'：\n')+[e.text||e.markdown||'',...(payload.showProcessRecords?(e.processBlocks||[]).map(b=>b.title+(isEn?': ':'：')+b.text):[]),...(e.toolFailures||[]),e.errorMessage||''].filter(Boolean).join('\n')).join('\n\n');
       groups.push({id:chunk[0].id,role:'assistant',markdown:(isEn?'Thread ':'对话记录 ')+(i+1)+'–'+(i+chunk.length)+'\n\n'+text,
         revisionKey:chunk.map(e=>e.revision||JSON.stringify(e)).join(':'),navigationGroup:true,forcePlaintext:true,
         presentationTruncated:chunk.some(e=>e.presentationTruncated),
         copyEntries:chunk.flatMap((e,j)=>!e.isStreaming&&(e.hasText??Boolean(e.text||e.markdown))?[{id:String(e.id),label:isEn?('#'+(i+j+1)+' '+(e.role==='user'?'Your message':'Reply')):('第 '+(i+j+1)+' 条 '+(e.role==='user'?'你的消息':'回复'))}]:[])});
     }
     entries=groups;
   }
   if(hasSelection){
     const nextIDs=new Set(entries.map(e=>String(e.id)));
     const range=selection.rangeCount?selection.getRangeAt(0):null;
     if(range&&Array.from(list.children).some(n=>n.dataset?.entryId&&!nextIDs.has(n.dataset.entryId)&&range.intersectsNode(n))){
       deferredPayload=payload;return {deferred:true}; // Do not remove a selected turn when a bounded history window moves.
     }
   }
   if(!entries.length){
     const prevStatus=Array.from(list.children).find(c=>c.classList?.contains('msg-thinking-status'));
     const empty=makeEl(doc,'div','msg-empty');
     empty.append(makeEl(doc,'p',null,String(payload.emptyMessage||(isEn?'Read anything, ask anything. Want the gist, key takeaways, or a plain breakdown? Just ask.':'逛到哪，聊到哪。想看总结、划重点，或者有哪段没看懂，直接问我就行。'))));
     if(payload.emptyWarning)empty.append(makeEl(doc,'p','msg-empty-warn',String(payload.emptyWarning)));
     list.replaceChildren(empty);
     if(prevStatus&&String(payload.liveActivity||'').trim())list.append(prevStatus);
     const thinkingInserted=syncThinkingStatus(list,doc,payload.liveActivity);
     if(firstRender||scopeChanged||thinkingInserted)scroller.scrollTop=scroller.scrollHeight;
     rebuildTurnRail(scroller,[],isEn);
     updateScrollIndicators(scroller);
     return {rendered:0,turns:0};
   }
   const existing=new Map();
   for(const child of Array.from(list.children)){
     if(child.dataset?.entryId)existing.set(child.dataset.entryId,child);
   }
   const lastEntry=entries[entries.length-1];
   const appendedNewUser=Boolean(!firstRender&&!scopeChanged&&!hasSelection&&lastEntry&&lastEntry.role==='user'&&!existing.has(String(lastEntry.id||'')));
   const keepIds=new Set();let mountedNodes=list.querySelectorAll('*').length;
   entries.forEach((entry,index)=>{
     const id=String(entry.id||('idx-'+index));
     keepIds.add(id);
     const sig=JSON.stringify([payload.scopeKey,isEn?'en':'zh',entry.budgetSignature,entry.revisionKey||(entry.revision>0?entry.revision:entry),Boolean(payload.showProcessRecords)]);
     let node=existing.get(id);
     if(node&&node._safapiSig!==sig&&hasSelection&&selection.rangeCount&&selection.getRangeAt(0).intersectsNode(node)){
       deferredPayload=payload;
     }else if(!node||node._safapiSig!==sig){
       const retired=node?1+node.querySelectorAll('*').length:0;
       let fresh=buildEntryArticle(doc,entry,Boolean(payload.showProcessRecords),payload.scopeKey,isEn);
       let freshNodes=1+fresh.querySelectorAll('*').length;
       // Reserve a small plain-text article for each remaining turn; total mounted content <=80,000 elements.
       if(mountedNodes-retired+freshNodes>80000-7*(entries.length-index-1)){
         fresh=plainArticle(doc,entry,payload.scopeKey,isEn);freshNodes=1+fresh.querySelectorAll('*').length;
       }
       mountedNodes+=freshNodes-retired;
       fresh._safapiSig=sig;
       if(node){list.replaceChild(fresh,node);}
       else{list.append(fresh);}
       node=fresh;
     }
     const currentAt=list.children[index];
     if(currentAt!==node)list.insertBefore(node,currentAt||null);
   });
   for(const child of Array.from(list.children)){
     if(child.classList?.contains('msg-thinking-status'))continue;
     if(!child.dataset?.entryId||!keepIds.has(child.dataset.entryId))child.remove();
   }
   const thinkingInserted=syncThinkingStatus(list,doc,payload.liveActivity);
   for(const [k,el] of copies)if(!el.isConnected)copies.delete(k);
   rebuildTurnRail(scroller,entries,isEn);
   // Loading/switching a conversation or submitting a brand-new user turn shows the latest turn.
   // Same-scope assistant streaming NEVER follows the growing bottom, even when the reader was at the bottom.
   if(firstRender||scopeChanged||appendedNewUser||(thinkingInserted&&scroller.scrollHeight-scroller.scrollTop-scroller.clientHeight<120)){scroller.scrollTop=scroller.scrollHeight;}
   else if(visibleAnchor&&anchorY!==undefined){
     const anchor=visibleAnchor.isConnected?visibleAnchor:findArticle(scroller,visibleAnchor.dataset.entryId);
     const shift=anchor?anchor.getBoundingClientRect().top-anchorY:0;
     if(Math.abs(shift)>=0.5)scroller.scrollTop+=shift; // No zero-write: retain wheel inertia/manual jumps.
   }
   updateScrollIndicators(scroller);
   return {rendered:entries.length,turns:turnRailEl?turnRailEl.querySelectorAll('.turn-tick').length:0};
 }

 root.SafaPiMarkdown={render,renderTranscript,safeLink};
 root.safapiCopyResult=id=>{const button=copies.get(String(id));if(button){const orig=button.textContent,copied=lastLangIsEn?'Copied':'已复制',copyText=lastLangIsEn?'Copy':'复制';button.textContent=copied;button.classList.add('copied');setTimeout(()=>{if(button.isConnected){button.textContent=orig===copied?copyText:orig;button.classList.remove('copied');}},1400);}};
 let pending=null,scheduled=false;
 root.safapiRender=payload=>{
   pending=payload;if(scheduled)return;scheduled=true;
   requestAnimationFrame(()=>{
     scheduled=false;const value=pending;pending=null;
     try{render(document.getElementById('content'),value.source,value.fontSize,value.fontFamily,value.language);report();}
     catch{document.getElementById('content').textContent=value.source;report();}
   });
 };
 // Native coalesces updates. Apply each patch synchronously, including offscreen/hidden windows;
 // animation frames may be suspended there, and replacing pending deltas would lose earlier patches.
 root.safapiRenderTranscript=payload=>renderTranscript(document.getElementById('content'),payload);
 let previousHeight=0;
 function report(){const el=document.getElementById('content');if(el.classList.contains('transcript-scroller'))return;const h=Math.ceil(el.getBoundingClientRect().height)+2;if(h!==previousHeight){previousHeight=h;post({kind:'height',height:h});}}
 if(typeof document!=='undefined'){
   new ResizeObserver(report).observe(document.getElementById('content'));
   document.fonts?.ready.then(report);
 }
})(globalThis);
