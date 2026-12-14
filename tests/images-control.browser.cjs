'use strict';
const assert=require('node:assert/strict'),fs=require('node:fs'),path=require('node:path'),os=require('node:os');
const modules=process.env.WEB_QUALITY_MODULES||path.join(os.homedir(),'.codex/tools/web-quality/node_modules');
const {chromium}=require(require.resolve('playwright-core',{paths:[modules]}));
(async()=>{const browser=await chromium.launch({executablePath:'C:/Program Files/Google/Chrome/Application/chrome.exe',headless:true});try{
 for(const origin of ['http://127.0.0.1:18081','http://192.0.2.10:18081']){
  const context=await browser.newContext({viewport:{width:1440,height:1000}});await require('./virtual-main-fixture.cjs')(context,origin);await context.routeWebSocket(/.*/,ws=>ws.close());
  const errors=[],state={};let fail=true,ambiguous=false,posts=0;
  let images=[{id:'qa-image',name:'QA Image',path:'images/qa.svg',enabled:false,showLocal:true,showOutput:true,width:20,height:20,x:10,y:10,opacity:100}];
  context.on('page',p=>p.on('pageerror',e=>errors.push(e.message)));
  await context.route(origin+'/',r=>r.fulfill({contentType:'text/html',body:fs.readFileSync(path.join(__dirname,'../app/websocket-diagnose.html'),'utf8').replaceAll('__BRIDGE_CONTROL_TOKEN__','qa-token')}));
  await context.route('**/ui-state*',r=>{if(r.request().method()==='POST'){const d=r.request().postDataJSON();Object.assign(state,d.set);for(const k of d.del||[])delete state[k]}return r.fulfill({json:state})});
  await context.route('**/image-overlays*',r=>{if(r.request().method()==='POST'){assert.equal(r.request().headers()['x-kappi-token'],'qa-token');posts++;if(fail)return r.fulfill({status:500,json:{ok:false,error:'image settings could not be saved'}});images=r.request().postDataJSON().images;if(ambiguous)return r.abort('failed');}return r.fulfill({json:{ok:true,images}})});
  await context.route('**/content/images/*',r=>r.fulfill({contentType:'image/svg+xml',body:'<svg xmlns="http://www.w3.org/2000/svg" width="100" height="100"><rect width="100" height="100" fill="purple"/></svg>'}));
  const main=await context.newPage(),out=await context.newPage();main.setDefaultTimeout(6000);out.setDefaultTimeout(6000);
  await main.goto(origin);await out.goto(origin+'/content/index.html?localMonitor=0&primaryMonitor=0');
  await main.locator('#btn-view-images').click();const toggle=main.locator('#image-nav label.switch').first(),checked=main.locator('#image-nav input[type=checkbox]').first();
  await toggle.click();await main.waitForTimeout(300);assert.equal(await checked.isChecked(),false,'Failed save must not leave the image switch on');assert.equal(images[0].enabled,false);
  fail=false;await toggle.click();await out.waitForFunction(()=>{const i=document.querySelector('#kappi-image-overlays img');return i&&i.complete&&i.naturalWidth>0});assert.equal(images[0].enabled,true);
  await toggle.click();await out.waitForFunction(()=>!document.querySelector('#kappi-image-overlays img'));assert.equal(images[0].enabled,false);ambiguous=true;await toggle.click();await main.waitForFunction(()=>document.querySelector('#image-nav input[type=checkbox]').checked);await out.waitForFunction(()=>document.querySelector('#kappi-image-overlays img'));await main.waitForTimeout(300);assert.equal(await checked.isChecked(),true,'Ambiguous write must reconcile the actual server state');ambiguous=false;await toggle.click();await out.waitForFunction(()=>!document.querySelector('#kappi-image-overlays img'));assert.equal(posts,5);assert.deepEqual(errors,[]);
  assert.equal(new URL(main.url()).origin,origin);await context.close();console.log('PASS image switch failure, persist, monitor render and hide: '+origin);
 }
}finally{await browser.close()}})().catch(e=>{console.error(e);process.exitCode=1});
