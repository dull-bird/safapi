// Runs only through SafariPi's typed host operations, never model-supplied JS.
(function safariPiPage(request) {
  if (request.operation === 'favicon_metadata') {
    // Head metadata only: no body, selection, field values, media observers or fetch.
    const icons = [];
    const links = document.head?.getElementsByTagName('link');
    for (let i = 0; i < Math.min(links?.length || 0, 64); i++) {
      const link = links[i];
      if (icons.length >= 16) break;
      if (!String(link.rel).toLowerCase().split(/\s+/).some(r => r === 'icon' || r === 'apple-touch-icon')) continue;
      try {
        const url = new URL(link.getAttribute('href'), document.baseURI);
        if (url.href.length <= 2048 && url.protocol === 'https:' && url.origin === location.origin && !url.username && !url.password) icons.push(url.href);
      } catch {}
    }
    return JSON.stringify({url:location.href, icons});
  }
  const key = '__safariPiPageV1';
  let state = window[key];
  if (!state || state.document !== document || state.schemaVersion !== 4) {
    state?.captions?.controller?.abort(); state?.reading?.observer?.disconnect(); state?.timeline?.dispose(); state?.highlights?.dispose(); state?.danmaku?.dispose(); state?.selectionAssist?.dispose();
    state = {schemaVersion:4, document, documentId: crypto.randomUUID(), nodes: new Map(), ids: new WeakMap(), sequence: 0};
    Object.defineProperty(window, key, {value: state, configurable: true});
  }
  // Metadata-only host probe: no body, geometry, captions, network or model work.
  const playbackVideo = () => {
    const host=location.hostname.toLowerCase(),path=location.pathname;
    if(host==='bilibili.com'||host.endsWith('.bilibili.com')) {
      if(!/^\/video\/BV[A-Za-z0-9]{10}\/?$/.test(path))return null;
      return document.querySelector('.bpx-player-video-wrap video,.bilibili-player-video video');
    }
    if(host==='youtube.com'||host.endsWith('.youtube.com')) {
      if(!(path==='/watch'&&/^[A-Za-z0-9_-]{11}$/.test(new URL(location.href).searchParams.get('v')||''))&&!/^\/shorts\/[A-Za-z0-9_-]{11}\/?$/.test(path))return null;
      return document.querySelector(path.startsWith('/shorts/')?'ytd-reel-video-renderer[is-active] video':'#movie_player video');
    }
    if(host==='youtu.be'||host.endsWith('.youtu.be')||path==='/'||/(?:^|\/)(?:feed|feeds|home|following|follow|recommend|recommendations|preview|search|results)(?:\/|$)/i.test(path))return null;
    return request.allowGeneric===true ? document.querySelector('video') : null;
  };
  const playerID = video => {
    if(!video)return '';
    if(!state.ids.has(video)){const value='e'+(++state.sequence);state.ids.set(video,value);state.nodes.set(value,video);}
    return state.ids.get(video);
  };
  const assertPlaybackIdentity = () => {
    const expected=request.expectedPlayback;
    if(!expected)return;
    const video=playbackVideo(),source=video?(video.currentSrc||video.src||''):'';
    if(location.href!==expected.url||state.documentId!==expected.documentId||!video||source!==expected.source||(expected.playerID&&playerID(video)!==expected.playerID))throw new Error('视频来源已变化，未读取新页面内容');
  };
  // Fail BEFORE body traversal, caption requests or timeline creation, not only after returning data.
  if(['prepare_reading','reading_status','caption_start','caption_status','timeline_start','timeline_poll','timeline_plan','timeline_set','video_learning_metadata','danmaku_send'].includes(request.operation))assertPlaybackIdentity();
  if(request.operation==='playback_status') {
    const video=playbackVideo(),source=video?(video.currentSrc||video.src||''):'';
    state.playback={video,source,url:location.href};
    return JSON.stringify({url:location.href,documentId:state.documentId,source,playerID:playerID(video),
      playing:!!(video&&source&&!video.paused&&!video.ended&&!video.seeking&&video.readyState>=2&&video.played?.length>0)});
  }
  for (const [key, node] of state.nodes) if (!node.isConnected) state.nodes.delete(key);
  if (state.nodes.size > 5000) state.nodes.clear();
  const text = el => String(el.innerText || el.textContent || '').trim();
  const visible = el => !!(el.getClientRects().length && getComputedStyle(el).visibility !== 'hidden' && getComputedStyle(el).display !== 'none');
  const id = el => {
    if (!state.ids.has(el)) { const v = 'e' + (++state.sequence); state.ids.set(el, v); state.nodes.set(v, el); }
    const existing = state.ids.get(el); state.nodes.set(existing, el);
    return existing;
  };
  const videoLearningMetadata = () => {
    const host=location.hostname.toLowerCase(),bili=host==='bilibili.com'||host.endsWith('.bilibili.com');
    const youtube=host==='youtube.com'||host.endsWith('.youtube.com');
    const authorIdentity = raw => {
      try{
        const u=new URL(raw,location.href);if(u.protocol!=='https:'||u.username||u.password||u.port)return null;
        if(bili&&u.hostname==='space.bilibili.com'&&/^\/[0-9]{1,32}\/?$/.test(u.pathname))return {id:u.pathname.replaceAll('/',''),url:u.origin+u.pathname};
        if(youtube&&['youtube.com','www.youtube.com'].includes(u.hostname)&&/^\/(?:channel\/[A-Za-z0-9_-]{8,64}|@[A-Za-z0-9._-]{1,80})\/?$/.test(u.pathname))return {id:u.pathname.replace(/\/$/,''),url:u.origin+u.pathname};
      }catch{}
      return null;
    };
    const desc=document.querySelector(bili?'.video-desc-container .desc-info-text,.video-desc .desc-info-text,#v_desc .info,.basic-desc-info':'#description-inline-expander,#description.ytd-watch-metadata');
    const title=document.querySelector(bili?'h1.video-title':'h1.ytd-watch-metadata');
    const owner=document.querySelector(bili?'.up-info-container .up-name[href],.up-info--right .up-name[href],#v_upinfo .up-name[href]':'ytd-video-owner-renderer #channel-name a[href]');
    const identity=owner?authorIdentity(owner.getAttribute('href')):null;
    const author=identity?{...identity,name:text(owner).slice(0,160)}:{id:'',name:'',url:''};
    const creatorNotes=[];
    if(identity){
      const comments=document.querySelectorAll(bili?'.reply-list .reply-item,.comment-list .reply-item':'ytd-comment-thread-renderer');
      for(let i=0;i<Math.min(comments.length,32)&&creatorNotes.length<2;i++){
        const item=comments[i],user=item.querySelector(bili?'.user-info a.user-name[href],.user a.name[href]':'#author-text[href]');
        const who=user?authorIdentity(user.getAttribute('href')):null;
        const body=item.querySelector(bili?'.reply-content': '#content-text');
        if(who?.id!==identity.id||!body||body.closest('form,[contenteditable="true"],[role="textbox"]'))continue;
        const note=text(body).slice(0,1000);if(note)creatorNotes.push({text:note,authorID:identity.id,authorVerified:true,sourceURL:location.href});
      }
    }
    const links=[];
    for(const a of Array.from(desc?.querySelectorAll('a[href]')||[]).slice(0,32)){
      try{const u=new URL(a.getAttribute('href'),location.href);if(u.protocol==='https:'&&!u.username&&!u.password&&u.href.length<=4000)links.push(u.href);}catch{}
    }
    return {title:(title?text(title):document.title).slice(0,240),description:(desc?text(desc):document.querySelector('meta[name="description"]')?.content||'').slice(0,2000),
      author,creatorNotes,links,creatorNotesStatus:creatorNotes.length?'available':'not_visible_or_unverified'};
  };
  if(request.operation==='video_learning_metadata')return JSON.stringify({url:location.href,documentId:state.documentId,metadata:videoLearningMetadata()});
  const sensitive = el => /password|hidden|file|submit|button|reset|checkbox|radio/i.test(el.type || '') ||
    /password|passwd|token|secret|credit|card.?number|cvc|cvv|one.?time|otp|verification|验证码|密码|银行卡/i.test([el.name, el.id, el.autocomplete, el.getAttribute('aria-label')].join(' '));
  const fieldValue = el => el.isContentEditable ? text(el) : String(el.value || '');
  const isField = el => el.matches('input,textarea,select,[contenteditable="true"],[role="textbox"]');
  const danmakuStyles = {
    insight: {tag: 'π', bg: '#d97706', border: 'rgba(251,191,36,0.55)'},
    explain: {tag: 'π 解', bg: '#2563eb', border: 'rgba(96,165,250,0.55)'},
    vocab: {tag: 'π 词', bg: '#059669', border: 'rgba(52,211,153,0.55)'},
    question: {tag: 'π 思', bg: '#7c3aed', border: 'rgba(192,132,252,0.55)'},
    react: {tag: 'π', bg: '#ea580c', border: 'rgba(251,146,60,0.55)'},
  };
  const ensureDanmaku = video => {
    const signature = location.href + '\n' + (video?.currentSrc || video?.src || '');
    if (state.danmaku && state.danmaku.video === video && state.danmaku.signature === signature && state.danmaku.host.isConnected) {
      return state.danmaku;
    }
    state.danmaku?.dispose(); state.danmaku = null;
    const host = document.createElement('div');
    host.setAttribute('data-safapi-overlay', 'danmaku');
    const shadow = typeof host.attachShadow === 'function' ? host.attachShadow({mode: 'open'}) : host;
    const styleEl = document.createElement('style');
    styleEl.textContent = `
      :host{all:initial;pointer-events:none!important;}
      .stage{position:relative;width:100%;height:100%;overflow:hidden;pointer-events:none;font-family:-apple-system,BlinkMacSystemFont,"PingFang SC","Helvetica Neue",sans-serif;}
      .stage.paused .item:not(.force-play){animation-play-state:paused!important;}
      .item{position:absolute;pointer-events:none;display:inline-flex;align-items:center;gap:6px;padding:4px 12px 4px 7px;border-radius:999px;background:rgba(15,23,42,0.72);backdrop-filter:blur(6px);-webkit-backdrop-filter:blur(6px);color:#f8fafc;border:1px solid rgba(255,255,255,0.24);font-size:15px;font-weight:600;line-height:1.35;white-space:nowrap;text-shadow:0 1px 2px rgba(0,0,0,0.75);box-shadow:0 4px 14px rgba(0,0,0,0.26);will-change:transform,opacity;}
      .item.scroll{left:100%;animation:safapi-danmaku-glide var(--safapi-dur,10s) linear forwards;}
      .item.top{left:50%;transform:translate3d(-50%,0,0);animation:safapi-danmaku-top 5.5s ease-in-out forwards;}
      .pi{display:inline-flex;align-items:center;justify-content:center;min-width:18px;height:18px;padding:0 5px;border-radius:999px;font-size:11px;font-weight:700;color:#fff;flex:none;}
      @keyframes safapi-danmaku-glide{from{transform:translate3d(0,0,0);}to{transform:translate3d(var(--safapi-travel,-1400px),0,0);}}
      @keyframes safapi-danmaku-top{0%{opacity:0;transform:translate3d(-50%,-6px,0);}10%{opacity:1;transform:translate3d(-50%,0,0);}88%{opacity:1;transform:translate3d(-50%,0,0);}100%{opacity:0;transform:translate3d(-50%,-4px,0);}}
      @media (prefers-reduced-motion:reduce){.item.scroll{left:50%;animation:safapi-danmaku-top 5.5s ease-in-out forwards;}}
    `;
    const stage = document.createElement('div');
    stage.className = 'stage' + (video.paused ? ' paused' : '');
    shadow.append(styleEl, stage);

    let mode = 'container';
    let rafId = 0;
    const findContainer = () => {
      const fs = document.fullscreenElement || document.webkitFullscreenElement;
      if (fs && fs.contains(video)) return fs;
      return video.closest?.('.bpx-player-video-area') || video.closest?.('.bpx-player-video-wrap,#movie_player,.html5-video-player,.vp-video-wrapper,.video-js') || null;
    };
    const syncRect = () => {
      rafId = 0;
      if (mode !== 'fixed' || !video.isConnected) return;
      const r = typeof video.getBoundingClientRect === 'function' ? video.getBoundingClientRect() : {top: 0, left: 0, width: 640, height: 360};
      host.style.cssText = `all:initial;position:fixed;left:${r.left}px;top:${r.top}px;width:${Math.max(0, r.width)}px;height:${Math.max(0, r.height)}px;pointer-events:none;overflow:hidden;z-index:2147483645;`;
    };
    const scheduleRect = () => {
      if (mode !== 'fixed' || rafId) return;
      rafId = typeof requestAnimationFrame === 'function' ? requestAnimationFrame(syncRect) : setTimeout(syncRect, 16);
    };
    const mount = () => {
      const container = findContainer();
      if (container) {
        mode = 'container';
        host.style.cssText = 'all:initial;position:absolute;top:0;left:0;right:0;bottom:0;width:100%;height:100%;pointer-events:none;overflow:hidden;z-index:2147483645;';
        if (host.parentElement !== container) container.appendChild(host);
      } else {
        mode = 'fixed';
        if (host.parentElement !== (document.documentElement || document.body)) (document.documentElement || document.body).appendChild(host);
        syncRect();
      }
    };
    const syncPause = () => { stage.classList.toggle('paused', !!video.paused); };
    const timers = new Set();
    const laneTops = [6, 15, 24, 33, 42];
    const laneBusyUntil = [0, 0, 0, 0, 0];
    const recent = [];
    const emit = ({text: rawText, style: rawStyle = 'insight', mode: rawMode = 'scroll', videoTime = null, explicit = false}) => {
      const clean = String(rawText || '').replace(/\s+/g, ' ').trim().slice(0, 60);
      if (!clean) return false;
      if (!host.isConnected) mount();
      const palette = danmakuStyles[rawStyle] || danmakuStyles.insight;
      const effectiveMode = (rawMode === 'top' || (explicit && video.paused)) ? 'top' : 'scroll';
      const now = Date.now();
      let lane = 0;
      for (let i = 0; i < laneTops.length; i++) {
        if (laneBusyUntil[i] <= now) { lane = i; break; }
        if (laneBusyUntil[i] < laneBusyUntil[lane]) lane = i;
      }
      laneBusyUntil[lane] = now + (effectiveMode === 'top' ? 5200 : 3200);
      while (stage.children.length >= 16 && stage.firstElementChild) stage.firstElementChild.remove();
      const item = document.createElement('div');
      item.className = 'item ' + effectiveMode + (explicit && video.paused ? ' force-play' : '');
      item.style.top = (effectiveMode === 'top' ? (8 + lane * 8) : laneTops[lane]) + '%';
      item.style.borderColor = palette.border;
      const stageWidth = (typeof host.getBoundingClientRect === 'function' ? host.getBoundingClientRect().width : 0) || 720;
      const travel = Math.round(Math.max(480, stageWidth) + clean.length * 16 + 120);
      const durSec = effectiveMode === 'top' ? 5.5 : Math.min(13, Math.max(8, travel / 115));
      item.style.setProperty('--safapi-travel', `-${travel}px`);
      item.style.setProperty('--safapi-dur', `${durSec.toFixed(2)}s`);
      const badge = document.createElement('span');
      badge.className = 'pi';
      badge.style.background = palette.bg;
      badge.textContent = palette.tag;
      const body = document.createElement('span');
      body.textContent = clean;
      item.append(badge, body);
      stage.appendChild(item);
      const cleanup = () => { item.remove(); };
      item.addEventListener('animationend', cleanup, {once: true});
      const tid = setTimeout(() => { timers.delete(tid); cleanup(); }, Math.round(durSec * 1000) + 500);
      timers.add(tid);
      recent.push({text: clean, style: danmakuStyles[rawStyle] ? rawStyle : 'insight', mode: effectiveMode, firedAt: now, videoTime});
      if (recent.length > 20) recent.shift();
      return true;
    };
    const scheduleEmit = (payload, delayMs = 0) => {
      const delay = Math.min(8000, Math.max(0, Number(delayMs) || 0));
      if (delay <= 0) return emit(payload);
      const tid = setTimeout(() => {
        timers.delete(tid);
        if (state.danmaku === engine && location.href === boundURL && video.isConnected) emit(payload);
      }, delay);
      timers.add(tid);
      return true;
    };
    const boundURL = location.href;
    mount();
    video.addEventListener('pause', syncPause);
    video.addEventListener('play', syncPause);
    document.addEventListener('fullscreenchange', mount);
    document.addEventListener('webkitfullscreenchange', mount);
    window.addEventListener('scroll', scheduleRect, {capture: true, passive: true});
    window.addEventListener('resize', scheduleRect, {passive: true});
    const dispose = () => {
      if (rafId) {
        if (typeof cancelAnimationFrame === 'function') cancelAnimationFrame(rafId);
        else clearTimeout(rafId);
        rafId = 0;
      }
      for (const tid of timers) clearTimeout(tid);
      timers.clear();
      video.removeEventListener('pause', syncPause);
      video.removeEventListener('play', syncPause);
      document.removeEventListener('fullscreenchange', mount);
      document.removeEventListener('webkitfullscreenchange', mount);
      window.removeEventListener('scroll', scheduleRect, {capture: true});
      window.removeEventListener('resize', scheduleRect);
      host.remove();
    };
    const engine = {video, signature, host, stage, recent, emit, scheduleEmit, dispose};
    state.danmaku = engine;
    return engine;
  };
  if (request.operation === 'danmaku_clear') {
    state.danmaku?.dispose(); state.danmaku = null;
    return JSON.stringify({cleared: true, localOnly: true, url: location.href, documentId: state.documentId});
  }
  if (request.operation === 'danmaku_send') {
    if (request.url !== location.href || request.documentId !== state.documentId) throw new Error('页面已变化，请重新读取后发送弹幕');
    const video = state.playback?.url === location.href ? state.playback.video : document.querySelector('video');
    if (!video || !video.isConnected) throw new Error('当前页面没有可用的视频播放器');
    if (!Array.isArray(request.items) || !request.items.length || request.items.length > 6) throw new Error('弹幕数量需在 1 到 6 条之间');
    const engine = ensureDanmaku(video);
    const currentTime = Number(video.currentTime) || 0;
    let sent = 0;
    for (let i = 0; i < request.items.length; i++) {
      const row = request.items[i];
      if (!row || typeof row !== 'object') throw new Error('弹幕格式无效');
      const clean = String(row.text || '').replace(/\s+/g, ' ').trim();
      if (!clean || clean.length > 60) throw new Error('单条弹幕需在 1 到 60 字之间');
      const style = typeof row.style === 'string' && danmakuStyles[row.style] ? row.style : 'insight';
      const mode = row.mode === 'top' ? 'top' : 'scroll';
      const delayMs = Number.isFinite(row.delayMs) ? row.delayMs : i * 1100;
      engine.scheduleEmit({text: clean, style, mode, videoTime: currentTime, explicit: true}, delayMs);
      sent++;
    }
    return JSON.stringify({sent, localOnly: true, currentTime, paused: !!video.paused, url: location.href, documentId: state.documentId});
  }
  if (['timeline_start','timeline_poll','timeline_plan','timeline_set','timeline_suspend','timeline_cancel'].includes(request.operation)) {
    const video=state.playback?.url===location.href?state.playback.video:document.querySelector('video');
    const signature=()=>location.href+'\n'+(video?.currentSrc||video?.src||'');
    const current=state.timeline;
    if(request.operation==='timeline_suspend'){
      if((request.documentId&&request.documentId!==state.documentId)||(request.planId&&request.planId!==current?.planId))return JSON.stringify({suspended:false,status:'stale'});
      current?.dispose();if(current)current.expired=true;return JSON.stringify({suspended:true});
    }
    if(request.operation==='timeline_cancel'){current?.dispose();state.timeline=null;state.danmaku?.dispose();state.danmaku=null;return JSON.stringify({cancelled:true});}
    if(current&&(current.video!==video||current.signature!==signature())){current.dispose();state.timeline=null;state.danmaku?.dispose();state.danmaku=null;return JSON.stringify({url:location.href,status:'stale'});}
    if(!video)return JSON.stringify({url:location.href,status:'unavailable'});
    if(!state.timeline){
      const t={video,signature:signature(),planId:crypto.randomUUID(),entries:[],built:false,lease:Date.now()+15000,expired:false,danmakuEnabled:request.danmakuEnabled===true,shown:new Set(),revealed:new Map(),pending:null,lastTime:Number(video.currentTime)||0,lastShownAt:-Infinity,seeking:false};
      const build=()=>{
        const c=state.captions;
        if(t.built||!c||c.key!==location.href||c.status==='loading')return;
        t.built=true;
        const candidates=[];
        for(const chapter of c.chapters||[]){
          if(Number.isFinite(chapter.start)&&chapter.start>=0&&chapter.text)candidates.push({id:'chapter_'+chapter.start,start:chapter.start,end:chapter.start+10,revealAt:chapter.start,evidence:String(chapter.text).slice(0,200),message:'接下来是“'+String(chapter.text).slice(0,100)+'”。',source:'existing chapter'});
        }
        const patterns=[[/定义|称为|defined as|is called/i,'这里引入了一个概念：'],[/因为|原因|因此|because|therefore/i,'留意这个因果关系：'],[/总结|总之|in summary|to summarize/i,'这里收束了前面的内容：'],[/重点|核心|注意|important|key idea|remember/i,'这里值得记一下：']];
        (c.cues||[]).forEach((cue,i)=>{
          const match=patterns.find(([re])=>re.test(cue.text));
          if(match||cue.text.trim().length>=12)candidates.push({id:'cue_'+i,start:cue.start,end:cue.end,revealAt:cue.end,evidence:cue.text.slice(0,200),message:(match?match[1]:'这一段的字幕：')+cue.text.slice(0,160),source:'subtitle rule'});
        });
        candidates.sort((a,b)=>a.start-b.start);
        const span=candidates.length>1?candidates.at(-1).start-candidates[0].start:0;
        const minGap=span>0&&span<=360?40:90;
        const spaced=[];for(const point of candidates){if(!spaced.length||point.start-spaced.at(-1).start>=minGap)spaced.push(point);}
        t.entries=spaced.length<=24?spaced:Array.from({length:24},(_,i)=>spaced[Math.floor(i*(spaced.length-1)/23)]);
      };
      const seeking=()=>{t.seeking=true;};
      const seeked=()=>{t.seeking=false;t.lastTime=Number(video.currentTime)||0;t.pending=null;};
      const tick=()=>{
        if(Date.now()>t.lease){t.expired=true;t.dispose();return;}
        if(state.timeline!==t||location.href!==state.captions?.key||t.signature!==signature()){t.dispose();return;}
        build();const now=Number(video.currentTime),before=t.lastTime;t.lastTime=now;
        if(!Number.isFinite(now)||video.paused||video.seeking||t.seeking||now-before>8||now<before-2)return;
        const point=t.entries.find(p=>p.revealAt>before&&p.revealAt<=now&&!t.shown.has(p.id));
        if(!point||Date.now()-t.lastShownAt<30000)return;
        t.shown.add(point.id);t.lastShownAt=Date.now();
        const seen={...point,shownAt:Date.now(),reachedAt:now};t.revealed.set(point.id,seen);t.pending=seen;
        if(t.danmakuEnabled){
          const style=point.source==='existing chapter'?'explain':(/[A-Za-z]{3,}/.test(point.message)&&/词|表达|意思|地道|用法/.test(point.message)?'vocab':'insight');
          ensureDanmaku(video).emit({text:point.message.slice(0,56),style,mode:'scroll',videoTime:now,explicit:false});
        }
      };
      t.build=build;t.dispose=()=>{video.removeEventListener('timeupdate',tick);video.removeEventListener('seeking',seeking);video.removeEventListener('seeked',seeked);t.pending=null;};
      t.attach=()=>{t.lastTime=Number(video.currentTime)||0;t.expired=false;video.addEventListener('timeupdate',tick);video.addEventListener('seeking',seeking);video.addEventListener('seeked',seeked);};
      state.timeline=t;t.attach();build();
    }
    const t=state.timeline;t.lease=Date.now()+15000;if(typeof request.danmakuEnabled==='boolean'){t.danmakuEnabled=request.danmakuEnabled;if(!t.danmakuEnabled){state.danmaku?.dispose();state.danmaku=null;}}if(t.expired)t.attach();t.build();
    if(request.operation==='timeline_set'){
      if(request.planId!==t.planId||request.documentId!==state.documentId)throw new Error('时间轴已变化');
      if(!Array.isArray(request.entries)||request.entries.length>24)throw new Error('提示计划超限');
      const ids=new Set();for(const p of request.entries){
        const original=t.entries.find(e=>e.id===p.id);
        if(!original||ids.has(p.id)||typeof p.message!=='string'||!p.message.trim()||p.message.length>240)throw new Error('提示缺少字幕时间依据');ids.add(p.id);
      }
      for(const p of request.entries){const original=t.entries.find(e=>e.id===p.id);if(!t.shown.has(p.id)){original.message=p.message;original.source='model precomputed';}}
    }
    let tip=t.pending&&Date.now()-t.pending.shownAt<=20000?t.pending:null;
    if(request.operation==='timeline_poll')t.pending=null;
    return JSON.stringify({url:location.href,documentId:state.documentId,planId:t.planId,coverageTruncated:state.captions?.truncated||false,paused:video.paused,currentTime:Number(video.currentTime)||0,duration:Number.isFinite(video.duration)&&video.duration>0?video.duration:null,revealed:[...t.revealed.values()],status:t.built?(t.entries.length?'ready':'unavailable'):'loading',tip,updated:request.operation==='timeline_set'?request.entries.length:undefined,entries:['timeline_plan','timeline_set'].includes(request.operation)?t.entries:undefined});
  }
  // Existing-caption approach informed by IndieKKY/bilibili-subtitle (MIT).
  // See third-party-notices.txt. No audio, screenshots, Cookie export or CORS bypass.
  if (['caption_start','caption_status','caption_cancel'].includes(request.operation)) {
    const mediaKey = location.href;
    if (state.captions && state.captions.key !== mediaKey) { state.captions.controller?.abort(); state.captions = null; }
    if (request.operation === 'caption_cancel') { state.timeline?.dispose(); state.timeline=null; state.danmaku?.dispose(); state.danmaku=null; state.captions?.controller?.abort(); state.captions = null; return JSON.stringify({cancelled:true}); }
    const video = state.playback?.url===location.href?state.playback.video:document.querySelector('video');
    const now = Number(video?.currentTime || 0);
    const result = () => {
      const c = state.captions;
      let budget = 6000;
      const windowCues = (c?.cues || []).filter(c => c.end >= now - 20 && c.start <= now + 90).slice(0, 40).map(c => { const value = c.text.slice(0, Math.max(0,budget)); budget -= value.length; return {...c,text:value}; }).filter(c => c.text);
      return JSON.stringify({url:location.href,documentId:state.documentId,status:c?.status || 'idle',source:c?.source || '',error:c?.error || '',totalCues:c?.cues?.length || 0,currentTime:now,cues:windowCues,chapters:c?.chapters || [],truncated:c?.truncated || false});
    };
    if (request.operation === 'caption_status' || state.captions) return result();
    const c = {key:mediaKey,status:'loading',source:'existing captions',cues:[],chapters:[],controller:new AbortController()};
    state.captions = c;
    const plain = value => String(value || '').replace(/<[^>]{0,500}>/g,'').replace(/&amp;/g,'&').replace(/&lt;/g,'<').replace(/&gt;/g,'>').trim().slice(0,500);
    const normalize = rows => {
      let budget = 200000;c.truncated=rows.length>10000;
      return rows.slice(0,10000).filter(r => Number.isFinite(r.start) && Number.isFinite(r.end) && r.start>=0 && r.end>=r.start && r.end<=1000000)
        .sort((a,b)=>a.start-b.start).map(r=>{const raw=plain(r.text),value=raw.slice(0,Math.max(0,budget));if(value.length<raw.length)c.truncated=true;budget-=value.length;return {start:r.start,end:r.end,text:value};}).filter(r=>r.text);
    };
    const safeURL = (raw, kind) => {
      const u = new URL(raw, location.href); const h = u.hostname.toLowerCase();
      if (u.protocol!=='https:' || u.username || u.password) throw new Error('拒绝非 HTTPS 字幕地址');
      const same = u.origin===location.origin;
      const biliAPI = h==='api.bilibili.com' && /^\/x\/(?:web-interface\/view|player\/wbi\/v2)$/.test(u.pathname);
      const biliCDN = (h==='hdslb.com'||h.endsWith('.hdslb.com')) && /^\/bfs\/(?:ai_subtitle|subtitle)\//.test(u.pathname);
      const ytCaption = (h==='youtube.com'||h.endsWith('.youtube.com')) && u.pathname==='/api/timedtext';
      if (kind==='api' ? !biliAPI : !(same||biliCDN||ytCaption)) throw new Error('字幕主机或路径不在允许范围');
      return u.href;
    };
    const fetchText = async (raw,kind) => {
      assertPlaybackIdentity();
      const address = safeURL(raw,kind);
      const response = await fetch(address,{credentials:kind==='api'||new URL(address).origin===location.origin?'include':'omit',redirect:'error',signal:c.controller.signal});
      if (!response.ok) throw new Error('字幕服务返回 '+response.status);
      if (Number(response.headers?.get('content-length')||0)>1000000) throw new Error('字幕文件过大');
      if (!response.body?.getReader) { const value=await response.text(); if(value.length>1000000) throw new Error('字幕文件过大'); return value; }
      const reader=response.body.getReader(); const chunks=[];let size=0;
      for (;;) { const {done,value}=await reader.read();if(done)break;size+=value.byteLength;if(size>1000000){await reader.cancel();throw new Error('字幕文件过大');}chunks.push(value); }
      const bytes=new Uint8Array(size);let offset=0;for(const part of chunks){bytes.set(part,offset);offset+=part.byteLength;}return new TextDecoder().decode(bytes);
    };
    const timer = setTimeout(()=>c.controller.abort(),10000);
    c.task = (async()=>{
      const existing = [...(video?.textTracks || [])].flatMap(t=>[...(t.cues||[])].map(c=>({start:c.startTime,end:c.endTime,text:c.text})));
      if (existing.length) { c.source='HTML text tracks';return normalize(existing); }
      const host=location.hostname.toLowerCase();
      if (host==='bilibili.com'||host.endsWith('.bilibili.com')) {
        const bvid = location.pathname.match(/\/video\/(BV[A-Za-z0-9]{10})(?:\/|$)/)?.[1] || new URL(location.href).searchParams.get('bvid');
        if (!/^BV[A-Za-z0-9]{10}$/.test(bvid||'')) throw new Error('未识别视频 ID');
        const part=Number(new URL(location.href).searchParams.get('p')||1);
        if(!Number.isInteger(part)||part<1||part>1000)throw new Error('无效分 P');
        const meta=JSON.parse(await fetchText('https://api.bilibili.com/x/web-interface/view?bvid='+encodeURIComponent(bvid),'api'));
        if(meta.code!==0||!meta.data)throw new Error('视频元数据不可用');
        const aid=Number(meta.data.aid),cid=Number(meta.data.pages?.find(p=>p.page===part)?.cid ?? (part===1?meta.data.cid:NaN));
        if(!Number.isSafeInteger(aid)||aid<1||!Number.isSafeInteger(cid)||cid<1)throw new Error('分 P 不存在');
        const player=JSON.parse(await fetchText('https://api.bilibili.com/x/player/wbi/v2?aid='+aid+'&cid='+cid,'api'));
        if(player.code!==0||!player.data)throw new Error('字幕轨道不可用');
        c.chapters=(player.data.view_points||[]).filter(p=>p.type===2&&Number.isFinite(p.from)&&p.from>=0).slice(0,40).map(p=>({start:p.from,text:plain(p.content)}));
        const tracks=(player.data.subtitle?.subtitles||[]).filter(t=>typeof t.subtitle_url==='string'&&t.subtitle_url);
        const track=tracks.find(t=>/^(zh|ai-zh)/.test(t.lan))||tracks[0];
        if(!track)throw new Error('此视频无可访问字幕（可能需要站点登录）');
        const subtitles=JSON.parse(await fetchText(track.subtitle_url,'subtitle'));c.source='Bilibili existing subtitles';
        return normalize((subtitles.body||[]).map(r=>({start:r.from,end:r.to,text:r.content})));
      }
      if(host==='youtube.com'||host.endsWith('.youtube.com')) {
        const player=document.getElementById('movie_player');
        const response=player?.getPlayerResponse?.()||window.ytInitialPlayerResponse;
        const videoId=new URL(location.href).searchParams.get('v')||location.pathname.match(/^\/(?:shorts|embed)\/([\w-]+)/)?.[1];
        if(!videoId||response?.videoDetails?.videoId!==videoId)throw new Error('播放器与当前视频尚未一致');
        const tracks=response?.captions?.playerCaptionsTracklistRenderer?.captionTracks||[];
        const track=tracks.find(t=>/^zh/.test(t.languageCode))||tracks.find(t=>t.languageCode==='en')||tracks[0];
        if(!track?.baseUrl)throw new Error('此视频无可访问字幕');
        const address=new URL(safeURL(track.baseUrl,'subtitle'));address.searchParams.set('fmt','json3');
        const data=JSON.parse(await fetchText(address.href,'subtitle'));c.source='YouTube existing captions';
        return normalize((data.events||[]).filter(e=>e.segs).map(e=>({start:e.tStartMs/1000,end:(e.tStartMs+(e.dDurationMs||0))/1000,text:e.segs.map(s=>s.utf8||'').join('')})));
      }
      throw new Error('此站点暂无已加载字幕；未启用音频转录');
    })().then(cues=>{if(c.controller.signal.aborted)throw new Error('字幕读取已停止');c.cues=cues;c.status=cues.length?'ready':'unavailable';})
      .catch(()=>{c.status='unavailable';c.error='现成字幕不可用、请求被拒绝或已超时；不自动重试，不启用转录。';})
      .finally(()=>clearTimeout(timer));
    return result();
  }
  const selectionForbidden = 'form,input,textarea,select,[contenteditable="true"],[role="textbox"],[data-safapi-overlay]';
  const readSafeSelection = () => {
    const sel = window.getSelection?.();
    if (!sel || sel.isCollapsed || !sel.rangeCount) return null;
    const anchorEl = sel.anchorNode?.nodeType === Node.ELEMENT_NODE ? sel.anchorNode : sel.anchorNode?.parentElement;
    const focusEl = sel.focusNode?.nodeType === Node.ELEMENT_NODE ? sel.focusNode : sel.focusNode?.parentElement;
    if (!anchorEl || !focusEl || anchorEl.closest?.(selectionForbidden) || focusEl.closest?.(selectionForbidden)) return null;
    const raw = String(sel.toString() || '').replace(/\r\n/g, '\n').trim();
    if (raw.length < 2) return null;
    const range = sel.getRangeAt(0);
    const rawRects = typeof range.getClientRects === 'function' ? [...range.getClientRects()] : [];
    const rects = rawRects
      .filter(r => r && r.width > 0.5 && r.height > 0.5)
      .map(r => ({top: r.top, left: r.left, right: r.right, bottom: r.bottom, width: r.width, height: r.height}));
    const bbox = typeof range.getBoundingClientRect === 'function'
      ? range.getBoundingClientRect()
      : {top: 40, left: 40, width: 100, height: 20, right: 140, bottom: 60};
    if (!rects.length && bbox && (bbox.width > 0 || bbox.height > 0)) {
      rects.push({top: bbox.top, left: bbox.left, right: bbox.right, bottom: bbox.bottom, width: bbox.width, height: bbox.height});
    }
    if (!rects.length) return null;
    rects.sort((a, b) => a.top - b.top || a.left - b.left);
    const rect = bbox && (bbox.width > 0 || bbox.height > 0) ? bbox : rects[0];
    return {text: raw.slice(0, 8000), rect, rects, anchorEl};
  };
  const ensureSelectionAssist = () => {
    if (state.selectionAssist && state.selectionAssist.url === location.href && state.selectionAssist.host.isConnected) return state.selectionAssist;
    state.selectionAssist?.dispose(); state.selectionAssist = null;
    const boundURL = location.href;
    const host = document.createElement('div');
    host.setAttribute('data-safapi-overlay', 'selection');
    host.style.cssText = 'all:initial;position:absolute;top:0;left:0;width:0;height:0;pointer-events:none;z-index:2147483647;';
    const shadow = typeof host.attachShadow === 'function' ? host.attachShadow({mode: 'open'}) : host;
    const styleEl = document.createElement('style');
    styleEl.textContent = `
      .btn{position:absolute;left:0;top:0;pointer-events:auto;display:none;align-items:center;gap:5px;padding:5px 10px;border-radius:999px;border:1px solid rgba(15,23,42,0.16);background:rgba(255,255,255,0.98);color:#111827;font:600 12px/1.3 -apple-system,BlinkMacSystemFont,"PingFang SC","Helvetica Neue",sans-serif;cursor:pointer;box-shadow:0 4px 14px rgba(15,23,42,0.16);user-select:none;white-space:nowrap;will-change:transform,opacity;}
      .btn.show{display:inline-flex;}
      .btn.done{background:rgba(209,250,229,0.98);border-color:rgba(5,150,105,0.45);color:#065f46;}
      @media (prefers-color-scheme: dark){
        .btn{background:rgba(30,41,59,0.98);color:#f8fafc;border-color:rgba(148,163,184,0.28);box-shadow:0 6px 18px rgba(0,0,0,0.42);}
        .btn.done{background:rgba(6,78,59,0.98);border-color:rgba(52,211,153,0.45);color:#d1fae5;}
      }
      .pi{display:inline-flex;align-items:center;justify-content:center;width:16px;height:16px;border-radius:50%;background:#c2410c;color:#fff;font-size:10px;font-weight:700;}
    `;
    const btn = document.createElement('button');
    btn.type = 'button';
    btn.className = 'btn';
    const pi = document.createElement('span');
    pi.className = 'pi';
    pi.textContent = 'π';
    const label = document.createElement('span');
    label.textContent = '加入 SafaPi';
    btn.append(pi, label);
    shadow.append(styleEl, btn);
    (document.documentElement || document.body).appendChild(host);

    let currentText = '';
    let currentAnchorEl = null;
    let isPointerDown = false;
    let showTimer = 0;
    let showIsRaf = false;
    let doneTimer = 0;
    const cancelScheduled = () => {
      if (!showTimer) return;
      if (showIsRaf && typeof cancelAnimationFrame === 'function') cancelAnimationFrame(showTimer);
      else clearTimeout(showTimer);
      showTimer = 0;
      showIsRaf = false;
    };
    const hide = () => {
      if (doneTimer) { clearTimeout(doneTimer); doneTimer = 0; }
      btn.className = 'btn';
      label.textContent = '加入 SafaPi';
      currentText = '';
      currentAnchorEl = null;
    };
    const overlapsRects = (x, y, w, h, rects) => rects.some(r =>
      x < r.right - 1 && x + w > r.left + 1 && y < r.bottom - 1 && y + h > r.top + 1
    );
    const update = () => {
      showTimer = 0;
      showIsRaf = false;
      if (location.href !== boundURL) { state.selectionAssist?.dispose(); state.selectionAssist = null; return; }
      if (doneTimer) { clearTimeout(doneTimer); doneTimer = 0; }
      const found = readSafeSelection();
      if (!found || (found.rect.width === 0 && found.rect.height === 0)) { hide(); return; }
      currentText = found.text;
      currentAnchorEl = found.anchorEl;
      btn.className = 'btn show';
      label.textContent = '加入 SafaPi';
      const vw = window.innerWidth || document.documentElement?.clientWidth || 1280;
      const vh = window.innerHeight || document.documentElement?.clientHeight || 800;
      const btnW = btn.offsetWidth || 108;
      const btnH = btn.offsetHeight || 28;
      const gap = 10;
      const firstRect = found.rects[0];
      const lastRect = found.rects[found.rects.length - 1];
      const aboveLeft = Math.max(10, Math.min(vw - btnW - 10, firstRect.left + firstRect.width / 2 - btnW / 2));
      const aboveTop = firstRect.top - btnH - gap;
      const belowLeft = Math.max(10, Math.min(vw - btnW - 10, lastRect.left + lastRect.width / 2 - btnW / 2));
      const belowTop = lastRect.bottom + gap;
      const aboveFits = aboveTop >= 8 && !overlapsRects(aboveLeft, aboveTop, btnW, btnH, found.rects);
      const belowFits = belowTop + btnH <= vh - 8 && !overlapsRects(belowLeft, belowTop, btnW, btnH, found.rects);
      let leftClient = aboveLeft;
      let topClient = aboveTop;
      if (aboveFits) {
        leftClient = aboveLeft;
        topClient = aboveTop;
      } else if (belowFits || !overlapsRects(belowLeft, belowTop, btnW, btnH, found.rects)) {
        leftClient = belowLeft;
        topClient = belowTop;
      } else {
        leftClient = belowLeft;
        topClient = Math.max(8, Math.min(vh - btnH - 8, belowTop));
      }
      const scrollX = window.scrollX ?? window.pageXOffset ?? 0;
      const scrollY = window.scrollY ?? window.pageYOffset ?? 0;
      btn.style.left = Math.round(leftClient + scrollX) + 'px';
      btn.style.top = Math.round(topClient + scrollY) + 'px';
    };
    const scheduleUpdate = (immediate = false) => {
      cancelScheduled();
      if (immediate && typeof requestAnimationFrame === 'function') {
        showIsRaf = true;
        showTimer = requestAnimationFrame(update);
      } else {
        showIsRaf = false;
        showTimer = setTimeout(() => {
          if (typeof requestAnimationFrame === 'function') {
            showIsRaf = true;
            showTimer = requestAnimationFrame(update);
          } else {
            update();
          }
        }, immediate ? 0 : 40);
      }
    };
    const onMouseDown = ev => {
      if (ev.target === host || host.contains?.(ev.target)) return;
      isPointerDown = true;
      cancelScheduled();
    };
    const onMouseUp = () => {
      if (!isPointerDown) return;
      isPointerDown = false;
      scheduleUpdate(true);
    };
    const onPointerCancel = () => { isPointerDown = false; };
    const onKeyUp = () => { if (!isPointerDown) scheduleUpdate(false); };
    const onSelectionChange = () => {
      const sel = window.getSelection?.();
      if (!sel || sel.isCollapsed || !sel.rangeCount) {
        cancelScheduled();
        if (!doneTimer) hide();
        return;
      }
      if (!isPointerDown) scheduleUpdate(false);
    };
    const onScroll = ev => {
      if (doneTimer || !btn.classList.contains('show')) return;
      const t = ev?.target;
      if (!t || t === document || t === document.documentElement || t === document.body || t === window) return;
      if (currentAnchorEl && typeof t.contains === 'function' && t.contains(currentAnchorEl)) hide();
    };
    const onResize = () => { if (btn.classList.contains('show')) scheduleUpdate(true); };
    btn.addEventListener('mousedown', ev => { ev.preventDefault(); ev.stopPropagation(); });
    btn.addEventListener('click', ev => {
      ev.preventDefault(); ev.stopPropagation();
      const captured = currentText || readSafeSelection()?.text || '';
      if (!captured) { hide(); return; }
      state.pendingSelection = {
        id: crypto.randomUUID(),
        text: captured.slice(0, 8000),
        title: document.title.slice(0, 240),
        url: location.href,
        documentId: state.documentId,
        createdAt: Date.now(),
      };
      btn.className = 'btn show done';
      label.textContent = '已加入 SafaPi';
      if (doneTimer) clearTimeout(doneTimer);
      doneTimer = setTimeout(() => { doneTimer = 0; hide(); }, 1300);
    });
    document.addEventListener('mousedown', onMouseDown, true);
    document.addEventListener('mouseup', onMouseUp, true);
    document.addEventListener('pointercancel', onPointerCancel, true);
    window.addEventListener('blur', onPointerCancel);
    document.addEventListener('keyup', onKeyUp, true);
    document.addEventListener('selectionchange', onSelectionChange, true);
    window.addEventListener('scroll', onScroll, {capture: true, passive: true});
    window.addEventListener('resize', onResize, {passive: true});
    const dispose = () => {
      cancelScheduled();
      if (doneTimer) { clearTimeout(doneTimer); doneTimer = 0; }
      document.removeEventListener('mousedown', onMouseDown, true);
      document.removeEventListener('mouseup', onMouseUp, true);
      document.removeEventListener('pointercancel', onPointerCancel, true);
      window.removeEventListener('blur', onPointerCancel);
      document.removeEventListener('keyup', onKeyUp, true);
      document.removeEventListener('selectionchange', onSelectionChange, true);
      window.removeEventListener('scroll', onScroll, {capture: true});
      window.removeEventListener('resize', onResize);
      host.remove();
    };
    const assist = {url: boundURL, host, btn, update, dispose};
    state.selectionAssist = assist;
    return assist;
  };
  if (request.operation === 'selection_clear') {
    state.selectionAssist?.dispose(); state.selectionAssist = null; state.pendingSelection = null;
    return JSON.stringify({cleared: true, url: location.href, documentId: state.documentId});
  }
  if (request.operation === 'selection_take') {
    const pending = state.pendingSelection;
    if (pending && pending.url === location.href && Date.now() - pending.createdAt <= 60000) {
      state.pendingSelection = null;
      return JSON.stringify({found: true, source: 'pill', ...pending});
    }
    if (pending && (pending.url !== location.href || Date.now() - pending.createdAt > 60000)) {
      state.pendingSelection = null;
    }
    if (request.includeLive === true) {
      const live = readSafeSelection();
      if (live) {
        return JSON.stringify({found: true, source: 'live', id: crypto.randomUUID(), text: live.text, title: document.title.slice(0, 240), url: location.href, documentId: state.documentId, createdAt: Date.now()});
      }
    }
    return JSON.stringify({found: false, url: location.href, documentId: state.documentId});
  }
  if (['prepare_reading','reading_status','reading_cancel'].includes(request.operation)) {
    if (request.operation==='reading_cancel') {
      state.reading?.observer?.disconnect(); state.reading=null; state.timeline?.dispose(); state.timeline=null; state.highlights?.dispose(); state.highlights=null; state.danmaku?.dispose(); state.danmaku=null; state.selectionAssist?.dispose(); state.selectionAssist=null; state.pendingSelection=null;
      return JSON.stringify({cancelled:true});
    }
    const root=document.querySelector('article,main,[role="main"]')||document.body;
    if(!root)return JSON.stringify({url:location.href,documentId:state.documentId,status:'waiting',waitingReason:'document_loading',readyState:document.readyState});
    const excluded='form,input,textarea,select,[contenteditable="true"],[role="textbox"],nav,aside,script,style,noscript,iframe,.giscus,.giscus-frame,[aria-hidden="true"],video,audio,.ytp-caption-window-container,.bpx-player-subtitle-panel,[data-safapi-overlay]';
    const observerIgnored=excluded+',relative-time,tool-tip,[role="tooltip"],.tooltipped,[aria-live],turbo-progress-bar,notification-indicator,react-partial[partial-name*="hovercard"]';
    const docKey=location.origin+location.pathname+location.search;
    if(!state.reading || state.reading.key!==docKey || state.reading.root!==root) {
      state.reading?.observer?.disconnect();
      const initialChangedAt=document.readyState==='complete'?Date.now()-2000:Date.now();
      const r={key:docKey,root,preparationId:crypto.randomUUID(),revision:0,changedAt:initialChangedAt,prepared:null,extractions:0};
      r.observer=new MutationObserver(records=>{
        if(records.slice(0,100).some(m=>{const el=m.target.nodeType===Node.ELEMENT_NODE?m.target:m.target.parentElement;return el&&!el.closest(observerIgnored);})){r.revision++;r.changedAt=Date.now();}
      });
      r.observer.observe(root,{subtree:true,childList:true,characterData:true,attributes:true,attributeFilter:['hidden','aria-hidden','aria-expanded']});
      state.reading=r;
    }
    const r=state.reading;
    const status=()=>({url:location.href,documentId:state.documentId,preparationId:r.preparationId,revision:r.revision,quietMs:Date.now()-r.changedAt,extractions:r.extractions});
    if(request.operation==='reading_status')return JSON.stringify(status());
    if(!r.prepared || r.prepared.revision!==r.revision || (request.refreshEmpty===true && !r.prepared.blocks.length)) {
      const started=performance.now(),walker=document.createTreeWalker(root,NodeFilter.SHOW_TEXT),groups=new Map(),visibility=new WeakMap();
      let node,count=0,characters=0,truncated=false;
      while((node=walker.nextNode())) {
        if(++count>12000 || characters>=100000 || groups.size>=1200 || performance.now()-started>80){truncated=true;break;}
        const parent=node.parentElement;if(!parent||parent.closest(excluded))continue;
        if(!visibility.has(parent))visibility.set(parent,visible(parent));if(!visibility.get(parent))continue;
        const rawValue=String(node.nodeValue||'');
        const hasLeadingSpace=/^\s/.test(rawValue),hasTrailingSpace=/\s$/.test(rawValue);
        const value=rawValue.replace(/\s+/g,' ').trim();
        const block=parent.closest('h1,h2,h3,h4,h5,h6,p,li,pre,blockquote,td,[role="heading"]')||parent;
        if(!value){if(/\s/.test(rawValue)&&groups.has(block))groups.get(block).trailingSpace=true;continue;}
        const entry=groups.get(block);
        const previous=entry?entry.text:'';
        const needSpace=!!entry&&(entry.trailingSpace||hasLeadingSpace||(parent!==entry.lastParent&&/[A-Za-z0-9]$/.test(previous)&&/^[A-Za-z0-9]/.test(value)));
        const space=needSpace?1:0;
        const bounded=value.slice(0,Math.max(0,Math.min(6000-previous.length-space,100000-characters-space)));
        if(bounded.length<value.length)truncated=true;
        if(bounded){
          characters+=bounded.length+space;
          groups.set(block,{text:(previous?previous+(space?' ':''):'')+bounded,trailingSpace:hasTrailingSpace,lastParent:parent});
        }
      }
      const blocks=[...groups].map(([el,entry])=>({elementId:id(el),kind:/^H[1-6]$/.test(el.tagName)?'heading':'paragraph',text:entry.text}));
      const outline=blocks.filter(b=>b.kind==='heading').slice(0,80).map(b=>b.text.slice(0,240));
      r.extractions++;
      r.prepared={...status(),title:document.title.slice(0,240),blocks,outline,characters,truncated,extractionMs:Math.round(performance.now()-started)};
    }
    const video=state.playback?.url===location.href?state.playback.video:document.querySelector('video');
    if (document.body) ensureSelectionAssist();
    return JSON.stringify({...r.prepared,...status(),readyState:document.readyState,video:video?{elementId:id(video),currentTime:video.currentTime,duration:Number.isFinite(video.duration)&&video.duration>0?video.duration:null,paused:video.paused}:null,videoLearningMetadata:video?videoLearningMetadata():undefined});
  }
  if (request.operation === 'highlights_clear') {
    state.highlights?.dispose(); state.highlights = null;
    return JSON.stringify({cleared: true, url: location.href, documentId: state.documentId});
  }
  if (request.operation === 'highlights_set') {
    if (request.url !== location.href || request.documentId !== state.documentId) throw new Error('页面已变化，请重新读取后高亮');
    if (!Array.isArray(request.items) || request.items.length > 8) throw new Error('高亮数量超限或格式无效');
    const normalizeSpace = v => String(v || '').replace(/\s+/g, ' ').trim();
    const kinds = {
      key: {label: '重点', bg: 'rgba(251,191,36,0.22)', chipBg: 'rgba(254,243,199,0.96)', border: 'rgba(217,119,6,0.65)', text: '#92400e', dot: '#d97706'},
      caution: {label: '注意', bg: 'rgba(248,113,113,0.20)', chipBg: 'rgba(254,226,226,0.96)', border: 'rgba(220,38,38,0.62)', text: '#991b1b', dot: '#dc2626'},
      concept: {label: '概念', bg: 'rgba(129,140,248,0.20)', chipBg: 'rgba(224,231,255,0.96)', border: 'rgba(79,70,229,0.62)', text: '#3730a3', dot: '#4f46e5'},
      takeaway: {label: '结论', bg: 'rgba(52,211,153,0.20)', chipBg: 'rgba(209,250,229,0.96)', border: 'rgba(5,150,105,0.62)', text: '#065f46', dot: '#059669'},
    };
    const forbidden = 'form,input,textarea,select,[contenteditable="true"],[role="textbox"],[data-safapi-overlay]';
    const canonChar = ch => {
      if (/[\s\u200B-\u200D\uFEFF\u00AD]/.test(ch)) return '';
      if (ch === '“' || ch === '”') return '"';
      if (ch === '‘' || ch === '’') return "'";
      if (ch === '–' || ch === '—') return '-';
      return ch.toLowerCase();
    };
    const findQuoteRange = (el, targetQuote) => {
      const needle = normalizeSpace(targetQuote);
      if (needle.length < 4) return null;
      const walker = document.createTreeWalker(el, NodeFilter.SHOW_TEXT);
      const visibility = new WeakMap();
      const chars = [];
      let node, prevSpace = true;
      while ((node = walker.nextNode())) {
        const parent = node.parentElement;
        if (!parent || parent.closest('script,style,noscript,' + forbidden)) continue;
        if (!visibility.has(parent)) visibility.set(parent, visible(parent));
        if (!visibility.get(parent)) continue;
        const raw = String(node.nodeValue || '');
        for (let i = 0; i < raw.length; i++) {
          const ch = raw[i];
          if (/\s/.test(ch)) {
            if (!prevSpace) { chars.push({ch: ' ', node, offset: i, end: i + 1}); prevSpace = true; }
          } else {
            chars.push({ch, node, offset: i, end: i + 1}); prevSpace = false;
          }
        }
      }
      while (chars.length && chars[chars.length - 1].ch === ' ') chars.pop();
      if (!chars.length) return null;
      const hay = chars.map(c => c.ch).join('');
      let start = null, end = null;
      let idx = hay.indexOf(needle);
      if (idx >= 0) {
        start = chars[idx];
        end = chars[idx + needle.length - 1];
      } else {
        idx = hay.toLowerCase().indexOf(needle.toLowerCase());
        if (idx >= 0) {
          start = chars[idx];
          end = chars[idx + needle.length - 1];
        } else {
          const canonNeedle = [...needle].map(canonChar).join('');
          if (canonNeedle.length >= 3) {
            const canonChars = [];
            for (const c of chars) {
              const cc = canonChar(c.ch);
              if (cc) canonChars.push({ch: cc, ref: c});
            }
            const canonHay = canonChars.map(x => x.ch).join('');
            const cidx = canonHay.indexOf(canonNeedle);
            if (cidx >= 0) {
              start = canonChars[cidx].ref;
              end = canonChars[cidx + canonNeedle.length - 1].ref;
            }
          }
        }
      }
      if (!start || !end) return null;
      try {
        const range = document.createRange();
        range.setStart(start.node, start.offset);
        range.setEnd(end.node, end.end);
        return range;
      } catch { return null; }
    };
    state.highlights?.dispose(); state.highlights = null;
    const applied = [], seen = new Set();
    let skipped = 0;
    for (let i = 0; i < request.items.length; i++) {
      const raw = request.items[i];
      if (!raw || typeof raw !== 'object') { skipped++; continue; }
      const elementId = typeof raw.elementId === 'string' ? raw.elementId.trim() : '';
      const quote = normalizeSpace(raw.quote);
      const note = normalizeSpace(raw.note);
      const kind = typeof raw.kind === 'string' && kinds[raw.kind] ? raw.kind : 'key';
      const el = state.nodes.get(elementId);
      if (!el || !el.isConnected || !visible(el) || el.closest(forbidden) || quote.length < 4 || quote.length > 240 || !note || note.length > 140) { skipped++; continue; }
      const range = findQuoteRange(el, quote);
      if (!range) { skipped++; continue; }
      const dedup = elementId + '\n' + quote;
      if (seen.has(dedup)) continue;
      seen.add(dedup);
      applied.push({id: 'hl_' + (applied.length + 1), elementId, el, range, quote, note, kind, palette: kinds[kind]});
    }
    if (!applied.length) {
      return JSON.stringify({applied: 0, skipped, ids: [], url: location.href, documentId: state.documentId});
    }
    const boundURL = location.href;
    const useCssHighlights = typeof CSS !== 'undefined' && !!CSS.highlights && typeof Highlight === 'function';
    let styleEl = null;
    const cssAppliedKinds = new Set();
    if (useCssHighlights) {
      const grouped = new Map();
      for (const item of applied) {
        if (!item.range) continue;
        if (!grouped.has(item.kind)) grouped.set(item.kind, []);
        grouped.get(item.kind).push(item.range);
      }
      if (grouped.size) {
        styleEl = document.createElement('style');
        styleEl.setAttribute('data-safapi-overlay', 'highlight-style');
        styleEl.textContent = Object.entries(kinds).map(([k, p]) => `::highlight(safapi-${k}){background-color:${p.bg};}`).join('\n');
        (document.head || document.documentElement).appendChild(styleEl);
        for (const [k, ranges] of grouped) {
          const name = 'safapi-' + k;
          try { CSS.highlights.set(name, new Highlight(...ranges)); cssAppliedKinds.add(k); } catch {}
        }
      }
    }
    const host = document.createElement('div');
    host.setAttribute('data-safapi-overlay', 'highlights');
    host.style.cssText = 'all:initial;position:absolute;top:0;left:0;width:0;height:0;pointer-events:none;z-index:2147483646;';
    const shadow = typeof host.attachShadow === 'function' ? host.attachShadow({mode: 'open'}) : host;
    const shadowStyle = document.createElement('style');
    shadowStyle.textContent = `
      :host{font-family:-apple-system,BlinkMacSystemFont,"PingFang SC","Helvetica Neue",sans-serif;color:#111827;}
      .layer{position:absolute;top:0;left:0;width:0;height:0;pointer-events:none;overflow:visible;}
      .rect{position:absolute;border-radius:3px;pointer-events:none;}
      .underline{position:absolute;height:2px;border-radius:2px;pointer-events:none;}
      .badge{position:absolute;pointer-events:auto;display:inline-flex;align-items:center;gap:3px;padding:1px 6px;border-radius:999px;font-size:10.5px;font-weight:600;line-height:1.35;border:1px solid;cursor:pointer;box-shadow:0 1px 4px rgba(15,23,42,0.10);user-select:none;white-space:nowrap;}
      .dot{width:5px;height:5px;border-radius:50%;flex:none;}
      .tip{position:absolute;pointer-events:auto;width:280px;max-width:calc(100vw - 20px);padding:9px 11px;border-radius:10px;background:rgba(255,255,255,0.98);color:#111827;border:1px solid rgba(15,23,42,0.14);box-shadow:0 8px 24px rgba(15,23,42,0.16);font-size:12.5px;line-height:1.5;}
      .tip-head{display:flex;align-items:center;justify-content:space-between;gap:8px;margin-bottom:4px;font-size:11px;font-weight:600;}
      .tip-close{border:none;background:transparent;color:#6b7280;cursor:pointer;font-size:13px;line-height:1;padding:0 2px;}
      .dock{position:fixed;right:16px;bottom:18px;pointer-events:auto;display:flex;flex-direction:column;align-items:flex-end;gap:8px;}
      .pill{display:inline-flex;align-items:center;gap:6px;padding:6px 12px;border-radius:999px;border:1px solid rgba(15,23,42,0.14);background:rgba(255,255,255,0.97);color:#111827;font-size:12px;font-weight:600;cursor:pointer;box-shadow:0 4px 16px rgba(15,23,42,0.14);}
      .pi{display:inline-flex;align-items:center;justify-content:center;width:18px;height:18px;border-radius:50%;background:#c2410c;color:#fff;font-size:11px;font-weight:700;}
      .panel{width:300px;max-height:52vh;overflow:auto;border-radius:12px;border:1px solid rgba(15,23,42,0.12);background:rgba(255,255,255,0.98);box-shadow:0 12px 32px rgba(15,23,42,0.18);padding:10px;}
      .panel-head{display:flex;align-items:center;justify-content:space-between;margin-bottom:8px;font-size:12px;font-weight:600;color:#374151;}
      .clear-btn{border:1px solid rgba(15,23,42,0.14);background:#fff;color:#4b5563;border-radius:6px;font-size:11px;padding:2px 7px;cursor:pointer;}
      .row{width:100%;text-align:left;border:1px solid rgba(15,23,42,0.08);background:#f9fafb;border-radius:8px;padding:7px 8px;margin-bottom:6px;cursor:pointer;display:flex;flex-direction:column;gap:3px;}
      .row:last-child{margin-bottom:0;}
      .row-tag{font-size:11px;font-weight:600;}
      .row-note{font-size:12px;line-height:1.45;color:#1f2937;}
      @media (prefers-color-scheme: dark){
        .tip,.panel,.pill{background:rgba(30,41,59,0.98);color:#f8fafc;border-color:rgba(148,163,184,0.26);}
        .panel-head{color:#e2e8f0;}
        .clear-btn{background:#0f172a;color:#cbd5e1;border-color:rgba(148,163,184,0.28);}
        .row{background:#0f172a;border-color:rgba(148,163,184,0.18);}
        .row-note{color:#e2e8f0;}
        .tip-close{color:#94a3b8;}
      }
    `;
    shadow.appendChild(shadowStyle);
    const layer = document.createElement('div');
    layer.className = 'layer';
    shadow.appendChild(layer);
    const rectLayer = document.createElement('div');
    const badgeLayer = document.createElement('div');
    const tipLayer = document.createElement('div');
    const dock = document.createElement('div');
    dock.className = 'dock';
    layer.append(rectLayer, badgeLayer, tipLayer, dock);
    (document.documentElement || document.body).appendChild(host);

    let activeItems = applied.slice();
    let selectedId = null;
    let panelOpen = false;
    let rafId = 0;

    const getLineRects = item => {
      const raw = item.range && typeof item.range.getClientRects === 'function'
        ? [...item.range.getClientRects()]
        : [];
      const filtered = raw
        .filter(r => r && r.width >= 2 && r.height >= 2)
        .map(r => ({left: r.left, top: r.top, right: r.right, bottom: r.bottom, width: r.width, height: r.height}))
        .sort((a, b) => a.top - b.top || a.left - b.left);
      const merged = [];
      for (const r of filtered) {
        const hit = merged.find(k => {
          const vOverlap = Math.min(r.bottom, k.bottom) - Math.max(r.top, k.top);
          const minH = Math.min(r.height, k.height);
          const hOverlap = Math.min(r.right, k.right) - Math.max(r.left, k.left);
          return minH > 0 && vOverlap > 0.6 * minH && hOverlap >= -2;
        });
        if (hit) {
          hit.left = Math.min(hit.left, r.left);
          hit.top = Math.min(hit.top, r.top);
          hit.right = Math.max(hit.right, r.right);
          hit.bottom = Math.max(hit.bottom, r.bottom);
          hit.width = hit.right - hit.left;
          hit.height = hit.bottom - hit.top;
        } else {
          merged.push(r);
        }
      }
      if (!merged.length && item.range && typeof item.range.getBoundingClientRect === 'function') {
        const box = item.range.getBoundingClientRect();
        if (box && box.width >= 2 && box.height >= 2) {
          merged.push({left: box.left, top: box.top, right: box.right, bottom: box.bottom, width: box.width, height: box.height});
        }
      }
      return merged;
    };

    const renderTip = () => {
      tipLayer.textContent = '';
      if (!selectedId) return;
      const item = activeItems.find(x => x.id === selectedId);
      if (!item || !item.el.isConnected) { selectedId = null; return; }
      const rects = getLineRects(item);
      const fallback = typeof item.el.getBoundingClientRect === 'function'
        ? item.el.getBoundingClientRect()
        : {left: 20, top: 40, right: 300, bottom: 64, width: 280, height: 24};
      const union = rects.length
        ? {
            left: Math.min(...rects.map(r => r.left)),
            top: Math.min(...rects.map(r => r.top)),
            right: Math.max(...rects.map(r => r.right)),
            bottom: Math.max(...rects.map(r => r.bottom))
          }
        : fallback;
      const vw = window.innerWidth || document.documentElement?.clientWidth || 1280;
      const vh = window.innerHeight || document.documentElement?.clientHeight || 800;
      const scrollX = window.scrollX ?? window.pageXOffset ?? 0;
      const scrollY = window.scrollY ?? window.pageYOffset ?? 0;
      const tipW = 280;
      const estTipH = 104;
      const tipLeftClient = Math.max(10, Math.min(vw - tipW - 10, union.left));
      let tipTopClient = union.bottom + 10;
      if (tipTopClient + estTipH > vh - 10 && union.top - estTipH - 10 >= 8) {
        tipTopClient = union.top - estTipH - 10;
      }
      const tip = document.createElement('div');
      tip.className = 'tip';
      tip.style.left = Math.round(tipLeftClient + scrollX) + 'px';
      tip.style.top = Math.round(tipTopClient + scrollY) + 'px';
      const head = document.createElement('div');
      head.className = 'tip-head';
      head.style.color = item.palette.text;
      const kindLabel = document.createElement('span');
      kindLabel.textContent = 'SafaPi ' + item.palette.label;
      const close = document.createElement('button');
      close.type = 'button';
      close.className = 'tip-close';
      close.textContent = '×';
      close.addEventListener('click', ev => { ev.stopPropagation(); selectedId = null; renderTip(); });
      head.append(kindLabel, close);
      const body = document.createElement('div');
      body.textContent = item.note;
      tip.append(head, body);
      tipLayer.appendChild(tip);
    };

    const renderDock = () => {
      dock.textContent = '';
      if (panelOpen) {
        const panel = document.createElement('div');
        panel.className = 'panel';
        const head = document.createElement('div');
        head.className = 'panel-head';
        const title = document.createElement('span');
        const label = typeof request.siteLabel === 'string' && request.siteLabel.trim() ? request.siteLabel.trim().slice(0, 24) + '重点提示' : '本页重点提示';
        title.textContent = label + ' (' + activeItems.length + ')';
        const clearBtn = document.createElement('button');
        clearBtn.type = 'button';
        clearBtn.className = 'clear-btn';
        clearBtn.textContent = '清除高亮';
        clearBtn.addEventListener('click', () => { state.highlights?.dispose(); state.highlights = null; });
        head.append(title, clearBtn);
        panel.appendChild(head);
        for (const item of activeItems) {
          const row = document.createElement('button');
          row.type = 'button';
          row.className = 'row';
          const tag = document.createElement('span');
          tag.className = 'row-tag';
          tag.style.color = item.palette.text;
          tag.textContent = item.palette.label;
          const noteEl = document.createElement('span');
          noteEl.className = 'row-note';
          noteEl.textContent = item.note;
          row.append(tag, noteEl);
          row.addEventListener('click', () => {
            selectedId = item.id;
            if (typeof item.el.scrollIntoView === 'function') item.el.scrollIntoView({block: 'center', behavior: 'smooth'});
            if (typeof item.el.animate === 'function') {
              try { item.el.animate([{outline: '2px solid ' + item.palette.dot}, {outline: '2px solid transparent'}], {duration: 1400}); } catch {}
            }
            renderTip();
          });
          panel.appendChild(row);
        }
        dock.appendChild(panel);
      }
      const pill = document.createElement('button');
      pill.type = 'button';
      pill.className = 'pill';
      const pi = document.createElement('span');
      pi.className = 'pi';
      pi.textContent = 'π';
      const txt = document.createElement('span');
      txt.textContent = '已标 ' + activeItems.length + ' 处重点';
      pill.append(pi, txt);
      pill.addEventListener('click', () => { panelOpen = !panelOpen; renderDock(); });
      dock.appendChild(pill);
    };

    const renderAnnotations = () => {
      rafId = 0;
      if (location.href !== boundURL) { state.highlights?.dispose(); state.highlights = null; return; }
      rectLayer.textContent = '';
      badgeLayer.textContent = '';
      const vw = window.innerWidth || document.documentElement?.clientWidth || 1280;
      const scrollX = window.scrollX ?? window.pageXOffset ?? 0;
      const scrollY = window.scrollY ?? window.pageYOffset ?? 0;
      const placedBadges = [];
      for (const item of activeItems) {
        if (!item.el.isConnected) continue;
        const rects = getLineRects(item);
        if (!rects.length) continue;
        const cssOK = cssAppliedKinds.has(item.kind);
        for (const r of rects.slice(0, 24)) {
          const mark = document.createElement('div');
          if (cssOK) {
            mark.className = 'underline';
            mark.style.cssText = `left:${Math.round(r.left + scrollX)}px;top:${Math.round(r.bottom + scrollY - 2)}px;width:${Math.round(r.width)}px;background:${item.palette.border};`;
          } else {
            mark.className = 'rect';
            mark.style.cssText = `left:${Math.round(r.left + scrollX)}px;top:${Math.round(r.top + scrollY)}px;width:${Math.round(r.width)}px;height:${Math.round(r.height)}px;background:${item.palette.bg};`;
          }
          rectLayer.appendChild(mark);
        }
        const firstRect = rects[0];
        const lastRect = rects[rects.length - 1];
        const colBox = typeof item.el.getBoundingClientRect === 'function' ? item.el.getBoundingClientRect() : firstRect;
        const colLeft = Math.min(colBox.left, ...rects.map(r => r.left));
        const colRight = Math.max(colBox.right, ...rects.map(r => r.right));
        const badgeW = 48;
        const badgeH = 20;
        let badgeLeftClient;
        let badgeTopClient;
        if (colLeft - badgeW - 8 >= 6) {
          badgeLeftClient = colLeft - badgeW - 8;
          badgeTopClient = firstRect.top + Math.max(0, (firstRect.height - badgeH) / 2);
        } else if (colRight + 8 + badgeW <= vw - 6) {
          badgeLeftClient = colRight + 8;
          badgeTopClient = firstRect.top + Math.max(0, (firstRect.height - badgeH) / 2);
        } else {
          badgeLeftClient = Math.max(6, Math.min(vw - badgeW - 6, firstRect.left));
          badgeTopClient = lastRect.bottom + 4;
        }
        for (const prior of placedBadges) {
          if (Math.abs(badgeLeftClient - prior.left) < badgeW + 4 && Math.abs(badgeTopClient - prior.top) < badgeH + 3) {
            badgeTopClient = prior.top + badgeH + 4;
          }
        }
        placedBadges.push({left: badgeLeftClient, top: badgeTopClient});
        const badge = document.createElement('button');
        badge.type = 'button';
        badge.className = 'badge';
        badge.setAttribute('data-safapi-highlight-id', item.id);
        badge.style.background = item.palette.chipBg;
        badge.style.borderColor = item.palette.border;
        badge.style.color = item.palette.text;
        badge.style.left = Math.round(badgeLeftClient + scrollX) + 'px';
        badge.style.top = Math.round(badgeTopClient + scrollY) + 'px';
        const dot = document.createElement('span');
        dot.className = 'dot';
        dot.style.background = item.palette.dot;
        const lbl = document.createElement('span');
        lbl.textContent = item.palette.label;
        badge.append(dot, lbl);
        badge.addEventListener('click', ev => {
          ev.stopPropagation();
          selectedId = selectedId === item.id ? null : item.id;
          renderTip();
        });
        badgeLayer.appendChild(badge);
      }
      renderTip();
    };

    const scheduleAnnotations = () => {
      if (rafId) return;
      rafId = typeof requestAnimationFrame === 'function' ? requestAnimationFrame(renderAnnotations) : setTimeout(renderAnnotations, 16);
    };
    const onDocClick = ev => {
      if (ev.target === host) return;
      const sel = window.getSelection?.();
      if (sel && !sel.isCollapsed && String(sel.toString() || '').trim().length >= 2) return;
      if (Number.isFinite(ev.clientX) && Number.isFinite(ev.clientY)) {
        const hit = activeItems.find(item => {
          if (!item.el.isConnected || !item.el.contains?.(ev.target)) return false;
          return getLineRects(item).some(r =>
            ev.clientX >= r.left - 2 && ev.clientX <= r.right + 2 && ev.clientY >= r.top - 2 && ev.clientY <= r.bottom + 2
          );
        });
        if (hit) {
          selectedId = selectedId === hit.id ? null : hit.id;
          renderTip();
          return;
        }
      }
      if (selectedId) { selectedId = null; renderTip(); }
    };
    window.addEventListener('resize', scheduleAnnotations, {passive: true});
    document.addEventListener('click', onDocClick);

    const dispose = () => {
      if (rafId) {
        if (typeof cancelAnimationFrame === 'function') cancelAnimationFrame(rafId);
        else clearTimeout(rafId);
        rafId = 0;
      }
      window.removeEventListener('resize', scheduleAnnotations);
      document.removeEventListener('click', onDocClick);
      if (useCssHighlights) {
        for (const k of cssAppliedKinds) { try { CSS.highlights.delete('safapi-' + k); } catch {} }
      }
      styleEl?.remove();
      host.remove();
    };
    state.highlights = {url: boundURL, documentId: state.documentId, items: applied.map(({id: hid, elementId, quote, note, kind}) => ({id: hid, elementId, quote, note, kind})), host, dispose};
    renderDock();
    renderAnnotations();
    return JSON.stringify({applied: applied.length, skipped, ids: applied.map(x => x.id), url: location.href, documentId: state.documentId});
  }
  if (request.operation === 'observe_video') {
    const videos = [...document.querySelectorAll('video,audio')].slice(0, 8).map(el => ({elementId: id(el), currentTime: el.currentTime, paused: el.paused}));
    const liveCaptions = [...document.querySelectorAll('.bili-subtitle-x-subtitle-panel-text,.bpx-player-subtitle-panel-text,.ytp-caption-segment')].filter(visible).map(text).join('\n').slice(0, 4000);
    return JSON.stringify({url: location.href, documentId: state.documentId, videos, liveCaptions});
  }
  if (request.operation === 'inspect') {
    const root = document.querySelector('article, main, [role="main"]') || document.body;
    const nodes = [...root.querySelectorAll('h1,h2,h3,h4,h5,h6,p,li,pre,blockquote,td,[role="heading"]')]
      .filter(el => !el.closest('[data-safapi-overlay]') && visible(el) && text(el).length >= 12).slice(0, 800);
    // Leaf-ish blocks avoid returning a list item and its entire nested list twice.
    let blockBudget = 30000;
    const blocks = nodes.filter(el => !nodes.some(other => other !== el && el.contains(other) && text(other) === text(el)))
      .slice(0, 240).map(el => {
        const quote = text(el).slice(0, Math.min(2400, blockBudget)); blockBudget -= quote.length;
        return {elementId: id(el), text: quote, tag: el.tagName.toLowerCase()};
      }).filter(b => b.text.length);
    let fieldBudget = 16000;
    const fields = [...document.querySelectorAll('input,textarea,select,[contenteditable="true"],[role="textbox"]')]
      .filter(el => visible(el) && !sensitive(el)).slice(0, 60).map(el => ({
        elementId: id(el), label: el.getAttribute('aria-label') || el.labels?.[0]?.innerText || el.placeholder || el.name || el.id || '未命名字段',
        type: el.isContentEditable ? 'contenteditable' : (el.type || el.tagName.toLowerCase()), value: (() => { const v = fieldValue(el).slice(0, Math.min(8000, fieldBudget)); fieldBudget -= v.length; return v; })(),
        options: el.tagName === 'SELECT' ? [...el.options].slice(0, 80).map(o => ({value: o.value, label: o.label})) : undefined
      }));
    const links = [...document.querySelectorAll('a[href]')].filter(visible).slice(0, 100)
      .map(el => ({elementId: id(el), text: text(el).slice(0, 160), url: el.href})).filter(l => /^https?:\/\//i.test(l.url));
    const videos = [...document.querySelectorAll('video,audio')].slice(0, 8).map(el => {
      const cues = [...el.textTracks].flatMap(track => [...(track.cues || track.activeCues || [])].map(c => ({start: c.startTime, end: c.endTime, text: String(c.text).slice(0, 400)}))).slice(0, 120);
      return {elementId: id(el), currentTime: el.currentTime, duration: Number.isFinite(el.duration) ? el.duration : null, paused: el.paused, cues};
    });
    const liveCaptions = [...document.querySelectorAll('.bili-subtitle-x-subtitle-panel-text,.bpx-player-subtitle-panel-text,.ytp-caption-segment,[aria-live="polite"][data-caption]')]
      .filter(visible).map(text).join('\n').slice(0, 4000);
    const body = text(root).slice(0, 60000);
    return JSON.stringify({documentId: state.documentId, title: document.title.slice(0, 500), url: location.href,
      selection: String(window.getSelection?.() || '').slice(0, 8000), excerpt: body, blocks, fields, links, videos, liveCaptions, videoLearningMetadata:videos.length?videoLearningMetadata():undefined,
      limitations: ['Only rendered DOM and accessible text tracks; no audio transcription, OCR, cross-origin frames or unopened mail history.', 'Block list and page text are bounded.']});
  }
  if (request.url !== location.href || request.documentId !== state.documentId) throw new Error('页面已变化，请重新读取后操作');
  const el = state.nodes.get(request.elementId);
  if (!el || !el.isConnected || !visible(el)) throw new Error('目标已移除或不可见，请重新读取');
  if (request.operation === 'locate') {
    if (!request.quote || !text(el).includes(request.quote)) throw new Error('原文已变化，拒绝跳到不匹配的位置');
    el.scrollIntoView({block: 'center', behavior: 'instant'});
    el.animate([{outline: '3px solid #ffb300', backgroundColor: '#ffec9980'}, {outline: '3px solid transparent'}], {duration: 2400});
    return JSON.stringify({located: true, text: text(el).slice(0, 2400)});
  }
  if (request.operation === 'fill') {
    if (!isField(el) || sensitive(el) || el.disabled || el.readOnly) throw new Error('不能修改此字段（敏感、禁用或非编辑字段）');
    if (fieldValue(el) !== request.expectedValue) throw new Error('字段内容已变化，请重新检查，不覆盖你的新输入');
    if (el.isContentEditable) el.textContent = request.value;
    else if (el.tagName === 'SELECT') {
      if (![...el.options].some(o => o.value === request.value)) throw new Error('下拉选项不存在');
      el.value = request.value;
    } else {
      const proto = el.tagName === 'TEXTAREA' ? HTMLTextAreaElement.prototype : HTMLInputElement.prototype;
      Object.getOwnPropertyDescriptor(proto, 'value').set.call(el, request.value);
    }
    el.dispatchEvent(new Event('input', {bubbles: true})); el.dispatchEvent(new Event('change', {bubbles: true}));
    const actual = fieldValue(el);
    if (actual !== request.value) throw new Error('网页未接受填写结果，请人工检查');
    return JSON.stringify({filled: true, value: actual, submitted: false});
  }
  if (request.operation === 'seek') {
    if (!el.matches('video,audio') || !Number.isFinite(request.seconds) || request.seconds < 0 || !Number.isFinite(el.duration) || request.seconds > el.duration) throw new Error('无效媒体时间');
    el.currentTime = request.seconds;
    return JSON.stringify({requestedTime: request.seconds, currentTime: el.currentTime, paused: el.paused});
  }
  throw new Error('不支持的页面操作');
})
