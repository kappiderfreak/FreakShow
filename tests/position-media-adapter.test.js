'use strict';
const assert=require('node:assert/strict'),adapterApi=require('../app/position-overview-adapter.js'),groupsApi=require('../app/media-group-position.js');
(async()=>{
 const state={monitor:{width:1920,height:1080},links:[],images:[{id:'a',group:'Same',x:10,y:20,width:30,height:25,enabled:false,trigger:'keep-image'}],videos:[{id:'b',group:'Same',videoArea:{x:10,y:20,width:30,height:25},freePosition:true,volume:17}],notes:[{id:'c',group:'Same',x:10,y:20,width:24,height:0,text:'keep-note',fontSize:19,enabled:false}]};
 let storage='',fail='',calls=[];
 const groups=groupsApi.create({getState:()=>state,groupOf:(_,item)=>item.group,read:()=>storage,write:v=>storage=v});
 const adapter=adapterApi.createAdapter({getState:()=>state,groupOf:()=>'',groups:()=>null,groupOfKind:(_,item)=>item.group,mediaGroups:k=>groups.forKind(k),normalizeVideo:a=>a,save:Object.fromEntries(['image','video','note'].map(k=>[k,done=>{calls.push(k);done(k!==fail);} ])),lock:()=>{},render:()=>{}});
 const change=(key,x,forceFixed=false)=>{const entry=adapter.get().entries.find(e=>e.key===key);return {...entry,area:{...entry.area,x},forceFixed};};
 await adapter.save([change('note:c',500)]);assert.equal(state.notes[0].height,0);assert.equal(state.notes[0].text,'keep-note');
 await adapter.save([change('note:c',500,true)]);assert.equal(state.notes[0].height,12);
 groups.forKind('note').set('Same',{x:100,y:100,width:300,height:200});groups.sync('note',false);groups.forKind('note').save();state.notes.push({...state.notes[0],id:'d',text:'second'});groups.sync('note');
 const before=JSON.stringify(state.notes),rules=storage;fail='note';const failed=await adapter.save([change('note:c',700)]);assert.deepEqual(failed.savedKeys,[]);assert.equal(JSON.stringify(state.notes),before);assert.equal(storage,rules);
 fail='';await adapter.save([change('note:c',700)]);assert(state.notes.every(n=>Math.abs(n.x-700/1920*100)<.001));assert.equal(state.notes[1].text,'second');assert.equal(state.notes[0].fontSize,19);
 groups.remove('note','Same');const stale=change('note:c',800);state.notes[0].height=0;calls=[];const conflict=await adapter.save([stale]);assert.equal(conflict.conflict,true);assert.deepEqual(calls,[]);
 console.log('position-media-adapter: confirmed note writes, automatic height, bound peers, rollback and stale height conflict OK');
})().catch(e=>{console.error(e);process.exitCode=1;});
