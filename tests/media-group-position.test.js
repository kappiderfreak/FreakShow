'use strict';
const assert=require('node:assert/strict'),api=require('../app/media-group-position.js');
(async()=>{
let raw='',group='A';const state={monitor:{width:1000,height:500},images:[{id:'i',group:'A',x:10,y:20,width:30,height:40,contentScale:150,enabled:false,trigger:'keep'}],videos:[{id:'v',group:'A',videoArea:{x:1,y:2,width:50,height:50},freePosition:false,volume:17}],notes:[{id:'n',group:'A',x:2,y:3,width:24,height:0,text:'keep',fontSize:19,contentScale:150}]};
const groups=api.create({getState:()=>state,groupOf:(kind,item)=>item.group,read:()=>raw,write:v=>raw=v});
const area={x:100,y:50,width:300,height:150};groups.forKind('image').set('A',area);groups.forKind('image').apply();groups.forKind('image').save();
assert.equal(state.images[0].x,10);assert.equal(state.images[0].width,30);assert.equal(state.images[0].contentScale,100);assert.equal(state.images[0].trigger,'keep');assert.equal(state.images[0].enabled,false);
state.images.push({id:'j',group:'A',x:0,y:0,width:5,height:5});groups.sync('image');assert.equal(state.images[1].width,30);
state.images[0].x=20;groups.sync('image');assert.equal(state.images[1].x,20);assert.equal(groups.forKind('image').get('A').x,200);
groups.forKind('video').set('A',area);groups.sync('video');assert.equal(state.videos[0].freePosition,true);assert.equal(state.videos[0].volume,17);
groups.forKind('note').set('A',area);groups.sync('note');assert.equal(state.notes[0].height,30);assert.equal(state.notes[0].text,'keep');assert.equal(state.notes[0].fontSize,19);
const before=JSON.stringify(state.images),old=raw;await assert.rejects(groups.forKind('image').transaction(async()=>{groups.forKind('image').set('A',{...area,x:400});groups.sync('image',false);groups.forKind('image').save();throw Error('save');}));assert.equal(JSON.stringify(state.images),before);assert.equal(raw,old);
state.monitor={width:2000,height:1000};groups.sync('image');assert.equal(groups.forKind('image').get('A').x,200);assert.equal(state.images[0].x,10);assert.equal(state.images[0].width,15);
groups.rename('image','A','B');assert.equal(groups.forKind('image').get('A'),null);assert(groups.forKind('image').get('B'));groups.remove('image','B');assert.equal(groups.forKind('image').get('B'),null);
console.log('media-group-position: image/video/note groups, future members, manual edits, metadata and async rollback OK');
})().catch(e=>{console.error(e);process.exitCode=1;});
