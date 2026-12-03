import test from 'node:test';
import assert from 'node:assert/strict';
import {searchRoute,searchSummary,publicURL} from '../../Resources/safari-public-search.mjs';
test('ordinary research defaults to direct Exa while specialty and explicit Brave keep their provider',()=>{
 const exa=searchRoute({query:'Safari tabs identity'});assert.equal(exa.provider,'exa');assert.deepEqual(exa.args.slice(-2),['--','Safari tabs identity']);
 for(const index of ['web','news','images','videos','places']){
  const route=searchRoute({query:'Public topic',provider:'brave',index});assert.equal(route.args[0],'brave-api');assert.equal(route.args[1],index);assert.equal(JSON.parse(route.args[3]).q,'Public topic');
 }
 assert.equal(searchRoute({query:'Public news',index:'news'}).provider,'brave');
 assert.throws(()=>searchRoute({query:'Public news',index:'news',provider:'exa'}),/not silently changed/);
 assert.throws(()=>searchRoute({query:'Public',provider:'other'}),/Unsupported/);
});
test('only bounded public source links reach the model, not malformed or private destinations',()=>{
 const route=searchRoute({query:'Public'});
 const raw={results:[{url:'https://intranet/private'},{url:'https://example.org/?token=PRIVATE'},...Array.from({length:20},(_,i)=>({url:'https://example.org/'+i,title:'t'.repeat(1000),highlights:['x'.repeat(3000)]}))]};
 const result=searchSummary(raw,route);assert.equal(result.results.length,5);assert.equal(result.results[0].title.length,240);assert.equal(result.results[0].snippet.length,1400);assert.equal(result.truncated,true);
 assert.throws(()=>searchSummary({},route),/valid results/);assert.throws(()=>searchSummary({error:{status:401}},route),/error/);
 for(const url of ['http://127.0.0.1','https://user:pass@example.org','https://docs.internal/a','file:///private/a','https://example.org/?signature=SECRET'])assert.throws(()=>publicURL(url));
 assert.equal(publicURL('https://developer.apple.com/documentation/safariservices'),'https://developer.apple.com/documentation/safariservices');
});
test('Brave web, visual and geographic index shapes retain useful bounded metadata without browser access',()=>{
 const web=searchSummary({web:{results:[{title:'Apple',url:'https://apple.com'}]}},searchRoute({query:'Apple',provider:'brave'}));assert.equal(web.results[0].url,'https://apple.com/');
 const image=searchSummary({results:[{url:'https://example.org/photo',properties:{url:'https://example.org/image.jpg'},thumbnail:{src:'https://example.org/thumb.jpg'}}]},searchRoute({query:'Photo',index:'images'}));assert.equal(image.results[0].image,'https://example.org/image.jpg');
 const place=searchSummary({addresses:[{name:'A public address',coordinates:[40,20]}]},searchRoute({query:'Public address',index:'places'}));assert.equal(place.results[0].title,'A public address');assert.deepEqual(place.results[0].coordinates,[40,20]);
 assert.throws(()=>searchSummary({},searchRoute({query:'Public address',index:'places'})),/valid place/);
});
