'use strict';
const qaModules=process.env.WEB_QUALITY_MODULES||require('node:path').join(require('node:os').homedir(),'.codex/tools/web-quality/node_modules');
const assert=require('node:assert/strict'),fs=require('node:fs'),path=require('node:path');
const {chromium}=require(require.resolve('playwright-core',{paths:[qaModules]}));
const fixture=process.env.FREAKSHOW_OBS_FRAME||path.join(__dirname,'../obs-plugin/build-v2/v2-alpha.fsv');
(async()=>{
 const browser=await chromium.launch({executablePath:'C:/Program Files/Google/Chrome/Application/chrome.exe',headless:true}),page=await browser.newPage({viewport:{width:1000,height:640}});const errors=[];page.on('pageerror',e=>errors.push(e.message));
 try{
  await page.route('http://freakshow.test/**',r=>{if(r.request().url().endsWith('obs-live-view.js'))return r.fulfill({contentType:'text/javascript',body:fs.readFileSync(path.join(__dirname,'../app/obs-live-view.js'))});return r.fulfill({contentType:'text/html',body:'<!doctype html><style>body{background:#211b31;color:white;font:14px Consolas;margin:16px}canvas{width:960px;height:540px;background:repeating-conic-gradient(#483b61 0% 25%,#2b233d 0% 50%) 0 0/24px 24px}</style><p>FreakShow · synthetische OBS-Testszene · JPEG 4:4:4 + verlustfreie Transparenz</p><canvas id="scene"></canvas><script src="/obs-live-view.js"></script>'});});
  await page.goto('http://freakshow.test/');
  const result=await page.evaluate(async bytes=>{
   let frame;const api=window.FreakShowObsLive,parser=api.createParser(f=>frame=f);parser.push(new Uint8Array(bytes));parser.finish();
   const canvas=document.getElementById('scene'),renderer=api.createRenderer(canvas);await renderer.draw(frame);
   function pixel(x,y){const gl=canvas.getContext('webgl'),out=new Uint8Array(4);gl.readPixels(x,canvas.height-1-y,1,1,gl.RGBA,gl.UNSIGNED_BYTE,out);return Array.from(out);}
   const actual={mode:renderer.mode,width:canvas.width,height:canvas.height,red:pixel(100,100),green:pixel(1050,600),gray:pixel(1050,100),transparent:pixel(1800,1000)};
   const other=document.createElement('canvas'),fallback=api.createRenderer(other,{context:'2d'});await fallback.draw(frame);actual.fallback=Array.from(other.getContext('2d').getImageData(100,100,1,1).data);fallback.dispose();
   let rejected=false;try{await renderer.draw(Object.assign({},frame,{alpha:new Uint8Array([0,1,2])}));}catch(e){rejected=true;}actual.badAlphaRejected=rejected;actual.cleared=pixel(100,100);
   await renderer.draw(frame);return actual;
  },Array.from(fs.readFileSync(fixture)));
  assert.equal(result.mode,'webgl');assert.equal(result.width,1920);assert.equal(result.height,1080);
  assert(Math.abs(result.red[0]-128)<=3&&result.red[1]<=3&&result.red[2]<=3&&Math.abs(result.red[3]-128)<=1,JSON.stringify(result));
  assert(result.green[1]>=250&&result.green[3]===255);assert.equal(result.transparent[3],0);assert(Math.abs(result.gray[0]-64)<=3&&Math.abs(result.gray[3]-128)<=1);
  assert(result.fallback[0]>=250&&Math.abs(result.fallback[3]-128)<=1);assert(result.badAlphaRejected);assert.deepEqual(result.cleared,[0,0,0,0]);assert.deepEqual(errors,[]);
  if(process.env.FREAKSHOW_QA_OUT)await page.screenshot({path:process.env.FREAKSHOW_QA_OUT+'/obs-v2-gpu-browser.png'});
  console.log(JSON.stringify({ok:true,checks:8,result}));
 }finally{await browser.close();}
})().catch(e=>{console.error(e);process.exitCode=1;});
