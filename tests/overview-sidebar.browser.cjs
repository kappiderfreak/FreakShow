'use strict';
const qaModules=process.env.WEB_QUALITY_MODULES||require('node:path').join(require('node:os').homedir(),'.codex/tools/web-quality/node_modules');
const assert=require('node:assert/strict'),fs=require('node:fs');
const {chromium}=require(require.resolve('playwright-core',{paths:[qaModules]}));
const origin='http://localhost:18993',out=process.env.FREAKSHOW_QA_OUT;
(async()=>{
 const browser=await chromium.launch({executablePath:'C:/Program Files/Google/Chrome/Application/chrome.exe',headless:true});
 try{
  const context=await browser.newContext({viewport:{width:1440,height:1000},reducedMotion:'reduce'}),page=await context.newPage(),errors=[];
  page.setDefaultTimeout(6000);page.on('pageerror',e=>errors.push(e.message));
  const state={'kappi.ui.theme':'lila','kappi.ui.lang':'de'};
  const images=Array.from({length:65},(_,i)=>({id:'qa-'+i,name:'QA Bild '+String(i).padStart(2,'0'),path:origin+'/qa-image.svg',x:i%5*10,y:i%4*10,width:12,height:10,enabled:false}));
  await require('./virtual-main-fixture.cjs')(context,origin);await context.routeWebSocket(/.*/,ws=>ws.close());
  await context.route('**/ui-state*',r=>{if(r.request().method()==='POST'){const delta=r.request().postDataJSON();Object.assign(state,delta.set);for(const key of delta.del||[])delete state[key];}return r.fulfill({json:state});});
  await context.route('**/ui-private-state*',r=>r.fulfill({json:{}}));
  await context.route('**/qa-image.svg',r=>r.fulfill({contentType:'image/svg+xml',body:'<svg xmlns="http://www.w3.org/2000/svg" width="300" height="200"><rect width="300" height="200" fill="#8070a0"/></svg>'}));
  await context.route('**/external-links*',r=>r.fulfill({json:{ok:true,links:[]}}));
  await context.route('**/video-overlays*',r=>r.fulfill({json:{ok:true,items:[]}}));
  await context.route('**/image-overlays*',r=>r.fulfill({json:{ok:true,images}}));
  await page.goto(origin);await page.locator('#btn-view-overview').click();
  const nav=page.locator('.fs-overview-nav'),list=page.locator('.fs-overview-list'),editor=page.locator('.fs-overview-editor'),toggle=page.locator('#left-nav-toggle');
  await page.waitForFunction(()=>Array.from(document.querySelectorAll('.fs-overview-item')).filter(n=>n.textContent.includes('QA Bild')).length===65).catch(async e=>{console.log(await page.locator('#position-overview').innerText());console.log(errors);throw e;});
  const colors=await page.evaluate(()=>{const a=getComputedStyle(document.querySelector('.fs-overview-list')),b=getComputedStyle(document.querySelector('#video-overlay-list'));return {overview:[a.scrollbarWidth,a.scrollbarColor],reference:[b.scrollbarWidth,b.scrollbarColor]};});
  if(out)await page.locator('#workspace-view-overview').screenshot({path:out+'/overview-'+(process.env.FREAKSHOW_QA_BASELINE?'before':'after')+'.png'});
  const widthBefore=(await editor.boundingBox()).width;await toggle.focus();await toggle.press('Enter');
  const collapsed=await nav.evaluate(n=>({width:n.getBoundingClientRect().width,display:getComputedStyle(n).display,inert:n.inert}));
  if(process.env.FREAKSHOW_QA_BASELINE){console.log(JSON.stringify({colors,widthBefore,collapsed}));}
  assert.deepEqual(colors.overview,colors.reference,'overview must use the existing group scrollbar');
  assert(collapsed.inert&&(collapsed.display==='none'||collapsed.width<1),'overview nav must collapse and leave keyboard order');
  assert((await editor.boundingBox()).width>widthBefore+100,'editor must use released space');
  await toggle.press('Enter');
  await list.evaluate(n=>n.scrollTop=500);await page.locator('[data-overview-key="image:qa-10"].fs-overview-item').click();
  const x=page.locator('[data-overview-field="x"]');await x.fill('123');await x.press('Tab');
  await page.locator('[data-overview-filter]').selectOption('image');await nav.locator('input[type="search"]').fill('QA Bild');
  await list.evaluate(n=>n.scrollTop=500);const scroll=await list.evaluate(n=>n.scrollTop);
  await toggle.focus();await toggle.press('Enter');await toggle.press('Enter');
  assert.equal(await x.inputValue(),'123','draft preserved');assert.equal(await nav.locator('input[type="search"]').inputValue(),'QA Bild');assert.equal(await list.evaluate(n=>n.scrollTop),scroll,'scroll preserved');
  assert.equal(await page.locator('.fs-overview-item.active').getAttribute('data-overview-key'),'image:qa-10');
  for(const [width,height] of [[3440,1440],[2100,1100],[1440,1000],[821,900],[820,1000],[390,844],[320,844]]){
   await page.setViewportSize({width,height});const a=await nav.boundingBox(),b=await editor.boundingBox();
   assert(width>820?a.x+a.width<=b.x+2:b.y>=a.y+a.height-2,'existing left/right or stacked layout '+width);
   await toggle.focus();await toggle.press('Enter');assert(await nav.evaluate(n=>n.inert));
   const hidden=await nav.evaluate(n=>getComputedStyle(n).display==='none'||n.getBoundingClientRect().width<1);assert(hidden,'hidden nav '+width);
   assert(await editor.evaluate(n=>n.getBoundingClientRect().width>180),'usable editor '+width);
   assert(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth),'no horizontal overflow '+width);
   if(out&&[1440,390].includes(width))await page.locator('#workspace-view-overview').screenshot({path:out+'/overview-collapsed-'+width+'.png'});
   await toggle.press('Enter');assert.equal(await x.inputValue(),'123');
  }
  for(const [lang,hide,show] of [['de','Gruppen ausblenden','Gruppen einblenden'],['en','Hide groups','Show groups'],['es','Ocultar grupos','Mostrar grupos']]){
   await page.setViewportSize({width:1000,height:900});await page.locator('#streamer-icon').click();await page.locator('[data-settings-panel="extras"]').click();await page.locator('#set-language').selectOption(lang);await page.locator('#btn-view-overview').click();
   await toggle.focus();await toggle.press('Enter');assert.equal(await toggle.getAttribute('aria-label'),show);
   // Language changes rebuild the overview DOM; new controls must stay inert.
   await page.locator('#streamer-icon').click();await page.locator('[data-settings-panel="extras"]').click();await page.locator('#set-language').selectOption(lang==='de'?'en':'de');await page.locator('#btn-view-overview').click();assert(await nav.evaluate(n=>n.inert));
   await toggle.focus();await toggle.press('Enter');assert.equal(await toggle.getAttribute('aria-label'),lang==='de'?'Hide groups':'Gruppen ausblenden');await page.evaluate(()=>document.body.style.zoom='1.5');assert(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth));await page.evaluate(()=>document.body.style.zoom='');
  }
  await toggle.focus();await toggle.press('Enter');await page.locator('#btn-view-images').click();assert(await page.locator('.image-nav-aside').evaluate(n=>n.inert));await page.locator('#btn-view-overview').click();assert(await nav.evaluate(n=>n.inert));await page.waitForTimeout(500);await page.reload();await page.locator('#btn-view-overview').click();assert(await nav.evaluate(n=>n.inert),'saved collapsed state applies to newly mounted overview');await toggle.focus();await toggle.press('Enter');
  await page.addScriptTag({path:require.resolve('axe-core/axe.min.js',{paths:[qaModules]})});
  const axe=await page.evaluate(async()=>axe.run(document.querySelector('#position-overview'),{runOnly:{type:'tag',values:['wcag2a','wcag2aa']}}));assert.deepEqual(axe.violations.map(v=>v.id),[]);assert.deepEqual(errors,[]);
  console.log('Overview sidebar: shared scrollbar, keyboard collapse/restore, desktop/mobile/zoom, drafts/filter/selection/scroll, DE/EN/ES, remount persistence and axe passed');
 }finally{await browser.close();}
})().catch(e=>{console.error(e);process.exitCode=1;});
