import {test} from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {JSDOM} from 'jsdom';
const source = readFileSync(new URL('../../Resources/safari-page.js', import.meta.url),'utf8');
function fixture() {
  const dom = new JSDOM(`<title>Test mail lesson</title><main><h1>Lesson one: bounded browsing</h1><p id="passage">Exact original paragraph about Safari companions and evidence.</p><p hidden>Hidden paragraph must not be read.</p><a href="https://example.com/lesson">Lesson</a></main><label for="subject">Subject</label><input id="subject" value="Old draft"><input type="password" value="not-exported"><input name="otp" value="123456"><input type="hidden" value="hidden-secret"><textarea id="body">Draft body</textarea><div contenteditable="true" role="textbox">Rich mail draft</div><select><option value="a">A</option><option value="b">B</option></select><video></video><div class="bpx-player-subtitle-panel-text">当前学习字幕</div>`, {url:'https://example.com/mail',runScripts:'outside-only'});
  const w=dom.window;
  Object.defineProperty(w.HTMLElement.prototype,'innerText',{get(){return this.textContent},configurable:true});
  w.HTMLElement.prototype.getClientRects=function(){return this.hidden?[]:[{width:100,height:20}]};
  w.HTMLElement.prototype.scrollIntoView=function(){this.scrolled=true};
  w.HTMLElement.prototype.animate=function(){this.highlighted=true};
  const run=request=>JSON.parse(w.eval(`(${source})(${JSON.stringify(request)})`));
  return {w,run};
}
test('inspect exposes exact blocks, fields, links and video without credentials',()=>{
  const {run}=fixture();const page=run({operation:'inspect'});
  assert.ok(page.documentId);assert.ok(page.blocks.find(b=>b.text.includes('Exact original')));
  assert.equal(page.blocks.some(b=>b.text.includes('Hidden paragraph')),false);
  assert.equal(page.fields.length,4);assert.equal(page.fields.some(f=>/password|otp/.test(f.type)),false);
  assert.equal(JSON.stringify(page).includes('not-exported'),false);
  assert.equal(page.links[0].url,'https://example.com/lesson');assert.equal(page.videos.length,1);
  assert.equal(page.liveCaptions,'当前学习字幕');
});
test('locate checks document and exact quote before scrolling/highlighting',()=>{
  const {w,run}=fixture();const p=run({operation:'inspect'});const b=p.blocks.find(b=>b.text.includes('Exact original'));
  const req={operation:'locate',url:p.url,documentId:p.documentId,elementId:b.elementId,quote:b.text};
  assert.equal(run(req).located,true);assert.equal(w.document.querySelector('#passage').scrolled,true);
  w.document.querySelector('#passage').textContent='Changed content';
  assert.throws(()=>run(req),/原文已变化/);assert.throws(()=>run({...req,documentId:'wrong'}),/页面已变化/);
  w.history.pushState({},'', '/another');assert.throws(()=>run(req),/页面已变化/);
});
test('fill preserves concurrent user edits, rejects sensitive fields and never submits',()=>{
  const {w,run}=fixture();const p=run({operation:'inspect'});const f=p.fields.find(f=>f.label==='Subject');
  let submits=0;w.document.addEventListener('submit',()=>submits++);
  const req={operation:'fill',url:p.url,documentId:p.documentId,elementId:f.elementId,expectedValue:f.value,value:'New subject'};
  assert.equal(run(req).submitted,false);assert.equal(w.document.querySelector('#subject').value,'New subject');assert.equal(submits,0);
  assert.throws(()=>run(req),/字段内容已变化/);
  const p2=run({operation:'inspect'});const f2=p2.fields.find(f=>f.label==='Subject');w.document.querySelector('#subject').type='password';
  assert.throws(()=>run({...req,elementId:f2.elementId,expectedValue:'New subject'}),/敏感/);
});
test('rich drafts and selects fill with exact verification',()=>{
  const {w,run}=fixture();const p=run({operation:'inspect'});
  for(const f of p.fields.filter(f=>['contenteditable','select-one'].includes(f.type))){
    const value=f.type==='select-one'?'b':'New draft';
    assert.equal(run({operation:'fill',url:p.url,documentId:p.documentId,elementId:f.elementId,expectedValue:f.value,value}).value,value);
  }
  assert.equal(w.document.querySelector('select').value,'b');
});
test('page extraction keeps paragraph and editable-value budgets bounded',()=>{
  const {w,run}=fixture();
  for(let i=0;i<300;i++) { const p=w.document.createElement('p');p.textContent='x'.repeat(3000);w.document.querySelector('main').append(p); }
  for(let i=0;i<60;i++) { const el=w.document.createElement('textarea');el.value='y'.repeat(10000);w.document.body.append(el); }
  const p=run({operation:'inspect'});
  assert.ok(p.blocks.reduce((n,b)=>n+b.text.length,0)<=30000);
  assert.ok(p.fields.reduce((n,f)=>n+f.value.length,0)<=16000);
  assert.ok(p.excerpt.length<=60000);
});
test('disabled and read-only fields are never modified',()=>{
  const {w,run}=fixture();w.document.querySelector('#subject').readOnly=true;
  const p=run({operation:'inspect'});const f=p.fields.find(f=>f.label==='Subject');
  assert.throws(()=>run({operation:'fill',url:p.url,documentId:p.documentId,elementId:f.elementId,expectedValue:f.value,value:'overwrite'}),/禁用/);
  assert.equal(w.document.querySelector('#subject').value,'Old draft');
});
test('video observes accessible captions and seeks only valid inspected media',()=>{
  const {w,run}=fixture();const v=w.document.querySelector('video');Object.defineProperty(v,'duration',{value:100});
  const p=run({operation:'inspect'});const req={operation:'seek',url:p.url,documentId:p.documentId,elementId:p.videos[0].elementId,seconds:42};
  assert.equal(run(req).currentTime,42);assert.throws(()=>run({...req,seconds:101}),/无效媒体时间/);
  assert.equal(run({operation:'observe_video'}).liveCaptions,'当前学习字幕');
  v.remove();assert.throws(()=>run(req),/移除/);
});
