'use strict';
const qaModules=process.env.WEB_QUALITY_MODULES||require('node:path').join(require('node:os').homedir(),'.codex/tools/web-quality/node_modules');
const assert=require('node:assert/strict'),fs=require('node:fs'),crypto=require('node:crypto');
const {chromium}=require(require.resolve('playwright-core',{paths:[qaModules]}));
const meta=require('../app/obs-plugin-package.json'),zip=fs.readFileSync(require.resolve('../app/obs-plugin-package.zip'));
const origin='http://localhost:18993',out=process.env.FREAKSHOW_QA_OUT;
(async()=>{
 const browser=await chromium.launch({executablePath:'C:/Program Files/Google/Chrome/Application/chrome.exe',headless:true});
 try{
  const context=await browser.newContext({acceptDownloads:true}),page=await context.newPage(),errors=[],saves=[],downloads=[];
  let manifestMissing=false,assetMode='ok';
  page.on('pageerror',e=>errors.push(e.message));page.on('download',d=>downloads.push(d));
  await require('./virtual-main-fixture.cjs')(context,origin);await context.routeWebSocket(/.*/,ws=>ws.close());
  const uiState={'kappi.ui.theme':'lila','kappi.ui.lang':'de'};
  await context.route('**/ui-state*',r=>{if(r.request().method()==='POST'){const delta=r.request().postDataJSON();Object.assign(uiState,delta.set);for(const key of delta.del||[])delete uiState[key];}return r.fulfill({json:uiState});});
  await context.route('**/ui-private-state*',r=>r.fulfill({json:{}}));
  await context.route('**/obs/status',r=>r.fulfill({json:{configured:false,mode:'disabled',state:'disconnected'}}));
  await context.route('**/obs/connection',r=>{saves.push(r.request().postDataJSON());return r.fulfill({json:{ok:true}});});
  await context.route('**/obs-plugin-package.json',r=>manifestMissing?r.fulfill({status:404,body:''}):r.fulfill({json:meta}));
  await context.route('**/obs-plugin-package.zip',r=>{
   if(assetMode==='missing')return r.fulfill({status:404,body:''});
   const data=Buffer.from(zip);if(assetMode==='corrupt')data[100]^=1;
   return r.fulfill({body:data,contentType:'application/zip'});
  });
  await page.goto(origin);await page.locator('#obs-connection-card').waitFor({state:'attached'});
  await page.locator('#streamer-icon').click();await page.locator('[data-settings-panel="obs"]').click();
  const card=page.locator('#obs-connection-card'),button=page.locator('#obs-plugin-download'),status=page.locator('#obs-plugin-status');
  await button.waitFor({state:'visible'});await page.waitForFunction(()=>!document.querySelector('#obs-plugin-download').disabled);
  assert((await page.locator('#obs-plugin-meta').textContent()).includes('2.1.0'));
  await page.locator('#obs-plugin-package summary').click();
  for(const [lang,label] of [['de','OBS-Plugin als ZIP speichern'],['en','Save OBS plugin ZIP'],['es','Guardar ZIP del plugin de OBS']]){
   await page.evaluate(lang=>document.documentElement.lang=lang,lang);await page.waitForFunction(label=>document.querySelector('#obs-plugin-download').textContent===label,label);
   for(const [width,height,name,zoom] of [[1440,1000,'desktop',1],[820,1100,'tablet',1],[390,844,'mobile',1],[1000,800,'zoom',1.5]]){
    await page.setViewportSize({width,height});await page.evaluate(z=>document.body.style.zoom=String(z),zoom);
    assert(await card.evaluate(n=>n.scrollWidth<=n.clientWidth+2),lang+' '+name+' card overflow');
    if(out&&lang==='de')await page.locator('#obs-plugin-package').screenshot({path:out+'/plugin-download-'+name+'.png'});
   }
  }
  await page.evaluate(()=>{document.body.style.zoom='';document.documentElement.lang='de';});await page.setViewportSize({width:1440,height:1000});
  const waiting=page.waitForEvent('download');await button.click();const download=await waiting;
  assert.equal(download.suggestedFilename(),meta.filename);assert.equal(await download.failure(),null);
  assert.equal(crypto.createHash('sha256').update(fs.readFileSync(await download.path())).digest('hex'),meta.sha256);
  assert.equal(saves.length,0,'download must not change any connection');
  await page.waitForFunction(()=>document.querySelector('#obs-plugin-status').textContent==='Download gestartet.');
  assert(await page.locator('#obs-plugin-retry').isHidden());
  for(const mode of ['missing','corrupt']){
   assetMode=mode;await button.click();await page.waitForFunction(()=>document.querySelector('#obs-plugin-status').textContent.startsWith('Download fehlgeschlagen'));
   assert(await page.locator('#obs-plugin-retry').isVisible());assert.equal(downloads.length,1,mode+' must not download');
  }
  manifestMissing=true;await page.locator('#obs-plugin-retry').click();await page.waitForFunction(()=>document.querySelector('#obs-plugin-status').textContent.startsWith('OBS-Plugin-Paket nicht verfügbar'));
  assert(await button.isDisabled());await page.locator('#obs-disconnect').click();await page.waitForTimeout(100);assert(await button.isDisabled(),'saving connection must not enable missing package');
  manifestMissing=false;assetMode='ok';await page.locator('#obs-plugin-retry').click();await page.waitForFunction(()=>!document.querySelector('#obs-plugin-download').disabled);
  assert.deepEqual(errors,[]);assert.equal(await status.textContent(),'');
  console.log('OBS plugin browser: exact ZIP download/hash, DE/EN/ES, desktop/tablet/mobile/zoom, unavailable/corrupt package, retry and connection isolation passed');
 }finally{await browser.close();}
})().catch(e=>{console.error(e);process.exitCode=1;});
