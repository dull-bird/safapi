import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {JSDOM,ResourceLoader} from 'jsdom';
const root=new URL('../../Resources/Markdown/',import.meta.url);
function fixture(){
 const requests=[],messages=[];
 class NoNetwork extends ResourceLoader{fetch(url){requests.push(url);throw Error('Renderer attempted network');}}
 const dom=new JSDOM('<!doctype html><main id="content"></main>',{runScripts:'outside-only',pretendToBeVisual:true,resources:new NoNetwork()});
 dom.window.ResizeObserver=class{observe(){} disconnect(){}};
 dom.window.webkit={messageHandlers:{safapiMarkdown:{postMessage:value=>messages.push(value)}}};
 for(const file of ['marked.umd.js','katex.min.js','math.js','render.js'])dom.window.eval(readFileSync(new URL(file,root),'utf8'));
 const el=dom.window.document.getElementById('content');
 return {dom,el,requests,messages,render:text=>dom.window.SafaPiMarkdown.render(el,text)};
}
test('GFM tables preserve aligned cells, formatting, escaped pipes and local math',()=>{
 const f=fixture();
 f.render('| 名称 | 值 |\n| :--- | ---: |\n| **参数** | $x^2$ |\n| a\\|b | `c\\|d` |');
 assert.equal(f.el.querySelectorAll('tbody tr').length,2);
 assert.equal(f.el.querySelector('th:nth-child(2)').className,'align-right');
 assert.equal(f.el.querySelector('strong').textContent,'参数');
 assert.ok(f.el.querySelector('.katex'));
 assert.ok(f.el.textContent.includes('a|b'));
 assert.equal(f.requests.length,0);
 f.dom.window.close();
});
test('LaTeX delimiters, CJK labels, matrices and code/currency protection',()=>{
 const f=fixture();
 const text=String.raw`内联 \(x^2\) 和 $a+b$。
\[
\begin{pmatrix}1 & 2 \\ 3 & 4\end{pmatrix}
\]
$$ 总损失=\alpha x $$
价格 $20 和 $30。代码：`+'`$x$`';
 f.render(text);
 assert.equal(f.el.querySelectorAll('.math').length,4);
 assert.equal(f.el.querySelectorAll('.math-error').length,0);
 assert.equal(f.el.querySelector('code').textContent,'$x$');
 assert.ok(f.el.textContent.includes('$20'));
 f.render('$$ \\unsupportedcommand{x} $$');
 assert.equal(f.el.querySelector('.math-error').textContent,'$$ \\unsupportedcommand{x} $$');
 f.dom.window.close();
});
test('hostile HTML, links, TeX commands and images never become active content',()=>{
 const f=fixture();
 f.render('<script>globalThis.PWNED=1</script>\n\n<img src="https://example.org/secret" onerror="PWNED=1">\n\n[bad](javascript:alert(1)) ![remote](https://example.org/a.png)\n\n$\\href{javascript:alert(1)}{click}$');
 assert.equal(f.dom.window.PWNED,undefined);
 assert.equal(f.el.querySelectorAll('script,img,iframe,object,style,form').length,0);
 assert.equal(f.el.querySelectorAll('[onclick],[onerror],a').length,0);
 assert.equal(f.requests.length,0);
 assert.ok(f.el.textContent.includes('<script>'));
 f.dom.window.close();
});
test('nested lists, CJK emphasis and code-copy stay intact with typed user actions',()=>{
 const f=fixture();
 f.render('**结论。 **后文\n\n1. 第一项\n   - 子项\n   - [x] 已完成\n\n```js\nconst x = "$x$";\n```\n\n[原文](https://example.org/a)');
 assert.ok(f.el.querySelector('ol ul'));
 assert.equal(f.el.querySelector('strong').textContent,'结论。');
 const button=f.el.querySelector('.code-bar button');
 assert.ok(button);
 button.click();
 assert.equal(f.messages.at(-1).kind,'copy');
 assert.equal(f.messages.at(-1).text,'const x = "$x$";');
 assert.equal(button.textContent,'复制');
 f.dom.window.safapiCopyResult(f.messages.at(-1).id);
 assert.equal(button.textContent,'已复制');
 f.el.querySelector('a').click();
 assert.equal(f.messages.at(-1).url,'https://example.org/a');
 f.dom.window.close();
});
test('long sources and forged math markers remain bounded and literal',()=>{
 const f=fixture();
 f.render('\uE000SAFAPI0\uE001 $x$\n'+ 'text '.repeat(45000));
 assert.ok(f.el.textContent.includes('内容较长'));
 assert.ok(f.el.querySelector('.katex'));
 assert.ok(f.el.textContent.length<210000);
 assert.equal(f.requests.length,0);
 f.dom.window.close();
});
test('unified multi-turn transcript supports cross-turn DOM, incremental patching, turn rail and typed callbacks',()=>{
 const f=fixture();
 const entries=[
  {id:'u1',role:'user',text:'第一轮问题：<script>x</script>',attachments:['链接：Paper']},
  {id:'a1',role:'assistant',modelName:'gpt-6.1-sol',markdown:'第一轮回答 $x^2$',plainText:'第一轮回答 $x^2$',isStreaming:false,totalTokens:320,toolFailures:['safari_read_tab 未完成：受限'],processBlocks:[{title:'思考',text:'内部思考'}],processSummary:'思考过程'},
  {id:'u2',role:'user',text:'第二轮追问：如何优化？',attachments:[]},
  {id:'a2',role:'assistant',modelName:'gpt-6.1-sol',markdown:'第二轮回答正在生成',plainText:'第二轮回答正在生成',isStreaming:true,totalTokens:0,toolFailures:[],processBlocks:[]}
 ];
 const r1=f.dom.window.SafaPiMarkdown.renderTranscript(f.el,{scopeKey:'s1',fontSize:16,fontFamily:"'Songti SC', serif",showProcessRecords:false,entries});
 assert.equal(r1.rendered,4);
 assert.equal(r1.turns,2);
 assert.equal(f.el.style.fontSize,'16px');
 assert.equal(f.dom.window.document.documentElement.style.getPropertyValue('--sp-font'),"'Songti SC', serif");
 assert.equal(f.el.querySelectorAll('script').length,0);
 assert.ok(f.el.textContent.includes('<script>x</script>'));
 assert.equal(f.el.querySelectorAll('.msg-process').length,0);
 assert.equal(f.el.querySelectorAll('.msg-tool-failure').length,1);
 const firstUserNode=f.el.querySelector('article[data-entry-id="u1"]');
 const firstAssistantNode=f.el.querySelector('article[data-entry-id="a1"]');
 const ticks=f.dom.window.document.querySelectorAll('.turn-tick');
 assert.equal(ticks.length,2);
 assert.ok(ticks[1].getAttribute('aria-label').includes('第二轮追问'));
 entries[3]={...entries[3],markdown:'第二轮回答已完成',plainText:'第二轮回答已完成',isStreaming:false,totalTokens:512};
 f.dom.window.SafaPiMarkdown.renderTranscript(f.el,{scopeKey:'s1',fontSize:16,fontFamily:"'Songti SC', serif",showProcessRecords:false,entries});
 assert.strictEqual(f.el.querySelector('article[data-entry-id="u1"]'),firstUserNode);
 assert.strictEqual(f.el.querySelector('article[data-entry-id="a1"]'),firstAssistantNode);
 f.dom.window.SafaPiMarkdown.renderTranscript(f.el,{scopeKey:'s1',fontSize:16,fontFamily:"'Songti SC', serif",showProcessRecords:true,entries});
 assert.equal(f.el.querySelectorAll('.msg-process').length,1);
 const btns=Array.from(f.el.querySelectorAll('article[data-entry-id="a1"] .msg-actions button'));
 btns.find(b=>b.textContent==='引用').click();
 assert.equal(f.messages.at(-1).kind,'quote');
 btns.find(b=>b.textContent==='折叠').click();
 assert.equal(f.messages.at(-1).kind,'toggleCollapse'); assert.equal(f.messages.at(-1).entryId,'a1');
 let scrolled=false;
 f.el.querySelector('article[data-entry-id="u2"]').scrollIntoView=()=>{scrolled=true;};
 f.dom.window.document.querySelectorAll('.turn-tick')[1].click();
 assert.equal(scrolled,true);
 assert.equal(f.requests.length,0);
 f.dom.window.close();
});
test('streaming never follows the bottom inside the same conversation, even when already near it',()=>{
 const f=fixture(),w=f.dom.window;
 let height=1400;
 Object.defineProperty(f.el,'scrollHeight',{get:()=>height});
 Object.defineProperty(f.el,'clientHeight',{get:()=>360});
 const payload={scopeKey:'reader/g1',entries:[{id:'a1',role:'assistant',markdown:'Starting answer',isStreaming:true}]};
 w.SafaPiMarkdown.renderTranscript(f.el,payload);
 f.el.scrollTop=height-360; // A deliberate reader position at the bottom, with no active selection.
 const readerPosition=f.el.scrollTop;
 height=2200;payload.entries[0].markdown+='\\n\\nMore streamed content';
 w.SafaPiMarkdown.renderTranscript(f.el,payload);
 assert.equal(f.el.scrollTop,readerPosition);
 assert.equal(f.el.textContent.includes('More streamed content'),true);
 assert.equal(f.dom.window.document.querySelector('.jump-bottom').hidden,false);
 // Scrolling manually still does not opt into future automatic following.
 f.el.scrollTop=height-360;
 const secondPosition=f.el.scrollTop;
 height=3000;payload.entries[0].markdown+='\\n\\nAnother segment';
 w.SafaPiMarkdown.renderTranscript(f.el,payload);
 assert.equal(f.el.scrollTop,secondPosition);
 // Submitting a brand-new user turn reveals the newly sent bubble immediately.
 height=3300;
 payload.entries.push({id:'u2',role:'user',text:'我刚发的新消息'});
 w.SafaPiMarkdown.renderTranscript(f.el,payload);
 assert.equal(f.el.scrollTop,3300);
 f.dom.window.close();
});
test('same-history generation changes refresh every action closure without relaxing the native fence',()=>{
 const f=fixture();
 const entries=[{id:'answer',role:'assistant',markdown:'[source](https://example.com/)\n\n\x60\x60\x60js\nconst x=1;\n\x60\x60\x60',plainText:'answer',isStreaming:false}];
 f.dom.window.SafaPiMarkdown.renderTranscript(f.el,{scopeKey:'A/g1',entries});
 const oldQuote=Array.from(f.el.querySelectorAll('button')).find(b=>b.textContent==='引用');
 f.dom.window.SafaPiMarkdown.renderTranscript(f.el,{scopeKey:'A/g2',entries});
 for(const b of f.el.querySelectorAll('button'))b.click();
 f.el.querySelector('a').click();
 assert.ok(f.messages.length>=5);
 assert.ok(f.messages.every(m=>m.scopeKey==='A/g2'));
 oldQuote.click();
 assert.equal(f.messages.at(-1).scopeKey,'A/g1'); // retained stale callbacks remain identifiable and fail closed natively
 assert.equal(f.requests.length,0);
 f.dom.window.close();
});
test('synchronous patches preserve history, changes and deletion order without animation frames',()=>{
 const f=fixture(),w=f.dom.window;
 w.safapiRenderTranscript({scopeKey:'A/g1',entries:[{id:'a1',role:'assistant',revision:1,markdown:'Original one',hasText:true}]});
 assert.ok(f.el.textContent.includes('Original one'));
 const original=f.el.querySelector('article');
 w.safapiRenderTranscript({scopeKey:'A/g1',patch:true,entries:[{id:'a2',role:'assistant',revision:2,markdown:'Added two',hasText:true}],order:['a1','a2']});
 w.safapiRenderTranscript({scopeKey:'A/g1',patch:true,entries:[{id:'a2',role:'assistant',revision:3,markdown:'Updated two',hasText:true}]});
 assert.strictEqual(f.el.querySelector('[data-entry-id="a1"]'),original);
 assert.ok(f.el.textContent.includes('Original one'));
 assert.ok(f.el.textContent.includes('Updated two'));
 w.safapiRenderTranscript({scopeKey:'old/g0',patch:true,entries:[],order:[]});
 assert.equal(f.el.querySelectorAll('article').length,2);
 w.safapiRenderTranscript({scopeKey:'A/g1',patch:true,entries:[],order:['a2']});
 assert.equal(f.el.querySelectorAll('article').length,1);
 assert.ok(f.el.textContent.includes('Updated two'));
 f.dom.window.close();
});
test('aggregate transcript complexity falls back to continuous text without silently dropping turns',()=>{
 const f=fixture();
 const entries=Array.from({length:1001},(_,i)=>({id:'entry-'+i,role:i%2?'assistant':'user',text:i%2?'':'Q '+i,markdown:i%2?'A '+i:'',hasText:true,revision:i+1}));
 const result=f.dom.window.SafaPiMarkdown.renderTranscript(f.el,{scopeKey:'huge/g1',entries});
 assert.ok(result.rendered<=500);
 assert.ok(f.el.textContent.includes('Q 0'));
 assert.ok(f.el.textContent.includes('A 999'));
 assert.ok(f.el.textContent.includes('Q 1000'));
 assert.ok(f.el.textContent.includes('连续纯文本'));
 const menu=f.el.querySelector('select');menu.value='entry-1';
 menu.parentElement.querySelector('button').click();
 assert.equal(f.messages.at(-1).kind,'copy');
 assert.equal(f.messages.at(-1).entryId,'entry-1');
 assert.equal(f.messages.at(-1).scopeKey,'huge/g1');
 assert.ok(f.el.querySelectorAll('*').length<80000);
 assert.ok(f.dom.window.document.querySelectorAll('.turn-tick').length<=60);
 f.dom.window.close();
});
test('aggregate text cap also bounds groups while preserving failures and complete-copy identities',()=>{
 const f=fixture(),large='X'.repeat(200000);
 const entries=Array.from({length:1001},(_,i)=>({id:'big-'+i,role:'assistant',markdown:large,hasText:true,revision:i+1}));
 entries[0]={...entries[0],markdown:'',hasText:false,errorMessage:'ERROR_ONLY_MUST_SURVIVE'};
 entries[1]={...entries[1],markdown:'',hasText:false,toolFailures:['TOOL_FAILURE_MUST_SURVIVE'],processBlocks:[{title:'思考',text:'DIAGNOSTICS_GROUP_EVIDENCE'}]};
 f.dom.window.SafaPiMarkdown.renderTranscript(f.el,{scopeKey:'bounded/g1',entries});
 assert.ok(f.el.textContent.length<2200000);
 assert.ok(f.el.textContent.includes('ERROR_ONLY_MUST_SURVIVE'));
 assert.ok(f.el.textContent.includes('TOOL_FAILURE_MUST_SURVIVE'));
 assert.ok(f.el.textContent.includes('仅展示部分内容'));
 const menu=f.el.querySelector('select');
 assert.equal(menu.value,'big-2');
 menu.parentElement.querySelector('button').click();
 assert.equal(f.messages.at(-1).entryId,'big-2'); // The native original, never the grouped/truncated string.
 assert.ok(!f.el.textContent.includes('DIAGNOSTICS_GROUP_EVIDENCE'));
 f.dom.window.SafaPiMarkdown.renderTranscript(f.el,{scopeKey:'bounded/g1',entries,showProcessRecords:true});
 assert.ok(f.el.textContent.includes('DIAGNOSTICS_GROUP_EVIDENCE'));
 assert.ok(f.el.textContent.includes('TOOL_FAILURE_MUST_SURVIVE'));
 assert.equal(f.requests.length,0);
 f.dom.window.close();
});
test('inline thinking status renders directly after user message, updates in place, and vanishes cleanly',()=>{
 const f=fixture(),w=f.dom.window;
 const entries=[{id:'u1',role:'user',text:'请总结这段原理',attachments:[],hasText:true}];
 w.SafaPiMarkdown.renderTranscript(f.el,{scopeKey:'think/g1',entries,liveActivity:'正在整理页面信息…'});
 const list=f.el.querySelector('.transcript-list');
 const statusNode=list.querySelector('.msg-thinking-status');
 assert.ok(statusNode);
 assert.strictEqual(list.lastElementChild,statusNode);
 assert.equal(statusNode.querySelector('.msg-thinking-label').textContent,'正在整理页面信息…');

 // Update label in-place without recreating DOM node
 w.SafaPiMarkdown.renderTranscript(f.el,{scopeKey:'think/g1',entries,liveActivity:'正在思考…'});
 assert.strictEqual(list.querySelector('.msg-thinking-status'),statusNode);
 assert.equal(statusNode.querySelector('.msg-thinking-label').textContent,'正在思考…');

 // Disappears immediately once thinking completes / visible reply streams
 const doneEntries=[...entries,{id:'a1',role:'assistant',markdown:'核心结论如下',plainText:'核心结论如下',hasText:true,isStreaming:true}];
 w.SafaPiMarkdown.renderTranscript(f.el,{scopeKey:'think/g1',entries:doneEntries,liveActivity:null});
 assert.equal(list.querySelector('.msg-thinking-status'),null);
 f.dom.window.close();
});
