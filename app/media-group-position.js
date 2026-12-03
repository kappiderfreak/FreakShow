(function(root,factory){if(typeof module==='object'&&module.exports)module.exports=factory(require('./position-overview.js'));else root.FreakShowMediaGroups=factory(root.FreakShowPositionOverview);})(typeof window!=='undefined'?window:this,function(geometry){
  'use strict';
  var kinds=['image','video','note'],names={image:'images',video:'videos',note:'notes'},fields={image:['x','y','width','height','contentScale'],video:['videoArea','freePosition'],note:['x','y','width','height','contentScale']};
  function clone(v){return v&&typeof v==='object'?JSON.parse(JSON.stringify(v)):v;}
  function create(options){
    var records=[],seen=new WeakMap(),facades={};
    function state(){return options.getState();}function screenKey(){var m=state().monitor;return m.width+'x'+m.height;}function items(kind){return state()[names[kind]]||[];}
    function fit(kind,area){var m=state().monitor,minW=kind==='video'?.08:kind==='note'?.05:.01,minH=kind==='video'?.08:kind==='note'?.04:.01,maxW=kind==='note'?.9:1,maxH=kind==='note'?.95:1;area=Object.assign({x:0,y:0,width:m.width,height:m.height},area);
      var e={key:'fit',area:area,minWidth:m.width*minW,minHeight:m.height*minH,maxWidth:m.width*maxW,maxHeight:m.height*maxH},s=geometry.createSession([e],m);s.change('fit',area);return Object.assign({preset:'custom'},s.area('fit'));}
    function record(kind,group){return records.find(function(r){return r.kind===kind&&r.group===group;});}
    function get(kind,group){var r=record(kind,group);return r?fit(kind,r.area):null;}
    function set(kind,group,area){group=String(group||'').trim();if(!group)return;var r=record(kind,group);if(r)r.area=fit(kind,area);else records.push({kind:kind,group:group,area:fit(kind,area)});}
    try{var raw=JSON.parse(options.read()||'null');if(raw&&raw.version===1&&Array.isArray(raw.groups))raw.groups.forEach(function(r){if(r&&kinds.includes(r.kind)&&typeof r.group==='string'&&r.area)set(r.kind,r.group,r.area);});}catch(_){}
    function save(){options.write(JSON.stringify({version:1,groups:records}));}
    function apply(kind){items(kind).forEach(function(item){var group=options.groupOf(kind,item),area=get(kind,group);if(area){if(kind!=='video')item.contentScale=100;Object.assign(item,geometry.patch(kind,item,area,state().monitor,true));}seen.set(item,{screen:screenKey(),group:group,area:geometry.readArea(kind,item,state().monitor)});});}
    function sync(kind,detect){var changed=false;if(detect!==false)items(kind).forEach(function(item){var old=seen.get(item),group=options.groupOf(kind,item),area=geometry.readArea(kind,item,state().monitor);if(old&&old.screen===screenKey()&&old.group===group&&get(kind,group)&&JSON.stringify(old.area)!==JSON.stringify(area)){set(kind,group,area);changed=true;}});apply(kind);if(changed)save();}
    function remove(kind,group){records=records.filter(function(r){return r.kind!==kind||r.group!==group;});}
    function transaction(commit){var previous=clone(records),persisted=options.read(),before=[];kinds.forEach(function(kind){items(kind).forEach(function(item){var values={};fields[kind].forEach(function(k){values[k]=clone(item[k]);});before.push({kind:kind,item:item,values:values});});});
      function rollback(error){records=previous;before.forEach(function(r){fields[r.kind].forEach(function(k){if(r.values[k]===undefined)delete r.item[k];else r.item[k]=r.values[k];});});seen=new WeakMap();kinds.forEach(function(kind){items(kind).forEach(function(item){seen.set(item,{screen:screenKey(),group:options.groupOf(kind,item),area:geometry.readArea(kind,item,state().monitor)});});});try{options.write(persisted||'');}catch(_){}throw error;}
      try{var result=commit();return result&&typeof result.then==='function'?result.catch(rollback):result;}catch(e){return rollback(e);}}
    return {sync:sync,fit:fit,rename:function(kind,from,to){var area=get(kind,from);if(area&&!get(kind,to))set(kind,to,area);if(from!==to)remove(kind,from);save();},remove:function(kind,g){remove(kind,g);save();},
      forKind:function(kind){if(!facades[kind])facades[kind]={get:function(g){return get(kind,g);},set:function(g,a){set(kind,g,a);},remove:function(g){remove(kind,g);},apply:function(){apply(kind);},save:save,transaction:transaction,
        update:function(item,area){var group=options.groupOf(kind,item);if(get(kind,group)){set(kind,group,area);apply(kind);save();}else Object.assign(item,geometry.patch(kind,item,area,state().monitor));}};return facades[kind];}};
  }
  return {create:create};
});
