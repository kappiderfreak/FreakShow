'use strict';
const test=require('node:test'),assert=require('node:assert/strict'),vm=require('node:vm'),fs=require('node:fs'),path=require('node:path');
function fixture(){
 let now=0,sequence=0;const timers=new Map(),nodes={},requests=[];
 function schedule(fn,ms,repeat=false){const id=++sequence;timers.set(id,{fn,at:now+ms,ms,repeat});return id;}
 function advance(ms){const end=now+ms;let count=0;while(true){const next=[...timers].filter(([,t])=>t.at<=end).sort((a,b)=>a[1].at-b[1].at)[0];if(!next)break;if(++count>1000)throw Error('Timer loop');const [id,t]=next;now=t.at;if(t.repeat)t.at+=t.ms;else timers.delete(id);t.fn();}now=end;}
 function element(){return {id:'',style:{},children:[],attrs:{},appendChild(c){this.children.push(c);c.parentNode=this;nodes[c.id]=c;},removeChild(c){this.children=this.children.filter(x=>x!==c);delete nodes[c.id];},setAttribute(k,v){this.attrs[k]=v;},getAttribute(k){return this.attrs[k];},querySelector(q){return this.children.find(x=>q==='img.kappi-img'&&x.className==='kappi-img')||null;},querySelectorAll(){return this.children.filter(x=>x.id.startsWith('kappi-imgwrap-'));}};}
 function XHR(){this.open=(method,url)=>{this.url=url};this.send=()=>requests.push(this);}
 const body=element(),window={location:{search:''},client:{on(){}}};const document={body,getElementById:id=>nodes[id]||null,createElement:element};
 vm.runInNewContext(fs.readFileSync(path.join(__dirname,'../app/overlay-images.js'),'utf8'),{document,window,location:{origin:'http://fixture'},XMLHttpRequest:XHR,setTimeout:(fn,ms)=>schedule(fn,ms),clearTimeout:id=>timers.delete(id),setInterval:(fn,ms)=>schedule(fn,ms,true),clearInterval:id=>timers.delete(id)});
 function respond(status,images){const r=requests.at(-1);r.status=status;r.responseText=typeof images==='string'?images:JSON.stringify({ok:true,images});r.onload();}
 return {advance,requests,respond,fail(type='onerror'){requests.at(-1)[type]();},visible:()=>!!nodes['kappi-imgwrap-i']};
}
const image={id:'i',path:'images/a.png',enabled:true,x:0,y:0,width:20,height:20};
test('activation is picked up within 300ms after the previous successful poll',()=>{const f=fixture();f.respond(200,[{...image,enabled:false}]);f.advance(300);assert.equal(f.requests.length,2);f.respond(200,[image]);assert.equal(f.visible(),true);});
test('a slow request never overlaps another image request',()=>{const f=fixture();f.advance(2000);assert.equal(f.requests.length,1);f.respond(200,[image]);f.advance(250);assert.equal(f.requests.length,2);});
test('HTTP errors and invalid responses retain the last valid image state',()=>{const f=fixture();f.respond(200,[image]);for(const [status,body] of [[503,'{}'],[200,'invalid'],[200,'{}'],[200,'{"images":{}}'],[200,'{"ok":false,"images":[]}']]){f.advance(5000);f.respond(status,body);assert.equal(f.visible(),true);}f.advance(5000);f.respond(200,[]);assert.equal(f.visible(),false);});
test('offline retries back off to five seconds and recovery restores fast polling',()=>{const f=fixture();for(const delay of [500,1000,2000,4000,5000,5000]){const n=f.requests.length;f.fail('ontimeout');f.advance(delay-1);assert.equal(f.requests.length,n);f.advance(1);assert.equal(f.requests.length,n+1);}f.respond(200,[image]);const n=f.requests.length;f.advance(249);assert.equal(f.requests.length,n);f.advance(1);assert.equal(f.requests.length,n+1);});
test('duplicate failure events schedule just one retry',()=>{const f=fixture();f.fail();f.fail('onabort');f.advance(500);assert.equal(f.requests.length,2);});
