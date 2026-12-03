'use strict';
const qaModules=process.env.WEB_QUALITY_MODULES||require('node:path').join(require('node:os').homedir(),'.codex/tools/web-quality/node_modules');
const assert=require('node:assert/strict'),fs=require('node:fs');
const {chromium}=require(require.resolve('playwright-core',{paths:[qaModules]}));
const origin='http://localhost:18993',out=process.env.FREAKSHOW_QA_OUT,baseline=process.env.FREAKSHOW_QA_BASELINE;
(async()=>{
 const browser=await chromium.launch({executablePath:'C:/Program Files/Google/Chrome/Application/chrome.exe',headless:true});
 try{
  const context=await browser.newContext({viewport:{width:1440,height:1000},reducedMotion:'reduce'}),page=await context.newPage(),errors=[];let mediaWrites=0;
  page.on('pageerror',e=>errors.push(e.message));page.setDefaultTimeout(6000);
  const state={'kappi.ui.lang':'de','kappi.ui.theme':'lila','kappi.ui.endgame.cheatPresets':'[]'};
  const names=Array.from({length:28},(_,i)=>'QA '+String(i).padStart(2,'0')+' – Ein sehr langer Inhaltsname für den Vergleich der Listen');
  const images=names.map((name,i)=>({id:'i'+i,name,path:origin+'/qa.svg',x:10,y:10,width:20,height:20,enabled:i%2===0}));
  const videos=names.map((name,i)=>({id:'v'+i,name,videoPath:'uploads/qa.mp4',group:'MAIN',managed:true,freePosition:true,videoArea:{x:10,y:15,width:15,height:15},enabled:i%2===0}));
  await require('./virtual-main-fixture.cjs')(context,origin);await context.routeWebSocket(/.*/,ws=>ws.close());
  await context.route('**/ui-state*',r=>{if(r.request().method()==='POST'){const d=r.request().postDataJSON();Object.assign(state,d.set);for(const k of d.del||[])delete state[k];}return r.fulfill({json:state});});
  await context.route('**/ui-private-state*',r=>r.fulfill({json:{}}));
  await context.route('**/external-links*',r=>r.fulfill({json:{ok:true,links:[]}}));
  await context.route('**/qa.svg',r=>r.fulfill({contentType:'image/svg+xml',body:'<svg xmlns="http://www.w3.org/2000/svg" width="40" height="40"><rect width="40" height="40" fill="#8070a0"/></svg>'}));
  await context.route('**/image-overlays*',r=>{if(r.request().method()==='POST')mediaWrites++;return r.fulfill({json:{ok:true,images}});});
  await context.route('**/video-overlays*',r=>{if(r.request().method()==='POST')mediaWrites++;return r.fulfill({json:{ok:true,items:videos}});});
  await page.goto(origin+(process.env.FREAKSHOW_QA_ULTRAWIDE?'/?monitorPreset=ultrawide&monitorWidth=3440&monitorHeight=1440':''));await page.locator('#btn-view-overlays').click();
  const videoNav=page.locator('#workspace-view-overlays .video-manager-nav'),videoRow=page.locator('#video-overlay-list .video-list-item').first();
  await videoRow.waitFor();
  const props=['minHeight','paddingTop','paddingRight','paddingBottom','paddingLeft','gap','borderRadius','fontSize','fontWeight','lineHeight'];
  async function metrics(nav,row){return {width:(await nav.boundingBox()).width,style:await row.evaluate((n,props)=>Object.fromEntries(props.map(p=>[p,getComputedStyle(n)[p]])),props),height:(await row.boundingBox()).height};}
  const reference=await metrics(videoNav,videoRow);
  if(out)await videoNav.screenshot({path:out+'/videos-reference.png'});
  await page.locator('#btn-view-overview').click();const nav=page.locator('.fs-overview-nav'),row=page.locator('.fs-overview-item').first();await row.waitFor();
  const actual=await metrics(nav,row);if(out)await nav.screenshot({path:out+'/overview-'+(baseline?'before':'after')+'.png'});
  if(baseline)console.log(JSON.stringify({reference,actual}));
  assert.equal(actual.width,reference.width,'same navigation width');assert.deepEqual(actual.style,reference.style,'same row spacing/type/radius');assert(Math.abs(actual.height-reference.height)<=1,'same compact row height '+JSON.stringify({actual,reference}));
  assert(await page.locator('.fs-overview-heading').evaluate(n=>n.closest('aside')!==null),'title belongs to list header');
  const titleStyle=await page.locator('.fs-overview-heading h2').evaluate(n=>({size:getComputedStyle(n).fontSize,padding:getComputedStyle(n).padding,bg:getComputedStyle(n).backgroundColor}));assert.equal(titleStyle.size,'13px');assert.equal(titleStyle.padding,'0px');assert.equal(titleStyle.bg,'rgba(0, 0, 0, 0)');
  if(out){
   await page.evaluate(()=>{
    const compare=document.createElement('div');compare.id='qa-list-comparison';Object.assign(compare.style,{position:'fixed',inset:'0 auto auto 0',zIndex:'99999',display:'grid',gridTemplateColumns:'320px 320px',gap:'16px',padding:'16px',background:'var(--t-bg)',width:'688px',height:'760px',boxSizing:'border-box',overflow:'hidden'});
    for(const [id,selector,caption] of [['workspace-view-overlays','#workspace-view-overlays .video-manager-nav','Videos · Referenz'],['workspace-view-overview','.fs-overview-nav','Übersicht · angeglichen']]){
     const section=document.createElement('section');section.id=id;section.style.minWidth='0';const heading=document.createElement('p');heading.textContent=caption;heading.style.margin='0 0 12px';heading.style.fontWeight='700';
     const nav=document.querySelector(selector).cloneNode(true);Object.assign(nav.style,{width:'320px',height:'700px',overflow:'hidden',boxSizing:'border-box',border:'1px solid var(--t-border)',borderRadius:'6px',padding:'10px'});section.append(heading,nav);compare.append(section);
    }
    document.body.append(compare);
   });
   await page.locator('#qa-list-comparison').screenshot({path:out+'/videos-overview-comparison.png'});
   await page.locator('#qa-list-comparison').evaluate(n=>n.remove());
  }
  assert.equal(await row.getAttribute('title'),names[0]+' · Bilder · An');assert((await row.locator('.video-list-name').textContent()).includes(names[0]));
  for(const [width,height] of [[3440,1440],[1440,1000],[821,900],[820,1000],[390,844],[320,844]]){
   await page.setViewportSize({width,height});const a=await nav.boundingBox(),b=await page.locator('.fs-overview-editor').boundingBox();if(process.env.FREAKSHOW_QA_METRICS)console.log(await page.locator('.fs-overview-editor').evaluate((n,width)=>({width,client:n.clientHeight,scroll:n.scrollHeight,overflow:getComputedStyle(n).overflowY,layout:n.parentElement.clientHeight,layoutScroll:n.parentElement.scrollHeight}),width));assert(width>820?a.x+a.width<=b.x+2:b.y>=a.y+a.height-2,'left/right or stack '+width);assert(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth),'no overflow '+width);if(width<=2100)assert(await page.locator('.fs-overview-layout').evaluate(n=>n.scrollHeight<=n.clientHeight+2),'flowing editor must not clip fields '+width);if(width>2100){assert(await page.locator('.fs-overview-editor').evaluate(n=>n.scrollHeight<=n.clientHeight+2),'wide overview must fit without its own scrollbar '+width);const action=await page.locator('.fs-overview-actions').boundingBox();assert(action.y+action.height<=b.y+b.height+1,'save controls remain visible '+width);if(process.env.FREAKSHOW_QA_ULTRAWIDE){const stage=await page.locator('.fs-overview-stage').boundingBox();assert(Math.abs(stage.width/stage.height-3440/1440)<.01,'ultrawide aspect preserved');if(out)await page.screenshot({path:out+'/ultrawide-no-scrollbar.png'});}}
   const toggle=page.locator('#left-nav-toggle');await toggle.focus();await toggle.press('Enter');assert(await nav.evaluate(n=>n.inert));await toggle.press('Enter');
   if(out&&[1440,390].includes(width))await page.locator('#position-overview').screenshot({path:out+'/overview-layout-'+width+'.png'});
  }
  await page.setViewportSize({width:1440,height:1000});await page.locator('.fs-overview-item[data-overview-key="image:i0"]').click();
  const x=page.locator('[data-overview-field="x"]');await x.fill('123');await x.press('Tab');assert(await row.evaluate(n=>n.classList.contains('is-dirty')));await row.focus();await row.press('Tab');
  for(const lang of ['en','es','de']){await page.locator('#streamer-icon').click();await page.locator('[data-settings-panel="extras"]').click();await page.locator('#set-language').selectOption(lang);await page.locator('#btn-view-overview').click();assert.equal(await x.inputValue(),'123');await page.setViewportSize({width:390,height:900});assert(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth));await page.setViewportSize({width:1440,height:1000});}
  await page.evaluate(()=>document.body.style.zoom='1.5');assert(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth));await page.evaluate(()=>document.body.style.zoom='');
  // Both lists must continue to consume the same theme and font declarations.
  for(const theme of ['lila','gruen','nord']){
   await page.evaluate(theme=>document.documentElement.dataset.theme=theme,theme);const colors=await row.evaluate(n=>({bg:getComputedStyle(n).backgroundColor,border:getComputedStyle(n).borderColor}));await page.locator('#btn-view-overlays').click();await videoRow.click();assert.deepEqual(await videoRow.evaluate(n=>({bg:getComputedStyle(n).backgroundColor,border:getComputedStyle(n).borderColor})),colors);await page.locator('#btn-view-overview').click();
  }
  assert.equal(mediaWrites,0,'visual selection/drafts must not activate media or persist geometry');
  await page.addScriptTag({path:require.resolve('axe-core/axe.min.js',{paths:[qaModules]})});const axe=await page.evaluate(async()=>axe.run(document.querySelector('#position-overview'),{runOnly:{type:'tag',values:['wcag2a','wcag2aa']}}));assert.deepEqual(axe.violations.map(v=>v.id),[]);assert.deepEqual(errors,[]);
  console.log('Overview/video design: same nav width and compact row metrics, list header, full-name access, responsive/collapse, draft preservation, DE/EN/ES, themes, no media writes and axe passed');
 }finally{await browser.close();}
})().catch(e=>{console.error(e);process.exitCode=1;});
