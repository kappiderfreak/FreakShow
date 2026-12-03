(function (root) {
  'use strict';
  var api=root.FreakShowChat, KEY='kappi.chat.workspace.v1', CHANNEL='freakshow-chat-v1';
  // Share the existing page palette and chosen UI font, without duplicating themes.
  var appearanceKeys=['--t-bg','--t-text','--t-heading','--t-muted','--t-panel','--t-border','--t-hover','--t-input-bg','--t-input-text','--t-input-border','--t-btn','--t-btn-border','--t-btn-text','--t-btn-hover','--t-list','--t-list-border','--t-list-active','--kappi-accent-border','--kappi-accent-bg','--ui-font'];
  function readAppearance(){var style=root.getComputedStyle(document.documentElement),values={};appearanceKeys.forEach(function(key){values[key]=style.getPropertyValue(key).trim();});return values;}
  function applyAppearance(values){if(!values||typeof values!=='object')return;var style=document.documentElement.style;appearanceKeys.forEach(function(key){var value=typeof values[key]==='string'?values[key]:'';if(style.getPropertyValue(key)!==value){if(value)style.setProperty(key,value);else style.removeProperty(key);}});}
  var words={
    de:{title:'Chat',enable:'Chat-Reiter anzeigen',enableHint:'Optionaler Live-Chat mit eigenem Fenster. Verwendet die vorhandene Verbindung.',on:'An',off:'Aus',
      window:'Chatfenster öffnen',clear:'Ansicht leeren',search:'Nachricht oder Nutzer suchen',filters:'Filter',appearance:'Darstellung',platforms:'Empfangene Plattformen',
      events:'Ereignisse anzeigen',commands:'Befehle ausblenden',ignored:'Ignorierte Nutzer (Komma getrennt)',times:'Zeitstempel',avatars:'Profilbilder',badges:'Rollen anzeigen',colors:'Namenfarben verwenden',font:'Schriftgröße',limit:'Nachrichten im Speicher',
      sendTo:'Senden an',draft:'Nachricht schreiben',send:'Senden',resume:'Zum neuesten Beitrag',paused:'Scrollen pausiert',pause:'Scrollen pausieren',empty:'Noch keine Beiträge. Die vorhandene Chat-Verbindung liefert neue Nachrichten hierher.',filtered:'Keine Beiträge für diese Filter.',
      memory:'Der Verlauf bleibt nur während dieser Sitzung im Speicher. Die Hauptseite muss für das Chatfenster geöffnet bleiben.',
      unavailable:'Hauptseite nicht erreichbar. FreakShow öffnen und das Chatfenster von dort starten.',blocked:'Das Chatfenster wurde blockiert. Pop-ups für FreakShow erlauben.',
      connected:'Streamer.bot verbunden',disconnected:'Streamer.bot getrennt',direct:'Twitch direkt verbunden',settings:'Chat-Einstellungen',
      follow:'Follow / Abonnement',subscription:'Mitgliedschaft / Abo',gift:'Geschenk',raid:'Raid',cheer:'Bits',reward:'Kanalpunkte',donation:'Beitrag',ban:'Nutzer gesperrt',timeout:'Zeitweilige Sperre',
      saveFailed:'Einstellung konnte nicht gespeichert werden.',broadcaster:'Streamer',moderator:'Mod',subscriber:'Abo',vip:'VIP',unknown:'Nutzer',new:'neu'},
    en:{title:'Chat',enable:'Show Chat tab',enableHint:'Optional live chat with its own window. Uses the existing connection.',on:'On',off:'Off',
      window:'Open chat window',clear:'Clear view',search:'Search messages or users',filters:'Filters',appearance:'Appearance',platforms:'Incoming platforms',events:'Show events',commands:'Hide commands',ignored:'Ignored users (comma separated)',times:'Timestamps',avatars:'Avatars',badges:'Show roles',colors:'Use name colors',font:'Font size',limit:'Messages in memory',
      sendTo:'Send to',draft:'Write a message',send:'Send',resume:'Jump to latest',paused:'Scrolling paused',pause:'Pause scrolling',empty:'No posts yet. New messages from the existing chat connection appear here.',filtered:'No posts match these filters.',
      memory:'History stays in memory for this session only. Keep the main page open to use the chat window.',unavailable:'Main page unavailable. Open FreakShow and launch the chat window from there.',blocked:'Chat window blocked. Allow pop-ups for FreakShow.',
      connected:'Streamer.bot connected',disconnected:'Streamer.bot disconnected',direct:'Twitch directly connected',settings:'Chat settings',follow:'Follow / subscription',subscription:'Membership / subscription',gift:'Gift',raid:'Raid',cheer:'Bits',reward:'Channel points',donation:'Contribution',ban:'User banned',timeout:'User timed out',saveFailed:'Could not save setting.',broadcaster:'Streamer',moderator:'Mod',subscriber:'Sub',vip:'VIP',unknown:'User',new:'new'},
    es:{title:'Chat',enable:'Mostrar pestaña Chat',enableHint:'Chat en directo opcional con ventana propia. Utiliza la conexión existente.',on:'Activado',off:'Desactivado',
      window:'Abrir ventana de chat',clear:'Vaciar vista',search:'Buscar mensajes o usuarios',filters:'Filtros',appearance:'Apariencia',platforms:'Plataformas recibidas',events:'Mostrar eventos',commands:'Ocultar comandos',ignored:'Usuarios ignorados (separados por comas)',times:'Marcas de tiempo',avatars:'Fotos de perfil',badges:'Mostrar roles',colors:'Usar colores de nombres',font:'Tamaño de letra',limit:'Mensajes en memoria',
      sendTo:'Enviar a',draft:'Escribir un mensaje',send:'Enviar',resume:'Ir al último mensaje',paused:'Desplazamiento en pausa',pause:'Pausar desplazamiento',empty:'Aún no hay mensajes. Los nuevos mensajes de la conexión de chat existente aparecerán aquí.',filtered:'Ningún mensaje coincide con estos filtros.',
      memory:'El historial solo se guarda en memoria durante esta sesión. Mantén abierta la página principal para usar la ventana de chat.',unavailable:'La página principal no está disponible. Abre FreakShow e inicia la ventana de chat desde allí.',blocked:'Ventana de chat bloqueada. Permite ventanas emergentes para FreakShow.',
      connected:'Streamer.bot conectado',disconnected:'Streamer.bot desconectado',direct:'Twitch conectado directamente',settings:'Ajustes del chat',follow:'Seguimiento / suscripción',subscription:'Membresía / suscripción',gift:'Regalo',raid:'Raid',cheer:'Bits',reward:'Puntos del canal',donation:'Contribución',ban:'Usuario bloqueado',timeout:'Suspensión temporal',saveFailed:'No se pudo guardar el ajuste.',broadcaster:'Streamer',moderator:'Mod',subscriber:'Suscriptor',vip:'VIP',unknown:'Usuario',new:'nuevos'}
  };
  function dictionary(lang){return words[lang]||words.de;}
  function element(tag,cls,text){var n=document.createElement(tag);if(cls)n.className=cls;if(text!=null)n.textContent=text;return n;}
  function createView(host,actions,compact){
    host.classList.add('fs-chat');var lang='de',w=words.de,snapshot=null,paused=false,unread=0,lastKey=0,query='',signature='',nodes=new Map();
    var labels=[];function label(n,key,attribute){labels.push([n,key,attribute]);return n;}
    function button(key,handler){var b=label(element('button','btn-muted'),key);b.type='button';b.onclick=handler;return b;}
    var header=element('div','fs-chat-toolbar'),heading=label(element('h2'), 'title'),connection=element('p','fs-chat-connection');connection.setAttribute('role','status');
    header.append(heading);if(!compact)header.append(button('window',function(){actions('window');}));
    var clear=button('clear',function(){actions('clear');});header.append(clear);host.append(header,connection);
    var layout=element('div','fs-chat-layout'),main=element('div','fs-chat-main'),side=element('aside','fs-chat-options');
    var search=label(element('input','fs-chat-search'),'search','placeholder');search.type='search';label(search,'search','aria-label');
    search.oninput=function(){query=search.value;paintRows(true);};
    var log=element('div','fs-chat-log');log.tabIndex=0;log.setAttribute('role','region');label(log,'title','aria-label');
    var blank=element('p','fs-chat-empty');log.append(blank);
    var scrollbar=element('div','fs-chat-scroll'),pause=button('pause',function(){paused=!paused;unread=0;if(!paused)log.scrollTop=log.scrollHeight;paintScroll();}),resume=button('resume',function(){paused=false;unread=0;log.scrollTop=log.scrollHeight;paintScroll();});
    resume.hidden=true;scrollbar.append(pause,resume);
    log.addEventListener('scroll',function(){if(log.scrollHeight-log.scrollTop-log.clientHeight>40){paused=true;}else{paused=false;unread=0;}paintScroll();});
    var form=element('form','fs-chat-composer'),targetLabel=element('label'),targetText=label(element('span'),'sendTo'),target=element('select');
    ['twitch','youtube','kick'].forEach(function(p){var o=element('option','',p==='youtube'?'YouTube':p==='twitch'?'Twitch':'Kick');o.value=p;target.append(o);});targetLabel.append(targetText,target);
    var input=label(element('input'),'draft','placeholder');label(input,'draft','aria-label');input.type='text';input.maxLength=500;input.autocomplete='off';
    var send=button('send',null);send.type='submit';var status=element('p','fs-chat-send-status');status.setAttribute('role','status');
    form.append(targetLabel,input,send);input.oninput=function(){actions('draft',{text:input.value});};target.onchange=function(){actions('platform',{platform:target.value});};
    form.onsubmit=function(e){e.preventDefault();if(!send.disabled)actions('send');};
    main.append(search,log,scrollbar,form,status);
    var fields={};
    function group(key){var f=element('fieldset');f.append(label(element('legend'),key));side.append(f);return f;}
    var filters=group('filters'),platformLegend=label(element('p','fs-chat-field-label'),'platforms');filters.append(platformLegend);
    ['twitch','youtube','kick'].forEach(function(p){var l=element('label','fs-chat-check'),cb=element('input');cb.type='checkbox';cb.dataset.chatPlatform=p;l.append(cb,element('span','',p==='youtube'?'YouTube':p==='twitch'?'Twitch':'Kick'));filters.append(l);fields[p]=cb;cb.onchange=function(){actions('settings',{platforms:['twitch','youtube','kick'].filter(function(k){return fields[k].checked;})});};});
    function check(parent,key){var l=element('label','fs-chat-check'),cb=element('input');cb.type='checkbox';cb.dataset.chatSetting=key;l.append(cb,label(element('span'),key));parent.append(l);fields[key]=cb;cb.onchange=function(){var d={};d[key]=cb.checked;actions('settings',d);};}
    check(filters,'events');check(filters,'commands');
    var ignoreLabel=element('label','fs-chat-field');ignoreLabel.append(label(element('span'),'ignored'));var ignored=element('input');ignored.type='text';ignored.maxLength=1000;ignored.dataset.chatSetting='ignored';ignoreLabel.append(ignored);filters.append(ignoreLabel);fields.ignored=ignored;
    ignored.onchange=function(){actions('settings',{ignored:ignored.value});};
    var appearance=group('appearance');['times','avatars','badges','colors'].forEach(function(k){check(appearance,k);});
    ['font','limit'].forEach(function(k){var l=element('label','fs-chat-field'),n=element('input');n.type='number';n.min=k==='font'?'12':'50';n.max=k==='font'?'32':'1000';n.step='1';n.dataset.chatSetting=k;l.append(label(element('span'),k),n);appearance.append(l);fields[k]=n;n.onchange=function(){var key=k==='font'?'fontSize':'limit';if(!n.value.trim()||!n.checkValidity()){n.value=snapshot.options[key];return;}var d={};d[key]=n.valueAsNumber;actions('settings',d);};});
    var hint=label(element('p','fs-chat-hint'),'memory');side.append(hint);
    if(compact){var details=element('details','fs-chat-details');details.append(label(element('summary'),'settings'),side);layout.append(main,details);}else layout.append(main,side);
    host.append(layout);
    function paintScroll(){pause.textContent=paused?w.paused:w.pause;pause.setAttribute('aria-pressed',String(paused));resume.hidden=!paused;resume.textContent=w.resume+(unread?' ('+unread+' '+w.new+')':'');}
    function row(entry){
      var r=element('article','fs-chat-row'+(entry.kind==='event'?' fs-chat-event':''));r.dataset.chatKey=entry.key;
      if(snapshot.options.showAvatars&&entry.avatar){var av=element('img','fs-chat-avatar');av.src=entry.avatar;av.alt='';av.referrerPolicy='no-referrer';av.onerror=function(){av.remove();};r.append(av);}
      var content=element('div','fs-chat-row-content'),meta=element('div','fs-chat-meta');
      if(snapshot.options.showTimes){var time=element('time','',new Date(entry.timestamp).toLocaleTimeString(lang,{hour:'2-digit',minute:'2-digit'}));time.dateTime=new Date(entry.timestamp).toISOString();meta.append(time);}
      meta.append(element('span','fs-chat-platform '+entry.platform,entry.platform==='youtube'?'YouTube':entry.platform==='twitch'?'Twitch':'Kick'));
      var name=element('strong','fs-chat-name',entry.name);if(snapshot.options.nameColors&&entry.color)name.style.color=entry.color;meta.append(name);
      if(snapshot.options.showBadges)entry.badges.forEach(function(b){meta.append(element('span','fs-chat-role',w[b.toLowerCase()]||b));});
      content.append(meta);
      if(entry.kind==='event')content.append(element('div','fs-chat-event-title',(w[entry.eventType]||entry.eventType)+(entry.detail?' · '+entry.detail:'')+(entry.amount?' · '+entry.amount:'')));
      var text=element('div','fs-chat-text');entry.segments.forEach(function(part){if(part.url){var image=element('img','fs-chat-emote');image.src=part.url;image.alt=part.text;image.title=part.text;image.referrerPolicy='no-referrer';image.onerror=function(){image.replaceWith(document.createTextNode(part.text));};text.append(image);}else text.append(document.createTextNode(part.text));});
      content.append(text);r.append(content);return r;
    }
    function paintRows(force){
      if(!snapshot)return;var opts=snapshot.options,newSignature=JSON.stringify([opts,lang]);
      if(force||newSignature!==signature){nodes.forEach(function(n){n.remove();});nodes.clear();signature=newSignature;}
      var rows=snapshot.rows.filter(function(r){return api.matches(r,opts,query);}),keys=new Set(rows.map(function(r){return r.key;}));
      nodes.forEach(function(n,key){if(!keys.has(key)){n.remove();nodes.delete(key);}});
      var top=log.scrollTop;rows.forEach(function(r){if(!nodes.has(r.key)){var n=row(r);nodes.set(r.key,n);log.append(n);}});
      blank.hidden=rows.length>0;blank.textContent=snapshot.rows.length?w.filtered:w.empty;
      log.style.fontSize=opts.fontSize+'px';if(!paused)log.scrollTop=log.scrollHeight;else log.scrollTop=top;
    }
    return {update:function(next){
      snapshot=next;var nextLang=words[next.lang]?next.lang:'de';
      if(nextLang!==lang||!heading.textContent){lang=nextLang;w=dictionary(lang);labels.forEach(function(a){if(a[2])a[0].setAttribute(a[2],w[a[1]]);else a[0].textContent=w[a[1]];});}
      var last=next.rows.length?next.rows[next.rows.length-1].key:0;if(paused&&last>lastKey)unread+=next.rows.filter(function(r){return r.key>lastKey&&api.matches(r,next.options,query);}).length;lastKey=last;
      var map={events:'showEvents',commands:'hideCommands',times:'showTimes',avatars:'showAvatars',badges:'showBadges',colors:'nameColors',font:'fontSize',limit:'limit'};
      Object.keys(map).forEach(function(k){var n=fields[k];if(n.type==='checkbox')n.checked=next.options[map[k]];else if(document.activeElement!==n)n.value=next.options[map[k]];});
      ['twitch','youtube','kick'].forEach(function(p){fields[p].checked=next.options.platforms.indexOf(p)!==-1;});
      if(document.activeElement!==ignored)ignored.value=next.options.ignored.join(', ');
      if(input.value!==next.draft)input.value=next.draft;target.value=next.platform;send.disabled=next.busy||!next.available;
      input.disabled=!next.available;target.disabled=next.busy||!next.available;clear.disabled=!next.available;
      connection.textContent=!next.available?w.unavailable:(next.direct?w.direct+' · ':'')+(next.connected?w.connected:w.disconnected);
      status.textContent=next.notice||next.status||'';paintRows(false);paintScroll();
    }};
  }
  function createController(options){
    var windowName;
    try {windowName=root.sessionStorage.getItem('freakshow.chat.windowName');if(!windowName){var id=root.crypto&&typeof root.crypto.randomUUID==='function'?root.crypto.randomUUID():Date.now()+'-'+Math.random().toString(36).slice(2);windowName='FreakShowChat-'+id;root.sessionStorage.setItem('freakshow.chat.windowName',windowName);}}
    catch(e){windowName='FreakShowChat-'+Date.now()+'-'+Math.random().toString(36).slice(2);}
    var raw={};try{raw=JSON.parse(root.localStorage.getItem(KEY)||'{}');}catch(e){}
    var config=api.settings(raw),child=null,frame=0,fallbackTimer=0,eventsRequest='',subscribed={},noticeKey='',childRevision=0,childInstance='';
    var ownerId=Date.now()+'-'+Math.random().toString(36).slice(2),store=api.createStore({enabled:config.enabled,limit:config.limit,onChange:schedule});
    var view=createView(options.host,action,false),cb=options.checkbox;
    function lang(){return options.language()||'de';}
    function read(){var s=options.sender();return {options:config,rows:store.snapshot(),lang:lang(),available:config.enabled,draft:s.draft,platform:s.platform,busy:s.busy,status:s.status,connected:s.connected,direct:s.direct,notice:dictionary(lang())[noticeKey]||'',ownerId:ownerId,draftAck:childRevision,viewId:childInstance,appearance:child&&!child.closed?readAppearance():undefined};}
    function render(){if(frame)root.cancelAnimationFrame(frame);root.clearTimeout(fallbackTimer);frame=fallbackTimer=0;var snapshot=read();view.update(snapshot);if(child&&!child.closed)child.postMessage({channel:CHANNEL,type:'snapshot',data:snapshot},root.location.origin);}
    function schedule(){if(!frame&&!fallbackTimer){frame=root.requestAnimationFrame(render);fallbackTimer=root.setTimeout(render,100);}}
    function apply(){
      cb.checked=config.enabled;options.tab.hidden=!config.enabled;
      options.toggleText.textContent=dictionary(lang())[config.enabled?'on':'off'];
      options.settingTitle.textContent=dictionary(lang()).enable;options.settingHint.textContent=dictionary(lang()).enableHint;
      if(!config.enabled){if(child&&!child.closed)child.close();child=null;options.disabled();}
      schedule();
    }
    function save(patch){
      var next=api.settings(Object.assign({},config,patch));
      try{root.localStorage.setItem(KEY,JSON.stringify(next));config=next;noticeKey='';store.configure(config);apply();return true;}
      catch(e){noticeKey='saveFailed';cb.checked=config.enabled;schedule();return false;}
    }
    function subscribe(){
      if(!config.enabled||!options.sender().connected)return;
      eventsRequest='freakshow-chat-events-'+Date.now();options.send({request:'GetEvents',id:eventsRequest});
    }
    function unsubscribe(){
      if(Object.keys(subscribed).length&&options.sender().connected)options.send({request:'UnSubscribe',id:'freakshow-chat-off-'+Date.now(),events:subscribed});subscribed={};eventsRequest='';
    }
    cb.addEventListener('change',function(){var on=cb.checked;if(save({enabled:on})){if(on)subscribe();else unsubscribe();}});
    function action(type,data){
      data=data||{};if(!config.enabled)return;
      if(type==='draft'||type==='platform'||type==='send')noticeKey='';
      if(type==='settings'){
        var map={events:'showEvents',commands:'hideCommands',times:'showTimes',avatars:'showAvatars',badges:'showBadges',colors:'nameColors'},patch={};
        Object.keys(data).forEach(function(k){var key=map[k]||k;if(['platforms','showEvents','hideCommands','showTimes','showAvatars','showBadges','nameColors','fontSize','limit','ignored'].indexOf(key)!==-1)patch[key]=data[k];});save(patch);
      }else if(type==='clear')store.clear();
      else if(type==='draft'&&typeof data.text==='string')options.draft(data.text.slice(0,500));
      else if(type==='platform'&&['twitch','youtube','kick'].indexOf(data.platform)!==-1)options.platform(data.platform);
      else if(type==='send')options.submit();
      else if(type==='window'){
        if(child&&!child.closed){child.focus();return;}
        childRevision=0;childInstance='';child=root.open('/app/chat-window.html',windowName,'popup,width=560,height=760,resizable=yes,scrollbars=yes');
        noticeKey=child?'':'blocked';
      }schedule();
    }
    root.addEventListener('message',function(e){
      // Reattach the same script-opened window after a main-page reload. No
      // other same-origin tab may claim the sender role through a hello.
      if(e.origin===root.location.origin&&!child&&e.data&&e.data.channel===CHANNEL&&e.data.type==='hello'){
        try {if(e.source!==root&&e.source.opener===root&&e.source.name===windowName&&e.source.location.pathname==='/app/chat-window.html'){
          if(!config.enabled){e.source.close();return;}child=e.source;
        }}catch(ignored){}
      }
      if(e.origin!==root.location.origin||!child||e.source!==child||!e.data||e.data.channel!==CHANNEL)return;
      if(e.data.type==='hello'){
        if(typeof e.data.instance!=='string'||!e.data.instance||e.data.instance.length>100)return;
        if(childInstance!==e.data.instance){childInstance=e.data.instance;childRevision=0;}render();
      }
      else if(e.data.type==='action'&&e.data.ownerId===ownerId&&e.data.instance===childInstance){
        if(e.data.action==='draft'||e.data.action==='platform'){if(!Number.isSafeInteger(e.data.revision)||e.data.revision<1)return;childRevision=e.data.revision;}
        action(e.data.action,e.data.data);
      }
    });
    root.addEventListener('beforeunload',function(){if(child&&!child.closed)child.postMessage({channel:CHANNEL,type:'offline'},root.location.origin);});
    var observer=new MutationObserver(schedule);observer.observe(options.status,{childList:true,subtree:true,characterData:true});observer.observe(options.sendButton,{attributes:true,attributeFilter:['disabled']});
    observer.observe(document.documentElement,{attributes:true,attributeFilter:['data-theme','style']});
    options.input.addEventListener('input',schedule);options.platformInput.addEventListener('change',schedule);
    apply();subscribe();
    return {enabled:function(){return config.enabled;},receive:function(p){store.add(p);},localize:function(){apply();},refresh:schedule,
      connected:function(){subscribed={};eventsRequest='';subscribe();schedule();},
      handle:function(p){
        if(p&&eventsRequest&&p.id===eventsRequest){
          if(config.enabled&&p.status==='ok'){subscribed=api.wantedEvents(p.events);if(Object.keys(subscribed).some(function(k){return subscribed[k].length;}))options.send({request:'Subscribe',id:'freakshow-chat-subscribe-'+Date.now(),events:subscribed});}eventsRequest='';return;
        }
        if(!p||!p.event)return;
        var type=p.event.type;if(type==='MessageDeleted'||type==='ChatMessageDeleted'||type==='SharedChatMessageDeleted'||type==='ChatCleared')store.remove(p);
        else if(type!=='ChatMessage'&&type!=='Message')store.add(p);
      }};
  }
  function connectWindow(host){
    var instance=Date.now()+'-'+Math.random().toString(36).slice(2);
    var available=false,last=0,ownerId='',revision=0,localDraft='',localPlatform='twitch',view=createView(host,function(type,data){
      if(available&&root.opener&&!root.opener.closed){if(type==='draft'||type==='platform'){revision++;if(type==='draft')localDraft=data.text;else localPlatform=data.platform;}
        root.opener.postMessage({channel:CHANNEL,type:'action',action:type,data:data,ownerId:ownerId,revision:revision,instance:instance},root.location.origin);}
    },true);
    var empty={options:api.settings(),rows:[],lang:(root.navigator.language||'de').slice(0,2),available:false,draft:'',platform:'twitch',busy:false,status:'',connected:false,direct:false};
    function offline(){available=false;view.update(Object.assign({},empty,{available:false}));}
    root.addEventListener('message',function(e){
      if(e.origin!==root.location.origin||e.source!==root.opener||!e.data||e.data.channel!==CHANNEL)return;
      if(e.data.type==='snapshot'&&e.data.data&&e.data.data.viewId===instance){last=Date.now();available=!!e.data.data.available;empty=e.data.data;
        if(ownerId!==empty.ownerId){ownerId=empty.ownerId;revision=0;localDraft=empty.draft;localPlatform=empty.platform;}
        if((empty.draftAck||0)<revision)empty=Object.assign({},empty,{draft:localDraft,platform:localPlatform});else {localDraft=empty.draft;localPlatform=empty.platform;}
        document.documentElement.lang=empty.lang;applyAppearance(empty.appearance);view.update(empty);}
      else if(e.data.type==='offline')offline();
    });
    function hello(){if(!root.opener||root.opener.closed){offline();return;}root.opener.postMessage({channel:CHANNEL,type:'hello',instance:instance},root.location.origin);if(Date.now()-last>6000)offline();}
    offline();hello();root.setInterval(hello,2000);
  }
  root.FreakShowChatUI={createController:createController,connectWindow:connectWindow};
}(window));
