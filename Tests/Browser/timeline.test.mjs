import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {JSDOM} from 'jsdom';
const source=readFileSync(new URL('../../Resources/safari-page.js',import.meta.url),'utf8');
async function fixture(rows){
 const dom=new JSDOM('<!doctype html><main><video></video></main>',{url:'https://example.org/course',runScripts:'outside-only'});
 const w=dom.window,video=w.document.querySelector('video');let time=0,paused=false,clock=100000,network=0;
 Object.defineProperties(video,{currentTime:{get:()=>time,set:value=>{time=value}},paused:{get:()=>paused},textTracks:{value:[{cues:rows.map(r=>({startTime:r.start,endTime:r.start+4,text:r.text}))}]}});
 w.Date.now=()=>clock;w.fetch=()=>{network++;throw Error('No network expected');};
 const run=request=>JSON.parse(w.eval(`(${source})(${JSON.stringify(request)})`));
 run({operation:'caption_start'});await w.__safariPiPageV1.captions.task;
 const plan=run({operation:'timeline_plan'});
 return {w,dom,video,run,plan,get network(){return network;},pause:value=>{paused=value},advance(ms){clock+=ms;},at(value){time=value;video.dispatchEvent(new w.Event('timeupdate'));},seek(value){video.dispatchEvent(new w.Event('seeking'));time=value;video.dispatchEvent(new w.Event('seeked'));}};
}
test('precomputed cue evidence triggers locally, pauses/seeks/replays never flood or call a model',async()=>{
 const f=await fixture([{start:10,text:'定义是以已知量表示新的概念。'},{start:120,text:'注意能量守恒的条件。'},{start:240,text:'总结前面的推导。'}]);
 assert.equal(f.plan.entries.length,3);
 assert.equal(f.plan.entries[0].evidence,'定义是以已知量表示新的概念。');
 f.at(9);f.at(10);
 assert.equal(f.run({operation:'timeline_poll'}).tip,null); // No quotation of the not-yet-finished subtitle.
 f.at(14);
 assert.equal(f.run({operation:'timeline_poll'}).tip.id,'cue_0');
 assert.equal(f.run({operation:'timeline_poll'}).tip,null);
 f.seek(9);f.at(10);assert.equal(f.run({operation:'timeline_poll'}).tip,null);
 f.seek(119);f.pause(true);f.at(119);assert.equal(f.run({operation:'timeline_poll'}).tip,null);
 f.advance(60000);f.run({operation:'timeline_poll'});f.pause(false);f.at(120);f.at(124);
 assert.equal(f.run({operation:'timeline_poll'}).tip.id,'cue_1');
 f.seek(300);f.at(301);assert.equal(f.run({operation:'timeline_poll'}).tip,null);
 const revealed=f.run({operation:'timeline_poll'}).revealed;
 assert.equal(revealed.length,2);
 f.seek(0);f.at(1);
 assert.equal(f.run({operation:'timeline_poll'}).revealed.length,2); // rewind never hides old hints
 f.run({operation:'timeline_suspend'});
 f.run({operation:'timeline_start'});
 assert.equal(f.run({operation:'timeline_poll'}).revealed.length,2); // ordinary suspension preserves them
 assert.equal(f.network,0);
 f.dom.window.close();
});
test('long-video candidates cover the whole timeline and prepared text cannot invent times',async()=>{
 const f=await fixture(Array.from({length:100},(_,i)=>({start:10+i*100,text:'核心概念 '+i})));
 assert.equal(f.plan.entries.length,24);
 assert.equal(f.plan.entries.at(-1).start,9910);
 assert.throws(()=>f.run({operation:'timeline_set',planId:f.plan.planId,documentId:f.plan.documentId,entries:[{id:'invented',message:'Wrong'}]}),/时间依据/);
 f.run({operation:'timeline_set',planId:f.plan.planId,documentId:f.plan.documentId,entries:[{id:f.plan.entries[0].id,message:'先想清楚这个定义依赖哪些已知量。'}]});
 f.at(9);f.at(10);f.at(14);const tip=f.run({operation:'timeline_poll'}).tip;
 assert.equal(tip.source,'model precomputed');
 assert.equal(tip.start,10);
 f.dom.window.close();
});
test('revocation, navigation and expired host leases stop event observation',async()=>{
 const f=await fixture([{start:10,text:'重点：这是一条真实字幕。'}]);
 f.advance(16000);f.at(9);f.at(10);
 assert.equal(f.w.__safariPiPageV1.timeline.expired,true);
 assert.equal(f.w.__safariPiPageV1.timeline.pending,null);
 f.run({operation:'timeline_cancel'});assert.equal(f.w.__safariPiPageV1.timeline,null);
 f.run({operation:'timeline_start'});
 f.w.history.pushState({},'', '/other-video');
 assert.equal(f.run({operation:'timeline_poll'}).status,'stale');
 assert.equal(f.w.__safariPiPageV1.timeline,null);
 f.dom.window.close();
});
test('a video without accessible subtitle or chapter evidence has no invented learning moments',async()=>{
 const f=await fixture([]);
 assert.equal(f.plan.status,'unavailable');assert.deepEqual(f.plan.entries,[]);
 f.dom.window.close();
});
