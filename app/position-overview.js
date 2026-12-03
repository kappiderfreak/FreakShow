(function (root, factory) {
  'use strict';
  if (typeof module === 'object' && module.exports) module.exports = factory();
  else root.FreakShowPositionOverview = factory();
})(typeof window !== 'undefined' ? window : this, function () {
  'use strict';
  function num(v, fallback) { v = Number(v); return Number.isFinite(v) ? v : fallback; }
  function tidy(v) { return Math.round(v * 1000000) / 1000000; }
  function scale(item) { return Math.max(25, Math.min(200, num(item.contentScale, 100))) / 100; }
  function readArea(kind, item, monitor) {
    var a, factor = kind === 'video' ? 1 : scale(item);
    if (kind === 'overlay') {
      a = item.area || {};
      if (a.preset === 'full') a = { x: 0, y: 0, width: monitor.width, height: monitor.height };
      return { x: num(a.x, 0), y: num(a.y, 0), width: num(a.width, monitor.width) * factor, height: num(a.height, monitor.height) * factor };
    }
    a = kind === 'video' ? (item.freePosition ? item.videoArea || {} : { x: 0, y: 0, width: 100, height: 100 }) : item;
    if (kind === 'note') a = Object.assign({}, item, { width: Math.max(5, Math.min(90, num(item.width,24))), height: Number(item.height)>0 ? Math.max(4,Math.min(95,Number(item.height))) : 12 });
    return { x: tidy(num(a.x, 0) * monitor.width / 100), y: tidy(num(a.y, 0) * monitor.height / 100), width: tidy(num(a.width, 100) * monitor.width / 100 * factor), height: tidy(num(a.height, 100) * monitor.height / 100 * factor) };
  }
  function patch(kind, item, area, monitor, forceFixed) {
    var factor = kind === 'video' ? 1 : scale(item);
    if (kind === 'overlay') return { area: { preset: 'custom', x: tidy(area.x), y: tidy(area.y), width: tidy(area.width / factor), height: tidy(area.height / factor) } };
    var value = { x: tidy(area.x / monitor.width * 100), y: tidy(area.y / monitor.height * 100), width: tidy(area.width / monitor.width * 100 / factor), height: tidy(area.height / monitor.height * 100 / factor) };
    if (kind === 'note' && !(Number(item.height)>0) && !forceFixed && Math.abs(area.height-readArea(kind,item,monitor).height)<.000001) value.height=0;
    return kind === 'video' ? { freePosition: true, videoArea: value } : value;
  }
  function same(a, b) { return ['x', 'y', 'width', 'height'].every(function (key) { return Math.abs(a[key] - b[key]) < 0.000001; }); }
  function resizeArea(entry, start, corner, dx, dy, monitor) {
    var next = Object.assign({}, start), minW = entry.minWidth || 1, minH = entry.minHeight || 1;
    var maxW = entry.maxWidth || monitor.width, maxH = entry.maxHeight || monitor.height;
    function clamp(v, min, max) { return Math.max(min, Math.min(max, v)); }
    if (corner.includes('e')) next.width = clamp(start.width + dx, Math.max(minW, -start.x), entry.allowOutside ? maxW : Math.min(maxW, monitor.width - start.x));
    if (corner.includes('s')) next.height = clamp(start.height + dy, Math.max(minH, -start.y), entry.allowOutside ? maxH : Math.min(maxH, monitor.height - start.y));
    if (corner.includes('w')) { var right = start.x + start.width; next.x = clamp(start.x + dx, Math.max(entry.allowOutside ? -maxW : 0, right - maxW), Math.min(entry.allowOutside ? monitor.width : right, right - minW)); next.width = right - next.x; }
    if (corner.includes('n')) { var bottom = start.y + start.height; next.y = clamp(start.y + dy, Math.max(entry.allowOutside ? -maxH : 0, bottom - maxH), Math.min(entry.allowOutside ? monitor.height : bottom, bottom - minH)); next.height = bottom - next.y; }
    return next;
  }
  function createSession(entries, monitor) {
    var base = new Map(), current = new Map(), fixed = new Set();
    entries.forEach(function (e) { base.set(e.key, Object.assign({}, e.area)); current.set(e.key, Object.assign({}, e.area)); });
    function find(key) { return entries.find(function (e) { return e.key === key; }); }
    function fit(entry, value) {
      var w = Math.max(entry.minWidth || 1, Math.min(entry.maxWidth || monitor.width, num(value.width, 1)));
      var h = Math.max(entry.minHeight || 1, Math.min(entry.maxHeight || monitor.height, num(value.height, 1)));
      var x = Math.max(entry.allowOutside ? -w : 0, Math.min(entry.allowOutside ? monitor.width : Math.max(0, monitor.width - w), num(value.x, 0)));
      var y = Math.max(entry.allowOutside ? -h : 0, Math.min(entry.allowOutside ? monitor.height : Math.max(0, monitor.height - h), num(value.y, 0)));
      return { x: tidy(x), y: tidy(y), width: tidy(w), height: tidy(h) };
    }
    return {
      entries: entries,
      area: function (key) { return current.has(key) ? Object.assign({}, current.get(key)) : null; },
      change: function (key, area, forceFixed) {
        var entry = find(key); if (!entry || entry.readOnly) return;
        var value = fit(entry, area);
        entries.forEach(function (e) { if (e.key === key || (entry.binding && entry.binding === e.binding)) {current.set(e.key, Object.assign({}, value));if(forceFixed&&e.kind==='note')fixed.add(e.key);} });
      },
      copyFrom: function(target,source,includeSize){var to=find(target),from=find(source);if(!to||!from||to.readOnly||target===source||(includeSize&&from.autoHeight))return false;var value=current.get(source),next=Object.assign({},current.get(target),{x:value.x,y:value.y});if(includeSize){next.width=value.width;next.height=value.height;}this.change(target,next,includeSize);return true;},
      changes: function () { return entries.filter(function (e) { return !e.readOnly && (fixed.has(e.key)||!same(base.get(e.key), current.get(e.key))); }).map(function (e) { return Object.assign({}, e, { area: Object.assign({}, current.get(e.key)), forceFixed:fixed.has(e.key) }); }); },
      accept: function (keys) { keys.forEach(function (key) { if (current.has(key)) base.set(key, Object.assign({}, current.get(key)));fixed.delete(key); }); },
      reset: function () { base.forEach(function (area, key) { current.set(key, Object.assign({}, area)); });fixed.clear(); }
    };
  }

  var words = {
    de: { note: 'Notizen', copy: 'Position übernehmen von …', copySize: 'Größe mit übernehmen', take: 'Übernehmen', auto: 'Automatische Höhe: Vorschauhöhe geschätzt; reines Verschieben erhält die automatische Höhe.', title: 'Übersicht', hint: 'Layout-Vorschau · Änderungen werden erst mit Speichern übernommen.', all: 'Alle Inhalte', overlay: 'Overlays', image: 'Bilder', video: 'Videos', search: 'Inhalte suchen', empty: 'Keine passenden Inhalte vorhanden.', select: 'Inhalt auswählen', x: 'X', y: 'Y', width: 'Breite', height: 'Höhe', off: 'Aus', on: 'An', group: 'Gemeinsame Gruppenposition', save: 'Änderungen speichern', reset: 'Entwurf verwerfen', dirty: 'Ungespeicherte Änderungen', saving: 'Wird gespeichert …', saved: 'Positionen gespeichert.', locked: 'Keine eindeutige Kennung. Im zugehörigen Bereich korrigieren.', failed: 'Nicht alle Änderungen wurden bestätigt. Die übrigen Änderungen bleiben im Entwurf. Verbindung prüfen oder erneut speichern.', keys: 'Pfeiltasten: 1 Pixel · Umschalt: 10 Pixel · Größe über Eckgriffe oder Pixelwerte.', selected: 'Ausgewählt', monitor: 'Monitor', stale: 'Der Stand hat sich geändert. Entwurf verwerfen und neu laden.' },
    en: { note: 'Notes', copy: 'Copy position from …', copySize: 'Include size', take: 'Apply', auto: 'Automatic height: preview height is estimated; moving alone keeps automatic height.', title: 'Overview', hint: 'Layout preview · Changes are applied only after saving.', all: 'All content', overlay: 'Overlays', image: 'Images', video: 'Videos', search: 'Search content', empty: 'No matching content.', select: 'Select content', x: 'X', y: 'Y', width: 'Width', height: 'Height', off: 'Off', on: 'On', group: 'Shared group position', save: 'Save changes', reset: 'Discard draft', dirty: 'Unsaved changes', saving: 'Saving …', saved: 'Positions saved.', locked: 'No unique identifier. Correct this in the original editor.', failed: 'Some changes were not confirmed and remain in the draft. Check the connection or save again.', keys: 'Arrow keys: 1 pixel · Shift: 10 pixels · Resize using corner handles or pixel values.', selected: 'Selected', monitor: 'Monitor', stale: 'The configuration changed. Discard the draft and reload.' },
    es: { note: 'Notas', copy: 'Copiar posición de …', copySize: 'Incluir tamaño', take: 'Aplicar', auto: 'Altura automática: la vista previa es aproximada; mover conserva la altura automática.', title: 'Vista general', hint: 'Vista previa del diseño · Los cambios se aplican solo al guardar.', all: 'Todo el contenido', overlay: 'Overlays', image: 'Imágenes', video: 'Vídeos', search: 'Buscar contenido', empty: 'No hay contenido que coincida.', select: 'Seleccionar contenido', x: 'X', y: 'Y', width: 'Ancho', height: 'Alto', off: 'Desactivado', on: 'Activado', group: 'Posición compartida del grupo', save: 'Guardar cambios', reset: 'Descartar borrador', dirty: 'Cambios sin guardar', saving: 'Guardando …', saved: 'Posiciones guardadas.', locked: 'El identificador no es único. Corrígelo en el editor original.', failed: 'Algunos cambios no se confirmaron y siguen en el borrador. Comprueba la conexión o vuelve a guardar.', keys: 'Flechas: 1 píxel · Mayús: 10 píxeles · Cambia el tamaño con las esquinas o los valores.', selected: 'Seleccionado', monitor: 'Monitor', stale: 'La configuración cambió. Descarta el borrador y vuelve a cargar.' }
  };
  function mount(host, options) {
    var snapshot, session, selected = '', busy = false, language = '', t, filter = '', search = '', nodes = new Map(), listButtons = new Map(), controls, monitor, lastStamp = '';
    function stamp(value) { return JSON.stringify([value.monitor, value.entries.map(function (e) { return [e.key, e.signature, e.name, e.enabled, e.preview]; })]); }
    function el(tag, cls, text) { var n = document.createElement(tag); if (cls) n.className = cls; if (text) n.textContent = text; return n; }
    function visible() { return session.entries.filter(function (entry) { return (!filter || entry.kind === filter) && (!search || entry.name.toLowerCase().includes(search)); }); }
    function build() {
      host.replaceChildren(); nodes.clear(); listButtons.clear();
      var header = el('div', 'fs-overview-heading video-manager-nav-head'), title = el('h2', '', t.title), hint = el('p', 'fs-overview-intro', t.hint); header.append(title);
      var body = el('div', 'fs-overview-layout video-manager'), nav = el('aside', 'fs-overview-nav video-manager-nav'); nav.setAttribute('aria-label', t.select);
      var type = el('select'); type.setAttribute('aria-label', t.all); type.dataset.overviewFilter = 'type';
      ['', 'overlay', 'image', 'video','note'].forEach(function (key) { var option = el('option', '', key ? t[key] : t.all); option.value = key; type.appendChild(option); }); type.value = filter;
      type.onchange = function () { filter = type.value; renderItems(); };
      var input = el('input'); input.type = 'search'; input.placeholder = t.search; input.setAttribute('aria-label', t.search); input.value = search; input.oninput = function () { search = input.value.toLowerCase(); renderItems(); };
      var filters = el('div', 'fs-overview-filters'); filters.append(type, input);
      var list = el('div', 'fs-overview-list video-overlay-list'); nav.append(header, filters, list);
      var editor = el('div', 'fs-overview-editor video-manager-editor'), label = el('p', 'fs-overview-monitor-label', t.monitor + ' · ' + monitor.width + ' × ' + monitor.height + ' px');
      var stage = el('div', 'fs-overview-stage'); stage.style.aspectRatio = monitor.width + ' / ' + monitor.height; stage.style.setProperty('--fs-aspect', monitor.width / monitor.height); stage.setAttribute('aria-label', t.monitor);
      var stageFit = el('div', 'fs-overview-stage-fit'); stageFit.style.setProperty('--fs-aspect', monitor.width / monitor.height); stageFit.appendChild(stage);
      var selectedName = el('h3', 'fs-overview-selected', t.select), binding = el('p', 'fs-overview-binding'), fields = el('div', 'fs-overview-fields'), inputs = {};
      ['x', 'y', 'width', 'height'].forEach(function (key) { var field = el('label', '', t[key] + ' (px)'), value = el('input'); value.type = 'number'; value.step = '1'; value.dataset.overviewField = key; value.onchange = function () { if (!busy && selected) { var area = session.area(selected); area[key] = num(value.value, area[key]); session.change(selected, area); paint(); } }; field.appendChild(value); fields.appendChild(field); inputs[key] = value; });
      var keys = el('p', 'fs-overview-help', t.keys), actions = el('div', 'fs-overview-actions'), save = el('button', '', t.save), reset = el('button', '', t.reset), status = el('p', 'fs-overview-status'); status.setAttribute('role', 'status');
      save.type = reset.type = 'button'; save.dataset.overviewAction = 'save'; reset.dataset.overviewAction = 'reset';
      save.onclick = commit; reset.onclick = function () { if (!busy) { refresh(false); status.textContent = ''; } }; actions.append(reset, save);
      var transfer=el('div','fs-overview-copy'),sourceLabel=el('label','',t.copy),sourceSelect=el('select');sourceSelect.dataset.overviewSource='true';sourceSelect.appendChild(el('option','',t.select));sourceSelect.firstChild.value='';
      session.entries.forEach(function(e){if(!e.readOnly){var option=el('option','',t[e.kind]+' · '+e.name);option.value=e.key;sourceSelect.appendChild(option);}});sourceLabel.appendChild(sourceSelect);
      var sizeLabel=el('label'),sizeCheck=el('input');sizeCheck.type='checkbox';sizeCheck.checked=false;sizeLabel.append(sizeCheck,document.createTextNode(t.copySize));
      var take=el('button','',t.take);take.type='button';take.dataset.overviewAction='copy';sourceSelect.onchange=paint;take.onclick=function(){if(!busy&&session.copyFrom(selected,sourceSelect.value,sizeCheck.checked))paint();};transfer.append(sourceLabel,sizeLabel,take);
      editor.append(hint, label, stageFit, selectedName, binding, fields, transfer, keys, actions, status); body.append(nav, editor); host.append(body);
      controls = {source:sourceSelect,sizeCheck:sizeCheck,take:take,list: list, stage: stage, selectedName: selectedName, binding: binding, inputs: inputs, save: save, reset: reset, status: status, type: type, search: input };
      renderItems();
    }
    function renderItems() {
      nodes.clear(); listButtons.clear(); controls.list.replaceChildren(); controls.stage.replaceChildren();
      var entries = visible(); if (!entries.some(function (e) { return e.key === selected; })) selected = entries[0] ? entries[0].key : '';
      if (!entries.length) controls.list.appendChild(el('p', '', t.empty));
      entries.forEach(function (entry) {
        var button = el('button', 'fs-overview-item video-list-item'); button.type = 'button'; button.dataset.overviewKey = entry.key;
        var kind = el('span', 'video-list-type', t[entry.kind]), rowName = el('strong', 'video-list-name'), state = el('span', 'fs-overview-state' + (entry.enabled ? ' is-on' : ''), entry.enabled ? t.on : t.off);
        kind.title = t[entry.kind]; rowName.appendChild(el('span', 'kappi-index-text', entry.name));
        button.title = entry.name + ' · ' + t[entry.kind] + ' · ' + (entry.enabled ? t.on : t.off);
        button.append(kind, rowName, state);
        button.onclick = function () { if (!busy) { selected = entry.key; paint(); } }; controls.list.appendChild(button); listButtons.set(entry.key, button);
        var rect = el('div', 'fs-overview-rect kind-' + entry.kind + (entry.enabled ? '' : ' is-off')); rect.dataset.overviewKey = entry.key; rect.tabIndex = 0; rect.setAttribute('role', 'button');
        rect.setAttribute('aria-disabled', String(!!entry.readOnly));
        if (entry.preview) { var img = el('img'); img.src = entry.preview; img.alt = ''; img.draggable = false; img.loading = 'lazy'; rect.appendChild(img); }
        var name = el('span', 'fs-overview-rect-name', entry.name); rect.appendChild(name);
        ['nw', 'ne', 'sw', 'se'].forEach(function (corner) { var handle = el('span', 'fs-overview-handle fs-editor-handle ' + corner); handle.dataset.corner = corner; handle.setAttribute('aria-hidden', 'true'); rect.appendChild(handle); });
        rect.onclick = function () { if (!busy) { selected = entry.key; paint(); } };
        rect.onkeydown = function (event) {
          if (busy || entry.readOnly) return;
          if (event.key === 'Enter' || event.key === ' ') { event.preventDefault(); selected = entry.key; paint(); return; }
          var delta = { ArrowLeft: [-1, 0], ArrowRight: [1, 0], ArrowUp: [0, -1], ArrowDown: [0, 1] }[event.key]; if (!delta) return;
          event.preventDefault(); selected = entry.key; var area = session.area(selected), step = event.shiftKey ? 10 : 1; area.x += delta[0] * step; area.y += delta[1] * step; session.change(selected, area); paint();
        };
        rect.onpointerdown = function (event) {
          if (busy || entry.readOnly || event.button !== 0 || !event.isPrimary) return;
          event.preventDefault(); selected = entry.key; rect.focus(); rect.setPointerCapture(event.pointerId);
          var start = session.area(selected), px = event.clientX, py = event.clientY, bounds = controls.stage.getBoundingClientRect(), corner = event.target.dataset.corner || '';
          function move(e) {
            if (busy || e.pointerId !== event.pointerId) return;
            var dx = (e.clientX - px) / bounds.width * monitor.width, dy = (e.clientY - py) / bounds.height * monitor.height, next = Object.assign({}, start);
            if (!corner) { next.x += dx; next.y += dy; }
            else next = resizeArea(entry, start, corner, dx, dy, monitor);
            (corner ? Object.keys(next).filter(function (key) { return next[key] !== start[key]; }) : ['x', 'y']).forEach(function (key) { next[key] = Math.round(next[key]); }); session.change(entry.key, next); paint();
          }
          function stop(e) { if (e.pointerId !== event.pointerId) return; rect.removeEventListener('pointermove', move); rect.removeEventListener('pointerup', stop); rect.removeEventListener('pointercancel', stop); rect.removeEventListener('lostpointercapture', stop); }
          rect.addEventListener('pointermove', move); rect.addEventListener('pointerup', stop); rect.addEventListener('pointercancel', stop); rect.addEventListener('lostpointercapture', stop); paint();
        };
        controls.stage.appendChild(rect); nodes.set(entry.key, { rect: rect, name: name, entry: entry });
      }); paint();
    }
    function paint() {
      var changes = session.changes(), dirty = new Set(changes.map(function (e) { return e.key; }));
      nodes.forEach(function (n, key) {
        var area = session.area(key), active = selected === key;
        n.rect.style.left = area.x / monitor.width * 100 + '%'; n.rect.style.top = area.y / monitor.height * 100 + '%'; n.rect.style.width = area.width / monitor.width * 100 + '%'; n.rect.style.height = area.height / monitor.height * 100 + '%'; n.rect.style.zIndex = active ? '1000' : String(1 + session.entries.indexOf(n.entry));
        n.rect.classList.toggle('is-selected', active); n.rect.setAttribute('aria-pressed', String(active)); n.rect.setAttribute('aria-label', n.entry.name + ' · ' + t[n.entry.kind] + ' · X ' + Math.round(area.x) + ', Y ' + Math.round(area.y));
        listButtons.get(key).classList.toggle('is-selected', active); listButtons.get(key).classList.toggle('active', active); listButtons.get(key).classList.toggle('is-dirty', dirty.has(key)); listButtons.get(key).setAttribute('aria-pressed', String(active));
      });
      var entry = session.entries.find(function (e) { return e.key === selected; }), area = entry && session.area(selected);
      controls.selectedName.textContent = entry ? entry.name : t.select; controls.binding.textContent = entry && entry.readOnly ? t.locked : entry && entry.binding ? t.group + ' · ' + entry.group : entry && entry.autoHeight ? t.auto : '';
      Object.keys(controls.inputs).forEach(function (key) { var input = controls.inputs[key]; input.disabled = busy || !entry || entry.readOnly; input.value = area ? Math.round(area[key]) : ''; input.min = entry && entry.allowOutside && (key === 'x' || key === 'y') ? String(-(key === 'x' ? monitor.width : monitor.height)) : key === 'x' || key === 'y' ? '0' : String(Math.ceil(entry && entry[key === 'width' ? 'minWidth' : 'minHeight'] || 1)); });
      var source=session.entries.find(function(e){return e.key===controls.source.value;});controls.source.disabled=busy||!entry||entry.readOnly;controls.sizeCheck.disabled=busy||!!(source&&source.autoHeight);if(source&&source.autoHeight)controls.sizeCheck.checked=false;controls.take.disabled=busy||!entry||entry.readOnly||!source||source.key===selected;
      controls.save.disabled = busy || !changes.length; controls.reset.disabled = busy || !changes.length; controls.type.disabled = controls.search.disabled = busy;
      if (!busy && changes.length) controls.status.textContent = t.dirty + ': ' + changes.length;
    }
    async function commit() {
      if (busy || !session.changes().length) return; busy = true; paint(); controls.status.textContent = t.saving;
      var changes = session.changes(), result;
      try { result = await options.save(changes, snapshot); }
      catch (_) { result = { savedKeys: [] }; }
      var saved = result && Array.isArray(result.savedKeys) ? result.savedKeys : [];
      var failed = changes.filter(function (entry) { return !saved.includes(entry.key); });
      busy = false; refresh(false); failed.forEach(function (entry) { var retained = session.entries.find(function (e) { return e.key === entry.key; }); if (retained) { retained.signature = entry.signature; retained.binding = entry.binding; session.change(entry.key, entry.area,entry.forceFixed); } }); paint();
      controls.status.textContent = failed.length ? (result && result.conflict ? t.stale : t.failed) : t.saved;
    }
    function refresh(preserve) {
      if (busy) return;
      var drafts = preserve !== false && session ? session.changes() : [], next = options.get(); snapshot = next; monitor = next.monitor; lastStamp = stamp(next);
      var nextLanguage = options.language(); t = words[nextLanguage] || words.de; language = nextLanguage;
      drafts.forEach(function (entry) { var retained = next.entries.find(function (e) { return e.key === entry.key; }); if (retained) { retained.signature = entry.signature; retained.binding = entry.binding; } });
      session = createSession(next.entries, monitor); drafts.forEach(function (entry) { if (session.area(entry.key)) session.change(entry.key, entry.area,entry.forceFixed); }); build();
    }
    refresh(false);
    var timer = setInterval(function () {
      if (!host.isConnected) { clearInterval(timer); return; }
      if (busy || host.closest('[hidden]') || session.changes().length) return;
      if (stamp(options.get()) !== lastStamp || options.language() !== language) refresh(false);
    }, 1000);
    return { refresh: refresh, setLanguage: function () { if (options.language() !== language) refresh(true); }, dirty: function () { return session.changes().length; } };
  }
  return { readArea: readArea, patch: patch, resizeArea: resizeArea, createSession: createSession, mount: mount };
});
