(function (root) {
  'use strict';
  var state = {};
  function number(value, fallback, min, max) {
    var n = value === '' || value == null ? NaN : Number(value);
    return Math.max(min, Math.min(max, Number.isFinite(n) ? n : fallback));
  }
  function defaults(type) {
    var raw = state.defaults && state.defaults[type] || {};
    return {volume:number(raw.volume,100,0,100),duration:number(raw.duration,type==='image'?0:5,0,86400),
      width:number(raw.width,0,0,16384),height:number(raw.height,0,0,16384),
      showOnLocal:raw.showOnLocal!==false,showOnObs:raw.showOnObs!==false};
  }
  function withNewContentDefaults(type, item, monitor) {
    var d = defaults(type), out = {};
    Object.keys(item || {}).forEach(function (k) { out[k] = item[k]; });
    if (out.durationSeconds == null) out.durationSeconds = d.duration;
    if (out.showLocal == null) out.showLocal = d.showOnLocal;
    if (out.showOutput == null) out.showOutput = d.showOnObs;
    if (type === 'video' && out.volume == null) out.volume = d.volume;
    monitor = monitor || {width:1920,height:1080};
    var w = d.width ? Math.max(1,Math.min(100,d.width/number(monitor.width,1920,1,16384)*100)) : (type==='image'?30:100);
    var h = d.height ? Math.max(1,Math.min(100,d.height/number(monitor.height,1080,1,16384)*100)) : (type==='image'?30:100);
    if (d.width || d.height) {
      if (type==='video' && out.videoArea == null) {out.freePosition=true;out.videoArea={x:0,y:0,width:w,height:h};}
      if (type==='image') {if(out.width==null)out.width=w;if(out.height==null)out.height=h;if(out.x==null)out.x=(100-out.width)/2;if(out.y==null)out.y=(100-out.height)/2;}
    }
    return out;
  }
  function createSaveQueue() {
    var tail = Promise.resolve();
    return function (task) {
      var result = tail.then(task);
      tail = result.catch(function () {});
      return result;
    };
  }
  function createRestoreBarrier(browser) {
    var paused = false, pending = new Set(), waiting = null;
    var requests = new WeakMap(), proto = browser.XMLHttpRequest.prototype;
    var nativeOpen = proto.open, nativeSend = proto.send, nativeFetch = browser.fetch;
    function mutation(method, address) {
      try { return !/^(GET|HEAD|OPTIONS)$/i.test(method || 'GET') && new URL(address, browser.location.origin).origin === browser.location.origin; }
      catch (e) { return false; }
    }
    function done(token) { pending.delete(token); if (!pending.size && waiting) waiting(); }
    proto.open = function (method, address) { requests.set(this, mutation(method, address)); return nativeOpen.apply(this, arguments); };
    proto.send = function () {
      if (!requests.get(this)) return nativeSend.apply(this, arguments);
      if (paused) { this.abort(); throw new Error('Settings restore is in progress'); }
      var token = {}, xhr = this; pending.add(token);
      xhr.addEventListener('loadend', function () { done(token); }, {once:true});
      try { return nativeSend.apply(xhr, arguments); } catch (e) { done(token); throw e; }
    };
    browser.fetch = function (address, options) {
      var method = options && options.method || address && address.method || 'GET';
      var url = typeof address === 'string' || address instanceof URL ? String(address) : address.url;
      if (!mutation(method, url) || new URL(url, browser.location.origin).pathname === '/config-restore') return nativeFetch.apply(browser, arguments);
      if (paused) return Promise.reject(new Error('Settings restore is in progress'));
      var token = {}; pending.add(token);
      try { return Promise.resolve(nativeFetch.apply(browser, arguments)).finally(function () { done(token); }); }
      catch (e) { done(token); return Promise.reject(e); }
    };
    return {
      begin: function () {
        paused = true;
        if (!pending.size) return Promise.resolve();
        return new Promise(function (resolve, reject) {
          var timer = browser.setTimeout(function () { waiting = null; reject(new Error('Pending settings writes did not finish')); }, 10000);
          waiting = function () { browser.clearTimeout(timer); waiting = null; resolve(); };
        });
      },
      resume: function () { paused = false; }
    };
  }
  var words = {
    de:{backup:'Sicherung',media:'Medienordner',start:'Startverhalten',audio:'Audiosteuerung',templates:'Neue Inhalte',info:'Info & Support',
      backupHint:'Sichert Grundeinstellungen, Video-/Bildkonfigurationen, Emote-Vorgaben, Darstellung, Gruppen und Ebenen. Ohne Medien, Zugangsdaten, Verbindungen, Notizen und Spielsteuerung.',
      export:'Einstellungen sichern',restore:'Sicherung wiederherstellen',restoreConfirm:'Diese Sicherung ersetzt die enthaltenen Einstellungen. Andere Einstellungsfenster schließen und zuerst eine aktuelle Sicherung erstellen. Diese Seite wird danach neu geladen. Fortfahren?',selectBackup:'Sicherungsdatei auswählen …',
      mediaHint:'Aktiver Medienordner. Ein Wechsel wird beim nächsten Programmstart wirksam; vorhandene Dateien werden nicht verschoben. Kopiere benötigte Medien vorher selbst in den neuen Ordner.',
      active:'Aktiver Ordner',target:'Neuer Medienordner',choose:'Ordner für nächsten Start übernehmen',open:'Ordner öffnen',pending:'Vorgemerkt für nächsten Start: ',restart:'Gespeichert. FreakShow neu starten, damit die Änderung wirksam wird.',
      startHint:'Bestimmt die Overlay-Ausgabe beim Programmstart. Die Verzögerung gilt beim automatischen Windows-Start.',mode:'Overlay beim Start',last:'Letzten Zustand übernehmen',on:'Immer an',off:'Zunächst aus',delay:'Startverzögerung (Sekunden)',
      videoVolume:'Video-Lautstärke',volume:'Gesamtlautstärke',mute:'Nur Ton stumm',audioHint:'Wirkt auf FreakShow-eigene Medien und die HTML-Ausgabe. Videos und Bilder laufen weiter. Audio aus fremden Browser-Frames und OBS-Szenen wird separat gesteuert.',
      templateHint:'Gilt ausschließlich für neu angelegte Inhalte. Vorhandene Inhalte behalten ihre Werte. Größe 0 = bisherige automatische Größe.',video:'Videos',image:'Bilder',duration:'Dauer (Sekunden)',durationHint:'0 = komplettes Video / Bild bis zum Ausschalten.',width:'Breite (Pixel)',height:'Höhe (Pixel)',local:'Gaming-PC',obs:'OBS/HTML-Ausgabe',
      save:'Speichern',saved:'Gespeichert.',loading:'Wird geladen …',failed:'Vorgang fehlgeschlagen: ',retry:'Neu laden',program:'Programmordner',logs:'Logordner',version:'Version',updates:'Nach Updates suchen',updateQueued:'Updatesuche angefordert. Das Ergebnis erscheint im FreakShow-Fenster.',
      status:'Verbindungsstatus',lastError:'Letzter Verbindungsfehler',lastSuccess:'Zuletzt verbunden',unknown:'Noch kein Status verfügbar',refresh:'Status aktualisieren',connected:'Verbunden',disconnected:'Getrennt',hostOnly:'Dafür muss FreakShow auf diesem PC laufen.',warnings:'Ausgelassene Angaben (Details in der Sicherung): ',defaultsUnavailable:'Inhaltsvorgaben sind nicht verfügbar. Einstellungen / Info / Neu laden wählen.',downloaded:'Sicherung heruntergeladen.',invalidFile:'Bitte eine gültige FreakShow-JSON-Sicherung wählen.'},
    en:{backup:'Backup',media:'Media folder',start:'Startup behavior',audio:'Audio controls',templates:'New content',info:'Info & support',
      backupHint:'Backs up general settings, video/image configuration, emote defaults, appearance, groups and layers. Excludes media, credentials, connections, notes and game controls.',
      export:'Back up settings',restore:'Restore backup',restoreConfirm:'This backup replaces the included settings. Close other settings windows and create a current backup first. This page will then reload. Continue?',selectBackup:'Select a backup file …',
      mediaHint:'Active media folder. A change applies after restarting FreakShow; existing files are not moved. Copy required media into the new folder first.',active:'Active folder',target:'New media folder',choose:'Use folder on next startup',open:'Open folder',pending:'Scheduled for next startup: ',restart:'Saved. Restart FreakShow for this change to take effect.',
      startHint:'Controls overlay output at startup. The delay applies when starting automatically with Windows.',mode:'Overlay at startup',last:'Restore previous state',on:'Always on',off:'Initially off',delay:'Startup delay (seconds)',
      videoVolume:'Video volume',volume:'Master volume',mute:'Mute audio only',audioHint:'Applies to FreakShow media and HTML output. Videos and images keep running. Audio from external browser frames and OBS scenes is controlled separately.',
      templateHint:'Applies only to newly created content. Existing content keeps its values. Size 0 = previous automatic size.',video:'Videos',image:'Images',duration:'Duration (seconds)',durationHint:'0 = complete video / image until switched off.',width:'Width (pixels)',height:'Height (pixels)',local:'Gaming PC',obs:'OBS/HTML output',
      save:'Save',saved:'Saved.',loading:'Loading …',failed:'Operation failed: ',retry:'Reload',program:'Program folder',logs:'Log folder',version:'Version',updates:'Check for updates',updateQueued:'Update check requested. The result appears in the FreakShow window.',
      status:'Connection status',lastError:'Last connection error',lastSuccess:'Last connected',unknown:'No status available yet',refresh:'Refresh status',connected:'Connected',disconnected:'Disconnected',hostOnly:'FreakShow must be running on this PC.',warnings:'Omitted settings (details in the backup): ',defaultsUnavailable:'Content defaults are unavailable. Open Settings / Info / Reload.',downloaded:'Backup downloaded.',invalidFile:'Select a valid FreakShow JSON backup.'},
    es:{backup:'Copia de seguridad',media:'Carpeta multimedia',start:'Comportamiento al iniciar',audio:'Control de audio',templates:'Contenido nuevo',info:'Información y soporte',
      backupHint:'Guarda ajustes generales, configuración de vídeos/imágenes, emotes, apariencia, grupos y capas. Excluye archivos multimedia, credenciales, conexiones, notas y controles de juegos.',
      export:'Guardar ajustes',restore:'Restaurar copia',restoreConfirm:'Esta copia sustituye los ajustes incluidos. Cierra las otras ventanas de ajustes y crea antes una copia actual. La página se recargará después. ¿Continuar?',selectBackup:'Selecciona una copia …',
      mediaHint:'Carpeta multimedia activa. El cambio se aplica al reiniciar FreakShow; los archivos existentes no se mueven. Copia antes los archivos necesarios a la nueva carpeta.',active:'Carpeta activa',target:'Nueva carpeta multimedia',choose:'Usar carpeta al iniciar de nuevo',open:'Abrir carpeta',pending:'Para el próximo inicio: ',restart:'Guardado. Reinicia FreakShow para aplicar el cambio.',
      startHint:'Controla la salida del overlay al iniciar. El retraso se aplica al inicio automático con Windows.',mode:'Overlay al iniciar',last:'Restaurar estado anterior',on:'Siempre activado',off:'Inicialmente desactivado',delay:'Retraso al iniciar (segundos)',
      videoVolume:'Volumen del vídeo',volume:'Volumen general',mute:'Silenciar solo audio',audioHint:'Se aplica a los medios de FreakShow y a la salida HTML. Los vídeos e imágenes siguen funcionando. El audio de marcos externos y escenas OBS se controla por separado.',
      templateHint:'Solo se aplica al contenido nuevo. El contenido existente conserva sus valores. Tamaño 0 = tamaño automático anterior.',video:'Vídeos',image:'Imágenes',duration:'Duración (segundos)',durationHint:'0 = vídeo completo / imagen hasta desactivarla.',width:'Anchura (píxeles)',height:'Altura (píxeles)',local:'PC de juegos',obs:'Salida OBS/HTML',
      save:'Guardar',saved:'Guardado.',loading:'Cargando …',failed:'La operación ha fallado: ',retry:'Recargar',program:'Carpeta del programa',logs:'Carpeta de registros',version:'Versión',updates:'Buscar actualizaciones',updateQueued:'Búsqueda solicitada. El resultado aparece en la ventana de FreakShow.',
      status:'Estado de conexión',lastError:'Último error de conexión',lastSuccess:'Última conexión',unknown:'Todavía no hay estado disponible',refresh:'Actualizar estado',connected:'Conectado',disconnected:'Desconectado',hostOnly:'FreakShow debe estar abierto en este PC.',warnings:'Datos omitidos (detalles en la copia): ',defaultsUnavailable:'Los valores predeterminados no están disponibles. Abre Ajustes / Información / Recargar.',downloaded:'Copia descargada.',invalidFile:'Selecciona una copia JSON de FreakShow válida.'}
  };
  var audioWords = {
    de:{audioDeviceTitle:'Audioausgabe',audioDeviceLabel:'Windows-Ausgabegerät',audioDeviceDefault:'Windows-Standard',audioDeviceUnnamed:'Audiogerät',audioDeviceUnavailable:'Gespeichertes Gerät (nicht verfügbar)',audioDeviceDiscover:'Weitere Ausgabegeräte suchen …',
      audioDeviceLoading:'Ausgabegeräte werden geladen …',audioDeviceSearching:'FreakShow sucht nach Wiedergabegeräten …',audioDeviceNoResponse:'Die FreakShow-Ausgabe hat nicht geantwortet. Starte die Suche erneut.',
      audioDeviceHidden:'Aktiviere das FreakShow-Ausgabefenster und starte die Suche erneut.',audioDeviceDenied:'Windows hat den Zugriff auf den Audioeingang verweigert. Prüfe den Mikrofonzugriff für Desktop-Apps.',audioDeviceNoInput:'Windows meldet keinen Audioeingang. Für die vollständige Geräteliste braucht FreakShow einen Standard-Audioeingang.',audioDeviceDiscoveryFailed:'Die Gerätesuche ist fehlgeschlagen. Starte die Suche erneut.',
      audioDeviceChangeFailed:'Gerätewechsel fehlgeschlagen. Windows-Standard wird verwendet.',audioDeviceWaiting:'Warte auf die lokale FreakShow-Ausgabe.',audioDeviceUnsupported:'Diese WebView2-Laufzeit unterstützt die Geräteauswahl nicht.',audioDeviceNoneLocal:'Keine weiteren Ausgabegeräte gefunden.',audioDeviceNoneRemote:'Öffne die Geräteauswahl auf dem PC, auf dem FreakShow läuft, um Geräte zu suchen.',audioDeviceUnreachable:'Die Audioeinstellungen sind gerade nicht erreichbar.',audioDeviceSaving:'Ausgabegerät wird gespeichert …',audioDeviceSaved:'Ausgabegerät gespeichert.',audioDeviceSaveFailed:'Ausgabegerät konnte nicht gespeichert werden.'},
    en:{audioDeviceTitle:'Audio output',audioDeviceLabel:'Windows output device',audioDeviceDefault:'Windows default',audioDeviceUnnamed:'Audio device',audioDeviceUnavailable:'Saved device (unavailable)',audioDeviceDiscover:'Find more output devices …',
      audioDeviceLoading:'Loading output devices …',audioDeviceSearching:'FreakShow is searching for playback devices …',audioDeviceNoResponse:'The FreakShow output did not respond. Try the search again.',
      audioDeviceHidden:'Activate the FreakShow output window and try the search again.',audioDeviceDenied:'Windows denied audio input access. Check microphone access for desktop apps.',audioDeviceNoInput:'Windows reports no audio input. FreakShow needs a default audio input for the complete device list.',audioDeviceDiscoveryFailed:'Device discovery failed. Try the search again.',
      audioDeviceChangeFailed:'Device change failed. Windows default is being used.',audioDeviceWaiting:'Waiting for the local FreakShow output.',audioDeviceUnsupported:'This WebView2 runtime does not support device selection.',audioDeviceNoneLocal:'No additional output devices found.',audioDeviceNoneRemote:'Open device selection on the PC running FreakShow to search for devices.',audioDeviceUnreachable:'Audio settings are currently unavailable.',audioDeviceSaving:'Saving output device …',audioDeviceSaved:'Output device saved.',audioDeviceSaveFailed:'Output device could not be saved.'},
    es:{audioDeviceTitle:'Salida de audio',audioDeviceLabel:'Dispositivo de salida de Windows',audioDeviceDefault:'Predeterminado de Windows',audioDeviceUnnamed:'Dispositivo de audio',audioDeviceUnavailable:'Dispositivo guardado (no disponible)',audioDeviceDiscover:'Buscar más dispositivos de salida …',
      audioDeviceLoading:'Cargando dispositivos de salida …',audioDeviceSearching:'FreakShow está buscando dispositivos de reproducción …',audioDeviceNoResponse:'La salida de FreakShow no ha respondido. Repite la búsqueda.',
      audioDeviceHidden:'Activa la ventana de salida de FreakShow y repite la búsqueda.',audioDeviceDenied:'Windows denegó el acceso a la entrada de audio. Revisa el acceso al micrófono para aplicaciones de escritorio.',audioDeviceNoInput:'Windows no detecta ninguna entrada de audio. FreakShow necesita una entrada de audio predeterminada para mostrar la lista completa.',audioDeviceDiscoveryFailed:'La búsqueda de dispositivos ha fallado. Vuelve a intentarlo.',
      audioDeviceChangeFailed:'No se pudo cambiar de dispositivo. Se utiliza el predeterminado de Windows.',audioDeviceWaiting:'Esperando la salida local de FreakShow.',audioDeviceUnsupported:'Esta versión de WebView2 no admite la selección de dispositivos.',audioDeviceNoneLocal:'No se encontraron más dispositivos de salida.',audioDeviceNoneRemote:'Abre la selección de dispositivos en el PC donde se ejecuta FreakShow para buscar dispositivos.',audioDeviceUnreachable:'Los ajustes de audio no están disponibles en este momento.',audioDeviceSaving:'Guardando dispositivo de salida …',audioDeviceSaved:'Dispositivo de salida guardado.',audioDeviceSaveFailed:'No se pudo guardar el dispositivo de salida.'}
  };
  words.de.audioSaveFailed='Audioeinstellungen konnten nicht gespeichert werden. Erneut versuchen.';
  words.en.audioSaveFailed='Audio settings could not be saved. Try again.';
  words.es.audioSaveFailed='No se pudieron guardar los ajustes de audio. Inténtalo de nuevo.';
  Object.keys(audioWords).forEach(function(language){Object.assign(words[language],audioWords[language]);});
  function translateAudio(key,language){return (words[language]||words.de)[key]||words.de[key]||'';}
  var api = {withNewContentDefaults:withNewContentDefaults,setSettings:function(value){state=value||{};},translations:words,createRestoreBarrier:createRestoreBarrier,createSaveQueue:createSaveQueue};
  api.translateAudio=translateAudio;
  if (typeof module !== 'undefined' && module.exports) module.exports=api;
  if (!root || !root.document) return;
  root.FreakShowPreferences=api;
  var document=root.document, statusKeys={}, loaded=false;
  var restoreBarrier=createRestoreBarrier(root);
  var enqueueSave=createSaveQueue();
  api.isReady=function(){return loaded;};
  function lang(){return document.documentElement.lang || 'de';}
  function t(key){return (words[lang()]||words.de)[key]||words.de[key]||key;}
  function id(key){return document.getElementById(key);}
  function esc(s){return String(s).replace(/[&<>"']/g,function(c){return {'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c];});}
  function label(key){return '<span data-program-text="'+key+'">'+esc(t(key))+'</span>';}
  function button(key, action){return '<button type="button" class="btn-muted" data-program-action="'+action+'">'+label(key)+'</button>';}
  function field(key,name,type,min,max){return '<label class="program-field" for="ps-'+name+'">'+label(key)+'<input id="ps-'+name+'" type="'+(type||'number')+'"'+(min!=null?' min="'+min+'" max="'+max+'"':'')+(type==='number'?' required step="'+(name.indexOf('duration')>=0?'any':'1')+'"':'')+'></label>';}
  function toggle(key,name){return '<label class="program-check"><input id="ps-'+name+'" type="checkbox">'+label(key)+'</label>';}
  function note(key){return '<p class="settings-hint">'+label(key)+'</p>';}
  function card(section,title,body){return '<section class="settings-card program-settings-card" data-settings-section="'+section+'" hidden><h3>'+label(title)+'</h3>'+body+'<p class="settings-hint program-status" id="ps-status-'+section+'" role="status" aria-live="polite"></p></section>';}
  function status(section,key,extra,error){statusKeys[section]=[key,extra||'',!!error];var e=id('ps-status-'+section);if(e){e.textContent=t(key)+(extra||'');e.classList.toggle('program-error',!!error);}}
  function localize(){document.querySelectorAll('[data-program-text]').forEach(function(el){el.textContent=t(el.dataset.programText);});Object.keys(statusKeys).forEach(function(k){var a=statusKeys[k];status(k,a[0],a[1],a[2]);});}
  api.localize=localize;
  api.unavailableText=function(){return t('defaultsUnavailable');};
  async function request(path,data){
    var headers={'Accept':'application/json','X-Kappi-Token':root.BRIDGE_CONTROL_TOKEN||''},options={cache:'no-store',signal:AbortSignal.timeout(10000),headers:headers};
    if(data!==undefined){options.method='POST';headers['Content-Type']='application/json';headers['X-Kappi-Token']=root.BRIDGE_CONTROL_TOKEN||'';options.body=JSON.stringify(data);}
    var response=await root.fetch((root.BRIDGE_ORIGIN||'')+path,options), body;
    try{body=await response.json();}catch(e){throw new Error('HTTP '+response.status);}
    if(!response.ok||body.ok===false)throw new Error(body.code==='audio_save_failed'?t('audioSaveFailed'):(body.error||('HTTP '+response.status)));
    return body;
  }
  function fill(section){
    var s=state.startup||{},a=state.audio||{};
    if(!section||section==='start'){id('ps-mode').value=s.outputMode||'last';id('ps-delay').value=number(s.delaySeconds,0,0,300);}
    if(!section||section==='audio'){id('ps-volume').value=number(a.volume,100,0,100);id('ps-volume-value').textContent=id('ps-volume').value+' %';id('ps-muted').checked=!!a.muted;}
    if(!section||section==='templates')['video','image'].forEach(function(type){var d=defaults(type);['duration','width','height'].forEach(function(k){id('ps-'+type+'-'+k).value=d[k];});if(type==='video')id('ps-video-volume').value=d.volume;
      id('ps-'+type+'-local').checked=d.showOnLocal;id('ps-'+type+'-obs').checked=d.showOnObs;});
  }
  async function load(){
    loaded=false;document.querySelectorAll('[data-program-action^="save-"]').forEach(function(b){b.disabled=true;});
    try{api.setSettings(await request('/program-settings'));loaded=true;fill();document.querySelectorAll('[data-program-action^="save-"]').forEach(function(b){b.disabled=false;});}
    catch(e){status('start','failed',e.message,true);status('audio','failed',e.message,true);status('templates','failed',e.message,true);}
    await info();
  }
  async function info(){
    try{var data=await request('/program-info');['version','programRoot','contentRoot','logsRoot'].forEach(function(k){id('ps-info-'+k).textContent=data[k]||'—';});
      id('ps-active-root').textContent=data.contentRoot||'—';id('ps-pending-root').textContent=data.requiresRestart?t('pending')+(data.pendingContentRoot||data.contentRoot||''):'';
      if(!id('ps-content-root').value)id('ps-content-root').value=data.pendingContentRoot||data.contentRoot||'';
    }catch(e){status('info','failed',e.message,true);status('media','failed',e.message,true);}
    try{var h=await request('/host-status');id('ps-host-status').textContent=h.connected===true||h.sbConnected===true?t('connected'):h.connected===false||h.sbConnected===false?t('disconnected'):t('unknown');
      id('ps-host-error').textContent=h.lastError||h.sbLastError||'—';id('ps-host-success').textContent=h.lastConnectedAt ? new Date(h.lastConnectedAt).toLocaleString(lang()) : '—';
    }catch(e){id('ps-host-status').textContent=t('unknown');}
  }
  function readDefaults(type){var r={};['duration','width','height'].forEach(function(k){var el=id('ps-'+type+'-'+k);if(!el.checkValidity())throw new Error(el.validationMessage);r[k]=Number(el.value);});if(type==='video'){var volume=id('ps-video-volume');if(!volume.checkValidity())throw new Error(volume.validationMessage);r.volume=Number(volume.value);}r.showOnLocal=id('ps-'+type+'-local').checked;r.showOnObs=id('ps-'+type+'-obs').checked;return r;}
  async function save(section,payload){if(!loaded)throw new Error(t('loading'));return enqueueSave(async function(){
    if(section==='audio')api.setSettings(Object.assign({},state,{audio:await request('/audio-settings',payload.audio)}));
    else api.setSettings(await request('/program-settings',payload));
    fill(section);status(section,'saved');if(root.FreakShowMasterAudio)root.FreakShowMasterAudio.applySettings(state.audio||{});
  });}
  async function action(name,element){
    var section=element.closest('[data-settings-section]').dataset.settingsSection;
    element.disabled=true;status(section,'loading');
    try{
      if(name==='save-start'){if(!id('ps-delay').checkValidity())throw new Error(id('ps-delay').validationMessage);await save(section,{startup:{outputMode:id('ps-mode').value,delaySeconds:Number(id('ps-delay').value)}});}
      else if(name==='save-audio')await save(section,{audio:{volume:Number(id('ps-volume').value),muted:id('ps-muted').checked}});
      else if(name==='save-templates')await save(section,{defaults:{video:readDefaults('video'),image:readDefaults('image')}});
      else if(name==='export'){
        var backup=await request('/config-backup'), blob=new Blob([JSON.stringify(backup,null,2)],{type:'application/json'}),url=URL.createObjectURL(blob),a=document.createElement('a');
        a.href=url;a.download='FreakShow-Einstellungen-'+new Date().toISOString().slice(0,10)+'.json';document.body.appendChild(a);a.click();a.remove();root.setTimeout(function(){URL.revokeObjectURL(url);},1000);status(section,'downloaded',backup.warnings&&backup.warnings.length?' '+t('warnings')+backup.warnings.length:'');
      }
      else if(name==='restore'){status(section,'selectBackup');id('ps-restore-file').click();}
      else if(name==='open-content'||name==='open-logs'){await request('/program-folder',{kind:name==='open-content'?'content':'logs'});status(section,'saved');}
      else if(name==='change-root'){var changed=await request('/content-root',{path:id('ps-content-root').value.trim()});await info();status(section,changed.requiresRestart?'restart':'saved');}
      else if(name==='updates'){await request('/program-update-check',{});status(section,'updateQueued');}
      else if(name==='refresh'){await info();status(section,'saved');}
      else if(name==='reload'){await load();if(loaded)status(section,'saved');}
    }catch(e){status(section,'failed',e.message,true);}finally{element.disabled=false;}
  }
  function init(){
    var anchor=id('audio-output-device-card');if(!anchor)return;
    var container=anchor.parentElement, html='';
    html+=card('backup','backup',note('backupHint')+'<div class="program-actions">'+button('export','export')+button('restore','restore')+'</div><input id="ps-restore-file" type="file" accept=".json,application/json" hidden>');
    html+=card('media','media',note('mediaHint')+'<dl class="program-info"><dt>'+label('active')+'</dt><dd id="ps-active-root">—</dd></dl>'+button('open','open-content')+field('target','content-root','text')+'<p id="ps-pending-root" class="settings-hint"></p>'+button('choose','change-root'));
    html+=card('start','start',note('startHint')+'<label class="program-field" for="ps-mode">'+label('mode')+'<select id="ps-mode"><option value="last" data-program-text="last"></option><option value="on" data-program-text="on"></option><option value="off" data-program-text="off"></option></select></label>'+field('delay','delay','number',0,300)+button('save','save-start'));
    html+=card('audio','audio',note('audioHint')+'<label class="program-field" for="ps-volume">'+label('volume')+'<input id="ps-volume" type="range" min="0" max="100" value="100"><output id="ps-volume-value" for="ps-volume">100 %</output></label>'+toggle('mute','muted')+button('save','save-audio'));
    var templates=note('templateHint');['video','image'].forEach(function(type){templates+='<fieldset class="program-template"><legend>'+label(type)+'</legend><div class="program-grid">';if(type==='video')templates+=field('videoVolume','video-volume','number',0,100);templates+=field('duration',type+'-duration','number',0,86400)+field('width',type+'-width','number',0,16384)+field('height',type+'-height','number',0,16384)+'</div><div class="program-actions">'+toggle('local',type+'-local')+toggle('obs',type+'-obs')+'</div></fieldset>';});
    html+=card('templates','templates',templates+note('durationHint')+button('save','save-templates'));
    var details='<dl class="program-info">';[['version','version'],['program','programRoot'],['media','contentRoot'],['logs','logsRoot']].forEach(function(p){details+='<dt>'+label(p[0])+'</dt><dd id="ps-info-'+p[1]+'">—</dd>';});details+='<dt>'+label('status')+'</dt><dd id="ps-host-status">—</dd><dt>'+label('lastError')+'</dt><dd id="ps-host-error">—</dd><dt>'+label('lastSuccess')+'</dt><dd id="ps-host-success">—</dd></dl>';
    html+=card('info','info',details+'<div class="program-actions">'+button('open','open-logs')+button('updates','updates')+button('refresh','refresh')+button('retry','reload')+'</div>');
    container.insertAdjacentHTML('beforeend',html);
    if(root.kappiInitRangeFills)root.kappiInitRangeFills();
    var style=document.createElement('style');style.textContent='.program-settings-card{min-width:0}.program-grid{display:grid;grid-template-columns:repeat(auto-fit,minmax(140px,1fr));gap:12px}.program-field{display:flex;flex-direction:column;align-items:stretch;text-align:left;gap:7px;margin:12px 0;min-width:0}.program-field input,.program-field select{box-sizing:border-box;width:100%;min-width:0}.program-settings-card .program-check{display:flex;align-items:center;justify-content:flex-start;gap:8px;margin:12px 0;max-width:100%}.program-check input{flex:0 0 auto}.program-check span{min-width:0;white-space:normal}.program-settings-card>button{display:flex;width:fit-content;margin-top:8px}.program-settings-card .program-field input[type=range]{width:100%;max-width:100%}.program-actions{display:flex;flex-wrap:wrap;gap:10px;align-items:center}.program-template{border:1px solid var(--t-border,#2a3646);border-radius:8px;padding:12px;margin:16px 0;min-width:0}.program-info{display:grid;grid-template-columns:minmax(90px,130px) minmax(0,1fr);gap:10px}.program-info dd{margin:0;overflow-wrap:anywhere;white-space:pre-wrap}.program-info dt{font-weight:600}.program-status:empty{display:none}.program-error{color:#ffb4bc}.program-actions button,.program-settings-card>button{min-height:36px;max-width:100%;white-space:normal;overflow-wrap:anywhere}@media(max-width:480px){.program-info{grid-template-columns:1fr}.program-info dd{margin-bottom:8px}}';document.head.appendChild(style);
    container.addEventListener('click',function(e){var b=e.target.closest('[data-program-action]');if(b)action(b.dataset.programAction,b);});
    id('ps-volume').addEventListener('input',function(){id('ps-volume-value').textContent=this.value+' %';});
    id('ps-restore-file').addEventListener('change',async function(){var f=this.files[0];this.value='';if(!f)return;try{if(f.size>4*1024*1024)throw new Error(t('invalidFile'));var data=JSON.parse(await f.text());if(!root.confirm(t('restoreConfirm')))return;if(root.FreakShowUiStateSync)await root.FreakShowUiStateSync.pauseForRestore();await restoreBarrier.begin();await request('/config-restore',data);root.location.reload();}catch(e){restoreBarrier.resume();if(root.FreakShowUiStateSync)root.FreakShowUiStateSync.resume();status('backup','failed',e.message,true);}});
    var active=document.querySelector('.settings-nav-item.active');var panel=active&&active.dataset.settingsPanel;container.querySelectorAll('.program-settings-card').forEach(function(el){el.hidden=el.dataset.settingsSection!==panel;});
    localize();load();
  }
  if(document.readyState==='loading')document.addEventListener('DOMContentLoaded',init,{once:true});else init();
})(typeof window==='undefined'?null:window);
