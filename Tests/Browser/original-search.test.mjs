import test from 'node:test';
import assert from 'node:assert/strict';
import {installOriginalSearch} from '../../Resources/safari-original-search.mjs';
test('one public title Exa search yields bounded candidate links without model or browser work',async()=>{
 globalThis[Symbol.for('safapi.scopes.v1')]={active:'a',epoch:1};
 let command,calls=0;const notices=[];
 installOriginalSearch({registerCommand:(_,d)=>command=d.handler},async(args,signal)=>{
  calls++;assert.equal(args[0],'exa');assert.ok(args.at(-1).includes('Public title YouTube original video'));
  assert.equal(signal.aborted,false);
  return {results:Array.from({length:9},(_,i)=>({url:'https://www.youtube.com/watch?v=abcdefghij'+i,title:'Candidate'}))};
 });
 await command(JSON.stringify({title:'Public title',nonce:'33333333-3333-4333-8333-333333333333'}),{ui:{notify:raw=>notices.push(JSON.parse(raw))}});
 assert.equal(calls,1);assert.equal(notices[0].status,'ok');assert.equal(notices[0].urls.length,5);
});
test('search failure is not absence and no provider fallback or retry occurs',async()=>{
 globalThis[Symbol.for('safapi.scopes.v1')]={active:'a',epoch:1};
 let command,calls=0;const notices=[];
 installOriginalSearch({registerCommand:(_,d)=>command=d.handler},async()=>{calls++;throw Error('fixture provider failure')});
 await command(JSON.stringify({title:'Public title',nonce:'33333333-3333-4333-8333-333333333333'}),{ui:{notify:raw=>notices.push(JSON.parse(raw))}});
 assert.equal(calls,1);assert.equal(notices[0].status,'unavailable');assert.deepEqual(notices[0].urls,[]);
});
