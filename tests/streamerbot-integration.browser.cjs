/* Isolated bridge only. Existing Playwright install via WEB_QUALITY_MODULES. */
const assert=require('node:assert/strict'),fs=require('node:fs');
const {chromium}=require(require.resolve('playwright-core',{paths:[process.env.WEB_QUALITY_MODULES||process.cwd()]}));
assert.equal(process.env.FREAKSHOW_QA_URL,'http://127.0.0.1:18181');
(async()=>{const browser=await chromium.launch({executablePath:process.env.CHROME_PATH||'C:/Program Files/Google/Chrome/Application/chrome.exe',headless:true});const results=[];
try{const page=await browser.newPage({viewport:{width:1280,height:900}});page.setDefaultTimeout(7000);
 const control={mode:'success',sends:0,connections:0,disabled:false};
 const names=['FreakShow - Chat Sender','FreakShow - Output Receiver Live','FreakShow - Resolve Output','FreakShow - Process Event','FreakShow - Just Chatting','FreakShow - Integration Status'];
 await page.routeWebSocket(/.*/,ws=>{control.connections++;control.ws=ws;ws.onMessage(raw=>{const p=JSON.parse(String(raw));
  if(p.request==='GetActions')return ws.send(JSON.stringify({id:p.id,status:'ok',actions:names.map(name=>({name,enabled:!control.disabled||name!=='FreakShow - Chat Sender'}))}));
  if(p.request==='GetInfo')return ws.send(JSON.stringify({id:p.id,status:'ok',info:{name:'QA bot',version:'1.0.4'}}));
  if(p.request==='GetBroadcaster')return ws.send(JSON.stringify({id:p.id,status:'ok',platforms:{},connected:[],disconnected:[]}));
  if(p.request==='GetActiveViewers')return ws.send(JSON.stringify({id:p.id,status:'ok',viewers:[]}));
  if(p.request==='DoAction'){
   ws.send(JSON.stringify({id:p.id,status:'ok'}));let event,body;
   if(p.action.name==='FreakShow - Integration Status'){event='integration.status';body={success:true,result:'ready',error:'',botVersion:'1.0.4',capabilities:['chat-result-v1','process-result-v1','dry-run-v1']};}
   else if(p.action.name==='FreakShow - Chat Sender'){
    control.sends++;if(control.mode==='timeout')return;if(control.mode==='disconnect'){ws.close();return;}
    event='chat.result';const ok=control.mode==='success';body={success:ok,result:ok?'accepted':control.mode==='partial'?'partial':'error',error:ok?'':'No monitored broadcast',platforms:{twitch:false,youtube:ok||control.mode==='partial',kick:false},youtube:{attempted:2,accepted:ok?2:control.mode==='partial'?1:0,failed:ok?0:control.mode==='partial'?1:2}};
   }else{event='process.result';body={success:false,result:'error',error:'QA category not found'};}
   return ws.send(JSON.stringify({event:{source:'General',type:'Custom'},data:{freakShowEvent:event,freakShowProtocol:1,freakShowImportVersion:'1.1.0',freakShowRequestId:p.args.freakShowRequestId,freakShowResult:body}}));
  }ws.send(JSON.stringify({id:p.id,status:'ok'}));
 });ws.send(JSON.stringify({request:'Hello',info:{name:'QA bot',version:'1.0.4'}}));});
 await page.goto(process.env.FREAKSHOW_QA_URL);await page.locator('#streamer-icon').click();await page.locator('[data-settings-panel="extras"]').click();await page.locator('#set-language').selectOption('de');await page.locator('[data-settings-panel="connections"]').click();await page.locator('#freakshow-import-status').filter({hasText:'1.1.0'}).waitFor();
 results.push({check:'import status module and bot version',ok:/Statusmodul geprüft/.test(await page.locator('#freakshow-import-status').innerText())});
 await page.locator('#btn-view-links').click();await page.locator('#chat-platform').selectOption('youtube');
 for(const mode of ['error','partial','success','timeout','disconnect']){
  control.mode=mode;await page.locator('#chat-send-msg').fill('QA '+mode);const count=control.sends;await page.locator('#chat-send-btn').click();
  if(mode==='timeout'){await page.locator('#chat-send-msg').press('Enter');await page.locator('#chat-send-msg').press('Enter');}
  await page.waitForFunction(()=>!document.querySelector('#chat-send-btn').disabled,{},{timeout:16000});
  const value=await page.locator('#chat-send-msg').inputValue(),text=await page.locator('#chat-send-status').innerText();
  const ok=value===(mode==='success'?'':'QA '+mode)&&control.sends-count===1;
  results.push({check:mode,value,text,requests:control.sends-count,ok});assert(ok,mode);
  if(mode==='disconnect'){
   await page.waitForFunction(()=>document.querySelector('#freakshow-import-status').textContent.includes('1.1.0'),{},{timeout:10000});
   results.push({check:'disconnect warning survives reconnection',ok:/Sendestatus unbestätigt/.test(await page.locator('#chat-send-status').innerText())&&control.connections===2});
  }
 }
 await page.setViewportSize({width:320,height:844});
 for(const lang of ['de','en','es']){await page.locator('#streamer-icon').click();await page.locator('[data-settings-panel="extras"]').click();await page.locator('#set-language').selectOption(lang);await page.locator('[data-settings-panel="connections"]').click();results.push({check:'320px '+lang,text:await page.locator('#freakshow-import-status').innerText(),ok:await page.evaluate(()=>document.documentElement.scrollWidth===innerWidth)});await page.locator('#btn-view-links').click();}
 const response=await page.request.get(process.env.FREAKSHOW_QA_URL+'/chat-import-code');const text=(await response.text()).trim();const source=fs.readFileSync(require('node:path').join(__dirname,'../FreakShow.sb'),'utf8').trim();results.push({check:'served complete import matches file',ok:response.status()===200&&text===source});
}finally{await browser.close();}
const result={checks:results.length,failures:results.filter(x=>!x.ok),results};if(process.env.FREAKSHOW_QA_RESULT)fs.writeFileSync(process.env.FREAKSHOW_QA_RESULT,JSON.stringify(result,null,2));console.log(JSON.stringify(result));if(result.failures.length)process.exitCode=1;
})().catch(e=>{console.error(e);process.exitCode=1;});
