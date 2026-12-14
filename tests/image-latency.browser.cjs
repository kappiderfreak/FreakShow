'use strict';
const assert=require('node:assert/strict'),fs=require('node:fs'),path=require('node:path'),os=require('node:os');
const qa=process.env.WEB_QUALITY_MODULES||path.join(os.homedir(),'.codex/tools/web-quality/node_modules');
const {chromium}=require(require.resolve('playwright-core',{paths:[qa]}));
(async()=>{const browser=await chromium.launch({executablePath:'C:/Program Files/Google/Chrome/Application/chrome.exe',headless:true});const results=[];try{
 for(const origin of ['http://127.0.0.1:18081','http://192.0.2.10:18081']){
  const page=await browser.newPage();let enabled=false;const errors=[];page.on('pageerror',e=>errors.push(e.message));
  await page.route('**/*',r=>{const url=new URL(r.request().url());if(url.origin!==origin)return r.abort();
   if(url.pathname==='/test')return r.fulfill({contentType:'text/html',body:'<script defer src="/app/overlay-images.js"></script>'});
   if(url.pathname==='/app/overlay-images.js')return r.fulfill({contentType:'text/javascript',body:fs.readFileSync(path.join(__dirname,'../app/overlay-images.js'))});
   if(url.pathname==='/image-overlays')return r.fulfill({json:{ok:true,images:[{id:'qa',path:'/qa.svg',enabled,x:10,y:10,width:20,height:20}]}});
   if(url.pathname==='/qa.svg')return r.fulfill({contentType:'image/svg+xml',body:'<svg xmlns="http://www.w3.org/2000/svg" width="40" height="40"><rect width="40" height="40" fill="purple"/></svg>'});
   return r.fulfill({status:404,body:''});
  });
  await page.goto(origin+'/test');await page.locator('#kappi-image-overlays').waitFor({state:'attached'});
  const samples=[];
  for(const on of [true,false,true,false]){const start=performance.now();enabled=on;await page.waitForFunction(on=>{const i=document.querySelector('#kappi-image-overlays img');return on?!!(i&&i.complete&&i.naturalWidth):!i},on);samples.push({enabled:on,ms:Math.round(performance.now()-start)});}
  assert.deepEqual(errors,[]);results.push({origin,samples});await page.close();
 }
 console.log(JSON.stringify({fixtureOnly:true,results}));if(process.env.FREAKSHOW_TIMING_OUT)fs.writeFileSync(process.env.FREAKSHOW_TIMING_OUT,JSON.stringify({fixtureOnly:true,results},null,2));
 assert(results.every(r=>r.samples.every(s=>s.ms<1000)),'Image state should reach the output within one second in the controlled browser fixture');
}finally{await browser.close()}})().catch(e=>{console.error(e);process.exitCode=1});
