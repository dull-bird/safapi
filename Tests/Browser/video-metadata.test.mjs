import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {JSDOM} from 'jsdom';
const source=readFileSync(new URL('../../Resources/safari-page.js',import.meta.url),'utf8');
test('video metadata recognizes the teaching materials and reads only identity-matched creator notes',()=>{
 const dom=new JSDOM(`<h1 class="video-title">Theranos interview 英语精读</h1>
 <div class="up-info-container"><a class="up-name" href="https://space.bilibili.com/123">Author</a></div>
 <div class="video-desc"><div class="desc-info-text">中英字幕与61个词。原版 <a href="https://www.youtube.com/watch?v=iXWSYlAX5Lg">YouTube</a></div></div>
 <div class="reply-list">
 <div class="reply-item"><div class="user-info"><a class="user-name" href="https://space.bilibili.com/999">Author</a></div><div class="reply-content">OTHER PERSON MUST NOT UPLOAD</div></div>
 <div class="reply-item"><div class="user-info"><a class="user-name" href="https://space.bilibili.com/123">Author</a></div><div class="reply-content">red flag: a warning sign</div></div>
 </div><form><input value="PRIVATE"></form>`,{url:'https://www.bilibili.com/video/BV1D1Wo63ExH/',runScripts:'outside-only'});
 const w=dom.window;
 w.fetch=()=>{throw Error('metadata must not fetch')};w.getComputedStyle=()=>{throw Error('no viewport tracking')};
 const data=JSON.parse(w.eval(`(${source})({"operation":"video_learning_metadata"})`));
 assert.equal(data.metadata.author.id,'123');assert.equal(data.metadata.creatorNotes.length,1);
 assert.equal(data.metadata.creatorNotes[0].text,'red flag: a warning sign');
 assert.equal(data.metadata.creatorNotes[0].authorVerified,true);
 assert.equal(data.metadata.links[0],'https://www.youtube.com/watch?v=iXWSYlAX5Lg');
 assert.ok(data.metadata.description.includes('61个词'));
 assert.ok(!JSON.stringify(data).includes('OTHER PERSON MUST NOT UPLOAD'));
 assert.ok(!JSON.stringify(data).includes('PRIVATE'));
 assert.equal(w.__safariPiPageV1.captions,undefined);
 dom.window.close();
});
test('missing or unverified creator notes stay unavailable rather than become an invented word list',()=>{
 const dom=new JSDOM('<h1 class="video-title">English learning</h1><div class="video-desc"><div class="desc-info-text">61个词</div></div>',{url:'https://www.bilibili.com/video/BV1D1Wo63ExH/',runScripts:'outside-only'});
 const data=JSON.parse(dom.window.eval(`(${source})({"operation":"video_learning_metadata"})`));
 assert.equal(data.metadata.creatorNotesStatus,'not_visible_or_unverified');
 assert.equal(data.metadata.creatorNotes.length,0);
 assert.equal(data.metadata.description,'61个词');
 dom.window.close();
});
