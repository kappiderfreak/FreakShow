const qaModules=process.env.WEB_QUALITY_MODULES||require('node:path').join(require('node:os').homedir(),'.codex/tools/web-quality/node_modules');
/* Entire app on a virtual origin; no personal bridge, accounts or real messages. */
const assert=require('node:assert/strict'),fs=require('node:fs'),path=require('node:path');
const {chromium}=require(require.resolve('playwright-core',{paths:[qaModules]}));
const out=process.env.FREAKSHOW_QA_OUT,root=path.join(__dirname,'..'),origin='http://freakshow.test';
(async()=>{
 const browser=await chromium.launch({executablePath:'C:/Program Files/Google/Chrome/Application/chrome.exe',headless:true});
 const context=await browser.newContext({viewport:{width:1440,height:1100},reducedMotion:'reduce'}),page=await context.newPage(),checks=[],errors=[];
 let state={'kappi.ui.lang':'de'},sockets=[],requests=[],sends=0,sendMode='accepted';
 context.on('page',p=>p.on('pageerror',e=>errors.push(e.message)));page.on('pageerror',e=>errors.push(e.message));
 await context.route('**/*',async r=>{
   const url=new URL(r.request().url()),p=url.pathname;
   if(url.hostname==='assets.freakshow.test'&&p==='/qa-emote.png')return r.fulfill({contentType:'image/svg+xml',body:'<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32"><circle cx="16" cy="16" r="14" fill="#b08cea"/></svg>'});
   if(url.hostname!=='freakshow.test')return r.fulfill({status:404,body:''});
   if(p==='/ui-state'){
     if(r.request().method()==='POST'){const d=r.request().postDataJSON();Object.assign(state,d.set||{});(d.remove||[]).forEach(k=>delete state[k]);}
     return r.fulfill({json:state});
   }
   if(p==='/ui-private-state')return r.fulfill({json:{}});
   if(p==='/qa-emote.png')return r.fulfill({contentType:'image/svg+xml',body:'<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32"><circle cx="16" cy="16" r="14" fill="#b08cea"/></svg>'});
   const name=p==='/'?'websocket-diagnose.html':path.basename(p),file=path.join(root,'app',name);
   if(fs.existsSync(file)&&fs.statSync(file).isFile())return r.fulfill({contentType:name.endsWith('.html')?'text/html':name.endsWith('.css')?'text/css':name.endsWith('.js')?'text/javascript':'application/json',body:fs.readFileSync(file)});
   return r.fulfill({json:p.includes('video-overlays')?{ok:true,items:[]}:p.includes('image-overlays')?{ok:true,images:[]}:p.includes('external-links')?{ok:true,links:[]}:p.includes('program-settings')?{ok:true,settings:{}}:{ok:true}});
 });
 await context.routeWebSocket(/.*/,ws=>{
   sockets.push(ws);ws.onMessage(raw=>{
     const p=JSON.parse(String(raw));requests.push(p);
     if(p.request==='GetActions')return ws.send(JSON.stringify({id:p.id,status:'ok',actions:['FreakShow - Chat Sender','FreakShow - Integration Status'].map(name=>({name,enabled:true}))}));
     if(p.request==='GetEvents')return ws.send(JSON.stringify({id:p.id,status:'ok',events:{twitch:['ChatMessage','Follow','RewardRedemption','ChatMessageDeleted','ChatCleared'],youTube:['Message','SuperChat','UserTimedout'],Kick:['ChatMessage','Subscription']}}));
     if(p.request==='DoAction'){
       if(p.action.name==='FreakShow - Chat Sender'){sends++;if(sendMode==='timeout')return;}
       const chat=p.action.name==='FreakShow - Chat Sender';
       ws.send(JSON.stringify({id:p.id,status:'ok'}));
       return ws.send(JSON.stringify({event:{source:'General',type:'Custom'},data:{freakShowEvent:chat?'chat.result':'integration.status',freakShowProtocol:1,freakShowImportVersion:'1.1.0',freakShowRequestId:p.args.freakShowRequestId,freakShowResult:chat?{success:sendMode==='accepted',result:sendMode,platforms:{youtube:sendMode==='accepted'},error:sendMode==='accepted'?'':'QA refusal'}:{success:true,result:'ready',botVersion:'QA',capabilities:['chat-result-v1']}}}));
     }
     ws.send(JSON.stringify({id:p.id,status:'ok',info:{version:'QA'},platforms:{},viewers:[]}));
   });ws.send(JSON.stringify({request:'Hello',info:{version:'QA'},authentication:{required:false}}));
 });
 const emit=p=>sockets[sockets.length-1].send(JSON.stringify(p));
 const message=(id,text='Hallo Welt',platform='Twitch',user='Neutraler Test')=>({event:{source:platform,type:platform==='YouTube'?'Message':'ChatMessage'},data:{messageId:id,text,message:text,broadcaster:{id:'qa-channel'},user:{id:'qa-user',login:'qauser',name:user,badges:[{name:'moderator'}]}}});
 const tab=()=>page.locator('#btn-view-chat'),host=()=>page.locator('#chat-workspace');
 async function openChat(){if(await page.locator('#workspace-view-settings').isVisible())await page.locator('#streamer-icon').click();await tab().click();}
 async function extras(lang){await page.locator('#streamer-icon').click();await page.locator('[data-settings-panel="extras"]').click();if(lang)await page.locator('#set-language').selectOption(lang);}
 try{
   page.setDefaultTimeout(7000);await page.goto(origin);await page.waitForFunction(()=>window.FreakShowChatUI&&document.querySelector('#set-chat-enabled'));
   await page.evaluate(()=>{const n=document.getElementById('effect-enabled');n.checked=false;n.dispatchEvent(new Event('change'));});assert(await tab().isHidden());assert.equal(await page.locator('#chat-log').count(),1);checks.push('default disabled and compact sidebar preserved');
   await extras();await page.locator('#set-chat-enabled').focus();await page.locator('#set-chat-enabled').press('Space');assert(await page.locator('#set-chat-enabled').isChecked());await openChat();assert(await host().isVisible());checks.push('settings Extras checkbox enables Chat tab by keyboard');
   await page.waitForTimeout(500);await page.reload();await page.evaluate(()=>{const n=document.getElementById('effect-enabled');n.checked=false;n.dispatchEvent(new Event('change'));});assert(await host().isVisible());assert(JSON.parse(state['kappi.chat.workspace.v1']).enabled);checks.push('server UI-state persistence and active tab restoration');
   if(!sockets.length)await page.evaluate(()=>document.getElementById('btn-connect').click());await page.waitForFunction(()=>document.querySelector('#chat-send-btn')&&!document.querySelector('#chat-send-btn').disabled);
   await page.waitForTimeout(200);assert(requests.some(p=>p.request==='GetEvents'));assert(requests.some(p=>p.request==='Subscribe'&&p.events.Twitch&&p.events.Twitch.includes('Follow')));checks.push('same authenticated socket subscribes only available extra events');
   const connected=sockets.length;
   emit(message('a'));emit(message('a'));emit(message('b','Hola YouTube','YouTube'));emit(message('c','Hallo Kick','Kick'));
   await page.waitForFunction(()=>document.querySelectorAll('#chat-workspace .fs-chat-row').length===3);checks.push('three platforms and stable-ID duplicate suppression');
   emit(message('xss','<img src=x onerror=alert(1)>','Twitch','<b>Test</b>'));await page.waitForTimeout(100);assert.equal(await host().locator('.fs-chat-text img').count(),0);assert((await host().innerText()).includes('<img src=x'));checks.push('user text and names stay text');
   await host().locator('[data-chat-platform="youtube"]').uncheck();await page.waitForTimeout(100);assert.equal(await host().locator('.fs-chat-row').count(),3);await host().locator('[data-chat-platform="youtube"]').check();
   await host().locator('.fs-chat-search').fill('Hola');assert.equal(await host().locator('.fs-chat-row').count(),1);await host().locator('.fs-chat-search').fill('');checks.push('platform and search filters');
   emit(message('cmd','!test'));await host().locator('[data-chat-setting="commands"]').check();await page.waitForTimeout(100);assert(!(await host().innerText()).includes('!test'));await host().locator('[data-chat-setting="commands"]').uncheck();
   await host().locator('[data-chat-setting="ignored"]').fill('qauser');await host().locator('[data-chat-setting="ignored"]').press('Tab');await page.waitForTimeout(100);assert.equal(await host().locator('.fs-chat-row').count(),0);await host().locator('[data-chat-setting="ignored"]').fill('');await host().locator('[data-chat-setting="ignored"]').press('Tab');checks.push('commands and ignored-user filters preserve buffer');
   emit({event:{source:'Twitch',type:'Follow'},data:{user:{name:'Neuer Zuschauer'},eventId:'f'}});await page.waitForTimeout(100);assert((await host().innerText()).includes('Follow / Abonnement'));await host().locator('[data-chat-setting="events"]').uncheck();await page.waitForTimeout(100);assert.equal(await host().locator('.fs-chat-event').count(),0);await host().locator('[data-chat-setting="events"]').check();checks.push('typed event display and event filter');
   emit({event:{source:'Twitch',type:'ChatMessageDeleted'},data:{messageId:'cmd',broadcaster:{id:'qa-channel'}}});await page.waitForTimeout(100);assert(!(await host().innerText()).includes('!test'));checks.push('delivered deletion removes target message');
   const withEmote=message('emote','Hallo :wave:');withEmote.data.parts=[{text:'Hallo '},{text:':wave:',imageUrl:'https://assets.freakshow.test/qa-emote.png'}];withEmote.data.user.profileImageUrl='https://assets.freakshow.test/qa-emote.png';emit(withEmote);await host().locator('[data-chat-setting="avatars"]').check();await host().locator('.fs-chat-emote').waitFor();await host().locator('.fs-chat-emote').evaluate(n=>n.decode());assert.equal(await host().locator('.fs-chat-avatar').count(),1);checks.push('native payload emote and optional avatar rendered');
   const broken=message('broken','Bild bleibt lesbar');broken.data.parts=[{text:'Bild bleibt lesbar',imageUrl:'https://assets.freakshow.test/missing.png'}];emit(broken);await page.waitForTimeout(100);assert((await host().innerText()).includes('Bild bleibt lesbar'));assert.equal(await host().locator('.fs-chat-emote').count(),1);checks.push('failed emote falls back to original text');
   await page.evaluate(()=>window.addEventListener('message',e=>{if(e.data?.channel==='freakshow-chat-v1'&&e.data.type==='hello')window.qaPopup=e.source;}));
   const [popup]=await Promise.all([page.waitForEvent('popup'),host().getByRole('button',{name:'Chatfenster öffnen',exact:true}).click()]);await popup.waitForSelector('.fs-chat-row');assert.equal(sockets.length,connected);assert.equal(await popup.locator('.fs-chat-row').count(),await host().locator('.fs-chat-row').count());checks.push('separate window shares history without new socket');
   await popup.evaluate(()=>window.addEventListener('message',e=>{if(e.data?.type==='snapshot')window.qaSnapshot=e.data;}));
   await popup.waitForFunction(()=>window.qaSnapshot);await popup.locator('.fs-chat-composer input').fill('Neuer Entwurf');await popup.waitForTimeout(100);
   const stale=await popup.evaluate(()=>({...window.qaSnapshot,data:{...window.qaSnapshot.data,draft:'VERALTET',draftAck:0}}));await page.evaluate(p=>window.qaPopup.postMessage(p,location.origin),stale);await popup.waitForTimeout(100);assert.equal(await popup.locator('.fs-chat-composer input').inputValue(),'Neuer Entwurf');checks.push('stale snapshot cannot overwrite newer local draft');
   await page.evaluate(()=>{window.qaRaf=window.requestAnimationFrame;window.qaCancel=window.cancelAnimationFrame;window.requestAnimationFrame=()=>99999;window.cancelAnimationFrame=()=>{};});emit(message('background','Mit pausiertem Hauptfenster-RAF'));await popup.waitForFunction(()=>document.body.textContent.includes('Mit pausiertem Hauptfenster-RAF'));await page.evaluate(()=>{window.requestAnimationFrame=window.qaRaf;window.cancelAnimationFrame=window.qaCancel;});checks.push('popup receives updates while owner animation frames are paused');
   await popup.locator('.fs-chat-composer input').fill('QA nur einmal');await page.waitForTimeout(100);assert.equal(await page.locator('#chat-send-msg').inputValue(),'QA nur einmal');assert.equal(await host().locator('.fs-chat-composer input').inputValue(),'QA nur einmal');
   await popup.locator('.fs-chat-composer select').selectOption('youtube');await popup.getByRole('button',{name:'Senden',exact:true}).click();await page.waitForTimeout(250);assert.equal(sends,1);assert.equal(await popup.locator('.fs-chat-composer input').inputValue(),'');assert((await popup.locator('.fs-chat-send-status').innerText()).includes('angenommen'));checks.push('shared draft, selected target and one confirmed send');
   sendMode='error';await host().locator('.fs-chat-composer input').fill('Bei Fehler behalten');await host().getByRole('button',{name:'Senden',exact:true}).click();await page.waitForTimeout(200);assert.equal(await host().locator('.fs-chat-composer input').inputValue(),'Bei Fehler behalten');assert.equal(await popup.locator('.fs-chat-composer input').inputValue(),'Bei Fehler behalten');checks.push('failed send retains shared draft with status');
   await page.evaluate(()=>window.postMessage({channel:'freakshow-chat-v1',type:'action',action:'send'},location.origin));await page.waitForTimeout(100);assert.equal(sends,2);checks.push('untrusted window-source command ignored');
   for(let i=0;i<80;i++)emit(message('scroll'+i,'Zeile '+i));await page.waitForTimeout(250);await host().getByRole('button',{name:'Scrollen pausieren',exact:true}).click();await host().locator('.fs-chat-log').evaluate(n=>n.scrollTop=0);await page.waitForTimeout(100);emit(message('late','Neue Nachricht'));await page.waitForTimeout(150);assert.equal(await host().locator('.fs-chat-log').evaluate(n=>n.scrollTop),0);assert((await host().getByRole('button',{name:/Zum neuesten Beitrag/}).innerText()).includes('1 neu'));await host().getByRole('button',{name:/Zum neuesten Beitrag/}).click();checks.push('scroll pause, unread counter and resume');
   const countBefore=await host().locator('.fs-chat-row').count();await host().locator('[data-chat-setting="limit"]').fill('');await host().locator('[data-chat-setting="limit"]').press('Tab');assert.equal(await host().locator('[data-chat-setting="limit"]').inputValue(),'300');assert.equal(await host().locator('.fs-chat-row').count(),countBefore);checks.push('empty numeric setting preserves buffer and previous value');
   for(const [lang,word] of [['en','Appearance'],['es','Apariencia'],['de','Darstellung']]){
     await extras(lang);assert((await page.locator('#set-chat-title').innerText()).includes(lang==='de'?'Chat-Reiter':lang==='en'?'Chat tab':'pestaña Chat'));await openChat();await page.waitForTimeout(100);assert((await host().innerText()).includes(word));assert((await popup.locator('body').innerText()).includes(lang==='de'?'Chat-Einstellungen':lang==='en'?'Chat settings':'Ajustes del chat'));checks.push('live language '+lang);
   }
   for(const width of [1440,820,320]){
     await page.setViewportSize({width,height:1100});await page.waitForTimeout(100);const b=await host().locator('.fs-chat-main').boundingBox(),a=await host().locator('.fs-chat-options').boundingBox();assert(width>820?a.x>=b.x+b.width-1:a.y>=b.y+b.height-1);assert(await host().evaluate(n=>n.scrollWidth<=n.clientWidth+1));checks.push('layout '+width);
   }
   await page.setViewportSize({width:1440,height:1100});await page.addScriptTag({path:require.resolve('axe-core/axe.min.js',{paths:[qaModules]})});
   const axe=await page.evaluate(async()=>axe.run(document.querySelector('#chat-workspace'),{runOnly:{type:'tag',values:['wcag2a','wcag2aa']}}));if(out)fs.writeFileSync(out+'/axe.json',JSON.stringify(axe,null,2));assert.deepEqual(axe.violations.map(v=>v.id),[]);checks.push('new Chat region axe A/AA scan');
   await host().getByRole('button',{name:'Ansicht leeren',exact:true}).click();await host().locator('.fs-chat-composer input').fill('');
   emit(message('shot-tw','Guten Abend zusammen!','Twitch','Mila'));emit(message('shot-yt','Der gemeinsame Chat funktioniert.','YouTube','Alex'));emit(message('shot-kick','Hallo aus dem Kick-Chat!','Kick','Kai'));emit({event:{source:'Twitch',type:'Follow'},data:{eventId:'shot-f',user:{name:'Neuer Zuschauer'}}});await page.waitForTimeout(150);
   if(out){await host().screenshot({path:out+'/chat-desktop.png'});await popup.screenshot({path:out+'/chat-window.png'});await page.setViewportSize({width:390,height:1100});await host().screenshot({path:out+'/chat-mobile.png'});}
   await extras();await page.locator('#set-chat-title').click();await page.waitForTimeout(200);assert(await tab().isHidden());assert(popup.isClosed());assert(await page.locator('#workspace-view-links').isVisible());assert(requests.some(p=>p.request==='UnSubscribe'));assert(requests.filter(p=>p.request==='UnSubscribe').every(p=>!((p.events.Twitch||[]).includes('RewardRedemption'))));checks.push('disable closes window and returns to Overlays without disconnect');
   assert.equal(sockets.length,connected);assert.deepEqual(errors,[]);checks.push('no page errors or additional sockets');
   await extras();await page.locator('#set-chat-title').click();await openChat();
   await page.evaluate(()=>{window.qaOpen=window.open;window.open=()=>null;});await host().getByRole('button',{name:'Chatfenster öffnen',exact:true}).click();await page.waitForTimeout(120);assert((await host().locator('.fs-chat-send-status').innerText()).includes('blockiert'));await page.evaluate(()=>window.open=window.qaOpen);checks.push('blocked popup gives recoverable notice');
   const [again]=await Promise.all([page.waitForEvent('popup'),host().getByRole('button',{name:'Chatfenster öffnen',exact:true}).click()]);await again.waitForSelector('.fs-chat-composer');assert(!(await host().locator('.fs-chat-send-status').innerText()).includes('blockiert'));checks.push('successful popup retry restores actual send status');
   const afterOpen=sockets.length;await again.locator('.fs-chat-composer input').fill('Vor Fenster-Reload');await again.waitForTimeout(150);await again.reload();await again.waitForTimeout(150);assert.equal(sockets.length,afterOpen);checks.push('chat window reload never starts platform socket');
   await again.locator('.fs-chat-composer input').fill('Neuer Fenster-Entwurf');await page.evaluate(p=>window.qaPopup.postMessage(p,location.origin),stale);await again.waitForTimeout(100);assert.equal(await again.locator('.fs-chat-composer input').inputValue(),'Neuer Fenster-Entwurf');checks.push('old popup instance snapshot ignored after window reload');
   await page.reload();await openChat();await page.waitForTimeout(2300);emit(message('reattach','Nach Hauptseiten-Reload'));await again.waitForFunction(()=>document.querySelector('.fs-chat-text')?.textContent==='Nach Hauptseiten-Reload');assert.equal(sockets.length,afterOpen+1);checks.push('existing window reattaches to reloaded owner');
   const pages=context.pages().length;await host().getByRole('button',{name:'Chatfenster öffnen',exact:true}).click();assert.equal(context.pages().length,pages);checks.push('open focuses existing window');
   sendMode='timeout';await again.locator('.fs-chat-composer select').selectOption('youtube');await again.locator('.fs-chat-composer input').fill('Kein Enter-Duplikat');await again.locator('.fs-chat-composer input').press('Enter');await again.locator('.fs-chat-composer input').press('Enter');await again.waitForTimeout(100);assert.equal(sends,3);checks.push('pending send blocks repeated Enter across views');
   await page.close();await again.waitForTimeout(2200);assert((await again.locator('.fs-chat-connection').innerText()).includes('Hauptseite nicht erreichbar'));assert(await again.getByRole('button',{name:'Senden',exact:true}).isDisabled());assert.equal(sockets.length,afterOpen+1);checks.push('owner close disables composer without reconnecting');
   assert.deepEqual(errors,[]);
   const result={ok:true,checks:checks.length,results:checks};console.log(JSON.stringify(result));if(out)fs.writeFileSync(out+'/browser-result.json',JSON.stringify(result,null,2));
 }catch(error){if(out&&!page.isClosed())await page.screenshot({path:out+'/failure.png'});throw error;}finally{await browser.close();}
})().catch(error=>{console.error(error);process.exitCode=1;});
