(function(root,factory){
  'use strict';var api=factory();if(typeof module==='object'&&module.exports)module.exports=api;else root.FreakShowVideoImport=api;
}(typeof window!=='undefined'?window:this,function(){
  'use strict';
  var DEFAULT_KEY='kappi.video.import.commandDefault';
  function commandDefault(storage){try{var value=storage.getItem(DEFAULT_KEY);if(value===null)value=storage.getItem('kappi.overlay.import.commandDefault');return value==='1';}catch(error){return false;}}
  function saveCommandDefault(storage,on){storage.setItem(DEFAULT_KEY,on===true?'1':'0');}
  function mountSettings(options){
    var labels={
      de:{title:'Chatkommando bei Video-Importen',hint:'Vorgabe für neue Importdialoge. Im einzelnen Import jederzeit änderbar.',toggle:'Chatkommando standardmäßig hinzufügen',on:'An',off:'Aus',failed:'Vorgabe konnte nicht gespeichert werden.'},
      en:{title:'Chat command for video imports',hint:'Default for new import dialogs. You can change it for each import.',toggle:'Include chat command by default',on:'On',off:'Off',failed:'Could not save default.'},
      es:{title:'Comando de chat al importar vídeos',hint:'Valor para nuevos diálogos de importación. Puedes cambiarlo en cada importación.',toggle:'Incluir comando de chat por defecto',on:'Activado',off:'Desactivado',failed:'No se pudo guardar el valor predeterminado.'}
    },failed=false;
    function render(){var w=labels[options.language()]||labels.de,on=commandDefault(options.storage);options.title.textContent=w.title;options.hint.textContent=w.hint;options.toggle.textContent=w.toggle;options.checkbox.checked=on;options.value.textContent=w[on?'on':'off'];options.status.textContent=failed?w.failed:'';}
    options.checkbox.addEventListener('change',function(){try{saveCommandDefault(options.storage,options.checkbox.checked);failed=false;}catch(error){failed=true;}render();});
    render();return {localize:render};
  }
  // Same deterministic ID method as FreakShow's existing ACT exports, with a
  // separate namespace. Re-imports can update the same action and command.
  function guid(value){
    var hex='';for(var round=0;round<4;round++){var hash=(0x811c9dc5^round)>>>0;
      for(var i=0;i<value.length;i++){hash=(hash^value.charCodeAt(i))>>>0;hash=(hash+((hash<<1)+(hash<<4)+(hash<<7)+(hash<<8)+(hash<<24)))>>>0;}
      hex+=('00000000'+hash.toString(16)).slice(-8);
    }
    var variant=((parseInt(hex.charAt(16),16)&3)|8).toString(16);
    return hex.slice(0,8)+'-'+hex.slice(8,12)+'-4'+hex.slice(13,16)+'-'+variant+hex.slice(17,20)+'-'+hex.slice(20,32);
  }
  function base64(bytes){var s='';for(var i=0;i<bytes.length;i++)s+=String.fromCharCode(bytes[i]);return btoa(s);}
  function build(trigger,source,withCommand){
    trigger=String(trigger||'').trim();source=String(source||'');
    if(!trigger||trigger.length>200||/[\x00-\x1f\x7f\u2028\u2029]/.test(trigger)||!source.trim())throw new Error('Invalid video trigger');
    var seed='freakshow-video-command:'+trigger,commandId=guid(seed+':command');
    // Schema evidence: Streamerbot/docs quotes-commands export, primary example
    // at 25fcaebc801d3ca2d3a1b9132abdd821feef713e. No example action code copied.
    var command={permittedUsers:[],permittedGroups:[],id:commandId,name:trigger,enabled:true,include:true,
      mode:0,command:trigger,regexExplicitCapture:false,location:0,ignoreBotAccount:true,ignoreInternal:true,
      sources:1,persistCounter:false,persistUserCounter:false,caseSensitive:false,globalCooldown:0,userCooldown:0,group:'FreakShow',grantType:0};
    var action={id:guid(seed+':action'),queue:'00000000-0000-0000-0000-000000000000',enabled:true,
      excludeFromHistory:false,excludeFromPending:false,name:'FreakShow - Video-Trigger: '+trigger,group:'FreakShow',alwaysRun:false,randomAction:false,concurrent:false,
      triggers:withCommand===true?[{commandId:commandId,id:guid(seed+':trigger'),type:401,enabled:true,exclusions:[]}]:[],
      subActions:[{name:null,description:null,references:['mscorlib.dll'],byteCode:base64(new TextEncoder().encode(source)),
        precompile:false,delayStart:false,saveResultToVariable:false,saveToVariable:null,id:guid(seed+':code'),weight:0,type:99999,parentId:null,enabled:true,index:0}],collapsedGroups:[]};
    return {meta:{name:'FreakShow: '+trigger,author:'kappiderfreak',version:'1.0.0',description:withCommand===true?'Video-Aktion mit gleichnamigem Twitch-Chatkommando. Weitere Quellen bei Bedarf in Streamer.bot konfigurieren.':'Video-Aktion ohne zusätzliches Chatkommando; gleiche C#-Ausgabe.',autoRunAction:null,minimumVersion:null},
      data:{actions:[action],queues:[],commands:withCommand===true?[command]:[],websocketServers:[],websocketClients:[],timers:[]},version:24,exportedFrom:'1.0.4',minimumVersion:'1.0.0'};
  }
  async function toCode(payload){
    if(typeof CompressionStream!=='function')throw new Error('gzip unavailable');
    var bytes=new TextEncoder().encode(JSON.stringify(payload)),packed=new Uint8Array(await new Response(new Blob([bytes]).stream().pipeThrough(new CompressionStream('gzip'))).arrayBuffer());
    var output=new Uint8Array(4+packed.length);output.set([83,66,65,69]);output.set(packed,4);return base64(output);
  }
  function openDialog(options){
    document.querySelectorAll('dialog[data-video-import]').forEach(function(previous){if(previous.open)previous.close();previous.remove();});
    var labels={
      de:{title:'Video in Streamer.bot importieren',import:'Import: Aktion + Kommando',plain:'Import: nur Aktion',withCommand:'Mit Chatkommando',plainHint:'In Streamer.bot: Import → Code einfügen → Aktion importieren. Dieser Import enthält kein Chatkommando. Video-Trigger:',plainNote:'Die Auswahl gilt für diesen Import. Bereits importierte Aktionen und Kommandos bei Bedarf direkt in Streamer.bot prüfen und anpassen.',code:'C#-Code',copy:'Kopieren',copied:'Kopiert ✓',manual:'Bitte manuell kopieren',close:'Schließen',loading:'Import wird erstellt …',failed:'Import konnte nicht erstellt werden. Der C#-Code ist weiterhin verfügbar.',
        hint:'In Streamer.bot: Import → Code einfügen → Aktion UND Kommando importieren. Der Twitch-Chatbefehl heißt genau wie der Trigger:',
        note:'Weitere Chatquellen, Rechte und Cooldowns bei Bedarf unter Commands einstellen. Einen bereits vorhandenen eigenen Befehl für diesen Trigger vorher prüfen, damit er nicht doppelt auslöst.',
        csHint:'Manuell: neue Aktion → Core → C# → Execute C# Code → mit Strg+A den gesamten Editorinhalt ersetzen → Compile. Keine zusätzlichen DLL-Verweise nötig.'},
      en:{title:'Import video into Streamer.bot',import:'Import: action + command',plain:'Import: action only',withCommand:'Include chat command',plainHint:'In Streamer.bot: Import → paste code → import the action. This import includes no chat command. Video trigger:',plainNote:'This choice applies to this import. Check and adjust previously imported actions and commands in Streamer.bot if needed.',code:'C# code',copy:'Copy',copied:'Copied ✓',manual:'Please copy manually',close:'Close',loading:'Creating import …',failed:'Could not create import. The C# code is still available.',
        hint:'In Streamer.bot: Import → paste code → import BOTH the action and command. The Twitch chat command is exactly the trigger name:',
        note:'Configure other chat sources, permissions and cooldowns under Commands if needed. Check an existing command for this trigger first to prevent duplicate execution.',
        csHint:'Manual: new action → Core → C# → Execute C# Code → use Ctrl+A to replace the entire editor content → Compile. No additional DLL references needed.'},
      es:{title:'Importar vídeo en Streamer.bot',import:'Importar: acción + comando',plain:'Importar: solo acción',withCommand:'Incluir comando de chat',plainHint:'En Streamer.bot: Importar → pegar código → importar la acción. Esta importación no incluye ningún comando de chat. Trigger del vídeo:',plainNote:'La opción se aplica a esta importación. Revisa y ajusta en Streamer.bot las acciones y comandos ya importados si es necesario.',code:'Código C#',copy:'Copiar',copied:'Copiado ✓',manual:'Copia el código manualmente',close:'Cerrar',loading:'Creando importación …',failed:'No se pudo crear la importación. El código C# sigue disponible.',
        hint:'En Streamer.bot: Importar → pegar código → importar la acción Y el comando. El comando de Twitch tiene exactamente el nombre del trigger:',
        note:'Configura otras fuentes de chat, permisos y tiempos de espera en Commands si lo necesitas. Revisa antes si ya existe un comando para este trigger para evitar una ejecución duplicada.',
        csHint:'Manual: nueva acción → Core → C# → Execute C# Code → usar Ctrl+A para sustituir todo el contenido del editor → Compile. No se necesitan referencias DLL adicionales.'}
    };
    var w=labels[options.language]||labels.de,mode='import',importCode='',ready=false,failed=false,copyGeneration=0,buildGeneration=0;
    function el(tag,cls,text){var n=document.createElement(tag);if(cls)n.className=cls;if(text!=null)n.textContent=text;return n;}
    var dialog=el('dialog','sb-modal-backdrop'),panel=el('div','sb-modal-panel'),title=el('h2','sb-modal-title',w.title),format=el('div','sb-import-format'),hint=el('p','sb-modal-hint'),name=el('code','sb-import-trigger',options.trigger),note=el('p','sb-modal-hint',w.note),area=el('textarea','sb-modal-code'),status=el('p','sb-modal-hint',w.loading),actions=el('div','sb-import-actions');
    title.id='sb-video-import-title';dialog.setAttribute('aria-labelledby',title.id);dialog.dataset.videoImport='true';
    area.readOnly=true;area.spellcheck=false;area.setAttribute('aria-label',w.import);area.placeholder=w.loading;status.setAttribute('role','status');
    function btn(text,fn){var b=el('button','btn-muted',text);b.type='button';b.onclick=fn;return b;}
    var importButton=btn(w.import,function(){select('import');}),codeButton=btn(w.code,function(){select('code');});format.append(importButton,codeButton);
    var commandLabel=el('label','sb-import-command'),commandCheck=el('input');commandCheck.type='checkbox';commandCheck.checked=options.commandDefault===true;commandCheck.id='sb-import-with-command';commandLabel.append(commandCheck,el('span','',w.withCommand));
    var copy=btn(w.copy,doCopy),close=btn(w.close,finish);copy.className='btn-success';copy.disabled=true;actions.append(copy,close);
    panel.append(title,format,commandLabel,hint,name,note,area,status,actions);dialog.append(panel);document.body.append(dialog);
    function select(next){
      var commandHadFocus=commandLabel.contains(document.activeElement);
      mode=next;copyGeneration++;importButton.setAttribute('aria-pressed',String(mode==='import'));codeButton.setAttribute('aria-pressed',String(mode==='code'));
      importButton.textContent=commandCheck.checked?w.import:w.plain;
      area.value=mode==='import'?importCode:options.source;area.setAttribute('aria-label',mode==='import'?importButton.textContent:w.code);
      hint.textContent=mode==='import'?(commandCheck.checked?w.hint:w.plainHint):w.csHint;note.textContent=commandCheck.checked?w.note:w.plainNote;commandLabel.hidden=mode!=='import';name.hidden=mode!=='import';note.hidden=mode!=='import';copy.disabled=mode==='import'&&!ready;copy.textContent=w.copy;
      status.textContent=mode==='import'?(failed?w.failed:ready?'':w.loading):'';
      if(mode==='code'&&commandHadFocus)codeButton.focus();
    }
    function finish(){copyGeneration++;buildGeneration++;if(dialog.open)dialog.close();dialog.remove();}
    function doCopy(){
      if(copy.disabled||!dialog.open)return;var generation=++copyGeneration;
      function feedback(ok){if(!dialog.open||generation!==copyGeneration)return;copy.textContent=ok?w.copied:w.manual;status.textContent=copy.textContent;}
      try{options.copy(area.value,feedback);}catch(error){feedback(false);}
    }
    dialog.addEventListener('close',finish,{once:true});dialog.addEventListener('keydown',options.trapFocus);options.bindDismiss(dialog,finish);dialog.showModal();select('import');
    function regenerate(){
      var generation=++buildGeneration,withCommand=commandCheck.checked;importCode='';ready=false;failed=false;select(mode);
      Promise.resolve().then(function(){if(!dialog.open||generation!==buildGeneration)return null;return toCode(build(options.trigger,options.source,withCommand));}).then(function(value){
        if(!dialog.open||generation!==buildGeneration||value===null)return;importCode=value;ready=true;if(mode!=='import')return;select('import');doCopy();
      }).catch(function(){if(!dialog.open||generation!==buildGeneration)return;failed=true;if(mode==='import'){select('code');status.textContent=w.failed;}});
    }
    commandCheck.addEventListener('change',regenerate);regenerate();
    return dialog;
  }
  return {build:build,toCode:toCode,openDialog:openDialog,commandDefault:commandDefault,saveCommandDefault:saveCommandDefault,mountSettings:mountSettings};
}));
