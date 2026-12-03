'use strict';
const assert=require('node:assert/strict'),fs=require('node:fs'),path=require('node:path');
const source=fs.readFileSync(path.join(__dirname,'../app/game-event-process.js'),'utf8');
const fn=source.slice(source.indexOf('function sendProcessAction('),source.indexOf('function evaluateItems('));
let callback,sends=0,rt={instances:1,lastTrigger:0,lastState:'',error:''};
const item={id:'qa',name:'QA',enabled:true,process:{processName:'qa',platform:'twitch',twitchCategory:'Example',actionName:'FreakShow - Process Event'}};
let present=true;
const api={find:()=>present?item:null,socketReady:()=>true,requestAction:(action,args,kind,done)=>{sends++;callback=done;return 'pending';},send:()=>{throw new Error('Must use result path');}};
const send=new Function('ensureConfig','itemRuntime','api','updateStatus','tr',fn+';return sendProcessAction;')(x=>x.process,()=>rt,api,()=>{},de=>de);
assert.equal(send(item,'started',true),true);assert.equal(rt.pending,true);assert.equal(rt.confirmed,false);assert.equal(rt.lastTrigger,0);
assert.equal(send(item,'started',true),false);assert.equal(sends,1);
callback({ok:false,code:'timeout'});assert.equal(rt.pending,false);assert.equal(rt.confirmed,false);assert.match(rt.error,/bestätigt/);
assert.equal(send(item,'started',true),true);callback({ok:true,code:'result',data:{result:'accepted'}});assert.equal(rt.confirmed,true);assert(rt.lastTrigger>0);assert.equal(rt.error,'');
assert.equal(send(item,'started',true),true);callback({ok:false,code:'result',data:{result:'error'},error:'Category not found'});assert.equal(rt.confirmed,false);assert.match(rt.error,/Category not found/);
assert.equal(send(item,'stopped',true),true);const before=sends;rt.running=true;assert.equal(send(item,'started',false),false);
callback({ok:false,code:'result',data:{result:'skipped'}});assert.equal(sends,before+1);assert.equal(rt.pending,true);callback({ok:true,data:{result:'accepted'}});assert.equal(rt.confirmed,true);
for(const invalid of ['disabled','deleted','stale','stop-disabled']){
 item.enabled=true;present=true;rt.running=true;item.process.triggerStopped=false;
 send(item,'stopped',true);send(item,invalid==='stop-disabled'?'stopped':'started',false);
 if(invalid==='stop-disabled'){rt.queuedState='stopped';rt.running=false;}
 if(invalid==='disabled')item.enabled=false;
 if(invalid==='deleted')present=false;
 if(invalid==='stale')rt.running=false;
 const count=sends;callback({ok:true,data:{result:'accepted'}});
 assert.equal(sends,count,invalid+' must discard queued action');assert.equal(rt.queuedState,'');
}
item.enabled=true;rt.error='Connection closed';rt.errorKind='action';
const statusSource=source.slice(source.indexOf('function statusData('),source.indexOf('function updateOverview('));
const status=new Function('ensureConfig','itemRuntime','tr',statusSource+';return statusData;')(x=>x.process,()=>rt,de=>de);
assert.match(status(item).state,/Letzter Bot/);
console.log('streamerbot-process-results: 5 OK');
