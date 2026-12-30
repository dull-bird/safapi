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
  if (request.operation === 'favicon_candidates') {
    // Head metadata only: collects declared HTTPS raster icon links (including site CDNs & apple-touch-icon) with zero network fetches.
    const preferred = [];
    const secondary = [];
    const seen = new Set();
    const links = document.head?.getElementsByTagName('link');
    for (let i = 0; i < Math.min(links?.length || 0, 80); i++) {
      const link = links[i];
      if (preferred.length + secondary.length >= 16) break;
      const rels = String(link.rel || '').toLowerCase().split(/\s+/);
      const isAppleTouch = rels.includes('apple-touch-icon') || rels.includes('apple-touch-icon-precomposed');
      const isIcon = rels.includes('icon') || rels.includes('fluid-icon') || isAppleTouch;
      if (!isIcon) continue;
      const rawHref = link.getAttribute('href');
      if (!rawHref) continue;
      try {
        const url = new URL(rawHref, document.baseURI);
        if (url.href.length > 2048 || url.protocol !== 'https:' || url.username || url.password) continue;
        const lowerPath = url.pathname.toLowerCase();
        if (lowerPath.endsWith('.svg')) continue;
        const href = url.href;
        if (seen.has(href)) continue;
        seen.add(href);
        if (url.origin === location.origin || isAppleTouch || /\.(png|ico|webp|jpe?g|gif)$/.test(lowerPath)) {
          preferred.push(href);
        } else {
          secondary.push(href);
        }
      } catch {}
    }
    return JSON.stringify({url: location.href, icons: preferred.concat(secondary).slice(0, 16)});
  }
  const key = '__safariPiPageV1';
  let state = window[key];
  if (!state || state.document !== document || state.schemaVersion !== 4) {
    state?.captions?.controller?.abort(); state?.reading?.observer?.disconnect(); state?.timeline?.dispose(); state?.highlights?.dispose(); state?.danmaku?.dispose(); state?.selectionAssist?.dispose();
    state = {schemaVersion:4, document, documentId: crypto.randomUUID(), nodes: new Map(), ids: new WeakMap(), sequence: 0, canvasSurfaces: new Map(), canvasIds: new WeakMap(), canvasSeq: 0};
    Object.defineProperty(window, key, {value: state, configurable: true});
  }
  if (!state.canvasSurfaces) state.canvasSurfaces = new Map();
  if (!state.canvasIds) state.canvasIds = new WeakMap();
  if (typeof state.canvasSeq !== 'number') state.canvasSeq = 0;
  if (request.lang === 'en' || request.lang === 'zh') state.lang = request.lang;
  const pageIsEn = (request.lang || state.lang) === 'en';
  const SITE_ADAPTERS = [];
  const hostMatches = (host, domain) => host === domain || host.endsWith('.' + domain);
  const registerSiteAdapter = adapter => {
    if (!adapter || typeof adapter.id !== 'string' || !Array.isArray(adapter.hosts) || !adapter.hosts.length) return;
    SITE_ADAPTERS.push(Object.freeze(adapter));
  };
  const activeSiteAdapter = () => {
    const host = location.hostname.toLowerCase();
    return SITE_ADAPTERS.find(a => a.hosts.some(d => hostMatches(host, d))) || null;
  };

  registerSiteAdapter({
    id: 'bilibili',
    hosts: ['bilibili.com'],
    ignoreTextTracks: false,
    findVideo: loc => /^\/video\/BV[A-Za-z0-9]{10}\/?$/.test(loc.pathname)
      ? document.querySelector('.bpx-player-video-wrap video,.bilibili-player-video video')
      : null,
    authorIdentity: u => (u.hostname === 'space.bilibili.com' && /^\/[0-9]{1,32}\/?$/.test(u.pathname))
      ? { id: u.pathname.replaceAll('/', ''), url: u.origin + u.pathname }
      : null,
    learningSelectors: {
      desc: '.video-desc-container .desc-info-text,.video-desc .desc-info-text,#v_desc .info,.basic-desc-info',
      title: 'h1.video-title',
      owner: '.up-info-container .up-name[href],.up-info--right .up-name[href],#v_upinfo .up-name[href]',
      comments: '.reply-list .reply-item,.comment-list .reply-item',
      commentUser: '.user-info a.user-name[href],.user a.name[href]',
      commentBody: '.reply-content',
    },
    extractCaptions: async ({ c, plain, normalize, fetchText, wbiSign }) => {
      const bvid = location.pathname.match(/\/video\/(BV[A-Za-z0-9]{10})(?:\/|$)/)?.[1] || new URL(location.href).searchParams.get('bvid');
      if (!/^BV[A-Za-z0-9]{10}$/.test(bvid || '')) throw new Error('未识别视频 ID');
      const part = Number(new URL(location.href).searchParams.get('p') || 1);
      if (!Number.isInteger(part) || part < 1 || part > 1000) throw new Error('无效分 P');
      const meta = JSON.parse(await fetchText('https://api.bilibili.com/x/web-interface/view?bvid=' + encodeURIComponent(bvid), 'api'));
      if (meta.code !== 0 || !meta.data) throw new Error('视频元数据不可用');
      const aid = Number(meta.data.aid);
      const cid = Number(meta.data.pages?.find(p => p.page === part)?.cid ?? (part === 1 ? meta.data.cid : NaN));
      if (!Number.isSafeInteger(aid) || aid < 1 || !Number.isSafeInteger(cid) || cid < 1) throw new Error('分 P 不存在');
      const player = JSON.parse(await fetchText('https://api.bilibili.com/x/player/wbi/v2?aid=' + aid + '&cid=' + cid, 'api'));
      if (player.code !== 0 || !player.data) throw new Error('字幕轨道不可用');
      c.chapters = (player.data.view_points || []).filter(p => p.type === 2 && Number.isFinite(p.from) && p.from >= 0).slice(0, 40).map(p => ({ start: p.from, text: plain(p.content) }));
      c.needLogin = !!player.data.need_login_subtitle;
      let tracks = (player.data.subtitle?.subtitles || []).filter(t => typeof t?.subtitle_url === 'string' && t.subtitle_url.trim());
      if (!tracks.length) {
        const metaTracks = (meta.data.subtitle?.list || []).filter(t => typeof t?.subtitle_url === 'string' && t.subtitle_url.trim());
        if (metaTracks.length) tracks = metaTracks;
      }
      if (!tracks.length && window.__INITIAL_STATE__?.videoData?.bvid === bvid) {
        const initTracks = (window.__INITIAL_STATE__.videoData.subtitle?.list || []).filter(t => typeof t?.subtitle_url === 'string' && t.subtitle_url.trim());
        if (initTracks.length) tracks = initTracks;
      }
      if (!tracks.length) {
        const signed = await wbiSign({ aid, bvid, cid });
        if (signed) {
          try {
            const sp = JSON.parse(await fetchText('https://api.bilibili.com/x/player/wbi/v2?' + signed, 'api'));
            if (sp?.data) {
              if (!c.chapters.length) c.chapters = (sp.data.view_points || []).filter(p => p.type === 2 && Number.isFinite(p.from) && p.from >= 0).slice(0, 40).map(p => ({ start: p.from, text: plain(p.content) }));
              c.needLogin = c.needLogin || !!sp.data.need_login_subtitle;
              const st = (sp.data.subtitle?.subtitles || []).filter(t => typeof t?.subtitle_url === 'string' && t.subtitle_url.trim());
              if (st.length) tracks = st;
            }
          } catch {}
        }
      }
      if (!tracks.length) {
        try {
          const p2 = JSON.parse(await fetchText('https://api.bilibili.com/x/player/v2?aid=' + aid + '&cid=' + cid, 'api'));
          if (p2?.data) {
            c.needLogin = c.needLogin || !!p2.data.need_login_subtitle;
            const p2t = (p2.data.subtitle?.subtitles || []).filter(t => typeof t?.subtitle_url === 'string' && t.subtitle_url.trim());
            if (p2t.length) tracks = p2t;
          }
        } catch {}
      }
      const track = tracks.find(t => /^zh(?:$|[-_])/i.test(t.lan || '')) || tracks.find(t => /^ai-zh/i.test(t.lan || '')) || tracks.find(t => /^en(?:$|[-_])/i.test(t.lan || '')) || tracks.find(t => /^ai-en/i.test(t.lan || '')) || tracks[0];
      if (!track) {
        if (c.chapters.length) { c.source = 'Bilibili chapters'; return []; }
        throw new Error(c.needLogin ? '需要登录 B 站账号才能读取此视频的 AI 字幕' : '此视频暂无可访问字幕');
      }
      c.trackLabel = String(track.lan_doc || track.lan || '').slice(0, 60);
      const subtitles = JSON.parse(await fetchText(track.subtitle_url, 'subtitle'));
      c.source = 'Bilibili existing subtitles';
      return normalize((subtitles.body || []).map(r => ({ start: r.from, end: r.to, text: r.content })));
    },
  });

  registerSiteAdapter({
    id: 'youtube',
    hosts: ['youtube.com'],
    ignoreTextTracks: true,
    findVideo: loc => {
      const path = loc.pathname;
      if (!(path === '/watch' && /^[A-Za-z0-9_-]{11}$/.test(new URL(loc.href).searchParams.get('v') || '')) && !/^\/shorts\/[A-Za-z0-9_-]{11}\/?$/.test(path)) return null;
      return document.querySelector(path.startsWith('/shorts/') ? 'ytd-reel-video-renderer[is-active] video' : '#movie_player video');
    },
    authorIdentity: u => (['youtube.com', 'www.youtube.com'].includes(u.hostname) && /^\/(?:channel\/[A-Za-z0-9_-]{8,64}|@[A-Za-z0-9._-]{1,80})\/?$/.test(u.pathname))
      ? { id: u.pathname.replace(/\/$/, ''), url: u.origin + u.pathname }
      : null,
    learningSelectors: {
      desc: '#description-inline-expander,#description.ytd-watch-metadata',
      title: 'h1.ytd-watch-metadata',
      owner: 'ytd-video-owner-renderer #channel-name a[href]',
      comments: 'ytd-comment-thread-renderer',
      commentUser: '#author-text[href]',
      commentBody: '#content-text',
    },
    extractCaptions: async ({ c, normalize, safeURL, fetchText }) => {
      const videoId = new URL(location.href).searchParams.get('v') || location.pathname.match(/^\/(?:shorts|embed)\/([\w-]+)/)?.[1];
      const candidates = [document.getElementById('movie_player')?.getPlayerResponse?.(), document.querySelector('ytd-watch-flexy')?.playerData, document.querySelector('ytd-app')?.data?.playerResponse, window.ytInitialPlayerResponse];
      const response = candidates.find(r => r?.videoDetails?.videoId === videoId);
      if (!videoId || !response) throw new Error('播放器与当前视频尚未一致');
      const tracks = response?.captions?.playerCaptionsTracklistRenderer?.captionTracks || [];
      const track = tracks.find(t => !t.kind && /^zh/i.test(t.languageCode || '')) || tracks.find(t => /^zh/i.test(t.languageCode || '')) || tracks.find(t => !t.kind && /^en/i.test(t.languageCode || '')) || tracks.find(t => /^en/i.test(t.languageCode || '')) || tracks[0];
      if (!track?.baseUrl) throw new Error('此视频无可访问字幕');
      c.trackLabel = String(track.name?.simpleText || track.languageCode || '').slice(0, 60);
      const parseJson3 = raw => { try { const d = JSON.parse(raw); return normalize((d?.events || []).filter(e => e.segs).map(e => ({ start: e.tStartMs / 1000, end: (e.tStartMs + (e.dDurationMs || 0)) / 1000, text: e.segs.map(s => s.utf8 || '').join('') }))); } catch { return []; } };
      const address = new URL(safeURL(track.baseUrl, 'subtitle')); address.searchParams.set('fmt', 'json3');
      let cues = parseJson3(await fetchText(address.href, 'subtitle'));
      if (!cues.length && typeof performance?.getEntriesByType === 'function') {
        const findPot = () => { const entries = performance.getEntriesByType('resource') || []; for (let i = entries.length - 1; i >= 0; i--) { try { const u = new URL(entries[i].name); const h = u.hostname.toLowerCase(); if ((h === 'youtube.com' || h.endsWith('.youtube.com')) && u.pathname === '/api/timedtext' && u.searchParams.get('v') === videoId && u.searchParams.get('pot')) return u.href; } catch {} } return null; };
        let potURL = findPot();
        if (!potURL) {
          const ccBtn = document.querySelector('.ytp-subtitles-button');
          if (ccBtn && typeof ccBtn.click === 'function') {
            const wasPressed = ccBtn.getAttribute('aria-pressed') === 'true';
            const wait = ms => new Promise(r => { const t = setTimeout(r, ms); c.controller.signal.addEventListener('abort', () => { clearTimeout(t); r(); }, { once: true }); });
            ccBtn.click();
            await wait(wasPressed ? 300 : 850);
            if (!c.controller.signal.aborted) {
              ccBtn.click();
              if (wasPressed) await wait(800);
            }
            potURL = findPot();
          }
        }
        if (potURL && !c.controller.signal.aborted) {
          const pu = new URL(safeURL(potURL, 'subtitle')); pu.searchParams.set('fmt', 'json3');
          const matchedTrack = tracks.find(t => t.languageCode === pu.searchParams.get('lang'));
          if (matchedTrack) c.trackLabel = String(matchedTrack.name?.simpleText || matchedTrack.languageCode || '').slice(0, 60);
          cues = parseJson3(await fetchText(pu.href, 'subtitle'));
        }
      }
      if (!cues.length) throw new Error('此视频无可访问字幕');
      c.source = 'YouTube existing captions';
      return cues;
    },
  });

  if (request.operation === 'list_site_adapters') {
    return JSON.stringify({
      url: location.href,
      adapters: SITE_ADAPTERS.map(a => ({ id: a.id, hosts: [...a.hosts] })),
      activeAdapterId: activeSiteAdapter()?.id || null,
    });
  }

  // Metadata-only host probe: no body, geometry, captions, network or model work.
  const playbackVideo = () => {
    const adapter = activeSiteAdapter();
    if (adapter?.findVideo) return adapter.findVideo(location);
    const host=location.hostname.toLowerCase(),path=location.pathname;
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
  if(['prepare_reading','reading_status','caption_start','caption_status','caption_export','timeline_start','timeline_poll','timeline_plan','timeline_set','video_learning_metadata','danmaku_send','video_seek'].includes(request.operation))assertPlaybackIdentity();
  if(request.operation==='playback_status') {
    const video=playbackVideo(),source=video?(video.currentSrc||video.src||''):'';
    state.playback={video,source,url:location.href};
    return JSON.stringify({url:location.href,documentId:state.documentId,source,playerID:playerID(video),
      playing:!!(video&&source&&!video.paused&&!video.ended&&!video.seeking&&video.readyState>=2&&video.played?.length>0)});
  }
  for (const [key, node] of state.nodes) if (!node.isConnected) state.nodes.delete(key);
  if (state.nodes.size > 5000) state.nodes.clear();
  const text = el => {
    if (!el) return '';
    if (el.querySelector?.('[data-safapi-overlay]')) {
      const clone = el.cloneNode(true);
      for (const ov of clone.querySelectorAll('[data-safapi-overlay]')) ov.remove();
      return String(clone.innerText || clone.textContent || '').trim();
    }
    return String(el.innerText || el.textContent || '').trim();
  };
  const visible = el => !!(el.getClientRects().length && getComputedStyle(el).visibility !== 'hidden' && getComputedStyle(el).display !== 'none');
  const id = el => {
    if (!state.ids.has(el)) { const v = 'e' + (++state.sequence); state.ids.set(el, v); state.nodes.set(v, el); }
    const existing = state.ids.get(el); state.nodes.set(existing, el);
    return existing;
  };
  const videoLearningMetadata = () => {
    const adapter = activeSiteAdapter();
    const sel = adapter?.learningSelectors || {
      desc: '#description-inline-expander,#description.ytd-watch-metadata',
      title: 'h1.ytd-watch-metadata',
      owner: 'ytd-video-owner-renderer #channel-name a[href]',
      comments: 'ytd-comment-thread-renderer',
      commentUser: '#author-text[href]',
      commentBody: '#content-text',
    };
    const authorIdentity = raw => {
      try{
        const u=new URL(raw,location.href);if(u.protocol!=='https:'||u.username||u.password||u.port)return null;
        return adapter?.authorIdentity ? adapter.authorIdentity(u) : null;
      }catch{}
      return null;
    };
    const desc=document.querySelector(sel.desc);
    const title=document.querySelector(sel.title);
    const owner=document.querySelector(sel.owner);
    const identity=owner?authorIdentity(owner.getAttribute('href')):null;
    const author=identity?{...identity,name:text(owner).slice(0,160)}:{id:'',name:'',url:''};
    const creatorNotes=[];
    if(identity){
      const comments=document.querySelectorAll(sel.comments);
      for(let i=0;i<Math.min(comments.length,32)&&creatorNotes.length<2;i++){
        const item=comments[i],user=item.querySelector(sel.commentUser);
        const who=user?authorIdentity(user.getAttribute('href')):null;
        const body=item.querySelector(sel.commentBody);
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
  const extractForbiddenSelector = 'form,input,textarea,select,[contenteditable="true"],[role="textbox"],script,style,noscript,[data-safapi-overlay]';
  const safeExcludeSelectors = rawList => {
    if (!Array.isArray(rawList)) return [];
    return rawList.slice(0, 12).map(s => String(s || '').trim()).filter(s => {
      if (!s || s.length > 200) return false;
      try { document.createDocumentFragment().querySelector(s); return true; } catch { return false; }
    });
  };
  const resolveReadingRoot = siteExtract => {
    const sel = typeof siteExtract?.rootSelector === 'string' ? siteExtract.rootSelector.trim() : '';
    if (sel && sel.length <= 200) {
      try {
        const candidate = document.querySelector(sel);
        if (candidate && !candidate.closest(extractForbiddenSelector)) return candidate;
      } catch {}
    }
    return document.querySelector('article,main,[role="main"]') || document.body;
  };
  const extractSiteFields = siteExtract => {
    const fields = siteExtract?.fields;
    if (!fields || typeof fields !== 'object') return undefined;
    const out = {};
    for (const [k, rawSel] of Object.entries(fields).slice(0, 12)) {
      if (!/^[A-Za-z0-9_-]{1,40}$/.test(k) || typeof rawSel !== 'string') continue;
      const sel = rawSel.trim();
      if (!sel || sel.length > 200) continue;
      try {
        const matches = [...document.querySelectorAll(sel)]
          .filter(el => visible(el) && !el.closest(extractForbiddenSelector) && !isField(el) && !sensitive(el))
          .slice(0, 4);
        const values = matches.map(el => text(el).replace(/\s+/g, ' ').trim()).filter(Boolean);
        if (values.length) out[k] = values.join('; ').slice(0, 400);
      } catch {}
    }
    return Object.keys(out).length ? out : undefined;
  };
  const danmakuStyles = {
    insight: {tag: 'π', bg: '#d97706', border: 'rgba(251,191,36,0.55)'},
    explain: {tag: pageIsEn ? 'π Note' : 'π 解', bg: '#2563eb', border: 'rgba(96,165,250,0.55)'},
    vocab: {tag: pageIsEn ? 'π Vocab' : 'π 词', bg: '#059669', border: 'rgba(52,211,153,0.55)'},
    question: {tag: pageIsEn ? 'π Q' : 'π 思', bg: '#7c3aed', border: 'rgba(192,132,252,0.55)'},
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
      .item{position:absolute;pointer-events:none;display:inline-flex;align-items:center;gap:8px;padding:6px 16px 6px 10px;border-radius:999px;background:rgba(15,23,42,0.74);backdrop-filter:blur(6px);-webkit-backdrop-filter:blur(6px);color:#f8fafc;border:1px solid rgba(255,255,255,0.24);font-size:24px;font-weight:600;line-height:1.3;white-space:nowrap;text-shadow:0 1px 3px rgba(0,0,0,0.85);box-shadow:0 4px 16px rgba(0,0,0,0.3);will-change:transform,opacity;}
      .item.scroll{left:100%;animation:safapi-danmaku-glide var(--safapi-dur,10s) linear forwards;}
      .item.top{left:50%;transform:translate3d(-50%,0,0);animation:safapi-danmaku-top 5.5s ease-in-out forwards;}
      .pi{display:inline-flex;align-items:center;justify-content:center;min-width:24px;height:24px;padding:0 7px;border-radius:999px;font-size:13px;font-weight:700;color:#fff;flex:none;}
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
    const laneTops = [5, 16, 27, 38];
    const laneBusyUntil = [0, 0, 0, 0];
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
      laneBusyUntil[lane] = now + (effectiveMode === 'top' ? 5200 : 3400);
      while (stage.children.length >= 14 && stage.firstElementChild) stage.firstElementChild.remove();
      const item = document.createElement('div');
      item.className = 'item ' + effectiveMode + (explicit && video.paused ? ' force-play' : '');
      item.style.top = (effectiveMode === 'top' ? (6 + lane * 10) : laneTops[lane]) + '%';
      item.style.borderColor = palette.border;
      const stageWidth = (typeof host.getBoundingClientRect === 'function' ? host.getBoundingClientRect().width : 0) || 720;
      const travel = Math.round(Math.max(520, stageWidth) + clean.length * 25 + 160);
      const durSec = effectiveMode === 'top' ? 5.5 : Math.min(14, Math.max(9, travel / 135));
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
  if (request.operation === 'video_seek') {
    const video = state.playback?.url === location.href ? state.playback.video : document.querySelector('video');
    if (!video || !video.isConnected) throw new Error('当前页面没有可用的视频播放器');
    const rawSec = Number(request.seconds);
    if (!Number.isFinite(rawSec) || rawSec < 0 || rawSec > 1000000) throw new Error('无效跳转时间');
    const dur = Number.isFinite(video.duration) && video.duration > 0 ? video.duration : null;
    const target = dur !== null ? Math.min(Math.max(0, rawSec), Math.max(0, dur - 0.5)) : Math.max(0, rawSec);
    video.currentTime = target;
    return JSON.stringify({
      url: location.href,
      documentId: state.documentId,
      currentTime: Number(video.currentTime) || target,
      duration: dur,
      paused: !!video.paused,
    });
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
          if(Number.isFinite(chapter.start)&&chapter.start>=0&&chapter.text)candidates.push({id:'chapter_'+chapter.start,start:chapter.start,end:chapter.start+10,revealAt:chapter.start,evidence:String(chapter.text).slice(0,200),message:'🎬 '+String(chapter.text).slice(0,90),source:'existing chapter',matchedPattern:true});
        }
        const patterns = pageIsEn
          ? [[/定义|称为|defined as|is called/i,'💡 Concept: '],[/因为|原因|因此|because|therefore/i,'👉 Why: '],[/总结|总之|in summary|to summarize/i,'✨ Summary: '],[/重点|核心|注意|important|key idea|remember/i,'📌 Key: ']]
          : [[/定义|称为|defined as|is called/i,'💡 概念：'],[/因为|原因|因此|because|therefore/i,'👉 原因：'],[/总结|总之|in summary|to summarize/i,'✨ 小结：'],[/重点|核心|注意|important|key idea|remember/i,'📌 重点：']];
        (c.cues||[]).forEach((cue,i)=>{
          const match=patterns.find(([re])=>re.test(cue.text));
          if(match||cue.text.trim().length>=12)candidates.push({id:'cue_'+i,start:cue.start,end:cue.end,revealAt:cue.end,evidence:cue.text.slice(0,200),message:match?(match[1]+cue.text.slice(0,160)):cue.text.slice(0,160),source:'subtitle rule',matchedPattern:Boolean(match)});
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
        if(t.danmakuEnabled&&(point.source==='model precomputed'||point.source==='existing chapter'||point.matchedPattern)){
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
    return JSON.stringify({url:location.href,documentId:state.documentId,planId:t.planId,coverageTruncated:state.captions?.truncated||false,totalCues:state.captions?.cues?.length||0,trackLabel:state.captions?.trackLabel||'',needLogin:!!state.captions?.needLogin,captionError:state.captions?.error||'',paused:video.paused,currentTime:Number(video.currentTime)||0,duration:Number.isFinite(video.duration)&&video.duration>0?video.duration:null,revealed:[...t.revealed.values()],status:t.built?(t.entries.length?'ready':'unavailable'):'loading',tip,updated:request.operation==='timeline_set'?request.entries.length:undefined,entries:['timeline_plan','timeline_set'].includes(request.operation)?t.entries:undefined});
  }
  // Existing-caption approach informed by IndieKKY/bilibili-subtitle (MIT).
  // See third-party-notices.txt. No audio, screenshots, Cookie export or CORS bypass.
  if (['caption_start','caption_status','caption_cancel','caption_export'].includes(request.operation)) {
    const mediaKey = location.href;
    if (state.captions && state.captions.key !== mediaKey) { state.captions.controller?.abort(); state.captions = null; }
    if (request.operation === 'caption_cancel') { state.timeline?.dispose(); state.timeline=null; state.danmaku?.dispose(); state.danmaku=null; state.captions?.controller?.abort(); state.captions = null; return JSON.stringify({cancelled:true}); }
    if (request.operation === 'caption_export') {
      const c = state.captions;
      if (!c || c.key !== mediaKey || !c.cues?.length) {
        return JSON.stringify({ok:false,status:c?.status||'idle',totalCues:0,needLogin:!!c?.needLogin,error:c?.error||'当前视频暂无可导出的字幕'});
      }
      const heading = document.querySelector('h1.video-title,h1.ytd-watch-metadata');
      const title = String(heading?.innerText || heading?.textContent || document.title || '').replace(/\s+/g,' ').trim().slice(0,240);
      return JSON.stringify({ok:true,url:location.href,documentId:state.documentId,title,source:c.source||'',trackLabel:c.trackLabel||'',totalCues:c.cues.length,truncated:!!c.truncated,chapters:c.chapters||[],cues:c.cues});
    }
    if (request.operation === 'caption_start' && request.force === true && state.captions) {
      state.captions.controller?.abort(); state.captions = null;
    }
    const video = state.playback?.url===location.href?state.playback.video:document.querySelector('video');
    const now = Number(video?.currentTime || 0);
    const result = () => {
      const c = state.captions;
      let budget = 6000;
      const windowCues = (c?.cues || []).filter(c => c.end >= now - 20 && c.start <= now + 90).slice(0, 40).map(c => { const value = c.text.slice(0, Math.max(0,budget)); budget -= value.length; return {...c,text:value}; }).filter(c => c.text);
      return JSON.stringify({url:location.href,documentId:state.documentId,status:c?.status || 'idle',source:c?.source || '',trackLabel:c?.trackLabel || '',needLogin:!!c?.needLogin,error:c?.error || '',totalCues:c?.cues?.length || 0,currentTime:now,cues:windowCues,chapters:c?.chapters || [],truncated:c?.truncated || false});
    };
    if (request.operation === 'caption_status' || state.captions) return result();
    const c = {key:mediaKey,status:'loading',source:'existing captions',trackLabel:'',needLogin:false,cues:[],chapters:[],controller:new AbortController()};
    state.captions = c;
    const plain = value => String(value || '').replace(/<[^>]{0,500}>/g,'').replace(/&amp;/g,'&').replace(/&lt;/g,'<').replace(/&gt;/g,'>').trim().slice(0,500);
    const normalize = rows => {
      let budget = 200000;c.truncated=rows.length>10000;
      return rows.slice(0,10000).filter(r => Number.isFinite(r.start) && Number.isFinite(r.end) && r.start>=0 && r.end>=r.start && r.end<=1000000)
        .sort((a,b)=>a.start-b.start).map(r=>{const raw=plain(r.text),value=raw.slice(0,Math.max(0,budget));if(value.length<raw.length)c.truncated=true;budget-=value.length;return {start:r.start,end:r.end,text:value};}).filter(r=>r.text);
    };
    const safeURL = (raw, kind) => {
      const u = new URL(raw, location.href); const h = u.hostname.toLowerCase();
      if (kind==='subtitle' && u.protocol==='http:' && (h==='hdslb.com'||h.endsWith('.hdslb.com'))) u.protocol='https:';
      if (u.protocol!=='https:' || u.username || u.password) throw new Error('拒绝非 HTTPS 字幕地址');
      const same = u.origin===location.origin;
      const biliAPI = h==='api.bilibili.com' && /^\/x\/(?:web-interface\/view|web-interface\/nav|player\/wbi\/v2|player\/v2)$/.test(u.pathname);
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
    const parseVtt = raw => {
      const toSec = s => { const p=String(s).trim().replace(',','.').split(':'); if(p.length===3)return +p[0]*3600+ +p[1]*60+ +p[2]; if(p.length===2)return +p[0]*60+ +p[1]; return NaN; };
      const rows=[]; for(const block of String(raw||'').replace(/\r\n/g,'\n').split(/\n\n+/)){
        const lines=block.split('\n').filter(Boolean); const ti=lines.findIndex(l=>l.includes('-->')); if(ti<0)continue;
        const [a,b]=lines[ti].split('-->').map(s=>toSec(s.trim().split(/\s+/)[0])); const text=lines.slice(ti+1).join(' ').trim();
        if(Number.isFinite(a)&&Number.isFinite(b)&&text)rows.push({start:a,end:b,text});
      } return rows;
    };
    const md5 = str => {
      const utf8=[]; for(const ch of String(str)){const c=ch.codePointAt(0);if(c<0x80)utf8.push(c);else if(c<0x800)utf8.push(0xc0|(c>>6),0x80|(c&63));else if(c<0x10000)utf8.push(0xe0|(c>>12),0x80|((c>>6)&63),0x80|(c&63));else utf8.push(0xf0|(c>>18),0x80|((c>>12)&63),0x80|((c>>6)&63),0x80|(c&63));}
      const n=utf8.length; const padded=new Uint8Array((((n+8)>>6)+1)<<6); padded.set(utf8); padded[n]=0x80;
      const dv=new DataView(padded.buffer); dv.setUint32(padded.length-8,(n*8)>>>0,true); dv.setUint32(padded.length-4,Math.floor(n/0x20000000)>>>0,true);
      const S=[7,12,17,22,7,12,17,22,7,12,17,22,7,12,17,22,5,9,14,20,5,9,14,20,5,9,14,20,5,9,14,20,4,11,16,23,4,11,16,23,4,11,16,23,4,11,16,23,6,10,15,21,6,10,15,21,6,10,15,21,6,10,15,21];
      const K=Array.from({length:64},(_,i)=>Math.floor(Math.abs(Math.sin(i+1))*0x100000000)>>>0);
      let a0=0x67452301,b0=0xefcdab89,c0=0x98badcfe,d0=0x10325476;
      for(let i=0;i<padded.length;i+=64){
        const M=Array.from({length:16},(_,j)=>dv.getUint32(i+j*4,true));
        let A=a0,B=b0,C=c0,D=d0;
        for(let j=0;j<64;j++){
          let F,g;
          if(j<16){F=(B&C)|((~B)&D);g=j;}
          else if(j<32){F=(D&B)|((~D)&C);g=(5*j+1)%16;}
          else if(j<48){F=B^C^D;g=(3*j+5)%16;}
          else{F=C^(B|(~D));g=(7*j)%16;}
          F=(F+A+K[j]+M[g])>>>0; A=D; D=C; C=B; B=(B+((F<<S[j])|(F>>>(32-S[j]))))>>>0;
        }
        a0=(a0+A)>>>0;b0=(b0+B)>>>0;c0=(c0+C)>>>0;d0=(d0+D)>>>0;
      }
      return [a0,b0,c0,d0].map(v=>Array.from({length:4},(_,i)=>((v>>>(i*8))&0xff).toString(16).padStart(2,'0')).join('')).join('');
    };
    const wbiSign = async params => {
      try{
        if(!state.wbiKey||Date.now()-state.wbiKey.at>600000){
          const nav=JSON.parse(await fetchText('https://api.bilibili.com/x/web-interface/nav','api'));
          const w=nav?.data?.wbi_img; if(!w?.img_url||!w?.sub_url)return null;
          const raw=(w.img_url.split('/').pop().split('.')[0]||'')+(w.sub_url.split('/').pop().split('.')[0]||'');
          const tab=[46,47,18,2,53,8,23,32,15,50,10,31,58,3,45,35,27,43,5,49,33,9,42,19,29,28,14,39,12,38,41,13,37,48,7,16,24,55,40,61,26,17,0,1,60,51,30,4,22,25,54,21,56,59,6,63,57,62,11,36,20,34,44,52];
          state.wbiKey={key:tab.map(i=>raw[i]||'').join('').slice(0,32),at:Date.now()};
        }
        const p={...params,wts:Math.floor(Date.now()/1000)};
        const q=Object.keys(p).sort().map(k=>encodeURIComponent(k)+'='+encodeURIComponent(String(p[k]).replace(/[!'()*]/g,''))).join('&');
        return q+'&w_rid='+md5(q+state.wbiKey.key);
      }catch{return null;}
    };
    const timer = setTimeout(()=>c.controller.abort(),12000);
    c.task = (async()=>{
      const adapter = activeSiteAdapter();
      const existing = !adapter?.ignoreTextTracks ? [...(video?.textTracks || [])].flatMap(t=>[...(t.cues||[])].map(c=>({start:c.startTime,end:c.endTime,text:c.text}))) : [];
      const existingCues = existing.length ? normalize(existing) : [];
      if (existingCues.length) { c.source='HTML text tracks';return existingCues; }
      if (adapter?.extractCaptions) {
        return await adapter.extractCaptions({ c, plain, normalize, safeURL, fetchText, wbiSign });
      }
      const trackEls=[...(video?.querySelectorAll('track[src]')||[])].filter(t=>/^(?:subtitles|captions)$/i.test(t.kind||'subtitles'));
      for(const el of trackEls.slice(0,3)){
        try{const vtt=await fetchText(el.getAttribute('src'),'subtitle');const rows=parseVtt(vtt);if(rows.length){c.source='HTML VTT track';c.trackLabel=String(el.label||el.srclang||'').slice(0,60);return normalize(rows);}}catch{}
      }
      throw new Error('此站点暂无已加载字幕；未启用音频转录');
    })().then(cues=>{if(c.controller.signal.aborted)throw new Error('字幕读取已停止');c.cues=cues;c.status=(cues.length||c.chapters.length)?'ready':'unavailable';})
      .catch(err=>{c.status='unavailable';c.error=String(err?.message||'')||'现成字幕不可用、请求被拒绝或已超时；不自动重试，不启用转录。';})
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
  const docURLKey = (raw) => {
    try {
      const u = new URL(String(raw || location.href), location.href);
      return u.origin + u.pathname + u.search;
    } catch {
      return String(raw || '').split('#')[0];
    }
  };
  const ensureSelectionAssist = (lang) => {
    const requestedEn = lang === 'en';
    if (state.selectionAssist && state.selectionAssist.host.isConnected) {
      state.selectionAssist.syncURL?.();
      if (lang) state.selectionAssist.setLang(requestedEn);
      return state.selectionAssist;
    }
    state.selectionAssist?.dispose(); state.selectionAssist = null;
    let boundDocKey = docURLKey(location.href);
    let isEn = requestedEn;
    const defaultLabel = () => (isEn ? 'Add' : '加入 SafaPi');
    const askLabel = () => (isEn ? 'Ask AI' : '问 AI');
    const txLabel = () => (isEn ? 'Translate' : '翻译');
    const doneLabel = () => (isEn ? 'Added to SafaPi' : '已加入 SafaPi');
    const askedLabel = () => (isEn ? 'Opening AI…' : '已带入提问');
    const txLoadingLabel = () => (isEn ? 'Translating…' : '正在翻译…');
    const host = document.createElement('div');
    host.setAttribute('data-safapi-overlay', 'selection');
    host.style.cssText = 'all:initial;position:absolute;top:0;left:0;width:0;height:0;pointer-events:none;z-index:2147483647;';
    const shadow = typeof host.attachShadow === 'function' ? host.attachShadow({mode: 'open'}) : host;
    const styleEl = document.createElement('style');
    styleEl.textContent = `
      .btn{position:absolute;left:0;top:0;pointer-events:auto;display:none;align-items:center;gap:2px;padding:3px 5px;border-radius:999px;border:1px solid rgba(15,23,42,0.16);background:rgba(255,255,255,0.98);color:#111827;font:600 12px/1.3 -apple-system,BlinkMacSystemFont,"PingFang SC","Helvetica Neue",sans-serif;cursor:pointer;box-shadow:0 6px 18px rgba(15,23,42,0.16);user-select:none;white-space:nowrap;will-change:transform,opacity;}
      .btn.show{display:inline-flex;}
      .btn.done{background:rgba(209,250,229,0.98);border-color:rgba(5,150,105,0.45);color:#065f46;}
      .seg{display:inline-flex;align-items:center;gap:5px;border:0;background:transparent;color:inherit;font:inherit;padding:3px 7px;border-radius:999px;cursor:pointer;}
      .seg:hover{background:rgba(15,23,42,0.07);}
      .sep{width:1px;height:13px;background:rgba(15,23,42,0.14);flex:none;}
      @media (prefers-color-scheme: dark){
        .btn{background:rgba(30,41,59,0.98);color:#f8fafc;border-color:rgba(148,163,184,0.28);box-shadow:0 6px 20px rgba(0,0,0,0.45);}
        .btn.done{background:rgba(6,78,59,0.98);border-color:rgba(52,211,153,0.45);color:#d1fae5;}
        .seg:hover{background:rgba(255,255,255,0.10);}
        .sep{background:rgba(148,163,184,0.24);}
      }
      .pi{display:inline-flex;align-items:center;justify-content:center;width:16px;height:16px;border-radius:50%;background:#ef4444;color:#fff;font-size:10px;font-weight:700;}
    `;
    const btn = document.createElement('div');
    btn.setAttribute('role', 'toolbar');
    btn.className = 'btn';
    const stageBtn = document.createElement('button');
    stageBtn.type = 'button';
    stageBtn.className = 'seg seg-stage';
    const pi = document.createElement('span');
    pi.className = 'pi';
    pi.textContent = 'π';
    const label = document.createElement('span');
    label.textContent = defaultLabel();
    stageBtn.append(pi, label);

    const sep1 = document.createElement('span');
    sep1.className = 'sep';
    const askBtn = document.createElement('button');
    askBtn.type = 'button';
    askBtn.className = 'seg seg-ask';
    askBtn.textContent = askLabel();

    const sep2 = document.createElement('span');
    sep2.className = 'sep';
    const txBtn = document.createElement('button');
    txBtn.type = 'button';
    txBtn.className = 'seg seg-tx';
    txBtn.textContent = txLabel();

    btn.append(stageBtn, sep1, askBtn, sep2, txBtn);
    shadow.append(styleEl, btn);
    (document.documentElement || document.body).appendChild(host);

    let currentText = '';
    let currentRect = null;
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
      label.textContent = defaultLabel();
      askBtn.textContent = askLabel();
      txBtn.textContent = txLabel();
      sep1.style.display = ''; askBtn.style.display = '';
      sep2.style.display = ''; txBtn.style.display = '';
      currentText = '';
      currentRect = null;
      currentAnchorEl = null;
    };
    const overlapsRects = (x, y, w, h, rects) => rects.some(r =>
      x < r.right - 1 && x + w > r.left + 1 && y < r.bottom - 1 && y + h > r.top + 1
    );
    const update = () => {
      showTimer = 0;
      showIsRaf = false;
      const nowKey = docURLKey(location.href);
      if (nowKey !== boundDocKey) {
        boundDocKey = nowKey;
        if (state.pendingSelection && docURLKey(state.pendingSelection.url) !== nowKey) {
          state.pendingSelection = null;
        }
      }
      if (doneTimer) { clearTimeout(doneTimer); doneTimer = 0; }
      const found = readSafeSelection();
      if (!found || (found.rect.width === 0 && found.rect.height === 0)) { hide(); return; }
      currentText = found.text;
      currentAnchorEl = found.anchorEl;
      const scrollX = window.scrollX ?? window.pageXOffset ?? 0;
      const scrollY = window.scrollY ?? window.pageYOffset ?? 0;
      currentRect = {
        left: Math.round(found.rect.left),
        top: Math.round(found.rect.top),
        bottom: Math.round(found.rect.bottom),
        width: Math.round(found.rect.width),
        scrollX: Math.round(scrollX),
        scrollY: Math.round(scrollY),
      };
      btn.className = 'btn show';
      label.textContent = defaultLabel();
      askBtn.textContent = askLabel();
      txBtn.textContent = txLabel();
      sep1.style.display = ''; askBtn.style.display = '';
      sep2.style.display = ''; txBtn.style.display = '';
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
    const commitSelection = (action) => {
      const liveFound = readSafeSelection();
      const captured = currentText || liveFound?.text || '';
      if (!captured) { hide(); return; }
      const rect = currentRect || (liveFound ? {
        left: Math.round(liveFound.rect.left),
        top: Math.round(liveFound.rect.top),
        bottom: Math.round(liveFound.rect.bottom),
        width: Math.round(liveFound.rect.width),
        scrollX: Math.round(window.scrollX ?? window.pageXOffset ?? 0),
        scrollY: Math.round(window.scrollY ?? window.pageYOffset ?? 0),
      } : undefined);
      state.pendingSelection = {
        id: crypto.randomUUID(),
        text: captured.slice(0, 8000),
        title: document.title.slice(0, 240),
        url: location.href,
        documentId: state.documentId,
        action,
        rect,
        createdAt: Date.now(),
      };
      btn.className = 'btn show done';
      label.textContent = action === 'ask' ? askedLabel() : (action === 'translate' ? txLoadingLabel() : doneLabel());
      sep1.style.display = 'none'; askBtn.style.display = 'none';
      sep2.style.display = 'none'; txBtn.style.display = 'none';
      if (doneTimer) clearTimeout(doneTimer);
      doneTimer = setTimeout(() => { doneTimer = 0; hide(); }, 1200);
    };
    btn.addEventListener('mousedown', ev => { ev.preventDefault(); ev.stopPropagation(); });
    askBtn.addEventListener('click', ev => { ev.preventDefault(); ev.stopPropagation(); commitSelection('ask'); });
    txBtn.addEventListener('click', ev => { ev.preventDefault(); ev.stopPropagation(); commitSelection('translate'); });
    btn.addEventListener('click', ev => { ev.preventDefault(); ev.stopPropagation(); commitSelection('stage'); });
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
    const setLang = (nextEn) => {
      isEn = Boolean(nextEn);
      if (!btn.classList.contains('done')) {
        label.textContent = defaultLabel();
        askBtn.textContent = askLabel();
        txBtn.textContent = txLabel();
      }
    };
    const syncURL = () => {
      boundDocKey = docURLKey(location.href);
    };
    const assist = {get url() { return location.href; }, host, btn, update, dispose, setLang, syncURL};
    state.selectionAssist = assist;
    return assist;
  };
  const showSelectionTranslationBubble = (payload) => {
    state.selectionTranslation?.dispose(); state.selectionTranslation = null;
    const isEn = payload.lang === 'en';
    const host = document.createElement('div');
    host.setAttribute('data-safapi-overlay', 'selection-translation');
    host.style.cssText = 'all:initial;position:absolute;top:0;left:0;width:0;height:0;pointer-events:none;z-index:2147483647;';
    const shadow = typeof host.attachShadow === 'function' ? host.attachShadow({mode: 'open'}) : host;
    const st = document.createElement('style');
    st.textContent = `
      .card{position:absolute;pointer-events:auto;width:330px;max-width:calc(100vw - 24px);padding:11px 13px;border-radius:12px;border:1px solid rgba(15,23,42,0.14);background:rgba(255,255,255,0.98);color:#111827;box-shadow:0 12px 32px rgba(15,23,42,0.18);font:400 13px/1.55 -apple-system,BlinkMacSystemFont,"PingFang SC","Helvetica Neue",sans-serif;}
      .head{display:flex;align-items:center;justify-content:space-between;gap:8px;margin-bottom:6px;font-size:11.5px;font-weight:600;color:#475569;}
      .brand{display:inline-flex;align-items:center;gap:5px;}
      .pi{display:inline-flex;align-items:center;justify-content:center;width:15px;height:15px;border-radius:50%;background:#ef4444;color:#fff;font-size:9.5px;font-weight:700;}
      .close{border:none;background:transparent;color:#64748b;cursor:pointer;font-size:15px;line-height:1;padding:0 3px;}
      .body{max-height:210px;overflow:auto;white-space:pre-wrap;word-break:break-word;}
      .foot{display:flex;align-items:center;gap:8px;margin-top:9px;padding-top:8px;border-top:1px solid rgba(15,23,42,0.08);}
      .act{border:1px solid rgba(15,23,42,0.14);background:#f8fafc;color:#0f172a;border-radius:999px;font:600 11.5px/1.2 inherit;padding:4px 10px;cursor:pointer;}
      .act.primary{background:#0b6cff;border-color:#0b6cff;color:#fff;}
      @media (prefers-color-scheme: dark){
        .card{background:rgba(24,33,47,0.98);color:#f1f5f9;border-color:rgba(148,163,184,0.28);box-shadow:0 12px 34px rgba(0,0,0,0.48);}
        .head{color:#94a3b8;}
        .foot{border-top-color:rgba(148,163,184,0.18);}
        .act{background:#0f172a;color:#e2e8f0;border-color:rgba(148,163,184,0.28);}
        .act.primary{background:#2563eb;border-color:#2563eb;color:#fff;}
      }
    `;
    const card = document.createElement('div');
    card.className = 'card';
    const vw = window.innerWidth || 1280;
    const vh = window.innerHeight || 800;
    const sx = window.scrollX ?? window.pageXOffset ?? 0;
    const sy = window.scrollY ?? window.pageYOffset ?? 0;
    const rect = payload.rect || {left: 80, top: 100, bottom: 130, width: 220};
    const cardW = 330;
    const leftClient = Math.max(12, Math.min(vw - cardW - 12, Number(rect.left || 80)));
    const topClient = Math.max(12, Math.min(vh - 180, Number(rect.bottom || 120) + 10));
    card.style.left = Math.round(leftClient + sx) + 'px';
    card.style.top = Math.round(topClient + sy) + 'px';

    const head = document.createElement('div');
    head.className = 'head';
    const brand = document.createElement('span');
    brand.className = 'brand';
    const pi = document.createElement('span');
    pi.className = 'pi';
    pi.textContent = 'π';
    const title = document.createElement('span');
    title.textContent = isEn ? 'SafaPi Translation' : 'SafaPi 划词翻译';
    brand.append(pi, title);
    const close = document.createElement('button');
    close.type = 'button';
    close.className = 'close';
    close.textContent = '×';
    head.append(brand, close);

    const body = document.createElement('div');
    body.className = 'body';
    body.textContent = String(payload.translatedText || '');

    const foot = document.createElement('div');
    foot.className = 'foot';
    const copyBtn = document.createElement('button');
    copyBtn.type = 'button';
    copyBtn.className = 'act';
    copyBtn.textContent = isEn ? 'Copy' : '复制';
    const askBtn = document.createElement('button');
    askBtn.type = 'button';
    askBtn.className = 'act primary';
    askBtn.textContent = isEn ? 'Ask SafaPi' : '问 SafaPi';
    foot.append(copyBtn, askBtn);

    card.append(head, body, foot);
    shadow.append(st, card);
    (document.documentElement || document.body).appendChild(host);

    const dispose = () => {
      document.removeEventListener('mousedown', onDocDown, true);
      document.removeEventListener('keydown', onKey, true);
      host.remove();
      if (state.selectionTranslation === bubble) state.selectionTranslation = null;
    };
    const onDocDown = ev => { if (ev.target !== host && !host.contains?.(ev.target)) dispose(); };
    const onKey = ev => { if (ev.key === 'Escape') dispose(); };
    close.addEventListener('click', dispose);
    copyBtn.addEventListener('click', () => {
      navigator.clipboard?.writeText(String(payload.translatedText || '')).catch(() => {});
      copyBtn.textContent = isEn ? 'Copied' : '已复制';
      setTimeout(() => { copyBtn.textContent = isEn ? 'Copy' : '复制'; }, 1200);
    });
    askBtn.addEventListener('click', () => {
      const srcText = String(payload.sourceText || '').trim();
      if (srcText) {
        state.pendingSelection = {
          id: crypto.randomUUID(),
          text: srcText.slice(0, 8000),
          title: document.title.slice(0, 240),
          url: location.href,
          documentId: state.documentId,
          action: 'ask',
          createdAt: Date.now(),
        };
      }
      dispose();
    });
    document.addEventListener('mousedown', onDocDown, true);
    document.addEventListener('keydown', onKey, true);
    const bubble = {dispose};
    state.selectionTranslation = bubble;
  };
  if (request.operation === 'selection_clear') {
    state.selectionAssist?.dispose(); state.selectionAssist = null; state.selectionTranslation?.dispose(); state.selectionTranslation = null; state.pendingSelection = null;
    return JSON.stringify({cleared: true, url: location.href, documentId: state.documentId});
  }
  if (request.operation === 'selection_ack') {
    if (state.pendingSelection && (!request.id || state.pendingSelection.id === request.id)) {
      state.pendingSelection = null;
      return JSON.stringify({acked: true});
    }
    return JSON.stringify({acked: false});
  }
  if (request.operation === 'selection_translation_show') {
    showSelectionTranslationBubble(request);
    return JSON.stringify({shown: true, url: location.href, documentId: state.documentId});
  }
  if (request.operation === 'selection_take') {
    if (request.ensureAssist === true && document.body) ensureSelectionAssist(request.lang);
    const pending = state.pendingSelection;
    const sameDoc = pending && docURLKey(pending.url) === docURLKey(location.href);
    if (pending && sameDoc && Date.now() - pending.createdAt <= 60000) {
      if (request.peek !== true) state.pendingSelection = null;
      return JSON.stringify({found: true, source: 'pill', ...pending});
    }
    if (pending && (!sameDoc || Date.now() - pending.createdAt > 60000)) {
      state.pendingSelection = null;
    }
    if (request.includeLive === true) {
      const live = readSafeSelection();
      if (live) {
        return JSON.stringify({found: true, source: 'live', action: 'stage', id: crypto.randomUUID(), text: live.text, title: document.title.slice(0, 240), url: location.href, documentId: state.documentId, createdAt: Date.now()});
      }
    }
    return JSON.stringify({found: false, url: location.href, documentId: state.documentId});
  }
  const isWeReadReaderPage = () => {
    const host = location.hostname.toLowerCase();
    return hostMatches(host, 'weread.qq.com') && /^\/web\/reader\//.test(location.pathname);
  };
  const resolveOpaqueBackground = el => {
    let cur = el;
    while (cur && cur.nodeType === 1) {
      try {
        const bg = getComputedStyle(cur).backgroundColor;
        if (bg && bg !== 'transparent' && bg !== 'rgba(0, 0, 0, 0)') return bg;
      } catch {}
      cur = cur.parentElement;
    }
    return 'rgb(255, 255, 255)';
  };
  const weReadCanvasId = canvas => {
    if (!state.canvasIds.has(canvas)) {
      const cid = 'canvas_' + (state.canvasSeq++);
      state.canvasIds.set(canvas, cid);
      state.canvasSurfaces.set(cid, canvas);
    }
    const existing = state.canvasIds.get(canvas);
    state.canvasSurfaces.set(existing, canvas);
    return existing;
  };
  const findWeReadReadingCanvases = () => {
    for (const [cid, node] of state.canvasSurfaces) {
      if (!node || !node.isConnected) state.canvasSurfaces.delete(cid);
    }
    const vw = window.innerWidth || document.documentElement?.clientWidth || 1280;
    const vh = window.innerHeight || document.documentElement?.clientHeight || 800;
    const raw = [...document.querySelectorAll('.wr_canvasContainer canvas, .readerChapterContent canvas')];
    const seen = new Set();
    const candidates = [];
    for (const c of raw) {
      if (seen.has(c) || c.closest('[data-safapi-overlay]') || !visible(c)) continue;
      seen.add(c);
      if ((c.width || 0) < 80 || (c.height || 0) < 80) continue;
      const r = typeof c.getBoundingClientRect === 'function' ? c.getBoundingClientRect() : {left: 0, top: 0, right: 0, bottom: 0, width: 0, height: 0};
      if (r.width < 80 || r.height < 80) continue;
      const visLeft = Math.max(0, r.left);
      const visTop = Math.max(0, r.top);
      const visRight = Math.min(vw, r.right);
      const visBottom = Math.min(vh, r.bottom);
      const visW = visRight - visLeft;
      const visH = visBottom - visTop;
      if (visW < 40 || visH < 40) continue;
      candidates.push({
        canvas: c,
        surfaceId: weReadCanvasId(c),
        rect: {left: r.left, top: r.top, right: r.right, bottom: r.bottom, width: r.width, height: r.height},
        clipInCanvas: {
          left: Math.max(0, visLeft - r.left),
          top: Math.max(0, visTop - r.top),
          width: Math.min(r.width, visW),
          height: Math.min(r.height, visH),
        },
        viewportRect: {left: visLeft, top: visTop, width: visW, height: visH},
      });
    }
    candidates.sort((a, b) => {
      const vOverlap = Math.min(a.rect.bottom, b.rect.bottom) - Math.max(a.rect.top, b.rect.top);
      const minH = Math.min(a.rect.height, b.rect.height);
      if (minH > 0 && vOverlap > minH * 0.45 && Math.abs(a.rect.left - b.rect.left) > 10) {
        return a.rect.left - b.rect.left;
      }
      if (Math.abs(a.rect.top - b.rect.top) > 10) return a.rect.top - b.rect.top;
      return a.rect.left - b.rect.left;
    });
    return candidates.slice(0, 4);
  };
  const readWeReadCatalog = () => {
    const items = [...document.querySelectorAll('.readerCatalog_list_item')];
    const activeIndex = items.findIndex(el => /selected|active|current/i.test(String(el.className || '')));
    const catalog = items.slice(0, 80).map(el => text(el).replace(/\s+/g, ' ').trim()).filter(Boolean);
    const activeTitle = activeIndex >= 0 ? text(items[activeIndex]).replace(/\s+/g, ' ').trim() : '';
    return {chapterIndex: activeIndex, activeTitle, catalog};
  };
  const findWeReadPagerButtons = () => {
    const isEnabledBtn = el => !!(el && visible(el) && !el.disabled && !/disabled/i.test(String(el.className || '')) && el.getAttribute('aria-disabled') !== 'true');
    const nextBtn = document.querySelector('.renderTarget_pager_button_right');
    const prevBtn = document.querySelector('.renderTarget_pager_button:not(.renderTarget_pager_button_right)');
    return {
      prevBtn: isEnabledBtn(prevBtn) ? prevBtn : null,
      nextBtn: isEnabledBtn(nextBtn) ? nextBtn : null,
    };
  };
  const findWeReadVerticalScrollContainer = () => {
    const docEl = document.scrollingElement || document.documentElement || document.body;
    const winVh = window.innerHeight || document.documentElement?.clientHeight || 800;
    const winSh = Math.max(docEl?.scrollHeight || 0, document.body?.scrollHeight || 0);
    if (winSh > winVh + 40) return null;
    for (const sel of ['.readerChapterContent_container', '.app_content', '.readerChapterContent']) {
      const el = document.querySelector(sel);
      if (el && visible(el) && (el.scrollHeight || 0) > (el.clientHeight || 0) + 40) return el;
    }
    return null;
  };
  const computeCanvasFingerprint = (entries) => {
    const list = Array.isArray(entries) ? entries : findWeReadReadingCanvases();
    if (!list.length) return {fingerprint: '', taintedCount: 0};
    let h = 2166136261;
    let taintedCount = 0;
    const mix = n => { h = Math.imul(h ^ (n & 0xff), 16777619) >>> 0; };
    const mixStr = s => { for (let i = 0; i < s.length; i++) mix(s.charCodeAt(i)); };
    for (const item of list) {
      const c = item.canvas;
      mixStr(item.surfaceId + ':' + Math.round(item.rect.width) + 'x' + Math.round(item.rect.height) + '@' + Math.round(item.clipInCanvas.top) + ',' + Math.round(item.clipInCanvas.height));
      const testFp = c.getAttribute?.('data-safapi-test-fp');
      if (typeof testFp === 'string' && testFp.length) {
        if (testFp === 'TAINTED') { taintedCount++; continue; }
        mixStr('|' + testFp);
        continue;
      }
      try {
        const off = document.createElement('canvas');
        off.width = 16; off.height = 16;
        const octx = off.getContext?.('2d');
        if (!octx) continue;
        octx.fillStyle = resolveOpaqueBackground(c);
        octx.fillRect(0, 0, 16, 16);
        const sx = (item.clipInCanvas.left / item.rect.width) * c.width;
        const sy = (item.clipInCanvas.top / item.rect.height) * c.height;
        const sw = Math.max(1, (item.clipInCanvas.width / item.rect.width) * c.width);
        const sh = Math.max(1, (item.clipInCanvas.height / item.rect.height) * c.height);
        octx.drawImage(c, sx, sy, sw, sh, 0, 0, 16, 16);
        const data = octx.getImageData(0, 0, 16, 16).data;
        for (let i = 0; i < data.length; i += 4) {
          const lum = (data[i] * 77 + data[i + 1] * 150 + data[i + 2] * 29) >> 8;
          mix(lum);
        }
      } catch {
        taintedCount++;
      }
    }
    return {fingerprint: 'wr_' + h.toString(16).padStart(8, '0') + '_' + list.length, taintedCount};
  };
  const getCanvasReaderSummary = (precomputedEntries) => {
    if (!isWeReadReaderPage()) return null;
    const entries = Array.isArray(precomputedEntries) ? precomputedEntries : findWeReadReadingCanvases();
    if (!entries.length) return null;
    const cat = readWeReadCatalog();
    const bookTitle = (text(document.querySelector('.readerTopBar_title_link')) || document.title || '').replace(/\s+/g, ' ').trim().slice(0, 160);
    const chapterTitle = (
      text(document.querySelector('.renderTargetPageInfo_header_chapterTitle'))
      || text(document.querySelector('.readerTopBar_title_chapter'))
      || cat.activeTitle
      || ''
    ).replace(/\s+/g, ' ').trim().slice(0, 200);
    const pageInfo = [...document.querySelectorAll('.renderTargetPageInfo')]
      .map(el => text(el).replace(/\s+/g, ' ').trim()).filter(Boolean).join(' / ').slice(0, 80);
    const layoutMode = document.querySelector('.wr_horizontalReader') ? 'horizontal' : 'vertical';
    const {prevBtn, nextBtn} = findWeReadPagerButtons();
    const fpInfo = computeCanvasFingerprint(entries);
    const vContainer = layoutMode === 'vertical' ? findWeReadVerticalScrollContainer() : null;
    const docEl = document.scrollingElement || document.documentElement || document.body;
    const winVh = window.innerHeight || document.documentElement?.clientHeight || 800;
    const winSh = Math.max(docEl?.scrollHeight || 0, document.body?.scrollHeight || 0);
    const scrollY = Math.round(vContainer ? (vContainer.scrollTop || 0) : (window.scrollY ?? docEl?.scrollTop ?? 0));
    const viewportHeight = Math.round(vContainer ? (vContainer.clientHeight || winVh) : winVh);
    const scrollHeight = Math.round(vContainer ? (vContainer.scrollHeight || viewportHeight) : Math.max(winSh, viewportHeight));
    return {
      site: 'weread',
      bookTitle,
      chapterTitle,
      chapterIndex: cat.chapterIndex,
      catalog: cat.catalog,
      pageInfo,
      layoutMode,
      fingerprint: fpInfo.fingerprint,
      tainted: fpInfo.taintedCount >= entries.length,
      taintedCount: fpInfo.taintedCount,
      surfaceCount: entries.length,
      hasPrevPage: !!prevBtn,
      hasNextPage: !!nextBtn,
      scrollY,
      viewportHeight,
      scrollHeight,
      surfaces: entries.map((e, idx) => ({
        surfaceId: e.surfaceId,
        index: idx,
        canvasWidth: Math.round(e.rect.width * 10) / 10,
        canvasHeight: Math.round(e.rect.height * 10) / 10,
        clipInCanvas: {
          left: Math.round(e.clipInCanvas.left * 10) / 10,
          top: Math.round(e.clipInCanvas.top * 10) / 10,
          width: Math.round(e.clipInCanvas.width * 10) / 10,
          height: Math.round(e.clipInCanvas.height * 10) / 10,
        },
        viewportRect: {
          left: Math.round(e.viewportRect.left * 10) / 10,
          top: Math.round(e.viewportRect.top * 10) / 10,
          width: Math.round(e.viewportRect.width * 10) / 10,
          height: Math.round(e.viewportRect.height * 10) / 10,
        },
      })),
    };
  };
  if (request.operation === 'canvas_capture') {
    if (request.url && request.url !== location.href) throw new Error('页面已变化，请重新读取');
    if (request.documentId && request.documentId !== state.documentId) throw new Error('页面文档已刷新，请重新读取');
    const entries = findWeReadReadingCanvases();
    const summary = getCanvasReaderSummary(entries);
    if (!summary) {
      return JSON.stringify({url: location.href, documentId: state.documentId, canvasReader: null, surfaces: []});
    }
    const maxEdge = Math.min(2000, Math.max(800, Number(request.maxEdge) || 1560));
    const surfaces = entries.map((e, idx) => {
      const c = e.canvas;
      const base = {
        surfaceId: e.surfaceId,
        index: idx,
        canvasWidth: Math.round(e.rect.width * 10) / 10,
        canvasHeight: Math.round(e.rect.height * 10) / 10,
        clipInCanvas: {
          left: Math.round(e.clipInCanvas.left * 10) / 10,
          top: Math.round(e.clipInCanvas.top * 10) / 10,
          width: Math.round(e.clipInCanvas.width * 10) / 10,
          height: Math.round(e.clipInCanvas.height * 10) / 10,
        },
        viewportRect: {
          left: Math.round(e.viewportRect.left * 10) / 10,
          top: Math.round(e.viewportRect.top * 10) / 10,
          width: Math.round(e.viewportRect.width * 10) / 10,
          height: Math.round(e.viewportRect.height * 10) / 10,
        },
      };
      const testImg = c.getAttribute?.('data-safapi-test-image');
      if (typeof testImg === 'string' && testImg.length) {
        if (testImg === 'TAINTED') return {...base, tainted: true, dataURL: null};
        return {...base, tainted: false, dataURL: testImg};
      }
      try {
        const sx = (e.clipInCanvas.left / e.rect.width) * c.width;
        const sy = (e.clipInCanvas.top / e.rect.height) * c.height;
        const sw = Math.max(1, (e.clipInCanvas.width / e.rect.width) * c.width);
        const sh = Math.max(1, (e.clipInCanvas.height / e.rect.height) * c.height);
        const scale = Math.min(1, maxEdge / Math.max(sw, sh));
        const dw = Math.max(1, Math.round(sw * scale));
        const dh = Math.max(1, Math.round(sh * scale));
        const out = document.createElement('canvas');
        out.width = dw; out.height = dh;
        const octx = out.getContext?.('2d');
        if (!octx) return {...base, tainted: true, dataURL: null};
        octx.fillStyle = resolveOpaqueBackground(c);
        octx.fillRect(0, 0, dw, dh);
        octx.drawImage(c, sx, sy, sw, sh, 0, 0, dw, dh);
        const dataURL = out.toDataURL('image/jpeg', 0.86);
        if (typeof dataURL !== 'string' || !dataURL.startsWith('data:image/')) {
          return {...base, tainted: true, dataURL: null};
        }
        return {...base, tainted: false, dataURL};
      } catch {
        return {...base, tainted: true, dataURL: null};
      }
    });
    const taintedNow = surfaces.filter(s => s.tainted).length;
    summary.taintedCount = taintedNow;
    summary.tainted = surfaces.length > 0 && taintedNow >= surfaces.length;
    return JSON.stringify({url: location.href, documentId: state.documentId, canvasReader: summary, surfaces});
  }
  if (request.operation === 'canvas_chapter_step') {
    if (request.url !== location.href || request.documentId !== state.documentId) throw new Error('页面已变化，停止章节扫描');
    if (!isWeReadReaderPage()) throw new Error('当前页面不是微信读书阅读页');
    const act = String(request.action || 'status');
    if (act === 'status') {
      return JSON.stringify({stepped: false, url: location.href, documentId: state.documentId, canvasReader: getCanvasReaderSummary()});
    }
    if (act === 'next' || act === 'prev') {
      const {prevBtn, nextBtn} = findWeReadPagerButtons();
      const btn = act === 'next' ? nextBtn : prevBtn;
      if (!btn) {
        return JSON.stringify({stepped: false, reason: 'no_button', url: location.href, documentId: state.documentId, canvasReader: getCanvasReaderSummary()});
      }
      btn.click();
      return JSON.stringify({stepped: true, action: act, url: location.href, documentId: state.documentId, canvasReader: getCanvasReaderSummary()});
    }
    if (act === 'scroll_to') {
      const targetY = Math.max(0, Number(request.y) || 0);
      const vContainer = findWeReadVerticalScrollContainer();
      if (vContainer) {
        vContainer.scrollTop = Math.min(vContainer.scrollHeight || targetY, targetY);
      } else {
        window.scrollTo({top: targetY, behavior: 'instant'});
      }
      return JSON.stringify({stepped: true, action: act, url: location.href, documentId: state.documentId, canvasReader: getCanvasReaderSummary()});
    }
    throw new Error('不支持的章节翻页动作');
  }
  if (['prepare_reading','reading_status','reading_cancel'].includes(request.operation)) {
    if (request.operation==='reading_cancel') {
      state.reading?.observer?.disconnect(); state.reading=null; state.timeline?.dispose(); state.timeline=null; state.highlights?.dispose(); state.highlights=null; state.danmaku?.dispose(); state.danmaku=null; state.selectionAssist?.dispose(); state.selectionAssist=null; state.selectionTranslation?.dispose(); state.selectionTranslation=null; state.translation?.dispose?.(); state.translation=null; state.pendingSelection=null;
      return JSON.stringify({cancelled:true});
    }
    const root = resolveReadingRoot(request.siteExtract);
    if(!root)return JSON.stringify({url:location.href,documentId:state.documentId,status:'waiting',waitingReason:'document_loading',readyState:document.readyState});
    const baseExcluded='form,input,textarea,select,[contenteditable="true"],[role="textbox"],nav,aside,script,style,noscript,iframe,.giscus,.giscus-frame,[aria-hidden="true"],video,audio,.ytp-caption-window-container,.bpx-player-subtitle-panel,[data-safapi-overlay]';
    const extraExcluded=safeExcludeSelectors(request.siteExtract?.excludeSelectors);
    const excluded=extraExcluded.length ? baseExcluded+','+extraExcluded.join(',') : baseExcluded;
    const observerIgnored=excluded+',relative-time,tool-tip,[role="tooltip"],.tooltipped,[aria-live],turbo-progress-bar,notification-indicator,react-partial[partial-name*="hovercard"]';
    const docKey=location.origin+location.pathname+location.search;
    if(!state.reading || state.reading.key!==docKey || state.reading.root!==root) {
      state.reading?.observer?.disconnect();
      const initialChangedAt=document.readyState==='complete'?Date.now()-2000:Date.now();
      const r={key:docKey,root,preparationId:crypto.randomUUID(),revision:0,changedAt:initialChangedAt,prepared:null,extractions:0};
      const isOverlayMutation = m => {
        const el = m.target?.nodeType === Node.ELEMENT_NODE ? m.target : m.target?.parentElement;
        if (!el || el.closest(observerIgnored)) return true;
        if (m.type === 'attributes' && String(m.attributeName || '').startsWith('data-safapi-')) return true;
        if (m.type === 'childList') {
          const changed = [...(m.addedNodes || []), ...(m.removedNodes || [])];
          if (changed.length > 0 && changed.every(n => n?.nodeType === Node.ELEMENT_NODE && n.hasAttribute?.('data-safapi-overlay'))) {
            return true;
          }
        }
        return false;
      };
      r.observer=new MutationObserver(records=>{
        if(records.slice(0,100).some(m=>!isOverlayMutation(m))){r.revision++;r.changedAt=Date.now();}
      });
      r.observer.observe(root,{subtree:true,childList:true,characterData:true,attributes:true,attributeFilter:['hidden','aria-hidden','aria-expanded']});
      state.reading=r;
    }
    const r=state.reading;
    const status=()=>({url:location.href,documentId:state.documentId,preparationId:r.preparationId,revision:r.revision,quietMs:Date.now()-r.changedAt,extractions:r.extractions,activeHighlights:state.highlights?state.highlights.items.length:0});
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
    if (document.body) ensureSelectionAssist(request.lang);
    const siteFields=extractSiteFields(request.siteExtract);
    const activeAdapterId=activeSiteAdapter()?.id||undefined;
    const canvasReader=isWeReadReaderPage()&&r.prepared.characters<120?getCanvasReaderSummary():undefined;
    return JSON.stringify({...r.prepared,...status(),readyState:document.readyState,video:video?{elementId:id(video),currentTime:video.currentTime,duration:Number.isFinite(video.duration)&&video.duration>0?video.duration:null,paused:video.paused}:null,videoLearningMetadata:video?videoLearningMetadata():undefined,siteFields,activeAdapterId,canvasReader});
  }
  if (request.operation === 'highlights_clear') {
    state.highlights?.dispose(); state.highlights = null;
    return JSON.stringify({cleared: true, url: location.href, documentId: state.documentId});
  }
  if (request.operation === 'highlights_set') {
    if (request.url !== location.href || request.documentId !== state.documentId) throw new Error('页面已变化，请重新读取后高亮');
    if (!Array.isArray(request.items) || request.items.length > 8) throw new Error('高亮数量超限或格式无效');
    const normalizeSpace = v => String(v || '').replace(/\s+/g, ' ').trim();
    const isEn = request.lang === 'en';
    const kinds = {
      key: {label: isEn ? 'Key' : '重点', bg: 'rgba(251,191,36,0.22)', chipBg: 'rgba(254,243,199,0.96)', border: 'rgba(217,119,6,0.65)', text: '#92400e', dot: '#d97706'},
      caution: {label: isEn ? 'Caution' : '注意', bg: 'rgba(248,113,113,0.20)', chipBg: 'rgba(254,226,226,0.96)', border: 'rgba(220,38,38,0.62)', text: '#991b1b', dot: '#dc2626'},
      concept: {label: isEn ? 'Concept' : '概念', bg: 'rgba(129,140,248,0.20)', chipBg: 'rgba(224,231,255,0.96)', border: 'rgba(79,70,229,0.62)', text: '#3730a3', dot: '#4f46e5'},
      takeaway: {label: isEn ? 'Takeaway' : '结论', bg: 'rgba(52,211,153,0.20)', chipBg: 'rgba(209,250,229,0.96)', border: 'rgba(5,150,105,0.62)', text: '#065f46', dot: '#059669'},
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
    const requestedCanvasFP = typeof request.canvasFingerprint === 'string' ? request.canvasFingerprint.trim() : '';
    const hasRequestedCanvasItems = request.items.some(raw => raw && typeof raw === 'object' && typeof raw.surfaceId === 'string' && Array.isArray(raw.rects));
    let boundCanvasFP = '';
    let boundChapterIdx = -1;
    if (hasRequestedCanvasItems) {
      const liveFP = computeCanvasFingerprint();
      if (requestedCanvasFP && liveFP.fingerprint && liveFP.fingerprint !== requestedCanvasFP) {
        throw new Error('书页已翻页或变化，请重新读取后高亮');
      }
      boundCanvasFP = liveFP.fingerprint || requestedCanvasFP;
      boundChapterIdx = readWeReadCatalog().chapterIndex;
    }
    const applied = [], seen = new Set();
    let skipped = 0;
    for (let i = 0; i < request.items.length; i++) {
      const raw = request.items[i];
      if (!raw || typeof raw !== 'object') { skipped++; continue; }
      const elementId = typeof raw.elementId === 'string' ? raw.elementId.trim() : '';
      const quote = normalizeSpace(raw.quote);
      const note = normalizeSpace(raw.note);
      const kind = typeof raw.kind === 'string' && kinds[raw.kind] ? raw.kind : 'key';
      if (quote.length < 4 || quote.length > 240 || !note || note.length > 140) { skipped++; continue; }
      if (typeof raw.surfaceId === 'string' && Array.isArray(raw.rects) && raw.rects.length) {
        const canvasEl = state.canvasSurfaces.get(raw.surfaceId);
        if (!canvasEl || !canvasEl.isConnected || !visible(canvasEl)) { skipped++; continue; }
        const validRects = raw.rects.slice(0, 32).filter(r =>
          r && Number.isFinite(r.left) && Number.isFinite(r.top) && Number.isFinite(r.width) && Number.isFinite(r.height)
          && r.width >= 2 && r.height >= 2
        ).map(r => ({left: Number(r.left), top: Number(r.top), width: Number(r.width), height: Number(r.height)}));
        if (!validRects.length) { skipped++; continue; }
        const cr = typeof canvasEl.getBoundingClientRect === 'function' ? canvasEl.getBoundingClientRect() : {width: 0, height: 0};
        const canvasSize = {
          width: Number(raw.canvasSize?.width) || cr.width || 1,
          height: Number(raw.canvasSize?.height) || cr.height || 1,
        };
        const dedup = raw.surfaceId + '\n' + elementId + '\n' + quote;
        if (seen.has(dedup)) continue;
        seen.add(dedup);
        applied.push({
          id: 'hl_' + (applied.length + 1),
          elementId,
          el: canvasEl,
          range: null,
          canvasSurfaceId: raw.surfaceId,
          canvasRects: validRects,
          canvasSize,
          quote,
          note,
          kind,
          palette: kinds[kind],
        });
        continue;
      }
      const el = state.nodes.get(elementId);
      if (!el || !el.isConnected || !visible(el) || el.closest(forbidden)) { skipped++; continue; }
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
      if (item.canvasRects && item.el) {
        const cr = typeof item.el.getBoundingClientRect === 'function' ? item.el.getBoundingClientRect() : null;
        if (!cr || cr.width < 10 || cr.height < 10) return [];
        const baseW = item.canvasSize?.width || cr.width;
        const baseH = item.canvasSize?.height || cr.height;
        if (Math.abs(cr.width - baseW) > Math.max(12, baseW * 0.04) || Math.abs(cr.height - baseH) > Math.max(12, baseH * 0.04)) {
          return [];
        }
        return item.canvasRects.map(r => ({
          left: cr.left + r.left,
          top: cr.top + r.top,
          right: cr.left + r.left + r.width,
          bottom: cr.top + r.top + r.height,
          width: r.width,
          height: r.height,
        }));
      }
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
        const label = typeof request.siteLabel === 'string' && request.siteLabel.trim()
          ? (isEn ? request.siteLabel.trim().slice(0, 24) + ' Highlights' : request.siteLabel.trim().slice(0, 24) + '重点提示')
          : (isEn ? 'Page Highlights' : '本页重点提示');
        title.textContent = label + ' (' + activeItems.length + ')';
        const clearBtn = document.createElement('button');
        clearBtn.type = 'button';
        clearBtn.className = 'clear-btn';
        clearBtn.textContent = isEn ? 'Clear' : '清除高亮';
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
            if (item.canvasRects) {
              const rects = getLineRects(item);
              if (rects.length) {
                const targetTop = rects[0].top + (window.scrollY ?? window.pageYOffset ?? 0);
                const vh = window.innerHeight || document.documentElement?.clientHeight || 800;
                if (rects[0].top < 40 || rects[0].bottom > vh - 40) {
                  window.scrollTo({top: Math.max(0, Math.round(targetTop - vh * 0.35)), behavior: 'smooth'});
                }
              }
            } else {
              if (typeof item.el.scrollIntoView === 'function') item.el.scrollIntoView({block: 'center', behavior: 'smooth'});
              if (typeof item.el.animate === 'function') {
                try { item.el.animate([{outline: '2px solid ' + item.palette.dot}, {outline: '2px solid transparent'}], {duration: 1400}); } catch {}
              }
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
      txt.textContent = isEn ? (activeItems.length === 1 ? '1 highlight' : (activeItems.length + ' highlights')) : ('已标 ' + activeItems.length + ' 处重点');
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
        const cssOK = !item.canvasRects && cssAppliedKinds.has(item.kind);
        for (const r of rects.slice(0, 24)) {
          const mark = document.createElement('div');
          if (cssOK) {
            mark.className = 'underline';
            mark.style.cssText = `left:${Math.round(r.left + scrollX)}px;top:${Math.round(r.bottom + scrollY - 2)}px;width:${Math.round(r.width)}px;background:${item.palette.border};`;
          } else {
            mark.className = 'rect';
            const borderRule = item.canvasRects ? `border-bottom:2px solid ${item.palette.border};box-sizing:border-box;` : '';
            mark.style.cssText = `left:${Math.round(r.left + scrollX)}px;top:${Math.round(r.top + scrollY)}px;width:${Math.round(r.width)}px;height:${Math.round(r.height)}px;background:${item.palette.bg};${borderRule}`;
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
        const preferRightMargin = Boolean(item.canvasRects && colBox.left > vw * 0.42 && colRight + 8 + badgeW <= vw - 6);
        if (preferRightMargin) {
          badgeLeftClient = colRight + 8;
          badgeTopClient = firstRect.top + Math.max(0, (firstRect.height - badgeH) / 2);
        } else if (colLeft - badgeW - 8 >= 6) {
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
    const hasCanvasItems = activeItems.some(item => Boolean(item.canvasRects));
    const canvasWatchTimers = new Set();
    let canvasPollInterval = 0;
    let canvasMutationObserver = null;
    const disposeCanvasHighlightsIfStale = () => {
      if (!hasCanvasItems || !state.highlights || state.highlights.host !== host) return;
      if (location.href !== boundURL) { state.highlights.dispose(); state.highlights = null; return; }
      for (const item of activeItems) {
        if (!item.canvasRects) continue;
        if (!item.el.isConnected || !visible(item.el)) {
          state.highlights.dispose(); state.highlights = null; return;
        }
        const cr = typeof item.el.getBoundingClientRect === 'function' ? item.el.getBoundingClientRect() : null;
        if (!cr || Math.abs(cr.width - item.canvasSize.width) > Math.max(12, item.canvasSize.width * 0.04)) {
          state.highlights.dispose(); state.highlights = null; return;
        }
      }
      if (boundChapterIdx >= 0 && readWeReadCatalog().chapterIndex !== boundChapterIdx) {
        state.highlights.dispose(); state.highlights = null; return;
      }
      if (boundCanvasFP) {
        const live = computeCanvasFingerprint();
        if (!live.fingerprint || live.fingerprint !== boundCanvasFP) {
          state.highlights.dispose(); state.highlights = null;
        }
      }
    };
    const scheduleCanvasValidityCheck = (delays = [140, 460]) => {
      if (!hasCanvasItems) return;
      for (const ms of delays) {
        const tid = setTimeout(() => {
          canvasWatchTimers.delete(tid);
          disposeCanvasHighlightsIfStale();
        }, ms);
        canvasWatchTimers.add(tid);
      }
    };
    const onCanvasKey = ev => {
      if (['ArrowLeft', 'ArrowRight', 'PageUp', 'PageDown', 'Space', ' '].includes(ev.key)) {
        scheduleCanvasValidityCheck([140, 450]);
      }
    };
    const onCanvasWheel = () => scheduleCanvasValidityCheck([180, 480]);
    const onCanvasResize = () => {
      scheduleAnnotations();
      if (hasCanvasItems) scheduleCanvasValidityCheck([120, 400]);
    };
    const onDocClick = ev => {
      if (ev.target === host) return;
      if (hasCanvasItems) scheduleCanvasValidityCheck([160, 480]);
      const sel = window.getSelection?.();
      if (sel && !sel.isCollapsed && String(sel.toString() || '').trim().length >= 2) return;
      if (Number.isFinite(ev.clientX) && Number.isFinite(ev.clientY)) {
        const hit = activeItems.find(item => {
          if (!item.el.isConnected) return false;
          if (!item.canvasRects && !item.el.contains?.(ev.target)) return false;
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
    window.addEventListener('resize', onCanvasResize, {passive: true});
    document.addEventListener('click', onDocClick);
    if (hasCanvasItems) {
      document.addEventListener('keydown', onCanvasKey, {capture: true, passive: true});
      window.addEventListener('wheel', onCanvasWheel, {capture: true, passive: true});
      if (typeof MutationObserver === 'function') {
        const watchRoot = document.querySelector('.wr_canvasContainer, .readerChapterContent') || document.body;
        if (watchRoot) {
          canvasMutationObserver = new MutationObserver(() => scheduleCanvasValidityCheck([120, 420]));
          canvasMutationObserver.observe(watchRoot, {subtree: true, childList: true, attributes: true, attributeFilter: ['width', 'height', 'style', 'class']});
        }
      }
      canvasPollInterval = setInterval(disposeCanvasHighlightsIfStale, 700);
    }

    const dispose = () => {
      if (rafId) {
        if (typeof cancelAnimationFrame === 'function') cancelAnimationFrame(rafId);
        else clearTimeout(rafId);
        rafId = 0;
      }
      for (const tid of canvasWatchTimers) clearTimeout(tid);
      canvasWatchTimers.clear();
      if (canvasPollInterval) { clearInterval(canvasPollInterval); canvasPollInterval = 0; }
      canvasMutationObserver?.disconnect();
      canvasMutationObserver = null;
      window.removeEventListener('resize', onCanvasResize);
      document.removeEventListener('click', onDocClick);
      if (hasCanvasItems) {
        document.removeEventListener('keydown', onCanvasKey, {capture: true});
        window.removeEventListener('wheel', onCanvasWheel, {capture: true});
      }
      if (useCssHighlights) {
        for (const k of cssAppliedKinds) { try { CSS.highlights.delete('safapi-' + k); } catch {} }
      }
      styleEl?.remove();
      host.remove();
    };
    state.highlights = {url: boundURL, documentId: state.documentId, canvasFingerprint: boundCanvasFP || undefined, items: applied.map(({id: hid, elementId, quote, note, kind}) => ({id: hid, elementId, quote, note, kind})), host, dispose};
    renderDock();
    renderAnnotations();
    return JSON.stringify({applied: applied.length, skipped, ids: applied.map(x => x.id), url: location.href, documentId: state.documentId, canvasFingerprint: boundCanvasFP || undefined});
  }
  const txExcludedBase = 'form,input,textarea,select,button,[contenteditable="true"],[role="textbox"],nav,aside,script,style,noscript,iframe,svg,canvas,pre,kbd,samp,math,.katex,.MathJax,[aria-hidden="true"],[data-safapi-overlay]';
  const ensureTranslationStore = () => {
    const docKey = docURLKey(location.href);
    if (!state.translation || state.translation.docKey !== docKey) {
      state.translation?.dispose?.();
      const dispose = () => {
        for (const node of document.querySelectorAll('safapi-tx[data-safapi-overlay="translation"]')) node.remove();
        for (const node of document.querySelectorAll('[data-safapi-tx-mode]')) node.removeAttribute('data-safapi-tx-mode');
        for (const st of document.querySelectorAll('style[data-safapi-overlay="translation-style"]')) st.remove();
      };
      state.translation = { docKey, cache: new Map(), elements: new Map(), mode: 'off', targetLang: 'zh-Hans', styleEl: null, dispose };
    }
    return state.translation;
  };
  const ensureTranslationStyle = store => {
    if (store.styleEl && store.styleEl.isConnected) return store.styleEl;
    const styleEl = document.createElement('style');
    styleEl.setAttribute('data-safapi-overlay', 'translation-style');
    styleEl.textContent = `
      [data-safapi-tx-mode="bilingual"] > safapi-tx[data-safapi-overlay="translation"]{
        display:block;
        margin:0.35em 0 0.15em;
        padding:0.14em 0 0.14em 0.68em;
        border-left:2.5px solid rgba(10,92,255,0.48);
        color:inherit;
        opacity:0.88;
        font-size:0.94em;
        line-height:1.55;
        font-weight:400;
        letter-spacing:normal;
        text-indent:0;
        white-space:normal;
      }
      @media (prefers-color-scheme: dark){
        [data-safapi-tx-mode="bilingual"] > safapi-tx[data-safapi-overlay="translation"]{
          border-left-color:rgba(96,165,250,0.65);
        }
      }
      [data-safapi-tx-mode="replace"]{
        font-size:0 !important;
        line-height:0 !important;
        color:transparent !important;
        letter-spacing:0 !important;
      }
      [data-safapi-tx-mode="replace"] > :not([data-safapi-overlay="translation"]){
        display:none !important;
      }
      [data-safapi-tx-mode="replace"] > safapi-tx[data-safapi-overlay="translation"]{
        display:block !important;
        margin:0 !important;
        padding:0 !important;
        border:none !important;
        opacity:1 !important;
        font-size:var(--safapi-fs, 16px) !important;
        line-height:var(--safapi-lh, 1.6) !important;
        color:var(--safapi-color, inherit) !important;
        font-weight:var(--safapi-fw, 400) !important;
        letter-spacing:var(--safapi-ls, normal) !important;
        font-family:var(--safapi-ff, inherit) !important;
        text-indent:0 !important;
        white-space:normal !important;
      }
    `;
    (document.head || document.documentElement).appendChild(styleEl);
    store.styleEl = styleEl;
    return styleEl;
  };
  const applyCachedTranslationToElement = (el, translatedText, mode, store) => {
    if (!el || !el.isConnected) return false;
    let tx = [...el.children].find(c => c.tagName?.toLowerCase() === 'safapi-tx' && c.getAttribute('data-safapi-overlay') === 'translation');
    if (!tx) {
      // Capture typography BEFORE setting replace mode so replaced paragraphs retain exact font metrics.
      const prevMode = el.getAttribute('data-safapi-tx-mode');
      if (prevMode === 'replace') el.removeAttribute('data-safapi-tx-mode');
      const cs = getComputedStyle(el);
      tx = document.createElement('safapi-tx');
      tx.setAttribute('data-safapi-overlay', 'translation');
      tx.style.setProperty('--safapi-fs', cs.fontSize || '16px');
      tx.style.setProperty('--safapi-lh', (cs.lineHeight && cs.lineHeight !== 'normal') ? cs.lineHeight : '1.6');
      tx.style.setProperty('--safapi-color', cs.color || 'inherit');
      tx.style.setProperty('--safapi-fw', cs.fontWeight || '400');
      tx.style.setProperty('--safapi-ls', cs.letterSpacing || 'normal');
      if (cs.fontFamily) tx.style.setProperty('--safapi-ff', cs.fontFamily);
      el.appendChild(tx);
    }
    tx.textContent = translatedText;
    if (mode === 'off') {
      el.removeAttribute('data-safapi-tx-mode');
      tx.remove();
    } else {
      ensureTranslationStyle(store);
      el.setAttribute('data-safapi-tx-mode', mode);
    }
    return true;
  };
  if (request.operation === 'translate_collect') {
    const store = ensureTranslationStore();
    const targetLang = String(request.targetLang || 'zh-Hans');
    const langCache = store.cache.get(targetLang) || new Map();
    const root = resolveReadingRoot(request.siteExtract) || document.body;
    if (!root) return JSON.stringify({url: location.href, documentId: state.documentId, blocks: [], cachedCount: langCache.size, sampleText: ''});
    const extraExcluded = safeExcludeSelectors(request.siteExtract?.excludeSelectors);
    const txExcluded = extraExcluded.length ? txExcludedBase + ',' + extraExcluded.join(',') : txExcludedBase;
    const selector = 'h1,h2,h3,h4,h5,h6,p,li,blockquote,figcaption,dt,dd,td,th,summary,[role="heading"]';
    const rawCandidates = [...root.querySelectorAll(selector)]
      .filter(el => !el.closest(txExcluded) && visible(el))
      .slice(0, 1200);
    const leafCandidates = rawCandidates.filter(el => !rawCandidates.some(other => other !== el && el.contains(other)));
    const vh = window.innerHeight || document.documentElement?.clientHeight || 900;
    const viewportOnly = request.viewportOnly === true;
    const blocks = [];
    const sampleParts = [];
    let totalUntranslated = 0;
    for (const el of leafCandidates) {
      const value = text(el).replace(/\s+/g, ' ').trim();
      if (value.length < 2) continue;
      if (sampleParts.length < 12) sampleParts.push(value.slice(0, 200));
      const eid = id(el);
      store.elements.set(eid, el);
      if (langCache.has(eid)) continue;
      totalUntranslated++;
      const rect = typeof el.getBoundingClientRect === 'function' ? el.getBoundingClientRect() : {top: 0, bottom: 0};
      const inViewport = rect.bottom >= 0 && rect.top <= vh;
      const nearViewport = rect.bottom >= -vh * 0.5 && rect.top <= vh * 2.2;
      if (!viewportOnly || inViewport || nearViewport) {
        const kind = /^H[1-6]$/.test(el.tagName) ? 'heading' : 'paragraph';
        blocks.push({elementId: eid, kind, text: value.slice(0, 1800), inViewport, nearViewport, top: Math.round(rect.top || 0)});
      }
      if (totalUntranslated >= 240 && (!viewportOnly || blocks.length >= 60)) break;
    }
    return JSON.stringify({
      url: location.href,
      documentId: state.documentId,
      targetLang,
      blocks,
      cachedCount: langCache.size,
      totalUntranslated,
      viewportHeight: Math.round(vh),
      sampleText: sampleParts.join(' ').slice(0, 1800),
    });
  }
  if (request.operation === 'translate_apply') {
    if (request.url && docURLKey(request.url) !== docURLKey(location.href)) throw new Error('页面已变化，请重新收集后再应用译文');
    if (request.documentId && request.documentId !== state.documentId) throw new Error('页面文档已刷新，请重试翻译');
    const store = ensureTranslationStore();
    const targetLang = String(request.targetLang || 'zh-Hans');
    const mode = ['bilingual', 'replace', 'off'].includes(request.mode) ? request.mode : 'bilingual';
    store.mode = mode;
    store.targetLang = targetLang;
    let langCache = store.cache.get(targetLang);
    if (!langCache) { langCache = new Map(); store.cache.set(targetLang, langCache); }
    const items = Array.isArray(request.items) ? request.items : [];
    let applied = 0;
    for (const item of items) {
      if (!item || typeof item !== 'object') continue;
      const eid = typeof item.elementId === 'string' ? item.elementId : '';
      const translatedText = String(item.text || '').trim();
      const el = store.elements.get(eid) || state.nodes.get(eid);
      if (!eid || !translatedText || !el || !el.isConnected || el.closest(txExcludedBase)) continue;
      langCache.set(eid, translatedText);
      if (applyCachedTranslationToElement(el, translatedText, mode, store)) applied++;
    }
    return JSON.stringify({applied, mode, targetLang, totalCached: langCache.size, url: location.href, documentId: state.documentId});
  }
  if (request.operation === 'translate_set_mode') {
    const store = ensureTranslationStore();
    const targetLang = String(request.targetLang || store.targetLang || 'zh-Hans');
    const mode = ['bilingual', 'replace', 'off'].includes(request.mode) ? request.mode : 'off';
    store.mode = mode;
    store.targetLang = targetLang;
    let restoredCount = 0;
    if (mode === 'off') {
      for (const node of document.querySelectorAll('safapi-tx[data-safapi-overlay="translation"]')) node.remove();
      for (const node of document.querySelectorAll('[data-safapi-tx-mode]')) node.removeAttribute('data-safapi-tx-mode');
    } else {
      const langCache = store.cache.get(targetLang);
      if (langCache) {
        ensureTranslationStyle(store);
        for (const [eid, translatedText] of langCache) {
          const el = store.elements.get(eid) || state.nodes.get(eid);
          if (el && applyCachedTranslationToElement(el, translatedText, mode, store)) restoredCount++;
        }
      }
    }
    return JSON.stringify({mode, targetLang, restoredCount, url: location.href, documentId: state.documentId});
  }
  if (request.operation === 'translate_clear') {
    state.translation?.dispose?.();
    state.translation = null;
    return JSON.stringify({cleared: true, url: location.href, documentId: state.documentId});
  }
  if (request.operation === 'observe_video') {
    const videos = [...document.querySelectorAll('video,audio')].slice(0, 8).map(el => ({elementId: id(el), currentTime: el.currentTime, paused: el.paused}));
    const liveCaptions = [...document.querySelectorAll('.bili-subtitle-x-subtitle-panel-text,.bpx-player-subtitle-panel-text,.ytp-caption-segment')].filter(visible).map(text).join('\n').slice(0, 4000);
    return JSON.stringify({url: location.href, documentId: state.documentId, videos, liveCaptions});
  }
  const sensitiveForClick = el => /password|hidden|file/i.test(el.getAttribute('type') || '') ||
    /password|passwd|credit|card.?number|cvc|cvv|one.?time|otp|验证码|密码|银行卡/i.test([el.name, el.id, el.autocomplete, el.getAttribute('aria-label')].join(' '));
  const controlLabel = el => String(
    el.getAttribute('aria-label')
    || text(el)
    || el.getAttribute('title')
    || (el.tagName === 'INPUT' ? el.value : '')
    || ''
  ).replace(/\s+/g, ' ').trim();
  const isClickable = el => el.matches('a[href],button,input[type="button"],input[type="submit"],[role="button"],[role="link"],[role="tab"],[role="menuitem"],[role="treeitem"],[role="option"],summary');
  const isDangerousAction = (el, rawLabel) => {
    const label = String(rawLabel || controlLabel(el)).trim();
    const safeSearchButton = /^(search|filter|query|find|apply|reset|go|搜索|查询|筛选|查找|重置|应用)$/i;
    const isExplicitSubmit = (el.tagName === 'INPUT' && (el.getAttribute('type') || '').toLowerCase() === 'submit')
      || (el.getAttribute('type') || '').toLowerCase() === 'submit'
      || (el.tagName === 'BUTTON' && el.closest('form') && !el.hasAttribute('type'));
    if (isExplicitSubmit && !el.closest('[role="search"]') && !safeSearchButton.test(label)) {
      return true;
    }
    const checkText = (label + ' ' + (el.getAttribute('name') || '') + ' ' + (el.getAttribute('data-action') || '')).trim();
    return /\b(pay|checkout|purchase|buy\s+now|place\s+order|confirm\s+order|recharge|top\s+up|subscribe|upgrade\s+plan|delete|destroy|terminate|release\s+instance|drop|wipe|revoke|close\s+account|send\s+email|send\s+message|publish|post\s+comment)\b/i.test(checkText)
      || /(支付|付款|立即支付|确认支付|下单|购买|充值|续费|开通并支付|提交订单|注销|删除|销毁|释放实例|退订|清空|重置密钥|发送邮件|立即发送|确认提交|发布)/.test(checkText);
  };
  const scrollSummary = targetEl => {
    const docEl = document.scrollingElement || document.documentElement || document.body;
    const winVh = window.innerHeight || document.documentElement?.clientHeight || 800;
    const winSh = Math.max(docEl?.scrollHeight || 0, document.body?.scrollHeight || 0);
    const useContainer = targetEl && targetEl !== docEl && targetEl !== document.body;
    const y = Math.round(useContainer ? (targetEl.scrollTop || 0) : (window.scrollY ?? docEl?.scrollTop ?? 0));
    const vh = Math.round(useContainer ? (targetEl.clientHeight || winVh) : winVh);
    const sh = Math.round(useContainer ? (targetEl.scrollHeight || vh) : Math.max(winSh, vh));
    return {
      x: Math.round(useContainer ? (targetEl.scrollLeft || 0) : (window.scrollX ?? docEl?.scrollLeft ?? 0)),
      y,
      viewportHeight: vh,
      scrollHeight: sh,
      atTop: y <= 2,
      atBottom: y + vh >= sh - 4
    };
  };
  const findScrollableTarget = () => {
    const docEl = document.scrollingElement || document.documentElement || document.body;
    const winVh = window.innerHeight || document.documentElement?.clientHeight || 800;
    const winSh = Math.max(docEl?.scrollHeight || 0, document.body?.scrollHeight || 0);
    if (winSh > winVh + 20) return null;
    let best = null;
    let bestArea = 0;
    const candidates = [...document.querySelectorAll('main,[role="main"],[class*="content"],[class*="layout"],[class*="table"],section,div')].slice(0, 400);
    for (const el of candidates) {
      if (!visible(el) || el.closest('[data-safapi-overlay]')) continue;
      if ((el.scrollHeight || 0) <= (el.clientHeight || 0) + 40) continue;
      const ov = getComputedStyle(el).overflowY;
      if (ov !== 'auto' && ov !== 'scroll' && ov !== 'overlay') continue;
      const r = el.getBoundingClientRect?.() || { width: el.clientWidth || 0, height: el.clientHeight || 0 };
      const area = (r.width || 0) * (r.height || 0);
      if (area > bestArea) {
        bestArea = area;
        best = el;
      }
    }
    return best;
  };
  if (request.operation === 'inspect') {
    const root = resolveReadingRoot(request.siteExtract);
    const extraExcluded = safeExcludeSelectors(request.siteExtract?.excludeSelectors);
    const inspectExcluded = extraExcluded.length ? '[data-safapi-overlay],' + extraExcluded.join(',') : '[data-safapi-overlay]';
    const nodes = [...root.querySelectorAll('h1,h2,h3,h4,h5,h6,p,li,pre,blockquote,tr,[role="row"],td,[role="heading"]')]
      .filter(el => !el.closest(inspectExcluded) && visible(el))
      .slice(0, 900);
    const rowText = el => {
      if (el.matches('tr,[role="row"]')) {
        const cells = [...el.querySelectorAll(':scope > th, :scope > td, :scope > [role="columnheader"], :scope > [role="cell"], :scope > [role="gridcell"]')];
        if (cells.length >= 2) {
          return cells.map(c => text(c).replace(/\s+/g, ' ').trim()).filter(Boolean).join(' | ');
        }
      }
      return text(el);
    };
    const capturedRows = new Set();
    let blockBudget = 30000;
    const blocks = [];
    for (const el of nodes) {
      if (blocks.length >= 240 || blockBudget <= 0) break;
      const isRow = el.matches('tr,[role="row"]');
      const value = rowText(el).trim();
      if (value.length < (isRow ? 6 : 12)) continue;
      if (el.matches('td') && el.closest('tr,[role="row"]') && capturedRows.has(el.closest('tr,[role="row"]'))) continue;
      if (!isRow && nodes.some(other => other !== el && el.contains(other) && text(other) === value)) continue;
      if (isRow) capturedRows.add(el);
      const quote = value.slice(0, Math.min(2400, blockBudget));
      if (!quote.length) continue;
      blockBudget -= quote.length;
      blocks.push({elementId: id(el), text: quote, tag: el.tagName.toLowerCase()});
    }
    let fieldBudget = 16000;
    const fields = [...document.querySelectorAll('input,textarea,select,[contenteditable="true"],[role="textbox"]')]
      .filter(el => visible(el) && !sensitive(el)).slice(0, 60).map(el => ({
        elementId: id(el), label: el.getAttribute('aria-label') || el.labels?.[0]?.innerText || el.placeholder || el.name || el.id || (pageIsEn ? 'Unnamed field' : '未命名字段'),
        type: el.isContentEditable ? 'contenteditable' : (el.type || el.tagName.toLowerCase()), value: (() => { const v = fieldValue(el).slice(0, Math.min(8000, fieldBudget)); fieldBudget -= v.length; return v; })(),
        options: el.tagName === 'SELECT' ? [...el.options].slice(0, 80).map(o => ({value: o.value, label: o.label})) : undefined
      }));
    const interactive = [];
    const seenInteractive = new Set();
    for (const el of document.querySelectorAll('a[href],button,input[type="button"],input[type="submit"],[role="button"],[role="link"],[role="tab"],[role="menuitem"],[role="treeitem"],[role="option"],summary')) {
      if (interactive.length >= 120) break;
      if (seenInteractive.has(el) || el.closest('[data-safapi-overlay]') || !visible(el)) continue;
      if (el.disabled || el.getAttribute('aria-disabled') === 'true') continue;
      const label = controlLabel(el).slice(0, 100);
      if (!label) continue;
      seenInteractive.add(el);
      const item = {
        elementId: id(el),
        tag: el.tagName.toLowerCase(),
        role: (el.getAttribute('role') || el.tagName.toLowerCase()).toLowerCase(),
        text: label,
        hazard: isDangerousAction(el, label)
      };
      if (el.href && /^https?:\/\//i.test(el.href)) item.href = el.href.slice(0, 1000);
      const sel = el.getAttribute('aria-selected');
      if (sel === 'true' || sel === 'false') item.selected = sel === 'true';
      const exp = el.getAttribute('aria-expanded');
      if (exp === 'true' || exp === 'false') item.expanded = exp === 'true';
      interactive.push(item);
    }
    const links = [...document.querySelectorAll('a[href]')].filter(visible).slice(0, 100)
      .map(el => ({elementId: id(el), text: text(el).slice(0, 160), url: el.href})).filter(l => /^https?:\/\//i.test(l.url));
    const videos = [...document.querySelectorAll('video,audio')].slice(0, 8).map(el => {
      const cues = [...el.textTracks].flatMap(track => [...(track.cues || track.activeCues || [])].map(c => ({start: c.startTime, end: c.endTime, text: String(c.text).slice(0, 400)}))).slice(0, 120);
      return {elementId: id(el), currentTime: el.currentTime, duration: Number.isFinite(el.duration) ? el.duration : null, paused: el.paused, cues};
    });
    const liveCaptions = [...document.querySelectorAll('.bili-subtitle-x-subtitle-panel-text,.bpx-player-subtitle-panel-text,.ytp-caption-segment,[aria-live="polite"][data-caption]')]
      .filter(visible).map(text).join('\n').slice(0, 4000);
    const body = text(root).slice(0, 60000);
    const siteFields = extractSiteFields(request.siteExtract);
    const activeAdapterId = activeSiteAdapter()?.id || undefined;
    const scrollTarget = findScrollableTarget();
    let finalBlocks = blocks;
    let canvasReader;
    if (isWeReadReaderPage()) {
      const proseChars = blocks
        .filter(b => {
          const el = state.nodes.get(b.elementId);
          return !el || !el.closest('.readerTopBar,.renderTarget_pager,.readerControls,.readerCatalog,.readerFooter,.renderTargetPageInfo,.renderTargetPageInfo_header');
        })
        .reduce((sum, b) => sum + b.text.length, 0);
      if (proseChars < 120) {
        const summary = getCanvasReaderSummary();
        if (summary) {
          canvasReader = summary;
          finalBlocks = [];
        }
      }
    }
    return JSON.stringify({documentId: state.documentId, title: document.title.slice(0, 500), url: location.href,
      selection: String(window.getSelection?.() || '').slice(0, 8000), excerpt: body, blocks: finalBlocks, fields, interactive, scroll: scrollSummary(scrollTarget), links, videos, liveCaptions, videoLearningMetadata:videos.length?videoLearningMetadata():undefined,
      siteFields, activeAdapterId, canvasReader,
      activeHighlights: state.highlights ? state.highlights.items.length : 0,
      limitations: canvasReader
        ? ['WeRead Web renders book prose on Canvas; local macOS Vision OCR reads the visible chapter canvases without bypassing DRM.', 'Block list and chapter scan are bounded to the active chapter.']
        : ['Only rendered DOM and accessible text tracks; no audio transcription, OCR, cross-origin frames or unopened mail history.', 'Block list and page text are bounded.']});
  }
  if (request.url !== location.href || request.documentId !== state.documentId) throw new Error('页面已变化，请重新读取后操作');
  if (request.operation === 'scroll') {
    if (request.elementId) {
      const target = state.nodes.get(request.elementId);
      if (!target || !target.isConnected || !visible(target)) throw new Error('目标元素已移除或不可见，请重新读取');
      target.scrollIntoView({block: 'center', behavior: 'instant'});
      const activeContainer = findScrollableTarget();
      const s = scrollSummary(activeContainer);
      return JSON.stringify({scrolled: true, scrollY: s.y, scrollHeight: s.scrollHeight, viewportHeight: s.viewportHeight, atTop: s.atTop, atBottom: s.atBottom});
    }
    const dir = ['down', 'up', 'top', 'bottom'].includes(request.direction) ? request.direction : 'down';
    const rawAmt = Number(request.amount);
    const amount = Number.isFinite(rawAmt) ? Math.min(3.0, Math.max(0.2, rawAmt)) : 0.8;
    const container = findScrollableTarget();
    if (container) {
      const step = Math.round((container.clientHeight || 600) * amount);
      if (dir === 'top') container.scrollTop = 0;
      else if (dir === 'bottom') container.scrollTop = container.scrollHeight;
      else if (dir === 'up') container.scrollTop = Math.max(0, (container.scrollTop || 0) - step);
      else container.scrollTop = Math.min(container.scrollHeight, (container.scrollTop || 0) + step);
      const s = scrollSummary(container);
      return JSON.stringify({scrolled: true, scrollY: s.y, scrollHeight: s.scrollHeight, viewportHeight: s.viewportHeight, atTop: s.atTop, atBottom: s.atBottom});
    }
    const docEl = document.scrollingElement || document.documentElement || document.body;
    const vh = window.innerHeight || docEl?.clientHeight || 800;
    const step = Math.round(vh * amount);
    if (dir === 'top') window.scrollTo({top: 0, behavior: 'instant'});
    else if (dir === 'bottom') window.scrollTo({top: Math.max(docEl?.scrollHeight || 0, document.body?.scrollHeight || 0), behavior: 'instant'});
    else if (dir === 'up') window.scrollBy({top: -step, behavior: 'instant'});
    else window.scrollBy({top: step, behavior: 'instant'});
    const s = scrollSummary(null);
    return JSON.stringify({scrolled: true, scrollY: s.y, scrollHeight: s.scrollHeight, viewportHeight: s.viewportHeight, atTop: s.atTop, atBottom: s.atBottom});
  }
  if (request.operation === 'history_nav') {
    const act = ['back', 'forward', 'reload'].includes(request.action) ? request.action : 'reload';
    if (act === 'back') history.back();
    else if (act === 'forward') history.forward();
    else location.reload();
    return JSON.stringify({navigated: true, action: act});
  }
  if (request.operation === 'locate' && typeof request.surfaceId === 'string' && Array.isArray(request.rects) && request.rects.length) {
    const reqFP = typeof request.canvasFingerprint === 'string' ? request.canvasFingerprint : '';
    const liveFP = computeCanvasFingerprint();
    if (reqFP && liveFP.fingerprint && liveFP.fingerprint !== reqFP) {
      throw new Error('书页已翻页，该引用来自之前读过的页面');
    }
    const canvasEl = state.canvasSurfaces.get(request.surfaceId);
    if (!canvasEl || !canvasEl.isConnected || !visible(canvasEl)) {
      throw new Error('目标书页画布已不可见，请重新读取');
    }
    const cr = canvasEl.getBoundingClientRect();
    const valid = request.rects.slice(0, 24).filter(r => r && Number.isFinite(r.left) && Number.isFinite(r.top) && r.width > 1 && r.height > 1);
    if (!valid.length) throw new Error('引用坐标无效');
    const first = valid[0];
    const vh = window.innerHeight || document.documentElement?.clientHeight || 800;
    const targetViewportTop = cr.top + first.top;
    if (targetViewportTop < 40 || targetViewportTop > vh - 60) {
      const sy = window.scrollY ?? window.pageYOffset ?? 0;
      window.scrollTo({top: Math.max(0, Math.round(sy + targetViewportTop - vh * 0.35)), behavior: 'instant'});
    }
    const crAfter = canvasEl.getBoundingClientRect();
    const sx = window.scrollX ?? window.pageXOffset ?? 0;
    const sy = window.scrollY ?? window.pageYOffset ?? 0;
    const pulseHost = document.createElement('div');
    pulseHost.setAttribute('data-safapi-overlay', 'locate-pulse');
    pulseHost.style.cssText = 'all:initial;position:absolute;top:0;left:0;width:0;height:0;pointer-events:none;z-index:2147483647;';
    for (const r of valid) {
      const box = document.createElement('div');
      box.style.cssText = `position:absolute;left:${Math.round(crAfter.left + r.left + sx - 2)}px;top:${Math.round(crAfter.top + r.top + sy - 2)}px;width:${Math.round(r.width + 4)}px;height:${Math.round(r.height + 4)}px;border:2px solid #ffb300;background:rgba(255,236,153,0.45);border-radius:4px;pointer-events:none;`;
      pulseHost.appendChild(box);
    }
    (document.documentElement || document.body).appendChild(pulseHost);
    setTimeout(() => pulseHost.remove(), 2400);
    return JSON.stringify({located: true, text: String(request.quote || '').slice(0, 2400)});
  }
  const el = state.nodes.get(request.elementId);
  if (!el || !el.isConnected || !visible(el)) throw new Error('目标已移除或不可见，请重新读取');
  if (request.operation === 'locate') {
    if (!request.quote || !text(el).includes(request.quote)) throw new Error('原文已变化，拒绝跳到不匹配的位置');
    el.scrollIntoView({block: 'center', behavior: 'instant'});
    el.animate([{outline: '3px solid #ffb300', backgroundColor: '#ffec9980'}, {outline: '3px solid transparent'}], {duration: 2400});
    return JSON.stringify({located: true, text: text(el).slice(0, 2400)});
  }
  if (request.operation === 'click') {
    if (el.disabled || el.getAttribute('aria-disabled') === 'true' || !isClickable(el) || sensitiveForClick(el)) {
      throw new Error('目标控件不可点击或属于受保护控件');
    }
    const label = controlLabel(el);
    if (isDangerousAction(el, label)) {
      throw new Error('已拦截高风险按钮（支付、删除、发送或提交），请人工点击');
    }
    const expected = typeof request.expectedText === 'string' ? request.expectedText.trim() : '';
    if (expected && !label.toLowerCase().includes(expected.toLowerCase())) {
      throw new Error('按钮文字已变化，拒绝点击不匹配的控件，请重新读取');
    }
    el.scrollIntoView({block: 'center', behavior: 'instant'});
    el.focus?.();
    el.click();
    return JSON.stringify({
      clicked: true,
      label,
      href: (typeof el.href === 'string' && /^https?:\/\//i.test(el.href)) ? el.href : null,
      url: location.href
    });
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
