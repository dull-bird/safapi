import {test} from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {JSDOM} from 'jsdom';
const source=readFileSync(new URL('../../Resources/safari-page.js',import.meta.url),'utf8');
function fixture(url='https://example.com/article') {
  const dom=new JSDOM('<title>Article</title><main><h1>Visible heading</h1><p>Visible evidence about the course.</p><p id="offscreen">Not actually on screen</p><form><p>Private form text</p><textarea>SECRET DRAFT</textarea></form><div contenteditable="true"><p>SECRET EDIT</p></div><video></video></main>',{url,runScripts:'outside-only'});
  const w=dom.window;
  // These tests assert extraction semantics, not host/JSDOM scheduling latency.
  // A separate test advances this clock to exercise the unchanged 80ms guard.
  let clock=0, clockStep=0;
  w.performance.now=()=>{clock+=clockStep;return clock;};
  w.HTMLElement.prototype.getClientRects=function(){return [{}]};
  w.HTMLElement.prototype.getBoundingClientRect=function(){return {top:this.id==='offscreen'?3000:10,bottom:this.id==='offscreen'?3020:30,left:10,right:200}};
  const run=request=>JSON.parse(w.eval(`(${source})(${JSON.stringify(request)})`));
  return {w,run,setExtractionClockStep:ms=>{clockStep=ms;}};
}
test('whole-page preparation includes offscreen paragraphs, never forms or editable values',()=>{
  const {run}=fixture();const p=run({operation:'prepare_reading'});
  assert.deepEqual(p.outline,['Visible heading']);assert.ok(p.documentId);
  assert.ok(p.blocks.some(b=>b.text.includes('Not actually on screen')));
  assert.equal(JSON.stringify(p).includes('SECRET'),false);
  assert.equal(JSON.stringify(p).includes('Private form'),false);
  assert.equal('progress' in p,false);assert.equal('selection' in p,false);
});
test('readable article remains extractable while browser readyState is loading',()=>{
  const {w,run}=fixture();
  Object.defineProperty(w.document,'readyState',{get:()=> 'loading',configurable:true});
  const prepared=run({operation:'prepare_reading'});
  assert.equal(prepared.readyState,'loading');
  assert.ok(prepared.blocks.some(b=>b.text.includes('Visible evidence')));
  assert.equal(prepared.status,undefined);
  const status=run({operation:'reading_status'});
  assert.equal(status.documentId,prepared.documentId);
  assert.equal(status.preparationId,prepared.preparationId);
  assert.equal(JSON.stringify(prepared).includes('SECRET'),false);
  w.close();
});
test('extraction time budget truncates deterministically before walking page text',()=>{
  const {w,run,setExtractionClockStep}=fixture();
  setExtractionClockStep(100);
  const limited=run({operation:'prepare_reading'});
  assert.equal(limited.truncated,true);
  assert.equal(limited.blocks.length,0);
  assert.equal(limited.characters,0);
  assert.equal(run({operation:'prepare_reading'}).extractions,1);
  w.close();
});
test('scrolling does not invalidate prepared content; real DOM changes do',async()=>{
  const {w,run}=fixture();let p=run({operation:'prepare_reading'});
  assert.equal(p.extractions,1);
  w.dispatchEvent(new w.Event('scroll'));await Promise.resolve();
  p=run({operation:'prepare_reading'});assert.equal(p.extractions,1);
  w.document.getElementById('offscreen').textContent='Changed after interaction';await Promise.resolve();
  p=run({operation:'prepare_reading'});assert.equal(p.extractions,2);
  assert.ok(p.blocks.some(b=>b.text.includes('Changed after interaction')));
  run({operation:'reading_cancel'});assert.equal(w.__safariPiPageV1.reading,null);
});
test('replacing the reading root at the same URL invalidates its preparation identity',()=>{
  const {w,run}=fixture();const first=run({operation:'prepare_reading'});
  const root=w.document.createElement('main');root.innerHTML='<h1>New interaction result</h1>';
  w.document.querySelector('main').replaceWith(root);
  const status=run({operation:'reading_status'});
  assert.notEqual(status.preparationId,first.preparationId);
  assert.equal(run({operation:'prepare_reading'}).outline[0],'New interaction result');
});
test('long-page extraction is bounded, explicitly truncated, and cached',()=>{
  const {w,run}=fixture();
  w.document.querySelector('main').innerHTML='<p>Long page evidence</p>'.repeat(12000);
  const p=run({operation:'prepare_reading'});
  assert.equal(p.truncated,true);assert.ok(p.blocks.length<=1200);assert.ok(p.characters<=100000);
  assert.equal(run({operation:'prepare_reading'}).extractions,1);
});
test('absent document body reports loading without installing an observer or throwing',()=>{
  const {w,run}=fixture();w.document.body.remove();
  const waiting=run({operation:'prepare_reading'});
  assert.equal(waiting.status,'waiting');assert.equal(waiting.waitingReason,'document_loading');
  assert.equal(w.__safariPiPageV1.reading,undefined);
  const body=w.document.createElement('body');body.innerHTML='<main><p>Google result: NASA explains lift through air deflection and pressure.</p></main>';
  w.document.documentElement.append(body);
  assert.ok(run({operation:'prepare_reading'}).blocks.length);
});
test('one explicit empty-cache settle can see content exposed without a text mutation',()=>{
  const {w,run}=fixture();let showing=false;
  w.HTMLElement.prototype.getClientRects=function(){return showing?[{}]:[]};
  assert.equal(run({operation:'prepare_reading'}).blocks.length,0);
  showing=true;
  assert.equal(run({operation:'prepare_reading'}).blocks.length,0);
  const settled=run({operation:'prepare_reading',refreshEmpty:true});
  assert.ok(settled.blocks.length>0);assert.equal(settled.extractions,2);
  assert.equal(run({operation:'prepare_reading',refreshEmpty:true}).extractions,2);
});
test('complete page is immediately quiet and noisy GitHub/SPA chrome mutations do not reset quietness',async()=>{
  const {w,run}=fixture('https://github.com/example/sample-repo');
  Object.defineProperty(w.document,'readyState',{get:()=>'complete',configurable:true});
  const main=w.document.querySelector('main');
  const rt=w.document.createElement('relative-time');rt.textContent='just now';
  const tt=w.document.createElement('tool-tip');tt.textContent='Tooltip';
  main.append(rt,tt);
  const first=run({operation:'prepare_reading'});
  assert.ok(first.quietMs>=1900,`expected readyState=complete page to start quiet, got ${first.quietMs}`);
  rt.textContent='1 minute ago';
  tt.textContent='Updated tooltip';
  await Promise.resolve();
  const second=run({operation:'reading_status'});
  assert.equal(second.revision,first.revision);
  assert.ok(second.quietMs>=first.quietMs);
  w.close();
});
test('cached extraction reports fresh quietness without reextracting or following scrolling',()=>{
  const {w,run}=fixture();const first=run({operation:'prepare_reading'});
  w.__safariPiPageV1.reading.changedAt=Date.now()-2500;
  const second=run({operation:'prepare_reading'});
  assert.ok(second.quietMs>=2400);assert.equal(first.extractions,second.extractions);
});
const response=value=>({ok:true,headers:{get:()=>null},text:async()=>JSON.stringify(value)});
const settle=async w=>{await w.__safariPiPageV1.captions.task;};
test('Bilibili loads existing timed subtitles for the selected part and invalidates SPA cache',async()=>{
  const {w,run}=fixture('https://www.bilibili.com/video/BV1xx411c7mD?p=2');const requests=[];let cid;
  w.fetch=async(url,options)=>{
    requests.push({url,credentials:options.credentials});
    if(url.includes('web-interface/view'))return response({code:0,data:{aid:99,pages:[{page:1,cid:11},{page:2,cid:22}]}});
    if(url.includes('player/wbi/v2')){cid=new URL(url).searchParams.get('cid');return response({code:0,data:{subtitle:{subtitles:[{lan:'zh-CN',subtitle_url:'https://aisubtitle.hdslb.com/bfs/ai_subtitle/test.json?signature=fixture-only'}]},view_points:[{type:2,from:0,content:'Introduction'}]}});}
    return response({body:[{from:10,to:15,content:'Part '+cid},{from:200,to:205,content:'Later topic'}]});
  };
  assert.equal(run({operation:'caption_start'}).status,'loading');await settle(w);
  let c=run({operation:'caption_status'});assert.equal(c.status,'ready');assert.equal(c.cues[0].text,'Part 22');assert.equal(c.totalCues,2);
  assert.equal(JSON.stringify(c).includes('signature'),false);assert.equal(requests[2].credentials,'omit');
  run({operation:'caption_start'});assert.equal(requests.length,3);
  w.document.querySelector('video').currentTime=190;c=run({operation:'caption_status'});assert.equal(c.cues[0].text,'Later topic');
  w.document.querySelector('video').currentTime=0;w.history.pushState({},'', '?p=1');run({operation:'caption_start'});await settle(w);
  assert.equal(run({operation:'caption_status'}).cues[0].text,'Part 11');assert.equal(requests.length,6);
});
test('subtitle targets are constrained and failures are cached without automatic retry',async()=>{
  const {w,run}=fixture('https://www.bilibili.com/video/BV1xx411c7mD');let calls=0;
  w.fetch=async url=>{calls++;if(url.includes('web-interface/view'))return response({code:0,data:{aid:1,cid:2}});return response({code:0,data:{subtitle:{subtitles:[{subtitle_url:'https://evil.example/collect'}]}}});};
  run({operation:'caption_start'});await settle(w);assert.equal(run({operation:'caption_status'}).status,'unavailable');assert.equal(calls,2);
  run({operation:'caption_start'});assert.equal(calls,2);
});
test('YouTube uses existing JSON3 captions, rejects stale player identity, and bounds output',async()=>{
  const {w,run}=fixture('https://www.youtube.com/watch?v=abc123');let calls=0;
  w.ytInitialPlayerResponse={videoDetails:{videoId:'old'},captions:{playerCaptionsTracklistRenderer:{captionTracks:[{languageCode:'en',baseUrl:'https://www.youtube.com/api/timedtext?signature=fixture'}]}}};
  w.fetch=async url=>{calls++;assert.equal(new URL(url).searchParams.get('fmt'),'json3');return response({events:Array.from({length:100},(_,i)=>({tStartMs:i*500,dDurationMs:1000,segs:[{utf8:'x'.repeat(1000)}]}))});};
  run({operation:'caption_start'});await settle(w);assert.equal(calls,0);assert.equal(run({operation:'caption_status'}).status,'unavailable');
  run({operation:'caption_cancel'});w.ytInitialPlayerResponse.videoDetails.videoId='abc123';run({operation:'caption_start'});await settle(w);
  const c=run({operation:'caption_status'});assert.equal(c.status,'ready');assert.equal(calls,1);assert.ok(c.cues.reduce((n,c)=>n+c.text.length,0)<=6000);assert.equal(JSON.stringify(c).includes('signature'),false);
});
test('revocation aborts an in-flight caption request and discards its cache',async()=>{
  const {w,run}=fixture('https://www.bilibili.com/video/BV1xx411c7mD');let aborted=false;
  w.fetch=async(_,{signal})=>await new Promise((_,reject)=>signal.addEventListener('abort',()=>{aborted=true;reject(new Error('aborted'));},{once:true}));
  run({operation:'caption_start'});const pending=w.__safariPiPageV1.captions.task;
  assert.equal(run({operation:'caption_cancel'}).cancelled,true);await pending;
  assert.equal(aborted,true);assert.equal(run({operation:'caption_status'}).status,'idle');
});
