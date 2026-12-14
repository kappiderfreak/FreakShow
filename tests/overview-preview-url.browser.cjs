'use strict';
const assert=require('node:assert/strict'),fs=require('node:fs'),path=require('node:path'),os=require('node:os');
const {chromium}=require(require.resolve('playwright-core',{paths:[path.join(os.homedir(),'.codex/tools/web-quality/node_modules')]}));
(async()=>{const browser=await chromium.launch({executablePath:'C:/Program Files/Google/Chrome/Application/chrome.exe',headless:true});try{
 for(const origin of ['http://127.0.0.1:18081','http://192.0.2.10:18081']){
  const context=await browser.newContext({viewport:{width:1440,height:1000}}),page=await context.newPage();await require('./virtual-main-fixture.cjs')(context,origin);await context.routeWebSocket(/.*/,ws=>ws.close());let state={};const images=[{id:'qa',name:'QA Preview',path:'images/qa #%.svg',enabled:false,x:10,y:10,width:20,height:20}];
  await context.route(origin+'/',r=>r.fulfill({contentType:'text/html',body:fs.readFileSync(path.join(__dirname,'../app/websocket-diagnose.html'),'utf8').replaceAll('__BRIDGE_CONTROL_TOKEN__','qa-token')}));
  await context.route('**/ui-state*',r=>{if(r.request().method()==='POST'){const d=r.request().postDataJSON();Object.assign(state,d.set||{});for(const k of d.del||[])delete state[k]}return r.fulfill({json:state})});
  await context.route('**/image-overlays*',r=>r.fulfill({json:{ok:true,images}}));
  await context.route('**/content/images/*',r=>r.fulfill({contentType:'image/svg+xml',body:'<svg xmlns="http://www.w3.org/2000/svg" width="40" height="40"><rect width="40" height="40" fill="purple"/></svg>'}));
  await page.goto(origin);await page.locator('#btn-view-overview').click();const img=page.locator('.fs-overview-stage img').first();await img.waitFor({state:'attached'});assert.equal(await img.getAttribute('src'),origin+'/content/images/qa%20%23%25.svg');await page.waitForFunction(()=>{const i=document.querySelector('.fs-overview-stage img');return i&&i.complete&&i.naturalWidth>0});assert.equal(images[0].path,'images/qa #%.svg');if(process.env.FREAKSHOW_QA_OUT)await page.locator('.fs-overview-stage').screenshot({path:path.join(process.env.FREAKSHOW_QA_OUT,'preview-'+new URL(origin).hostname+'.png')});await context.close();console.log('PASS overview image path, encoding and loaded preview: '+origin);
 }
}finally{await browser.close()}})().catch(e=>{console.error(e);process.exitCode=1});
