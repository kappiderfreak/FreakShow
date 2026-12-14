'use strict';
const test=require('node:test'),assert=require('node:assert/strict'),api=require('../app/position-overview-adapter.js');
test('image previews use the supplied media URL resolver without changing saved paths',()=>{
 const raw='images/group/a b#50%.png',image={id:'i',path:raw,x:0,y:0,width:20,height:20},calls=[];
 const adapter=api.createAdapter({getState:()=>({monitor:{width:1920,height:1080},images:[image]}),groupOf:()=>'',groups:()=>null,mediaUrl:path=>{calls.push(path);return 'resolved-preview';}});
 assert.equal(adapter.get().entries[0].preview,'resolved-preview');assert.deepEqual(calls,[raw]);assert.equal(image.path,raw);
});
test('adapter remains usable without a media resolver',()=>{
 const image={id:'i',path:'images/a.png',x:0,y:0,width:20,height:20};
 const adapter=api.createAdapter({getState:()=>({monitor:{width:1920,height:1080},images:[image]}),groupOf:()=>'',groups:()=>null});
 assert.equal(adapter.get().entries[0].preview,image.path);
});
