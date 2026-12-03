'use strict';
const assert=require('node:assert/strict'),fs=require('node:fs'),vm=require('node:vm'),path=require('node:path');
function fixture(options={}){
 let next=1;const frames=new Map(),timers=new Map(),images=[];
 class Element{
  constructor(tag){this.tagName=tag;this.children=[];this.style={};this.parentNode=null;this.listeners={};this.complete=false;this.naturalWidth=0;this.clientWidth=600;this.clientHeight=340;}
  appendChild(child){this.children.push(child);child.parentNode=this;return child;}
  removeChild(child){this.children=this.children.filter(x=>x!==child);child.parentNode=null;}
  get isConnected(){return this===document.body||this===document.head||!!(this.parentNode&&this.parentNode.isConnected);}
  addEventListener(type,fn){(this.listeners[type]??=[]).push(fn);}
  removeEventListener(type,fn){this.listeners[type]=(this.listeners[type]||[]).filter(f=>f!==fn);}
  dispatch(type){for(const fn of [...this.listeners[type]||[]])fn.call(this);if(this['on'+type])this['on'+type]();}
  decode(){return this.decodePromise||Promise.resolve();}
 }
 const document={createElement(tag){const el=new Element(tag);if(tag==='img'){if(options.cached){el.complete=true;el.naturalWidth=64;}if(options.noDecode)el.decode=undefined;images.push(el);}return el;},getElementById:()=>null};document.body=new Element('body');document.head=new Element('head');
 const context={window:{innerWidth:1920,innerHeight:1080},document,Promise,Math:Object.assign(Object.create(Math),{random:()=>0}),setTimeout:(fn,delay)=>{const id=next++;timers.set(id,{fn,delay});return id;},clearTimeout:id=>timers.delete(id),requestAnimationFrame:fn=>{const id=next++;frames.set(id,fn);return id;},cancelAnimationFrame:id=>frames.delete(id)};
 vm.runInNewContext(fs.readFileSync(path.join(__dirname,'../app/emote-rain-anim.js'),'utf8'),context);
 return{context,document,frames,timers,images,play:()=>context.window.KappiRainAnim.play({name:'qa',count:2,size:64,colorMode:'tint',colorValue:'#ff0000',animation:'balloon',showName:true},document.body,{avatarUrl:'https://fixture.invalid/avatar.png'}),step(ts){const pending=[...frames.values()];frames.clear();pending.forEach(fn=>fn(ts));},expire(){for(const [id,t]of [...timers])if(t.delay===10000){timers.delete(id);t.fn();}}};
}
const flush=()=>new Promise(resolve=>setImmediate(resolve));
(async()=>{
 let f=fixture(),layer=f.play();assert.equal(f.frames.size,0,'Animation clock must wait for profile images');assert.equal(layer.style.visibility,'hidden');
 let decodeReady;f.images[0].decodePromise=new Promise(resolve=>decodeReady=resolve);
 for(const img of f.images){img.complete=true;img.naturalWidth=64;img.dispatch('load');}await flush();assert.equal(f.frames.size,0,'Decoding must finish before tint or physics');decodeReady();await flush();assert.equal(await layer.ready,true);assert.equal(layer.style.visibility,'visible');assert(f.frames.size>0);f.step(1000);f.step(1050);assert(layer.children.some(el=>el.className==='kappi-ra-p'&&el.style.opacity==='1'));layer.cancel();assert.equal(layer.parentNode,null);assert.equal(f.frames.size,0);assert.equal(f.timers.size,0);
 f=fixture();layer=f.play();f.images[0].dispatch('error');await flush();assert.equal(await layer.ready,false);assert.equal(layer.parentNode,null);assert.equal(f.frames.size,0);assert.equal(f.timers.size,0);
 f=fixture();layer=f.play();f.expire();await flush();assert.equal(await layer.ready,false);assert.equal(layer.parentNode,null);assert.equal(f.timers.size,0);
 f=fixture();layer=f.play();f.document.body.removeChild(layer);for(const img of f.images){img.complete=true;img.naturalWidth=64;img.dispatch('load');}await flush();assert.equal(await layer.ready,false);assert.equal(f.frames.size,0);
 f=fixture();layer=f.play();layer.cancel();for(const img of f.images){img.complete=true;img.naturalWidth=64;img.dispatch('load');}await flush();assert.equal(await layer.ready,false);assert.equal(layer.parentNode,null);
 f=fixture({cached:true});layer=f.play();await flush();assert.equal(await layer.ready,true);layer.cancel();assert.equal(f.timers.size,0);
 f=fixture({noDecode:true});layer=f.play();for(const img of f.images){img.complete=true;img.naturalWidth=64;img.dispatch('load');}await flush();assert.equal(await layer.ready,true);layer.cancel();
 f=fixture();layer=f.play();f.images[0].decode=()=>Promise.reject(new Error('decode failed'));f.images[0].complete=true;f.images[0].naturalWidth=64;f.images[0].dispatch('load');await flush();assert.equal(await layer.ready,false);assert.equal(f.timers.size,0);
 f=fixture();layer=f.play();let finishDecode;f.images[0].decodePromise=new Promise(resolve=>finishDecode=resolve);for(const img of f.images){img.complete=true;img.naturalWidth=64;img.dispatch('load');}await flush();f.expire();await flush();assert.equal(await layer.ready,false);finishDecode();await flush();assert.equal(f.frames.size,0);
 console.log('red-carpet-image-sync: image/decode barrier, shared start, failure, timeout, cancellation and detached preview OK');
})().catch(error=>{console.error(error);process.exitCode=1;});
