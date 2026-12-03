import { execFile } from 'node:child_process';
import { existsSync } from 'node:fs';
import { homedir } from 'node:os';
import { join } from 'node:path';

const indexes=new Set(['web','news','images','videos','places']);
export function searchRoute({query,provider,index='web'}){
 if(typeof query!=='string'||!query.trim()||query.length>500||!indexes.has(index))throw new Error('Invalid public search request');
 provider??=index==='web'?'exa':'brave';
 if(!['exa','brave'].includes(provider))throw new Error('Unsupported public search provider');
 if(provider==='exa'){
  if(index!=='web')throw new Error('Exa helper supports general web research; explicit provider is not silently changed');
  return {provider,index,args:['exa','--objective','Find relevant public primary sources and verifiable URLs for this topic.','--',query]};
 }
 if(query.length>400||query.trim().split(/\s+/u).length>50)throw new Error('Brave query exceeds its400-character/50-word limit');
 return {provider,index,args:['brave-api',index,'--params',JSON.stringify({q:query,count:5})]};
}
export async function publicWeb(args,signal){
 const custom=process.env.SAFAPI_SEARCH_HELPER;
 const defaultHelper=join(homedir(),'.agents/skills/search-tools/scripts/search_tools.py');
 const helper=custom&&custom.trim()?custom.trim():(existsSync(defaultHelper)?defaultHelper:null);
 if(helper&&existsSync(helper)){
  return await new Promise((resolve,reject)=>{
   execFile('/usr/bin/env',['python3',helper,'--timeout','20',...args],{signal,timeout:23000,maxBuffer:1_000_000},(error,stdout,stderr)=>{
    if(error){reject(new Error(`${args[0]==='brave-api'?'Brave':'Exa'} request failed: ${String(stderr||'').trim().slice(0,1500)||error.message}`));return;}
    try{resolve(JSON.parse(stdout));}catch{reject(new Error('Search provider returned invalid JSON; not treated as success'));}
   });
  });
 }
 const timeoutSignal=signal?AbortSignal.any([signal,AbortSignal.timeout(20000)]):AbortSignal.timeout(20000);
 if(args[0]==='exa'||args[0]==='contents'){
  const key=process.env.EXA_API_KEY;
  if(!key)throw new Error('Public search not configured: set EXA_API_KEY (or SAFAPI_SEARCH_HELPER).');
  const endpoint=args[0]==='contents'?'https://api.exa.ai/contents':'https://api.exa.ai/search';
  const payload=args[0]==='contents'
   ?{urls:[args[1]],text:true}
   :{query:args.at(-1),numResults:5,type:'auto',contents:{highlights:{maxCharacters:1400}}};
  const res=await fetch(endpoint,{method:'POST',headers:{'Content-Type':'application/json','x-api-key':key},body:JSON.stringify(payload),signal:timeoutSignal});
  if(!res.ok)throw new Error(`Exa request failed (${res.status})`);
  return await res.json();
 }
 if(args[0]==='brave-api'){
  const key=process.env.BRAVE_API_KEY;
  if(!key)throw new Error('Brave search not configured: set BRAVE_API_KEY (or SAFAPI_SEARCH_HELPER).');
  const index=args[1]||'web';
  const params=JSON.parse(args[3]||'{}');
  const qs=new URLSearchParams(Object.entries(params).map(([k,v])=>[k,String(v)])).toString();
  const res=await fetch(`https://api.search.brave.com/res/v1/${encodeURIComponent(index)}/search?${qs}`,{headers:{Accept:'application/json','X-Subscription-Token':key},signal:timeoutSignal});
  if(!res.ok)throw new Error(`Brave request failed (${res.status})`);
  return await res.json();
 }
 throw new Error('Unsupported public search operation');
}
export function publicURL(raw){
 const url=new URL(raw),host=url.hostname.toLowerCase();
 if(!['http:','https:'].includes(url.protocol)||url.username||url.password||!host.includes('.')||host.includes(':')||/^[\d.]+$/.test(host)||['localhost','local','internal','lan','home','corp','test','invalid','home.arpa'].some(s=>host===s||host.endsWith('.'+s))||[...url.searchParams.keys()].some(k=>/token|key|signature|credential|auth|code/i.test(k)))throw new Error('Only public credential-free HTTP(S) URLs may be sent to public search/extraction');
 return url.href;
}
function link(value){try{return typeof value==='string'&&value.length<=4000?publicURL(value):undefined}catch{return undefined}}
const text=(value,max)=>typeof value==='string'?value.slice(0,max):'';
export function searchSummary(raw,route){
 if(!raw||raw.error)throw new Error(route.provider+' returned an error or malformed response');
 let rows=raw.results??raw.web?.results;
 if(route.index==='places'&&!['results','addresses','streets','cities','countries','regions','neighborhoods'].some(k=>Array.isArray(raw[k])))throw new Error('Brave did not return valid place buckets');
 if(route.index==='places')rows=[...(raw.results||[]),...(raw.addresses||[]),...(raw.streets||[]),...(raw.cities||[]),...(raw.countries||[]),...(raw.regions||[]),...(raw.neighborhoods||[])];
 if(!Array.isArray(rows))throw new Error(route.provider+' did not return a valid results array');
 const results=[];
 for(const row of rows){
  if(!row||typeof row!=='object')continue;
  const url=link(row.url),title=text(row.title||row.name,240);
  if(!url&&route.index!=='places')continue;
  results.push({title,url,snippet:text(row.description||(Array.isArray(row.highlights)?row.highlights.join('\n'):row.text),1400),publishedAt:text(row.publishedDate||row.page_age||row.age,100),author:text(row.author||row.video?.creator,160),image:link(row.properties?.url),thumbnail:link(row.thumbnail?.src),duration:text(row.video?.duration,40),address:text(row.postal_address?.displayAddress,300),coordinates:Array.isArray(row.coordinates)&&row.coordinates.length===2&&row.coordinates.every(Number.isFinite)?row.coordinates:undefined});
  if(results.length>=5)break;
 }
 return {protocol:'safapi-public-search/1',provider:route.provider,index:route.index,results,truncated:rows.length>results.length};
}
