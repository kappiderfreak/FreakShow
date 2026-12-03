'use strict';
const qaModules=process.env.WEB_QUALITY_MODULES||require('node:path').join(require('node:os').homedir(),'.codex/tools/web-quality/node_modules');
const assert=require('node:assert/strict'),fs=require('node:fs');
const {chromium}=require(require.resolve('playwright-core',{paths:[qaModules]}));
const origin='http://freakshow.test',out=process.env.FREAKSHOW_QA_OUT;
(async()=>{
 const browser=await chromium.launch({executablePath:'C:/Program Files/Google/Chrome/Application/chrome.exe',headless:true}),context=await browser.newContext(),page=await context.newPage();const errors=[],saves=[],checks=[];page.on('pageerror',e=>errors.push(e.message));
 try{
  await require('./virtual-main-fixture.cjs')(context,origin);await context.routeWebSocket(/.*/,ws=>ws.close());
  await context.route('**/ui-state*',r=>r.fulfill({json:{'kappi.ui.theme':'lila','kappi.ui.lang':'de'}}));await context.route('**/ui-private-state*',r=>r.fulfill({json:{}}));
  await context.route('**/obs/status',r=>r.fulfill({json:{configured:true,ready:true,state:'connected',obsName:'OBS Wohnzimmer <A> &',identityConfirmed:true,portManaged:true,mediaPort:18123,mediaBindAddress:'192.0.2.10',config:{enabled:true,host:'192.0.2.10',port:4455,mediaPort:18084,fps:60,quality:95,maxWidth:1920,maxHeight:1080,lan:true}}}));
  await context.route('**/obs/connection',r=>{saves.push(r.request().postDataJSON());return r.fulfill({json:{ok:true}});});
  await page.goto(origin);await page.locator('#obs-connection-card').waitFor({state:'attached'});
  await page.locator('#streamer-icon').click();await page.locator('[data-settings-panel="obs"]').click();
  const card=page.locator('#obs-connection-card');await card.waitFor({state:'visible'});await page.waitForFunction(()=>document.querySelector('#obs-host').value==='192.0.2.10');
  assert.equal(await page.locator('#obs-fps').inputValue(),'60');assert.equal(await page.locator('#obs-size').inputValue(),'1080');assert.equal(await page.locator('#obs-identity-name').textContent(),'OBS Wohnzimmer <A> &');assert.equal(await page.locator('#obs-identity-name').locator('*').count(),0);assert(await page.locator('#obs-media-port').isDisabled());assert.equal(await page.locator('#obs-media-port').inputValue(),'18123');assert((await page.locator('#obs-identity-endpoint').textContent()).includes('192.0.2.10:4455'));assert.equal(await page.locator('#obs-fps option[value="144"]').count(),1);checks.push('saved configuration, exact OBS identity, managed port and 144 target');
  for(const [width,height,name] of [[1440,1000,'desktop'],[820,1100,'tablet'],[390,844,'mobile']]){
   await page.setViewportSize({width,height});await card.scrollIntoViewIfNeeded();
   const geometry=await card.evaluate(n=>{const r=n.getBoundingClientRect();return {width:r.width,scroll:n.scrollWidth,client:n.clientWidth,fields:Array.from(n.querySelectorAll('input,select,button')).map(f=>{const b=f.getBoundingClientRect();return{left:b.left,right:b.right,width:b.width};}),left:r.left,right:r.right};});
   assert(geometry.scroll<=geometry.client+2,JSON.stringify(geometry));assert(geometry.fields.every(f=>f.width===0||(f.left>=geometry.left-1&&f.right<=geometry.right+1)),name+' fields within card');
   if(out)await card.screenshot({path:out+'/obs-connection-'+name+'.png'});checks.push(name+' fits existing settings card');
  }
  await page.setViewportSize({width:1440,height:1000});
  for(const [lang,label] of [['de','OBS · Szenenübertragung'],['en','OBS · Scene transfer'],['es','OBS · Transmisión de escenas']]){
   await page.evaluate(lang=>{document.documentElement.lang=lang;},lang);await page.waitForFunction(label=>document.querySelector('#obs-connection-card h3').textContent===label,label);assert.equal(await page.locator('#obs-password').inputValue(),'');
   await page.setViewportSize({width:390,height:844});assert(await card.evaluate(n=>n.scrollWidth<=n.clientWidth+2),lang+' mobile card fits');
   await page.setViewportSize({width:1000,height:800});await page.evaluate(()=>document.body.style.zoom='1.5');assert(await card.evaluate(n=>n.scrollWidth<=n.clientWidth+2),lang+' 150% zoom card fits');await page.evaluate(()=>document.body.style.zoom='');await page.setViewportSize({width:1440,height:1000});checks.push(lang+' translated, mobile/zoom fit and password stays private');
  }
  await page.locator('#obs-host').fill('127.0.0.1');await page.locator('#obs-password').fill('synthetic-password');await page.locator('#obs-size').selectOption('720');await page.locator('#obs-connection-card button[type="submit"]').click();await page.waitForFunction(()=>document.querySelector('#obs-password').value==='');assert.equal(saves.length,1);assert.equal(saves[0].maxWidth,1280);assert.equal(saves[0].password,'synthetic-password');checks.push('save quality and separate password');
  await page.locator('#obs-connection-card button[type="submit"]').click();await page.waitForTimeout(100);assert.equal(saves.length,2);assert.ok(!('password' in saves[1]));checks.push('empty field preserves saved password');
  await page.locator('#obs-disconnect').click();await page.waitForTimeout(100);assert.equal(saves[2].enabled,false);checks.push('manual disconnect explicit');
  assert.deepEqual(errors,[]);console.log(JSON.stringify({ok:true,checks:checks.length,results:checks}));
 }finally{await browser.close();}
})().catch(e=>{console.error(e);process.exitCode=1;});
