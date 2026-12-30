import {test} from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {JSDOM} from 'jsdom';
const source=readFileSync(new URL('../../Resources/safari-page.js',import.meta.url),'utf8');
function fixture(head){
  const w=new JSDOM(`<head>${head}</head><body><p>private body</p><input type=password value=secret></body>`,{url:'https://example.com/read',runScripts:'outside-only'}).window;
  w.fetch=()=>{throw new Error('No page fetch permitted')};
  return {w,run:()=>JSON.parse(w.eval(`(${source})({operation:'favicon_metadata'})`))};
}
test('favicon metadata is head-only, same-origin and resolves declared base without network or observers',()=>{
  const {w,run}=fixture(`<base href=/assets/><link rel='shortcut ICON' href=icon.png><link rel=apple-touch-icon href=/touch.png><link rel=icon href=https://tracker.example.net/icon.png><link rel=icon href=data:image/png;base64,AA><link rel=icon href=https://u:p@example.com/x.ico>`);
  const result=run();
  assert.deepEqual(result,{url:'https://example.com/read',icons:['https://example.com/assets/icon.png','https://example.com/touch.png']});
  assert.equal(w.__safariPiPageV1,undefined);
  assert.ok(!JSON.stringify(result).includes('private body')&&!JSON.stringify(result).includes('secret'));
});
test('favicon discovery bounds output and inspected head links',()=>{
  const {run}=fixture(Array.from({length:100},(_,i)=>`<link rel=icon href=/icon${i}.png>`).join(''));
  assert.equal(run().icons.length,16);
  const none=fixture('<link rel=stylesheet href=/x.css>'.repeat(64)+'<link rel=icon href=/too-late.png>');
  assert.deepEqual(none.run().icons,[]);
  assert.deepEqual(fixture('<base href=https://cdn.example.net/><link rel=icon href=x.png>').run().icons,[]);
});
test('favicon_candidates discovers declared HTTPS raster icons including site CDNs while skipping SVG and credentials',()=>{
  const w=new JSDOM(`<head><link rel="icon" href="https://static.example.net/logo.svg"><link rel="apple-touch-icon" href="https://cdn.example.net/touch.png?v=1.2"><link rel="shortcut icon" href="/favicon.ico"><link rel="icon" href="data:image/png;base64,AA"><link rel="icon" href="https://u:p@example.com/bad.png"></head><body><p>secret body</p></body>`,{url:'https://example.com/article',runScripts:'outside-only'}).window;
  w.fetch=()=>{throw new Error('No page fetch permitted')};
  const result=JSON.parse(w.eval(`(${source})({operation:'favicon_candidates'})`));
  assert.deepEqual(result,{url:'https://example.com/article',icons:['https://cdn.example.net/touch.png?v=1.2','https://example.com/favicon.ico']});
  assert.equal(w.__safariPiPageV1,undefined);
  assert.ok(!JSON.stringify(result).includes('secret body'));
});
