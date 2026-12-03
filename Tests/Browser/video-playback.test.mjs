import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {JSDOM} from 'jsdom';
const source=readFileSync(new URL('../../Resources/safari-page.js',import.meta.url),'utf8');
function fixture(url,markup='<div id="movie_player"><video src="https://media.example/video.mp4"></video></div>') {
 const dom=new JSDOM(markup,{url,runScripts:'outside-only'}),w=dom.window;
 let paused=true,played=0,ready=4;
 for(const video of w.document.querySelectorAll('video'))Object.defineProperties(video,{paused:{get:()=>paused},played:{get:()=>({length:played})},readyState:{get:()=>ready}});
 w.fetch=()=>{throw Error('Probe must not fetch');};
 w.document.createTreeWalker=()=>{throw Error('Probe must not read body');};
 w.getComputedStyle=()=>{throw Error('Probe must not sample viewport');};
 const run=(allowGeneric=false)=>JSON.parse(w.eval(`(${source})(${JSON.stringify({operation:'playback_status',allowGeneric})})`));
 return {dom,w,run,set:(p,r=1,d=4)=>{paused=p;played=r;ready=d;}};
}
test('only real detail playback qualifies; paused initial player and mere presence never do',()=>{
 for(const url of ['https://youtube.com/watch?v=abcdefghijk','https://youtube.com/shorts/abcdefghijk','https://www.bilibili.com/video/BV1xx411c7mD']) {
  const markup=url.includes('bilibili')?'<div class="bpx-player-video-wrap"><video src="https://media.example/v"></video></div>':url.includes('/shorts/')?'<ytd-reel-video-renderer is-active><video src="https://media.example/v"></video></ytd-reel-video-renderer>':undefined;
  const f=fixture(url,markup);assert.equal(f.run().playing,false);
  f.set(false,0);assert.equal(f.run().playing,false);
  f.set(false,1,1);assert.equal(f.run().playing,false);
  f.set(false);assert.equal(f.run().playing,true);
  assert.equal(f.w.__safariPiPageV1.reading,undefined);assert.equal(f.w.__safariPiPageV1.captions,undefined);assert.equal(f.w.__safariPiPageV1.timeline,undefined);
  f.dom.window.close();
 }
});
test('autoplay previews on home/follow/recommendation/feed never qualify, even with generic reading authorization',()=>{
 for(const url of ['https://youtube.com/','https://youtube.com/feed/subscriptions','https://youtube.com/results?search_query=x','https://bilibili.com/','https://bilibili.com/v/dynamic','https://example.org/feed','https://example.org/preview']) {
  const f=fixture(url);f.set(false);assert.equal(f.run(true).playing,false,url);f.dom.window.close();
 }
 const preview=fixture('https://youtube.com/watch?v=abcdefghijk','<video src="https://media.example/preview"></video>');preview.set(false);assert.equal(preview.run(true).playing,false);preview.dom.window.close();
});
test('detail-to-feed and paused source replacement are rejected before any sensitive operation',()=>{
 const f=fixture('https://youtube.com/watch?v=abcdefghijk');f.set(false);
 const probe=f.run(),expectedPlayback={url:probe.url,documentId:probe.documentId,source:probe.source,playerID:probe.playerID};
 const execute=operation=>f.w.eval(`(${source})(${JSON.stringify({operation,expectedPlayback})})`);
 f.w.history.replaceState({},'','/feed/subscriptions');
 for(const op of ['prepare_reading','caption_start','timeline_start','video_learning_metadata'])assert.throws(()=>execute(op),/视频来源已变化/);
 assert.equal(f.w.__safariPiPageV1.reading,undefined);assert.equal(f.w.__safariPiPageV1.captions,undefined);
 f.w.history.replaceState({},'','/watch?v=abcdefghijk');
 f.w.document.querySelector('video').src='https://media.example/replacement';f.set(true);
 for(const op of ['prepare_reading','caption_start','timeline_start','video_learning_metadata'])assert.throws(()=>execute(op),/视频来源已变化/);
 assert.equal(f.w.__safariPiPageV1.reading,undefined);assert.equal(f.w.__safariPiPageV1.timeline,undefined);
 f.w.document.querySelector('#movie_player').innerHTML='<video src="'+probe.source+'"></video>';
 for(const op of ['prepare_reading','caption_start','timeline_start'])assert.throws(()=>execute(op),/视频来源已变化/);
 f.dom.window.close();
});
test('playing public search previews never activate even with an explicit generic flag',()=>{
 for(const url of ['https://www.google.com/search?q=wing+lift','https://www.google.com.sg/search?q=lift','https://www.bing.com/search?q=lift','https://example.org/results?q=lift']) {
  const f=fixture(url);f.set(false);const state=f.run(true);
  assert.equal(state.playing,false,url);assert.equal(state.source,'');
  assert.equal(f.w.__safariPiPageV1.reading,undefined);assert.equal(f.w.__safariPiPageV1.captions,undefined);
  f.dom.window.close();
 }
});
test('generic players require a separate reading-authorized non-feed grant',()=>{
 const f=fixture('https://example.org/lesson');f.set(false);assert.equal(f.run().playing,false);assert.equal(f.run(true).playing,true);f.dom.window.close();
});
