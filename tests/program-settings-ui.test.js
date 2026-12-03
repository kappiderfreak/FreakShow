const test = require('node:test');
const assert = require('node:assert/strict');
let preferences = {};
try { preferences = require('../app/program-settings-ui.js'); } catch (e) { if (e.code !== 'MODULE_NOT_FOUND') throw e; }
function ready() { assert.equal(typeof preferences.withNewContentDefaults, 'function', 'new content preferences API is required'); }
test('new video gets selected defaults and pixel size relative to the selected monitor', () => {
  ready(); preferences.setSettings({defaults:{video:{volume:40,duration:12,width:960,height:540,showOnLocal:false,showOnObs:true}}});
  const original = {name:'new'};
  const out = preferences.withNewContentDefaults('video', original, {width:1920,height:1080});
  assert.equal(out.volume,40); assert.equal(out.durationSeconds,12); assert.equal(out.showLocal,false); assert.equal(out.showOutput,true);
  assert.equal(out.freePosition,true); assert.equal(out.videoArea.width,50); assert.equal(out.videoArea.height,50);
  assert.deepEqual(original,{name:'new'});
});
test('existing explicit content values are preserved when supplied', () => {
  ready(); preferences.setSettings({defaults:{video:{volume:20,duration:9,width:0,height:0,showOnLocal:false,showOnObs:false}}});
  const out=preferences.withNewContentDefaults('video',{volume:85,durationSeconds:0,showLocal:true,showOutput:true});
  assert.equal(out.volume,85); assert.equal(out.durationSeconds,0); assert.equal(out.showLocal,true); assert.equal(out.showOutput,true);
});
test('new image has optional duration and automatic size preserves existing normalizer behavior', () => {
  ready(); preferences.setSettings({defaults:{image:{duration:0,width:0,height:0,showOnLocal:true,showOnObs:false}}});
  const out=preferences.withNewContentDefaults('image',{name:'image'});
  assert.equal(out.durationSeconds,0); assert.equal(out.showOutput,false); assert.equal(out.width,undefined); assert.equal(out.height,undefined);
});
test('invalid server defaults are bounded and oversized images fit the monitor', () => {
  ready(); preferences.setSettings({defaults:{video:{volume:400,duration:-9},image:{duration:8,width:99999,height:600}}});
  const video=preferences.withNewContentDefaults('video',{});
  assert.equal(video.volume,100); assert.equal(video.durationSeconds,0);
  const image=preferences.withNewContentDefaults('image',{}, {width:1920,height:1080});
  assert.equal(image.width,100); assert.ok(image.height<=100); assert.equal(image.durationSeconds,8);
});
test('new controls contain complete German, English and Spanish language dictionaries', () => {
  ready(); const d=preferences.translations;
  for(const key of Object.keys(d.de)) { assert.equal(typeof d.en[key],'string',key+' EN'); assert.equal(typeof d.es[key],'string',key+' ES'); }
});
const {createRestoreBarrier}=preferences;
function browserFixture(){
 class XHR{open(){}send(){}abort(){}addEventListener(n,f){this[n]=f;}finish(){this.loadend();}}
 let resolve;const browser={XMLHttpRequest:XHR,location:{origin:'http://fixture'},setTimeout,clearTimeout,fetch:()=>new Promise(r=>resolve=r)};
 return {browser,finishFetch(){resolve({ok:true});}};
}
test('restore waits for in-flight writes and prevents a stale page from writing after restore',async()=>{
 assert.equal(typeof createRestoreBarrier,'function','restore write barrier required');
 const f=browserFixture(),guard=createRestoreBarrier(f.browser),x=new f.browser.XMLHttpRequest();x.open('POST','/video-overlays');x.send('{}');
 let ready=false;const wait=guard.begin().then(()=>{ready=true;});await Promise.resolve();assert.equal(ready,false);
 const stale=new f.browser.XMLHttpRequest();stale.open('POST','/ui-state');assert.throws(()=>stale.send('{}'),/restore/i);
 x.finish();await wait;assert.equal(ready,true);guard.resume();assert.doesNotThrow(()=>stale.send('{}'));stale.finish();
});
test('restore barrier blocks stale fetch writes but permits the actual restore request',async()=>{
 assert.equal(typeof createRestoreBarrier,'function','restore write barrier required');
 const f=browserFixture(),guard=createRestoreBarrier(f.browser);await guard.begin();
 await assert.rejects(f.browser.fetch('/image-overlays',{method:'POST'}),/restore/i);
 const restore=f.browser.fetch('/config-restore',{method:'POST'});f.finishFetch();await restore;guard.resume();
});
test('settings saves run in order and a failed save does not poison later saves',async()=>{
 assert.equal(typeof preferences.createSaveQueue,'function','ordered settings save queue required');
 const queue=preferences.createSaveQueue(),events=[];let release;
 const first=queue(()=>new Promise(r=>{events.push('first');release=r;}));
 const second=queue(async()=>{events.push('second');throw new Error('test failure');});
 const failed=assert.rejects(second,/test failure/);
 const third=queue(async()=>events.push('third'));
 await Promise.resolve();assert.deepEqual(events,['first']);release();await first;await failed;await third;
 assert.deepEqual(events,['first','second','third']);
});
test('new full-screen image is positioned inside the selected monitor',()=>{
 ready();preferences.setSettings({defaults:{image:{width:1920,height:1080,duration:0}}});
 const image=preferences.withNewContentDefaults('image',{}, {width:1920,height:1080});
 assert.ok(image.x+image.width<=100,'right edge must fit');assert.ok(image.y+image.height<=100,'bottom edge must fit');
 assert.equal(image.x,0);assert.equal(image.y,0);
});
