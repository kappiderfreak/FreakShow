'use strict';
const assert=require('node:assert/strict'),api=require('../app/position-overview-adapter.js'),groupsApi=require('../app/overlay-group-layout.js');
(async()=>{
let storage='',failImage=false,failOverlay=false,calls=[],locks=[];
const links=[{id:'a',name:'A',persistent:true,enabled:false,contentScale:100,area:{preset:'custom',x:100,y:100,width:300,height:200},muted:true},{id:'b',name:'B',persistent:true,enabled:true,area:{preset:'custom',x:100,y:100,width:300,height:200}}],images=[{id:'a',name:'Image',enabled:false,contentScale:150,x:10,y:20,width:30,height:40,trigger:'keep'}],videos=[{id:'a',name:'Video',videoPath:'qa.mp4',enabled:true,freePosition:false}];
const groupOf=()=> 'Shared',groups=groupsApi.createController({read:()=>storage,write:v=>storage=v,items:()=>links,groupOf,normalize:a=>({...a})});groups.set('Shared',links[0].area);groups.apply();groups.save();
const adapter=api.createAdapter({getState:()=>({monitor:{width:1920,height:1080},links,images,videos}),groupOf,groups:()=>groups,setOverlayArea:(item,area)=>groups.update(item,area),normalizeVideo:a=>a,save:{overlay:done=>{calls.push('overlay');setTimeout(()=>done(!failOverlay),0);},image:done=>{calls.push('image');setTimeout(()=>done(!failImage),0);},video:done=>{calls.push('video');setTimeout(()=>done(true),0);}},lock:v=>locks.push(v),render:()=>{}});
let snapshot=adapter.get();const change=(key,x)=>({...snapshot.entries.find(e=>e.key===key),area:{...snapshot.entries.find(e=>e.key===key).area,x}});
failImage=true;let result=await adapter.save([change('overlay:a',200),change('overlay:b',200),change('image:a',300),change('video:a',100)],snapshot);
assert.deepEqual(result.savedKeys.sort(),['overlay:a','overlay:b','video:a']);assert.equal(links[0].area.x,200);assert.equal(groups.get('Shared').x,200);assert.equal(images[0].x,10);assert.equal(images[0].trigger,'keep');assert.equal(links[0].enabled,false);assert.equal(links[0].muted,true);assert.equal(videos[0].freePosition,true);assert.deepEqual(locks,[true,false]);
snapshot=adapter.get();const beforeRules=storage;failOverlay=true;result=await adapter.save([change('overlay:a',400)],snapshot);assert.deepEqual(result.savedKeys,[]);assert.equal(links[0].area.x,200);assert.equal(links[1].area.x,200);assert.equal(storage,beforeRules);
snapshot=adapter.get();const stale=change('image:a',400);images[0].x=20;calls=[];result=await adapter.save([stale],snapshot);assert.equal(result.conflict,true);assert.deepEqual(calls,[]);assert.equal(images[0].x,20);
const blocked=api.createAdapter({getState:()=>({monitor:{width:1920,height:1080},links:[],images,videos:[]}),groupOf,groups:()=>groups,save:{image:()=>{}},lock:v=>locks.push(v),render:()=>{},timeoutMs:10});const pending=blocked.get();
const timed=await Promise.race([blocked.save([{...pending.entries[0],area:{...pending.entries[0].area,x:500}}],pending),new Promise(resolve=>setTimeout(()=>resolve('hung'),100))]);assert.notEqual(timed,'hung');assert.equal(locks.at(-1),false);assert.equal(images[0].x,20);
console.log('position-overview-adapter: confirmed saves, partial failure, group rollback, metadata and stale edits OK');
})().catch(error=>{console.error(error);process.exitCode=1;});
