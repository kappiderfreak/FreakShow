'use strict';
const qaModules=process.env.WEB_QUALITY_MODULES||require('node:path').join(require('node:os').homedir(),'.codex/tools/web-quality/node_modules');
const assert=require('node:assert/strict'),fs=require('node:fs');
const {chromium}=require(require.resolve('playwright-core',{paths:[qaModules]}));
const origin='http://192.0.2.10:18081',out=process.env.FREAKSHOW_QA_OUT;
(async()=>{
 const browser=await chromium.launch({executablePath:'C:/Program Files/Google/Chrome/Application/chrome.exe',headless:true,args:['--mute-audio']});
 try{
  const context=await browser.newContext({viewport:{width:1440,height:1000}}),page=await context.newPage(),errors=[],posts=[];
  page.setDefaultTimeout(6000);page.on('pageerror',e=>errors.push(e.message));
  let audio={volume:80,muted:false},deny=false,failWrite=false;
  const state={'kappi.ui.lang':'de','kappi.ui.theme':'lila'};
  await context.addInitScript(()=>{window.qaVolume=Object.getOwnPropertyDescriptor(HTMLMediaElement.prototype,'volume').get;window.qaMuted=Object.getOwnPropertyDescriptor(HTMLMediaElement.prototype,'muted').get;});
  await require('./virtual-main-fixture.cjs')(context,origin);await context.routeWebSocket(/.*/,ws=>ws.close());
  await context.route(origin+'/',r=>r.fulfill({contentType:'text/html',body:fs.readFileSync(require.resolve('../app/websocket-diagnose.html'),'utf8').replaceAll('__BRIDGE_CONTROL_TOKEN__','qa-token')}));
  await context.route('**/qa-output',r=>r.fulfill({contentType:'text/html',body:'<video id="qa-media"></video><script>document.querySelector("video").volume=.4;</script><script src="/app/media-master-audio.js"></script>'}));
  await context.route('**/ui-state*',r=>{if(r.request().method()==='POST'){const d=r.request().postDataJSON();Object.assign(state,d.set);for(const k of d.del||[])delete state[k];}return r.fulfill({json:state});});
  await context.route('**/ui-private-state*',r=>r.fulfill({json:{}}));
  await context.route('**/program-info',r=>r.fulfill({status:403,json:{ok:false,error:'Local trusted settings request required'}}));
  await context.route('**/program-settings',r=>r.request().method()==='POST'?r.fulfill({status:403,json:{ok:false,error:'Local trusted settings request required'}}):r.fulfill({json:{startup:{outputMode:'last',delaySeconds:0},audio,defaults:{video:{volume:70}}}}));
  await context.route('**/audio-settings',r=>{
   const data=r.request().postDataJSON();posts.push(data);assert.equal(r.request().headers()['x-kappi-token'],'qa-token');
   if(failWrite)return r.fulfill({status:400,json:{ok:false,error:'Audio settings could not be saved',code:'audio_save_failed'}});
   if(deny)return r.fulfill({status:403,json:{ok:false,error:'Same-origin audio request required'}});
   assert.deepEqual(Object.keys(data).sort(),['muted','volume']);audio=data;return r.fulfill({json:audio});
  });
  await page.goto(origin);await page.locator('#streamer-icon').click();await page.locator('[data-settings-panel="audio"]').click();
  const slider=page.locator('#ps-volume'),mute=page.locator('#ps-muted'),save=page.locator('[data-program-action="save-audio"]');
  await page.waitForFunction(()=>!document.querySelector('[data-program-action="save-audio"]').disabled);
  assert.equal(await slider.inputValue(),'80');assert.equal(await slider.evaluate(n=>n.style.getPropertyValue('--range-fill')),'80%','loaded range fill must match gain');
  const output=await context.newPage();await output.goto(origin+'/qa-output');
  async function checkNative(volume,muted){await output.waitForFunction(({volume,muted})=>{const el=document.querySelector('video');return Math.abs(window.qaVolume.call(el)-volume)<.00001&&window.qaMuted.call(el)===muted;},{volume,muted});}
  await checkNative(.32,false);
  await slider.fill('25');assert.equal(await page.locator('#ps-volume-value').textContent(),'25 %');assert.equal(await slider.evaluate(n=>n.style.getPropertyValue('--range-fill')),'25%');await save.click();await page.waitForFunction(()=>document.querySelector('#ps-status-audio').textContent==='Gespeichert.');await checkNative(.1,false);
  await mute.check();await save.click();await checkNative(.1,true);assert.equal(await output.locator('video').evaluate(n=>n.volume),.4,'individual volume preserved');
  await page.reload();await page.locator('#streamer-icon').click();assert.equal(await page.locator('.settings-nav-item.active').getAttribute('data-settings-panel'),'audio');await page.waitForFunction(()=>document.querySelector('#ps-volume').value==='25');assert(await mute.isChecked());assert.equal(await slider.evaluate(n=>n.style.getPropertyValue('--range-fill')),'25%');
  deny=true;await slider.fill('70');await save.click();await page.waitForFunction(()=>document.querySelector('#ps-status-audio').textContent.includes('Same-origin audio'));assert.equal(audio.volume,25);assert.equal(await page.evaluate(()=>FreakShowMasterAudio.getSettings().volume),25,'failed save must not apply new gain');
  deny=false;await mute.uncheck();await slider.fill('0');await save.click();await checkNative(0,false);assert.equal(await slider.evaluate(n=>n.style.getPropertyValue('--range-fill')),'0%');await slider.fill('100');await save.click();await checkNative(.4,false);
  await page.locator('[data-settings-panel="connections"]').click();assert(await page.locator('#obs-connection-card').isHidden(),'connections no longer includes OBS');await page.locator('[data-settings-panel="obs"]').click();assert(await page.locator('#obs-connection-card').isVisible());assert.equal(await page.locator('#obs-connection-card').getAttribute('data-settings-section'),'obs');assert(await page.locator('#obs-plugin-download').isVisible());
  for(const [width,height] of [[1440,1000],[820,1100],[390,844]]){
   await page.setViewportSize({width,height});assert(await page.locator('#obs-connection-card').evaluate(n=>n.scrollWidth<=n.clientWidth+2));if(out){await page.locator('#obs-connection-card').screenshot({path:out+'/obs-settings-'+width+'.png'});await page.locator('#obs-connection-card h3').scrollIntoViewIfNeeded();await page.screenshot({path:out+'/obs-panel-'+width+'.png'});}
  }
  for(const lang of ['de','en','es']){
   await page.locator('[data-settings-panel="extras"]').click();await page.locator('#set-language').selectOption(lang);await page.locator('[data-settings-panel="audio"]').click();assert(await slider.isVisible());assert((await page.locator('#ps-volume-value').textContent()).includes('100'));failWrite=true;await save.click();await page.waitForFunction(text=>document.querySelector('#ps-status-audio').textContent.includes(text),({de:'Audioeinstellungen konnten nicht gespeichert werden.',en:'Audio settings could not be saved.',es:'No se pudieron guardar los ajustes de audio.'})[lang]);failWrite=false;assert.equal(audio.volume,100);await page.locator('[data-settings-panel="obs"]').click();assert.equal(await page.locator('[data-settings-panel="obs"]').textContent(),'OBS');assert(await page.locator('#obs-connection-card').isVisible());
  }
  assert.deepEqual(errors,[]);console.log('LAN audio browser: isolated audio-only POST, 25%/mute/unmute reach native media in output page, persistence/reload, range fill, failed-save isolation; own OBS panel DE/EN/ES and mobile passed');
 }finally{await browser.close();}
})().catch(e=>{console.error(e);process.exitCode=1;});
