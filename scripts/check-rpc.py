#!/usr/bin/env python3
"""Real Pi protocol/profile smoke test. No Safari access; optional tiny model call."""
import argparse, hashlib, json, os, selectors, shutil, subprocess, time, pathlib, tempfile
parser=argparse.ArgumentParser();parser.add_argument('--model-smoke',action='store_true');parser.add_argument('--isolation-test',action='store_true');parser.add_argument('--scope-test',action='store_true');parser.add_argument('--persistent',action='store_true');parser.add_argument('--decision-test',action='store_true');parser.add_argument('--decision-settings-test',action='store_true');parser.add_argument('--intro-test',action='store_true');parser.add_argument('--app-model',help='SafaPi-local provider/model override; never changes global settings');parser.add_argument('--app-thinking',choices=['off','minimal','low','medium','high','xhigh','max']);parser.add_argument('--video-intro',action='store_true',help='Use the bounded video-purpose/no-timeline fixture for intro-test');parser.add_argument('--catalogue-model',help='Verify one exact registered model from metadata without inference');args=parser.parse_args()
if args.video_intro and not args.intro_test: parser.error('--video-intro requires --intro-test')
if args.app_model and ('/' not in args.app_model or not all(args.app_model.split('/',1))): parser.error('--app-model requires provider/model')
if args.decision_test and args.isolation_test: parser.error('real Decision test must use the selected production credentials, not isolation')
if args.decision_settings_test and not args.isolation_test: parser.error('synthetic credential save is restricted to isolated temporary storage')
if sum(bool(v) for v in (args.scope_test,args.decision_test,args.decision_settings_test,args.model_smoke,args.intro_test))>1: parser.error('scope, model and Decision tests are separate runs')
if args.intro_test and args.isolation_test: parser.error('intro test is one real selected-model call, no isolation fallback')
if args.model_smoke and args.isolation_test: parser.error('isolation test has no production credentials or model requests')
root=pathlib.Path(__file__).resolve().parents[1]
profile=json.loads((root/'Resources/safari-profile.json').read_text())
with tempfile.TemporaryDirectory(prefix='safari-pi-rpc-') as sessions:
    command=[shutil.which('pi') or '/opt/homebrew/bin/pi','--mode','rpc','--no-session','--offline','--no-approve','--no-builtin-tools','--no-extensions','--no-mcp','--no-skills','--no-context-files','--no-prompt-templates','--no-themes','--extension',str(root/'Resources/safari-pi-bridge.ts'),'--tools',','.join(profile['tools']),'--system-prompt',(root/'Resources/safari-system-prompt.md').read_text(),'--session-dir',sessions]
    binary=pathlib.Path(shutil.which('pi') or '/opt/homebrew/bin/pi').resolve()
    candidates=[parent/relative for parent in list(binary.parents)[:6] for relative in ('dist/index.js','libexec/lib/node_modules/@earendil-works/pi-coding-agent/dist/index.js','node_modules/@earendil-works/pi-coding-agent/dist/index.js')]
    sdk=next((path for path in candidates if path.is_file()),None)
    if sdk is None: raise RuntimeError('Installed Pi SDK not found; no runtime fallback')
    private=pathlib.Path(sessions)
    for name in ('safari-runtime.mjs','safari-pi-bridge.ts','safari-hkrc-provider.ts','safari-decision-provider.ts','safari-learning.mjs','safari-video-learning.mjs','safari-site-prompts.mjs','safari-public-search.mjs','safari-original-search.mjs','safari-analysis.mjs'):
        shutil.copyfile(root/'Resources'/name,private/name);os.chmod(private/name,0o600)
    env=os.environ.copy()
    if args.isolation_test:
        fake=private/'untrusted-agent';fake.mkdir(mode=0o700)
        (fake/'settings.json').write_text(json.dumps({'defaultProvider':'openai','defaultModel':'gpt-4o'}))
        # A scanner that merely READS an extension manifest will block. This
        # catches the GUI startup regression, not just accidental code execution.
        for base in (fake/'extensions',private/'.pi/extensions'):
            trap=base/'must-not-scan';trap.mkdir(parents=True)
            os.mkfifo(trap/'package.json',0o600)
            (base/'must-not-execute.ts').write_text('throw new Error("Untrusted global/project extension executed");')
        env['PI_CODING_AGENT_DIR']=str(fake)
        if args.decision_settings_test:
            (fake/'auth.json').write_text(json.dumps({'openai':{'type':'api_key','key':'SAFAPI_SYNTHETIC_EXISTING_CHAT_KEY_NOT_REAL'}}));os.chmod(fake/'auth.json',0o600)
    agent=pathlib.Path(env.get('PI_CODING_AGENT_DIR',str(pathlib.Path.home()/'.pi/agent')))
    settings_path=agent/'settings.json'
    settings_before=settings_path.read_bytes() if settings_path.exists() else None
    selected=json.loads(settings_before) if settings_before is not None else {}
    provider=agent/'extensions/openai-hkrc.ts'
    provider_args=[]
    if provider.exists():
        source=provider.read_bytes()
        if len(source)!=9150 or hashlib.sha256(source).hexdigest()!='70002b47ec9f8fdb0454aed15bd8858009e24878139f0adb1fee89bf244e557b': raise RuntimeError('Provider audit mismatch; no fallback')
        (private/'provider-openai-hkrc.ts').write_bytes(source);os.chmod(private/'provider-openai-hkrc.ts',0o600)
        provider_args=['--provider-extension',str(private/'safari-hkrc-provider.ts')]
    command=[str(private/'safari-pi-bridge.ts') if arg==str(root/'Resources/safari-pi-bridge.ts') else arg for arg in command]
    command=[shutil.which('node') or '/opt/homebrew/bin/node',str(private/'safari-runtime.mjs'),'--sdk',str(sdk)]+command[1:]+provider_args+['--decision-extension',str(private/'safari-decision-provider.ts')]
    if args.app_model:
        app_provider,app_model=args.app_model.split('/',1)
        command+=['--app-provider',app_provider,'--app-model',app_model]
    if args.app_thinking: command+=['--app-thinking',args.app_thinking]
    if args.persistent: command.remove('--no-session')
    if args.scope_test: command.append('--scope-fixture-test')
    p=subprocess.Popen(command,stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=subprocess.PIPE,text=False,cwd=sessions,bufsize=0,env=env)
    sel=selectors.DefaultSelector();sel.register(p.stdout,selectors.EVENT_READ);sel.register(p.stderr,selectors.EVENT_READ)
    def send(value): p.stdin.write((json.dumps(value)+'\n').encode());p.stdin.flush()
    send({'id':'state','type':'get_state'});send({'id':'bridge','type':'prompt','message':'/safari-pi-selftest'})
    catalogue_checked=not bool(args.catalogue_model)
    if args.catalogue_model: send({'id':'catalogue','type':'get_available_models'})
    scope_step=0; scope_acks=[];decision_step=0;decision_result=None;intro_step=0;intro_result=None
    intro_nonce='33333333-3333-4333-8333-333333333333'
    intro_fixture={'scope':'standalone','url':'https://example.org/physics','documentId':'synthetic-doc','title':'合力与加速度','excerpts':['牛顿第二定律：物体的加速度与受到的合力成正比，与质量成反比，方向与合力一致。合力是所有外力的矢量和。速度描述位置变化，加速度描述速度变化。匀速运动时加速度为零，合力也为零。'],'profile':{'goals':'理解力与运动的因果关系','interests':'基础物理'},'videoPlan':{'planId':'synthetic-plan','entries':[{'id':'cue_0','start':10,'evidence':'合力是所有外力的矢量和。'}]}}
    if args.video_intro:
        intro_fixture={'scope':'standalone','url':'https://example.org/english-video','documentId':'synthetic-doc','title':'英语访谈精读：职业期待与证据意识','preparationKind':'video','video':{'currentTime':6,'introEvidence':['I was excited to join the company.'],'learningMetadata':{'title':'英语访谈精读：职业期待与证据意识','description':'这是一节英语学习视频，配中英字幕并整理61个词；兼顾内容理解与英语表达。','author':{'id':'synthetic-creator','name':'Fixture'},'creatorNotes':[]}}}
    decision_nonce='22222222-2222-4222-8222-222222222222'
    bridge=False;state=False;model=False;settled=False;answer='';deadline=time.monotonic()+(15 if args.isolation_test else 70)
    try:
        while time.monotonic()<deadline:
            if p.poll() is not None: raise RuntimeError('Pi process exited before smoke checks completed')
            for key,_ in sel.select(1):
                line=key.fileobj.readline()
                if not line: continue
                if key.fileobj is p.stderr:
                    if b'error' in line.lower(): raise RuntimeError('Pi stderr reported an error (inspect locally; not dumping credentials)')
                    continue
                item=json.loads(line)
                if args.scope_test and item.get('type')=='extension_ui_request' and item.get('method')=='notify' and item.get('notifyType')=='error':
                    raise RuntimeError('Scope handler returned an error; no fallback')
                if item.get('type')=='response' and item.get('id')=='catalogue':
                    models=item.get('data',{}).get('models',[])
                    match=next((m for m in models if m.get('provider')+'/'+m.get('id')==args.catalogue_model),None)
                    if not item.get('success') or match is None or match.get('reasoning') is not True: raise RuntimeError('Requested advisory model is not available with reasoning; no inference or fallback')
                    print('CATALOGUE_MODEL_OK',args.catalogue_model,'reasoning=true metadata only');catalogue_checked=True
                if item.get('type')=='response' and item.get('id')=='state':
                    if not item.get('success'): raise RuntimeError('get_state failed')
                    current=item.get('data',{});info=current.get('model',{});print('MODEL',info.get('provider'),info.get('id'),'THINKING',current.get('thinkingLevel'));state=True
                    expected=(app_provider,app_model) if args.app_model else (selected.get('defaultProvider'),selected.get('defaultModel'))
                    if all(expected) and (info.get('provider'),info.get('id'))!=expected: raise RuntimeError('Runtime silently changed the selected provider/model')
                    if args.app_thinking and current.get('thinkingLevel')!=args.app_thinking: raise RuntimeError('Runtime silently changed App thinking level')
                if item.get('type')=='extension_ui_request':
                    if item['method']=='input':
                        request=json.loads(item['title'])
                        if request.get('protocol')=='safapi-decision-key/1':
                            if not args.decision_settings_test or request.get('nonce')!=decision_nonce: raise RuntimeError('Unexpected secret handshake')
                            send({'type':'extension_ui_response','id':item['id'],'value':'SAFAPI_SYNTHETIC_DECISION_KEY_NOT_A_REAL_CREDENTIAL'});continue
                        if args.intro_test and request.get('operation') in ('intro_context','intro_validate'):
                            if request.get('args',{}).get('nonce')!=intro_nonce: raise RuntimeError('Unexpected intro nonce')
                            data=intro_fixture if request['operation']=='intro_context' else {'valid':True}
                            send({'type':'extension_ui_response','id':item['id'],'value':json.dumps({'ok':True,'data':data})});continue
                        if request.get('operation')!='ping': raise RuntimeError('Unexpected Safari operation in model-free smoke')
                        send({'type':'extension_ui_response','id':item['id'],'value':json.dumps({'ok':True,'data':{'testHost':True}})})
                    elif item['method']=='notify' and 'safari-pi-selftest/1' in item.get('message',''):
                        result=json.loads(item['message']);actual=set(result['tools'])
                        if actual!=set(profile['tools']): raise RuntimeError('Active tools do not exactly match isolated Safari profile: '+str(actual))
                        catalog=result.get('capabilities',{})
                        registered=catalog.get('tools',[])
                        if catalog.get('protocol')!='safapi-capabilities/1' or {t['name'] for t in registered}!=actual or not all(t['active'] and t['parameters'] and t['description'] for t in registered): raise RuntimeError('Actual capability catalog mismatch')
                        bridge=True;print('BRIDGE_OK',len(actual),'isolated tools; CAPABILITIES_OK actual schemas and active state')
                if item.get('type')=='extension_ui_request' and item.get('method')=='notify' and 'safapi-decision/1' in item.get('message',''):
                    decision_result=json.loads(item['message'])
                if item.get('type')=='response' and item.get('id','').startswith('decision'):
                    if not item.get('success'): raise RuntimeError('Decision command was not handled')
                    if item['id']=='decisionCheck':
                        result=decision_result or {};last=result.get('last') or {}
                        if args.decision_test:
                            if last.get('status')!='ok' or last.get('called') is not True: raise RuntimeError('DECISION_NOT_VERIFIED '+str(last.get('errorCode','missing_result')))
                            print('DECISION_CALL_OK',result['provider'],result['model'],'elapsedMs='+str(last.get('elapsedMs')),'tokens='+str(last.get('tokens')));decision_step=2
                        elif args.decision_settings_test:
                            if not result.get('moduleLoaded') or not result.get('keyConfigured') or result.get('last') is not None: raise RuntimeError('Decision key was not saved independently')
                            send({'id':'decisionMessages','type':'get_messages'})
                    elif item['id']=='decisionMessages':
                        if 'SAFAPI_SYNTHETIC_DECISION_KEY_NOT_A_REAL_CREDENTIAL' in json.dumps(item): raise RuntimeError('Secret leaked into chat messages')
                        actual=json.loads((fake/'auth.json').read_text())
                        if set(actual)!={'openai-decision','openai'} or actual['openai']!={'type':'api_key','key':'SAFAPI_SYNTHETIC_EXISTING_CHAT_KEY_NOT_REAL'}: raise RuntimeError('Unrelated credentials changed')
                        print('DECISION_SETTINGS_OK independent credential saved, no chat history or model request');decision_step=2
                if args.intro_test and item.get('type')=='extension_ui_request' and item.get('method')=='notify' and 'safapi-intro/1' in item.get('message',''):
                    intro_result=json.loads(item['message'])
                if args.intro_test and item.get('type')=='response' and item.get('id','').startswith('intro'):
                    if not item.get('success'): raise RuntimeError('Intro command failed')
                    if item['id']=='introPrepare':
                        if not intro_result or intro_result.get('committed') is not True: raise RuntimeError('INTRO_NOT_VERIFIED '+str((intro_result or {}).get('errorCode','missing_result')))
                        send({'id':'introMessages','type':'get_messages'})
                    elif item['id']=='introMessages':
                        messages=item.get('data',{}).get('messages',[])
                        if len(messages)!=2 or messages[-1].get('role')!='assistant' or intro_result['intro'] not in json.dumps(messages,ensure_ascii=False): raise RuntimeError('Real proactive context was not persisted correctly')
                        if args.video_intro:
                            if intro_result.get('videoPlan') is not None: raise RuntimeError('Invented a timeline for a title-only opening')
                            print('VIDEO_INTRO_TEXT',intro_result['intro'])
                        elif intro_result['videoPlan']['entries'][0]['id']!='cue_0': raise RuntimeError('Invented video timing')
                        if args.persistent:
                            native_files=list(private.glob('*.jsonl'))
                            if not native_files or not any(intro_result['intro'] in path.read_text() for path in native_files): raise RuntimeError('Real proactive native file was not persisted')
                        print('INTRO_CALL_OK',intro_result['provider'],intro_result['model'],'tokens='+str(intro_result['tokens']),'real native session commit; bounded fixture');send({'id':'introState','type':'get_state'})
                    elif item['id']=='introState':
                        confirmed=item.get('data',{});info=confirmed.get('model',{})
                        if args.app_model and (info.get('provider')+'/'+info.get('id')!=args.app_model or confirmed.get('thinkingLevel')!=args.app_thinking): raise RuntimeError('Preparation changed daily model or thinking')
                        print('INTRO_DAILY_MODEL_PRESERVED',info.get('provider'),info.get('id'),confirmed.get('thinkingLevel'));intro_step=2
                if args.scope_test and item.get('type')=='extension_ui_request' and item.get('method')=='notify' and 'safapi-scope/1' in item.get('message',''):
                    scope_acks.append(json.loads(item['message'])['id'])
                if args.scope_test and item.get('type')=='response' and item.get('id','').startswith('scope'):
                    if not item.get('success'): raise RuntimeError('Scope command failed: '+str(item.get('error')))
                    sid=item['id']
                    if sid=='scopeA': send({'id':'scopeMessagesA','type':'get_messages'})
                    elif sid=='scopeMessagesA':
                        if item.get('data',{}).get('messages'): raise RuntimeError('New scope inherited another context')
                        send({'id':'scopeHome','type':'prompt','message':'/safapi-scope standalone'})
                    elif sid=='scopeHome': send({'id':'scopeMessagesHome','type':'get_messages'})
                    elif sid=='scopeMessagesHome':
                        messages=item.get('data',{}).get('messages',[])
                        if 'SAFAPI_SYNTHETIC_SCOPE_FIXTURE' not in json.dumps(messages): raise RuntimeError('Original native context was not restored')
                        if scope_acks!=['11111111-1111-4111-8111-111111111111','standalone']: raise RuntimeError('Missing scope acknowledgment')
                        print('SCOPES_OK native new context isolation and round-trip, no model');scope_step=2
                if item.get('type')=='message_end' and item.get('message',{}).get('role')=='assistant':
                    msg=item['message']
                    if msg.get('stopReason')=='error': raise RuntimeError('Selected model failed: '+str(msg.get('errorMessage','unknown')))
                    answer+=''.join(c.get('text','') for c in msg.get('content',[]) if c.get('type')=='text')
                if item.get('type')=='agent_settled': settled=True
            if args.intro_test and bridge and state:
                if intro_step==0:
                    send({'id':'introPrepare','type':'prompt','message':'/safapi-intro prepare '+intro_nonce});intro_step=1
                if intro_step==2: break
                continue
            if (args.decision_test or args.decision_settings_test) and bridge and state:
                if decision_step==0:
                    action='test' if args.decision_test else 'save '+decision_nonce
                    send({'id':'decisionCheck','type':'prompt','message':'/safapi-decision '+action});decision_step=1
                if decision_step==2: break
                continue
            if args.scope_test and bridge and state:
                if scope_step==0:
                    send({'id':'scopeA','type':'prompt','message':'/safapi-scope 11111111-1111-4111-8111-111111111111'});scope_step=1
                if scope_step==2: break
                continue
            if bridge and state and catalogue_checked and not args.model_smoke:
                if args.isolation_test: print('ISOLATION_OK no global/project manifest reads or extension execution')
                break
            if bridge and state and args.model_smoke and not model:
                send({'id':'model','type':'prompt','message':'这是 SafaPi 模型连通性测试。不调用工具，不读取网页，不请求额外资料。仅回复 SAFARI_PI_MODEL_OK。'});model=True;settled=False
            if model and settled:
                if 'SAFARI_PI_MODEL_OK' not in answer: raise RuntimeError('Model returned unexpected answer')
                print('MODEL_CALL_OK');break
        else: raise RuntimeError('Smoke test timed out; no retry or provider fallback')
    finally:
        p.stdin.close()
        try:p.wait(timeout=5)
        except subprocess.TimeoutExpired:
            p.terminate()
            try:p.wait(timeout=2)
            except subprocess.TimeoutExpired:p.kill();p.wait(timeout=2)
    if (settings_path.read_bytes() if settings_path.exists() else None)!=settings_before: raise RuntimeError('Global Pi settings were changed')
    print('GLOBAL_SETTINGS_UNCHANGED')
