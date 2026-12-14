const test=require('node:test'),assert=require('node:assert/strict'),vm=require('node:vm'),fs=require('node:fs');
function fixture(images){
 const nodes={},timers=new Map();let sequence=0,custom;
 function element(){return {id:'',style:{},children:[],attrs:{},appendChild(c){this.children.push(c);c.parentNode=this;nodes[c.id]=c;},removeChild(c){this.children=this.children.filter(x=>x!==c);delete nodes[c.id];},setAttribute(k,v){this.attrs[k]=v;},getAttribute(k){return this.attrs[k];},querySelector(q){return this.children.find(x=>q==='img.kappi-img'&&x.className==='kappi-img')||null;},querySelectorAll(){return this.children.filter(x=>x.id.startsWith('kappi-imgwrap-'));}};}
 const body=element(),document={body,getElementById(id){return nodes[id]||null;},createElement:element};
 const client={on(name,fn){custom=fn;}}, window={location:{search:''},client};
 function XHR(){this.status=200;this.open=()=>{};this.send=()=>{this.responseText=JSON.stringify({images});this.onload();};}
 const ctx={document,window,location:{origin:'http://fixture'},XMLHttpRequest:XHR,setInterval:()=>1,clearInterval(){},setTimeout(fn){const id=++sequence;timers.set(id,fn);return id;},clearTimeout(id){timers.delete(id);}};
 vm.runInNewContext(fs.readFileSync('app/overlay-images.js','utf8'),ctx);
 return {visible:()=>!!nodes['kappi-imgwrap-i'],expire(){const pending=Array.from(timers);timers.clear();pending.forEach(([,fn])=>fn());},trigger(){custom({data:{go:true}});},timers};
}
const image={id:'i',path:'images/a.png',enabled:true,width:30,height:30};
test('new image with duration expires without stopping the render loop',()=>{const f=fixture([{...image,durationSeconds:2}]);assert.equal(f.visible(),true);f.expire();assert.equal(f.visible(),false);});
test('legacy image without duration remains visible',()=>{const f=fixture([image]);f.expire();assert.equal(f.visible(),true);});
test('timed trigger can show the image again after it expired',()=>{const f=fixture([{...image,enabled:false,triggerOn:true,trigger:'go',durationSeconds:2}]);assert.equal(f.visible(),false);f.trigger();assert.equal(f.visible(),true);f.expire();assert.equal(f.visible(),false);f.trigger();assert.equal(f.visible(),true);});
