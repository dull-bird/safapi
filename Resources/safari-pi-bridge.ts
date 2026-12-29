import { Type } from "typebox";
import { installLearning } from "./safari-learning.mjs";
import { installVideoChapters } from "./safari-video-chapters.mjs";
import { installTranslation } from "./safari-translate.mjs";
import { installOriginalSearch } from "./safari-original-search.mjs";
import { installAnalysis } from "./safari-analysis.mjs";
import { searchRoute, searchSummary, publicURL, publicWeb } from "./safari-public-search.mjs";
import type { ExtensionAPI, ExtensionContext } from "@earendil-works/pi-coding-agent";
import { resolve, sep } from "node:path";
import { existsSync, realpathSync } from "node:fs";
const scopeKey = Symbol.for('safapi.scopes.v1');
const scopes = (globalThis as any)[scopeKey] ||= {active:'standalone', states:new Map(), pending:null, epoch:0, workspaceCwd:null};
function scopeAck(ctx:any,id:string){const file=ctx.sessionManager.getSessionFile();ctx.ui.notify(JSON.stringify({protocol:'safapi-scope/1',id,sessionFile:file??null,ephemeral:!file,workspaceCwd:scopes.workspaceCwd??null}),'info');}
function decodeWorkspaceArg(raw: string | undefined): string | null {
  if (!raw || raw === '-' || raw === 'none') return null;
  if (raw.length > 8192) throw new Error('Invalid workspace path');
  const candidate = Buffer.from(raw, 'base64').toString('utf8').trim();
  if (!candidate || candidate.includes('\0') || !existsSync(candidate)) return null;
  return realpathSync(candidate);
}

const tabId = Type.String({ minLength: 1, maxLength: 64 });
const optionalTabId = Type.Optional(tabId);
const reason = Type.Optional(Type.String({minLength:4,maxLength:300}));
const boundedText = Type.String({ minLength: 1, maxLength: 300 });
const pageTarget = { tabId, documentId: Type.String({minLength: 1, maxLength: 64}), elementId: Type.String({minLength: 1, maxLength: 64}) };
const offset = Type.Optional(Type.Integer({minimum: 0, maximum: 5_000_000}));
const length = Type.Optional(Type.Integer({minimum: 200, maximum: 12000}));

async function requestHost(ctx: ExtensionContext, operation: string, args: unknown, signal?: AbortSignal, timeoutMs = 25000) {
  if (ctx.mode !== "rpc") throw new Error("SafaPi requires its native RPC host");
  const raw = await ctx.ui.input(JSON.stringify({protocol:"safari-pi/1", operation, args}), "", {timeout:timeoutMs, signal});
  if (raw === undefined) throw new Error("SafaPi request cancelled or timed out");
  const parsed = JSON.parse(raw);
  if (parsed?.ok !== true) throw new Error(parsed?.error || `SafaPi ${operation} failed`);
  return parsed.data;
}

export { publicURL };

export default function (pi: ExtensionAPI) {
  installLearning(pi,requestHost);
  installVideoChapters(pi,requestHost);
  installTranslation(pi,requestHost);
  installOriginalSearch(pi,publicWeb);
  installAnalysis(pi,requestHost,Type.Object({question:Type.String({minLength:1,maxLength:6000}),evidence:Type.String({maxLength:18000}),documentId:Type.Optional(Type.String({minLength:1,maxLength:64}))}));
  const definitions = [
    {name:'safari_current_tab', operation:'current_tab', description:'Fresh active tab metadata, related tabs, optionally bounded page text. Use safari_inspect_tab for paragraph citations, forms and video.', schema:Type.Object({includeContent:Type.Optional(Type.Boolean()), offset, length}), read:true},
    {name:'safari_list_tabs', operation:'list_tabs', description:'List current conversation/group tabs, including pinned tabs; pin state may be unknown. Use safari_find_tabs with scope=all, query and reason for deliberate cross-context discovery.', schema:Type.Object({limit:Type.Optional(Type.Integer({minimum:1, maximum:100}))}), read:true},
    {name:'safari_find_tabs', operation:'find_tabs', description:'Find open tabs by title, domain, arXiv ID or repository.', schema:Type.Object({query:boundedText, reason, scope:Type.Optional(Type.Union([Type.Literal('group'),Type.Literal('all')])), limit:Type.Optional(Type.Integer({minimum:1, maximum:30}))}), read:true},
    {name:'safari_read_tab', operation:'read_tab', description:'Read bounded text/selection with pagination. For clickable exact paragraph citations use safari_inspect_tab.', schema:Type.Object({tabId:optionalTabId, reason, offset, length}), read:true},
    {name:'safari_focus_tab', operation:'focus_tab', description:'Focus an existing tab when requested. Does not close anything.', schema:Type.Object({tabId}), read:false},
    {name:'safari_inspect_tab', operation:'inspect_tab', description:'Read fresh rendered page: documentId, paragraph and table-row blocks with citationURL, selection, visible editable fields/old values, interactive controls (buttons/menus/tabs/links with hazard flags), scroll metrics, video time and accessible captions. On supported Canvas e-book readers (WeRead Web), runs local on-device macOS Vision OCR for current-screen blocks (highlightable via safari_highlight_page) and bounded active-chapter reading. Must inspect before fill, click, highlight, or seek.', schema:Type.Object({tabId:optionalTabId, reason}), read:true},
    {name:'safari_open_url', operation:'open_url', description:'Open public HTTP(S) URL as a NEW tab in the SAME current Safari window (never spawns extra windows when a window is open), automatically joining the current conversation. Uses native Safari operations; no Safari extension required. Physical ownership and automatic cleanup are not inferred from URL/index.', schema:Type.Object({url:Type.String({minLength:1,maxLength:4000}),groupName:Type.Optional(Type.String({minLength:1,maxLength:80}))}), read:false},
    {name:'safari_close_temp_tabs', operation:'close_temp_tabs', description:'Automatic tab cleanup is currently unavailable: verified unsaved-edit/adoption state and atomic close preconditions are not implemented. This endpoint returns an explicit refusal and never closes any tab. Do not claim cleanup succeeded.', schema:Type.Object({tabIds:Type.Optional(Type.Array(Type.Integer({minimum:1}), {minItems:1,maxItems:32}))}), read:false},
    {name:'safari_fill_field', operation:'fill_field', description:'Fill one freshly inspected non-sensitive field, only when user requests filling/drafting. Host checks same document, URL and old value. May trigger website autosave. NEVER submits, sends or clicks buttons. Re-inspect after each fill.', schema:Type.Object({...pageTarget, value:Type.String({maxLength:16000})}), read:false},
    {name:'safari_locate', operation:'locate', description:'Scroll/highlight a previously read paragraph using the UUID from its host citationURL. Rejects stale document or quote.', schema:Type.Object({citationId:Type.String({minLength:36,maxLength:36})}), read:false},
    {name:'safari_highlight_page', operation:'highlight_page', description:'Apply or clear local read-only key-point highlights and brief note tooltips on a freshly inspected webpage. Proactively call when the user asks to highlight key points/caveats/takeaways or triggers the Highlight Page chip. Never modifies page forms or data. Requires documentId and exact elementId/quote from safari_inspect_tab.', schema:Type.Object({action:Type.Union([Type.Literal('apply'),Type.Literal('clear')]), tabId:optionalTabId, documentId:Type.Optional(Type.String({minLength:1,maxLength:64})), highlights:Type.Optional(Type.Array(Type.Object({elementId:Type.String({minLength:1,maxLength:64}), quote:Type.String({minLength:4,maxLength:240}), note:Type.String({minLength:1,maxLength:140}), kind:Type.Optional(Type.Union([Type.Literal('key'),Type.Literal('caution'),Type.Literal('concept'),Type.Literal('takeaway')]))}), {minItems:1,maxItems:6}))}), read:false},
    {name:'safari_seek_video', operation:'seek_video', description:'Seek an inspected audio/video to a known time. Does not start playback or transcribe.', schema:Type.Object({...pageTarget, seconds:Type.Number({minimum:0,maximum:1_000_000})}), read:false},
    {name:'safari_video_danmaku', operation:'video_danmaku', description:'Send or clear pure local AI danmaku overlay on the current video player in Safari. Never submits real network danmaku or comments to any website. Requires verified documentId from safari_inspect_tab.', schema:Type.Object({action:Type.Union([Type.Literal('send'),Type.Literal('clear')]), tabId:optionalTabId, documentId:Type.Optional(Type.String({minLength:1,maxLength:64})), items:Type.Optional(Type.Array(Type.Object({text:Type.String({minLength:1,maxLength:60}), style:Type.Optional(Type.Union([Type.Literal('insight'),Type.Literal('explain'),Type.Literal('vocab'),Type.Literal('question'),Type.Literal('react')])), mode:Type.Optional(Type.Union([Type.Literal('scroll'),Type.Literal('top')]))}), {minItems:1,maxItems:6}))}), read:false},
    {name:'safari_history', operation:'history', description:'Search observed browsing this SafaPi session, or Safari on-disk history only when scope=safari. Read only, bounded; OS privacy permissions may deny disk history.', schema:Type.Object({query:Type.Optional(Type.String({maxLength:300})), scope:Type.Optional(Type.Union([Type.Literal('session'),Type.Literal('safari')]))}), read:true},
    {name:'safari_topic', operation:'topic', description:'List active Safari native Tab Group (when detected) and SafaPi linked conversation groups, or rename current automatic group.', schema:Type.Object({action:Type.Union([Type.Literal('list'),Type.Literal('rename')]),name:Type.Optional(Type.String({minLength:1,maxLength:80}))}),read:true},
    {name:'safari_pin_tab', operation:'pin_tab', description:'Pin/unpin a specified tab using Safari accessibility menus; requires Accessibility permission and verified menu state.', schema:Type.Object({tabId, pinned:Type.Boolean()}), read:false},
    {name:'safari_a2ui', operation:'a2ui', description:'Proactively render or update an interactive native SwiftUI card in SafaPi sidebar whenever clickable controls save the user typing or clarify choices better than plain text — e.g. comprehension quizzes ("quiz me" / "考考我" via ChoicePicker), multi-option clarifications before drafting or deep-diving (ChoicePicker/CheckBox/TextField), side-by-side comparisons (Tabs), actionable checklists (CheckBox), parameter tuning (Slider), or pre-fill form/mail review cards. Never wait for the user to mention "A2UI" and never put internal jargon like "A2UI" in user-facing titles. Skip for simple plain-text Q&A. Allowlisted components only: Column, Row, Card, Tabs, List, Divider, Text, Badge, Button, TextField, CheckBox, ChoicePicker, Slider (zero HTML/JS). Pass shorthand {action:"render"|"update_data"|"delete", surfaceId, title, subtitle, root, components, dataModel, path} or messages ([{createSurface}, {updateComponents}, {updateDataModel}, {deleteSurface}]).', schema:Type.Object({action:Type.Optional(Type.Union([Type.Literal('render'),Type.Literal('update_data'),Type.Literal('delete')])), surfaceId:Type.Optional(Type.String({minLength:1,maxLength:64})), title:Type.Optional(Type.String({minLength:1,maxLength:120})), subtitle:Type.Optional(Type.String({minLength:1,maxLength:240})), root:Type.Optional(Type.String({minLength:1,maxLength:64})), components:Type.Optional(Type.Array(Type.Object({}, {additionalProperties:true}), {minItems:1,maxItems:48})), dataModel:Type.Optional(Type.Object({}, {additionalProperties:true})), path:Type.Optional(Type.String({minLength:1,maxLength:256})), messages:Type.Optional(Type.Array(Type.Object({}, {additionalProperties:true}), {minItems:1,maxItems:12}))}, {additionalProperties:false}), read:false},
    {name:'safari_translate_page', operation:'translate_page', description:'Run plugin-free Immersive Translation on the active Safari webpage in bilingual, replace, or off mode.', schema:Type.Object({action:Type.Union([Type.Literal('bilingual'),Type.Literal('replace'),Type.Literal('off')]), targetLanguage:Type.Optional(Type.Union([Type.Literal('auto'),Type.Literal('zh-Hans'),Type.Literal('en'),Type.Literal('ja')]))}, {additionalProperties:false}), read:false},
    {name:'safari_navigate_tab', operation:'navigate_tab', description:'Navigate an existing Safari tab in the current workspace (goto public http/https URL, back, forward, or reload). Requires Browser Control permission mode; re-inspect page after navigation.', schema:Type.Object({tabId:optionalTabId, action:Type.Union([Type.Literal('goto'),Type.Literal('back'),Type.Literal('forward'),Type.Literal('reload')]), url:Type.Optional(Type.String({minLength:1,maxLength:4000})), waitMs:Type.Optional(Type.Integer({minimum:0,maximum:3000}))}, {additionalProperties:false}), read:false},
    {name:'safari_click_element', operation:'click_element', description:'Click a visible non-hazardous interactive control (tab, menu item, filter/search button, pagination, link) verified from safari_inspect_tab interactive[]. Requires Browser Control permission mode and documentId + elementId. Hard-blocks payments, purchases, deletions, password/OTP controls, and non-search form submits.', schema:Type.Object({...pageTarget, expectedText:Type.Optional(Type.String({maxLength:120})), waitMs:Type.Optional(Type.Integer({minimum:0,maximum:3000}))}, {additionalProperties:false}), read:false},
    {name:'safari_scroll_page', operation:'scroll_page', description:'Scroll the inspected Safari webpage or its main scrollable container (down, up, top, bottom, or scroll a specific elementId into view) to inspect further sections or tables. Requires documentId from safari_inspect_tab and Browser Control permission mode.', schema:Type.Object({tabId, documentId:Type.String({minLength:1,maxLength:64}), direction:Type.Optional(Type.Union([Type.Literal('down'),Type.Literal('up'),Type.Literal('top'),Type.Literal('bottom')])), amount:Type.Optional(Type.Number({minimum:0.2,maximum:3.0})), elementId:Type.Optional(Type.String({minLength:1,maxLength:64}))}, {additionalProperties:false}), read:false},
    {name:'workspace_list', operation:'workspace_list', description:'List files and subdirectories inside the bound local workspace folder for the active conversation. Fails if no workspace folder is bound.', schema:Type.Object({path:Type.Optional(Type.String({maxLength:1000})), depth:Type.Optional(Type.Integer({minimum:1,maximum:4})), limit:Type.Optional(Type.Integer({minimum:1,maximum:200})), includeHidden:Type.Optional(Type.Boolean())}, {additionalProperties:false}), read:true},
    {name:'workspace_read', operation:'workspace_read', description:'Read a UTF-8 file inside the bound local workspace folder (or staged attachment path for this chat) with optional line range.', schema:Type.Object({path:Type.String({minLength:1,maxLength:1000}), startLine:Type.Optional(Type.Integer({minimum:1,maximum:1000000})), endLine:Type.Optional(Type.Integer({minimum:1,maximum:1000000})), maxChars:Type.Optional(Type.Integer({minimum:200,maximum:40000}))}, {additionalProperties:false}), read:true},
    {name:'workspace_search', operation:'workspace_search', description:'Search text or regex matches across non-binary files inside the bound local workspace folder.', schema:Type.Object({query:Type.String({minLength:1,maxLength:500}), path:Type.Optional(Type.String({maxLength:1000})), isRegex:Type.Optional(Type.Boolean()), caseSensitive:Type.Optional(Type.Boolean()), limit:Type.Optional(Type.Integer({minimum:1,maximum:50}))}, {additionalProperties:false}), read:true},
    {name:'workspace_write', operation:'workspace_write', description:'Create, overwrite, or append a UTF-8 file strictly inside the bound local workspace folder. Requires Browser Control mode and a bound workspace.', schema:Type.Object({path:Type.String({minLength:1,maxLength:1000}), content:Type.String({maxLength:524288}), mode:Type.Optional(Type.Union([Type.Literal('overwrite'),Type.Literal('create_only'),Type.Literal('append')]))}, {additionalProperties:false}), read:false},
    {name:'workspace_edit', operation:'workspace_edit', description:'Replace an exact text target in an existing file inside the bound local workspace folder.', schema:Type.Object({path:Type.String({minLength:1,maxLength:1000}), target:Type.String({minLength:1,maxLength:131072}), replacement:Type.String({maxLength:131072}), replaceAll:Type.Optional(Type.Boolean())}, {additionalProperties:false}), read:false},
    {name:'workspace_delete', operation:'workspace_delete', description:'Move a file or subdirectory inside the bound local workspace folder to macOS Trash after explicit inline user confirmation.', schema:Type.Object({path:Type.String({minLength:1,maxLength:1000}), reason:Type.Optional(Type.String({maxLength:300}))}, {additionalProperties:false}), read:false, timeoutMs:180000},
    {name:'workspace_run_command', operation:'workspace_run_command', description:'Execute a bounded shell command inside the bound local workspace directory after explicit inline user confirmation.', schema:Type.Object({command:Type.String({minLength:1,maxLength:4000}), relativeCwd:Type.Optional(Type.String({maxLength:1000})), timeoutSeconds:Type.Optional(Type.Integer({minimum:1,maximum:120})), reason:Type.Optional(Type.String({maxLength:300}))}, {additionalProperties:false}), read:false, timeoutMs:180000},
  ];
  for (const d of definitions) pi.registerTool({
    name:d.name, label:d.name.replaceAll('_',' '), description:d.description, parameters:d.schema,
    executionMode:'sequential',
    annotations:{readOnlyHint:d.read, destructiveHint:false, openWorldHint:false},
    async execute(_id, args, signal, _update, ctx) {
      const data = await requestHost(ctx, d.operation, args, signal, (d as any).timeoutMs ?? 25000);
      return {content:[{type:'text', text:JSON.stringify(data)}], details:{}};
    }
  });
  pi.registerTool({name:'web_search',label:'Direct public search',description:'Direct public search without opening browser tabs. Default Exa general search. Explicit Brave or news/images/videos/places uses the saved credential-safe Brave launcher. Minimal public topic queries only; no private mail, browsing records or document bodies. Returns at most5 source links. No automatic retry/provider fallback.',parameters:Type.Object({query:Type.String({minLength:1,maxLength:500}),provider:Type.Optional(Type.Union([Type.Literal('exa'),Type.Literal('brave')])),index:Type.Optional(Type.Union(['web','news','images','videos','places'].map(value=>Type.Literal(value))))}),
    annotations:{readOnlyHint:true,destructiveHint:false,openWorldHint:true},
    async execute(_id,args,signal){const route=searchRoute(args);const data=searchSummary(await publicWeb(route.args,signal),route);return {content:[{type:'text',text:JSON.stringify(data)}],details:{}};}});
  pi.registerTool({name:'web_read', label:'Exa public read', description:'Extract a known public credential-free URL via Exa. Never send private/logged-in/signed URLs; use Safari tools for those pages.', parameters:Type.Object({url:Type.String({minLength:1,maxLength:4000})}),
    annotations:{readOnlyHint:true,destructiveHint:false,openWorldHint:true},
    async execute(_id,args,signal) { const data=await publicWeb(['contents',publicURL(args.url)],signal); return {content:[{type:'text',text:JSON.stringify(data)}],details:{}}; }});
  pi.registerCommand('safapi-scope', {description:'Host-owned isolated conversation activation; no model request', handler:async (raw,ctx)=>{
    const [id,encodedPath,encodedWorkspace]=raw.trim().split(/\s+/);
    let restoredFile:string|undefined;
    if(encodedPath && encodedPath !== '-'){
      if(encodedPath.length>8192)throw new Error('Invalid session bookmark');
      const candidate=Buffer.from(encodedPath,'base64').toString('utf8');
      if(existsSync(candidate)){
        const root=realpathSync(ctx.sessionManager.getSessionDir());
        const path=realpathSync(candidate);
        if(!path.startsWith(root+sep))throw new Error('Session bookmark is outside the private sessions directory');
        if(path.endsWith('.jsonl')){
          restoredFile=path;
        }else if(!path.endsWith('.json')){
          throw new Error('Session bookmark is outside the private sessions directory');
        }
      }
    }
    const nextWorkspaceCwd = decodeWorkspaceArg(encodedWorkspace);
    if(id!=='standalone' && !/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(id))throw new Error('Invalid conversation scope');
    if(scopes.active!==id||restoredFile){scopes.epoch++;for(const key of ['safapi.learning.v1','safapi.chapters.v1','safapi.analysis.v1','safapi.originalSearch.v1'])(globalThis as any)[Symbol.for(key)]?.job?.controller.abort();const txJobs=(globalThis as any)[Symbol.for('safapi.translate.v1')]?.jobs;if(txJobs)for(const job of txJobs.values())job.controller.abort();}
    await ctx.waitForIdle();
    scopes.workspaceCwd = nextWorkspaceCwd;
    if(scopes.active===id&&!restoredFile){scopeAck(ctx,id);return;}
    if(!scopes.active){scopes.active=id;scopeAck(ctx,id);return;}
    const file=ctx.sessionManager.getSessionFile();
    const entries=file?null:structuredClone([ctx.sessionManager.getHeader(),...ctx.sessionManager.getEntries()]);
    if(entries && Buffer.byteLength(JSON.stringify(entries))>8_000_000)throw new Error('Ephemeral conversation exceeds memory budget; not truncated');
    if(scopes.states.size>=(file?2048:64)&&!scopes.states.has(scopes.active))throw new Error('Conversation scope budget reached; no history discarded');
    scopes.states.set(scopes.active,{file,entries});
    const memoryBytes=[...scopes.states.values()].reduce((n:any,s:any)=>n+(s.entries?Buffer.byteLength(JSON.stringify(s.entries)):0),0);
    if(memoryBytes>16_000_000)throw new Error('Ephemeral scope memory budget reached; no history discarded');
    const target=restoredFile?{file:restoredFile}:scopes.states.get(id);
    const after=async (fresh:any)=>{scopes.active=id;scopeAck(fresh,id);};
    let result;
    if(target?.file && existsSync(target.file))result=await ctx.switchSession(target.file,{withSession:after});
    else {scopes.pending=target?.entries||null;result=await ctx.newSession({withSession:after});}
    if(result.cancelled)throw new Error('Conversation replacement cancelled');
  }});
  const capabilities = () => ({protocol:'safapi-capabilities/1', profile:'safari-companion', tools:pi.getAllTools().map(t=>({name:t.name,description:t.description,parameters:JSON.stringify(t.parameters),active:pi.getActiveTools().includes(t.name),readOnly:t.annotations?.readOnlyHint===true}))});
  pi.registerCommand('safapi-capabilities', {description:'Report actual registered/active tools without a model call', handler:async (_args,ctx)=>{
    ctx.ui.notify(JSON.stringify(capabilities()),'info');
  }});
  pi.registerCommand('safari-pi-selftest', {description:'Model-free native bridge and active tool self-test', handler:async (_args,ctx) => {
    const data=await requestHost(ctx,'ping',{});
    ctx.ui.notify(JSON.stringify({protocol:'safari-pi-selftest/1',ok:true,tools:pi.getActiveTools(),capabilities:capabilities(),pong:data}),'info');
  }});
  pi.registerCommand('safapi-workspace', {description:'Host-owned workspace folder update for current scope; no model request', handler:async (raw,ctx) => {
    await ctx.waitForIdle();
    const nextWorkspaceCwd = decodeWorkspaceArg(raw.trim());
    scopes.workspaceCwd = nextWorkspaceCwd;
    ctx.ui.notify(JSON.stringify({protocol:'safapi-workspace/1', scope:scopes.active, workspaceCwd:nextWorkspaceCwd}),'info');
  }});
  pi.on('user_bash', () => ({result:{output:'SafaPi does not execute shell commands.',exitCode:1,cancelled:false,truncated:false}}));
}
