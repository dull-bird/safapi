/* Bounded TeX. Code and currency remain literal; model HTML is never parsed. */
(function(root){
  'use strict';
  function protect(source){
    const spans=[];let result='',i=0,marker='\uE000SAFAPI';
    while(source.includes(marker))marker+='X';
    const escaped=(at)=>{let n=0;while(at>0&&source[--at]==='\\')n++;return n%2===1;};
    while(i<source.length){
      const run=source.slice(i).match(/^(?:`+|~{3,})/);
      if(run&&!escaped(i)){
        const end=source.indexOf(run[0],i+run[0].length),stop=end<0?source.length:end+run[0].length;
        result+=source.slice(i,stop);i=stop;continue;
      }
      let open='',close='',display=false;
      if(!escaped(i)){
        if(source.startsWith('\\[',i)){open='\\[';close='\\]';display=true;}
        else if(source.startsWith('\\(',i)){open='\\(';close='\\)';}
        else if(source.startsWith('$$',i)){open=close='$$';display=true;}
        else if(source[i]==='$'&&source[i+1]&&!/[\s$]/.test(source[i+1]))open=close='$';
      }
      if(open&&spans.length<150){
        let end=i+open.length;
        while(end<source.length&&end-i<=12000){
          if(!display&&source[end]==='\n')break;
          if(source.startsWith(close,end)&&!escaped(end))break;
          end++;
        }
        const tex=source.slice(i+open.length,end);
        const currency=close==='$'&&(tex.includes('`')||/^\d+(?:[.,]\d+)?$/.test(tex)||/\s/.test(tex.at(-1)||'')||/\d/.test(source[end+1]||''));
        if(tex&&end-i<=12000&&source.startsWith(close,end)&&!escaped(end)&&!currency){
          const raw=source.slice(i,end+close.length),id=marker+spans.length+'\uE001';
          spans.push({tex,raw,display,id});result+=id;i=end+close.length;continue;
        }
      }
      if(source[i]==='\\'&&i+1<source.length){result+=source.slice(i,i+2);i+=2;}
      else result+=source[i++];
    }
    return {source:result,spans};
  }
  function cjkText(source){
    let out='',i=0;
    while(i<source.length){
      if(source[i]==='\\'){
        const text=source.slice(i).match(/^\\(?:text(?:normal|rm|sf|tt|bf|it|up|md)?|mbox)\s*\{/);
        if(text){let end=i+text[0].length,depth=1;while(end<source.length&&depth){if(source[end]==='\\'){end+=2;continue;}if(source[end]==='{')depth++;if(source[end]==='}')depth--;end++;}out+=source.slice(i,end);i=end;continue;}
        const verb=source.slice(i).match(/^\\verb\*?([^a-zA-Z\s])/);
        if(verb){const end=source.indexOf(verb[1],i+verb[0].length);if(end>=0){out+=source.slice(i,end+1);i=end+1;continue;}}
        const command=source.slice(i).match(/^\\[A-Za-z]+/);const end=i+(command?command[0].length:2);out+=source.slice(i,end);i=end;continue;
      }
      if(source[i]==='%'){const end=source.indexOf('\n',i);if(end<0){out+=source.slice(i);break;}out+=source.slice(i,end+1);i=end+1;continue;}
      if(/[\p{Script=Han}]/u.test(source[i])){let end=i+1;while(end<source.length&&/[\p{Script=Han}]/u.test(source[end]))end++;out+='\\text{'+source.slice(i,end)+'}';i=end;}
      else out+=source[i++];
    }
    return out;
  }
  function restore(element,spans,katex){
    const doc=element.ownerDocument,walker=doc.createTreeWalker(element,4),texts=[];
    while(walker.nextNode())texts.push(walker.currentNode);
    const map=new Map(spans.map(s=>[s.id,s]));
    for(const text of texts){
      if(text.parentElement?.closest('code,pre'))continue;
      const matches=[...text.data.matchAll(/\uE000SAFAPIX*\d+\uE001/g)].filter(m=>map.has(m[0]));
      if(!matches.length)continue;
      const fragment=doc.createDocumentFragment();let end=0;
      for(const match of matches){
        fragment.append(doc.createTextNode(text.data.slice(end,match.index)));
        const span=map.get(match[0]),el=doc.createElement('span');el.className=span.display?'math display-math':'math';
        el.setAttribute('data-latex',span.tex);el.setAttribute('role','math');el.setAttribute('aria-label',span.tex);
        try{
          const html=katex.renderToString(cjkText(span.tex),{displayMode:span.display,throwOnError:true,strict:'error',trust:false,output:'html',maxExpand:100,maxSize:25});
          const parsed=new doc.defaultView.DOMParser().parseFromString(html,'text/html');
          for(const node of parsed.body.querySelectorAll('*')){
            if(['SCRIPT','STYLE','A','IMG','IFRAME','OBJECT','EMBED','LINK','META','FOREIGNOBJECT'].includes(node.tagName.toUpperCase()))throw Error('Unsafe formula output');
            for(const attr of node.attributes)if(/^on|^(src|href|xlink:href)$/i.test(attr.name)||/url\s*\(/i.test(attr.value))throw Error('Unsafe formula attribute');
          }
          el.append(...[...parsed.body.childNodes].map(n=>doc.importNode(n,true)));
        }catch{el.classList.add('math-error');el.textContent=span.raw;el.title='已保留原始公式';}
        fragment.append(el);end=match.index+match[0].length;
      }
      fragment.append(doc.createTextNode(text.data.slice(end)));text.replaceWith(fragment);
    }
  }
  root.SafaPiMath={protect,cjkText,restore};
})(globalThis);
