(function (root, factory) {
  'use strict';
  var api = factory();
  if (typeof module === 'object' && module.exports) module.exports = api;
  else root.FreakShowGroupLayout = api;
})(typeof window !== 'undefined' ? window : this, function () {
  'use strict';

  function number(value, fallback) { var n = Number(value); return Number.isFinite(n) ? Math.round(n) : fallback; }
  function fitArea(area, monitor) {
    area = area || {}; monitor = monitor || {};
    var mw = Math.max(1, number(monitor.width, 1920)), mh = Math.max(1, number(monitor.height, 1080));
    var w = Math.max(1, Math.min(mw, number(area.width, mw))), h = Math.max(1, Math.min(mh, number(area.height, mh)));
    return { preset: 'custom', x: Math.max(0, Math.min(mw - w, number(area.x, 0))), y: Math.max(0, Math.min(mh - h, number(area.y, 0))), width: w, height: h };
  }

  function createController(options) {
    var records = [];
    function clean(area) { return Object.assign({}, (options.normalizeRule || options.normalize)(area), { preset: 'custom' }); }
    function record(group) { return records.find(function (r) { return r.group === group; }); }
    try {
      var source = JSON.parse(options.read() || 'null');
      if (source && source.version === 1 && Array.isArray(source.groups)) source.groups.forEach(function (r) {
        if (r && typeof r.group === 'string' && r.group.trim() && r.area && typeof r.area === 'object' && !record(r.group)) records.push({ group: r.group, area: clean(r.area) });
      });
    } catch (_) { /* A missing/corrupt optional group rule never prevents startup. */ }
    function get(group) { var r = record(group); return r ? clean(r.area) : null; }
    function set(group, area) {
      group = String(group || '').trim(); if (!group) return;
      var r = record(group); if (r) r.area = clean(area); else records.push({ group: group, area: clean(area) });
    }
    function remove(group) { records = records.filter(function (r) { return r.group !== group; }); }
    function apply() {
      options.items().forEach(function (item) {
        var area = get(options.groupOf(item.id));
        if (area) { item.area = area; item.contentScale = 100; }
      });
    }
    return {
      get: get, set: set, remove: remove, apply: apply,
      update: function (item, area) {
        var group = options.groupOf(item.id);
        if (get(group)) { set(group, area); apply(); } else item.area = options.normalize(area);
      },
      rename: function (from, to) { var area = get(from); if (area && !get(to)) set(to, area); if (from !== to) remove(from); },
      transaction: function (commit) {
        var before = JSON.stringify(records), persisted = options.read();
        var members = options.items().map(function (item) { return { item: item, area: item.area && Object.assign({}, item.area), scale: item.contentScale }; });
        function rollback(error) {
          records = JSON.parse(before);
          members.forEach(function (m) { m.item.area = m.area; if (m.scale === undefined) delete m.item.contentScale; else m.item.contentScale = m.scale; });
          try { options.write(persisted || ''); } catch (_) { /* Keep the original write failure. */ }
          throw error;
        }
        try { var result = commit(); return result && typeof result.then === 'function' ? result.catch(rollback) : result; }
        catch (error) { return rollback(error); }
      },
      save: function () { options.write(JSON.stringify({ version: 1, groups: records })); }
    };
  }

  var words = {
    de: { copyFrom: 'Position übernehmen von …', choose: 'Inhalt auswählen', copySize: 'Größe mit übernehmen', take: 'Übernehmen', autoHeight: 'automatische Höhe', title: 'Gemeinsame Position', help: 'Rahmen verschieben oder an den Ecken vergrößern. Alle Overlays dieser Gruppe übernehmen dieselbe Fläche – auch später hinzugefügte.', area: 'Gemeinsame Overlay-Fläche', x: 'X', y: 'Y', width: 'Breite', height: 'Höhe', full: 'Vollbild', center: 'Zentrieren', cancel: 'Abbrechen', save: 'Für Gruppe speichern', reset: 'Gemeinsame Position aufheben', keys: 'Pfeiltasten verschieben den Rahmen; Umschalt bewegt in 10er-Schritten. Größe über die Felder oder Eckgriffe ändern.', error: 'Speichern fehlgeschlagen. Bitte erneut versuchen.', members: 'Overlays', monitor: 'Monitor-Vorschau' },
    en: { copyFrom: 'Copy position from …', choose: 'Select content', copySize: 'Include size', take: 'Apply', autoHeight: 'automatic height', title: 'Shared position', help: 'Move the frame or resize its corners. Every overlay in this group uses the same area, including overlays added later.', area: 'Shared overlay area', x: 'X', y: 'Y', width: 'Width', height: 'Height', full: 'Full screen', center: 'Center', cancel: 'Cancel', save: 'Save for group', reset: 'Remove shared position', keys: 'Arrow keys move the frame; Shift moves in steps of 10. Resize using the fields or corner handles.', error: 'Could not save. Please try again.', members: 'overlays', monitor: 'Monitor preview' },
    es: { copyFrom: 'Copiar posición de …', choose: 'Seleccionar contenido', copySize: 'Incluir tamaño', take: 'Aplicar', autoHeight: 'altura automática', title: 'Posición compartida', help: 'Mueve el marco o cambia su tamaño desde las esquinas. Todos los overlays del grupo usan la misma área, incluidos los que añadas después.', area: 'Área compartida de overlays', x: 'X', y: 'Y', width: 'Ancho', height: 'Alto', full: 'Pantalla completa', center: 'Centrar', cancel: 'Cancelar', save: 'Guardar para el grupo', reset: 'Quitar posición compartida', keys: 'Las flechas mueven el marco; Mayús lo mueve en pasos de 10. Cambia el tamaño con los campos o las esquinas.', error: 'No se pudo guardar. Inténtalo de nuevo.', members: 'overlays', monitor: 'Vista previa del monitor' }
  };

  function openEditor(options) {
    var t = Object.assign({}, words[options.language] || words.de, options.labels || {}), monitor = options.monitor, busy = false;
    function fit(area, screen) { return options.fit ? options.fit(Object.assign({x:0,y:0,width:screen.width,height:screen.height},area)) : fitArea(area,screen); }
    var area = fit(options.area, monitor), previousFocus = document.activeElement;
    var dialog = document.createElement('dialog'); dialog.className = 'fs-group-layout';
    dialog.setAttribute('aria-labelledby', 'fs-group-layout-title');
    dialog.setAttribute('aria-describedby', 'fs-group-layout-help');
    var title = document.createElement('h2'); title.id = 'fs-group-layout-title'; title.textContent = t.title + ' · ' + options.group;
    var help = document.createElement('p'); help.id = 'fs-group-layout-help'; help.textContent = t.help;
    var screenLabel = document.createElement('p'); screenLabel.className = 'fs-group-layout-screen-label'; screenLabel.textContent = t.monitor + ' · ' + monitor.width + ' × ' + monitor.height + ' px · ' + options.count + ' ' + t.members;
    var stage = document.createElement('div'); stage.className = 'fs-group-layout-stage'; stage.style.aspectRatio = monitor.width + ' / ' + monitor.height;
    var rect = document.createElement('div'); rect.className = 'fs-group-layout-rect'; rect.tabIndex = 0;
    rect.setAttribute('role', 'group');
    rect.setAttribute('aria-label', t.area); rect.setAttribute('aria-describedby', 'fs-group-layout-keys');
    var label = document.createElement('span'); label.textContent = options.count + ' ' + t.members; rect.appendChild(label);
    ['nw', 'ne', 'sw', 'se'].forEach(function (corner) { var handle = document.createElement('span'); handle.className = 'fs-group-layout-handle fs-editor-handle ' + corner; handle.dataset.corner = corner; handle.setAttribute('aria-hidden', 'true'); rect.appendChild(handle); });
    stage.appendChild(rect);
    dialog.addEventListener('cancel',function(e){if(busy)e.preventDefault();});
    var keys = document.createElement('p'); keys.id = 'fs-group-layout-keys'; keys.textContent = t.keys;
    var fields = document.createElement('div'); fields.className = 'fs-group-layout-fields'; var inputs = {};
    ['x', 'y', 'width', 'height'].forEach(function (key) {
      var field = document.createElement('label'); field.textContent = t[key] + ' (px)';
      var input = document.createElement('input'); input.type = 'number'; input.step = '1'; input.min = key === 'x' || key === 'y' ? '0' : '1'; input.max = String(key === 'x' || key === 'width' ? monitor.width : monitor.height); input.dataset.areaField = key;
      input.addEventListener('change', function () { var next = Object.assign({}, area); next[key] = number(input.value, area[key]); area = fit(next, monitor); paint(); });
      field.appendChild(input); fields.appendChild(field); inputs[key] = input;
    });
    var error = document.createElement('p'); error.className = 'fs-group-layout-error'; error.setAttribute('role', 'alert'); error.hidden = true;
    var copySize = null, copiedSize = false;
    if (options.sources && options.sources.length) {
      var transfer = document.createElement('div'); transfer.className='fs-group-layout-copy';
      var sourceLabel=document.createElement('label');sourceLabel.textContent=t.copyFrom;
      var sourceSelect=document.createElement('select');sourceSelect.dataset.layoutSource='true';
      var none=document.createElement('option');none.value='';none.textContent=t.choose;sourceSelect.appendChild(none);
      options.sources.forEach(function(s){var o=document.createElement('option');o.value=s.key;o.textContent=s.label+(s.autoHeight?' · '+t.autoHeight:'');sourceSelect.appendChild(o);});sourceLabel.appendChild(sourceSelect);
      var sizeLabel=document.createElement('label');copySize=document.createElement('input');copySize.type='checkbox';copySize.checked=options.copySize===true;sizeLabel.append(copySize,document.createTextNode(t.copySize));
      var take=document.createElement('button');take.type='button';take.textContent=t.take;take.disabled=true;take.dataset.layoutCopy='true';
      sourceSelect.onchange=function(){var source=options.sources.find(function(s){return s.key===sourceSelect.value;});take.disabled=!source;copySize.disabled=!!(source&&source.autoHeight);if(copySize.disabled)copySize.checked=false;};
      take.onclick=function(){var source=options.sources.find(function(s){return s.key===sourceSelect.value;});if(!source||busy)return;copiedSize=copySize.checked;var next=Object.assign({},area,{x:source.area.x,y:source.area.y});if(copySize.checked){next.width=source.area.width;next.height=source.area.height;}area=fit(next,monitor);paint();};
      transfer.append(sourceLabel,sizeLabel,take);fields.appendChild(transfer);
    }
    var actions = document.createElement('div'); actions.className = 'fs-group-layout-actions';
    function button(text, fn, name) { var b = document.createElement('button'); b.type = 'button'; b.textContent = text; b.dataset.layoutAction = name; b.addEventListener('click', fn); actions.appendChild(b); return b; }
    button(t.full, function () { area = fit({}, monitor); paint(); }, 'full');
    button(t.center, function () { area.x = Math.round((monitor.width - area.width) / 2); area.y = Math.round((monitor.height - area.height) / 2); paint(); }, 'center');
    if (options.hasRule) button(t.reset, function () { commit(true); }, 'reset');
    button(t.cancel, function () { dialog.close(); }, 'cancel');
    button(t.save, function () { commit(false); }, 'save');
    async function commit(reset) {
      if (busy) return; busy = true;
      var controls = Array.from(dialog.querySelectorAll('button,input,select')).map(function(n){var old=n.disabled;n.disabled=true;return {node:n,disabled:old};});
      try { await options.onSave(reset ? null : Object.assign({}, area), {includeSize:copiedSize}); }
      catch (_) { error.hidden = false; error.textContent = t.error; busy=false; controls.forEach(function(r){r.node.disabled=r.disabled;}); return; }
      dialog.close();
      if (options.afterSave) options.afterSave();
    }
    function paint() {
      rect.style.left = area.x / monitor.width * 100 + '%'; rect.style.top = area.y / monitor.height * 100 + '%';
      rect.style.width = area.width / monitor.width * 100 + '%'; rect.style.height = area.height / monitor.height * 100 + '%';
      Object.keys(inputs).forEach(function (key) { inputs[key].value = String(Number(area[key].toFixed(3))); });
      label.style.visibility = rect.clientWidth >= 100 && rect.clientHeight >= 72 ? 'visible' : 'hidden';
    }
    rect.addEventListener('keydown', function (event) {
      if (busy) return;
      var delta = { ArrowLeft: [-1, 0], ArrowRight: [1, 0], ArrowUp: [0, -1], ArrowDown: [0, 1] }[event.key];
      if (!delta) return; event.preventDefault(); var step = event.shiftKey ? 10 : 1;
      area = fit(Object.assign({}, area, { x: area.x + delta[0] * step, y: area.y + delta[1] * step }), monitor); paint();
    });
    rect.addEventListener('pointerdown', function (event) {
      if (busy || event.button !== 0 || !event.isPrimary) return;
      event.preventDefault(); rect.focus(); rect.setPointerCapture(event.pointerId);
      var start = Object.assign({}, area), px = event.clientX, py = event.clientY, bounds = stage.getBoundingClientRect(), corner = event.target.dataset.corner || '';
      function move(e) {
        if (e.pointerId !== event.pointerId) return;
        var dx = (e.clientX - px) / bounds.width * monitor.width, dy = (e.clientY - py) / bounds.height * monitor.height, next = Object.assign({}, start);
        if (!corner) { next.x += dx; next.y += dy; }
        else {
          if (corner.indexOf('e') >= 0) next.width = Math.max(1, Math.min(monitor.width - start.x, start.width + dx));
          if (corner.indexOf('s') >= 0) next.height = Math.max(1, Math.min(monitor.height - start.y, start.height + dy));
          if (corner.indexOf('w') >= 0) { next.x = Math.max(0, Math.min(start.x + start.width - 1, start.x + dx)); next.width = start.x + start.width - next.x; }
          if (corner.indexOf('n') >= 0) { next.y = Math.max(0, Math.min(start.y + start.height - 1, start.y + dy)); next.height = start.y + start.height - next.y; }
        }
        area = fit(next, monitor); paint();
      }
      function stop(e) {
        if (e.pointerId !== event.pointerId) return;
        rect.removeEventListener('pointermove', move); rect.removeEventListener('pointerup', stop); rect.removeEventListener('pointercancel', stop); rect.removeEventListener('lostpointercapture', stop);
      }
      rect.addEventListener('pointermove', move); rect.addEventListener('pointerup', stop); rect.addEventListener('pointercancel', stop); rect.addEventListener('lostpointercapture', stop);
    });
    dialog.append(title, help, screenLabel, stage, keys, fields, error, actions);
    dialog.addEventListener('close', function () { dialog.remove(); if (options.restoreFocus) options.restoreFocus(); else if (previousFocus && previousFocus.isConnected) previousFocus.focus(); });
    document.body.appendChild(dialog); dialog.showModal(); paint(); inputs.x.focus();
    return dialog;
  }
  return { createController: createController, fitArea: fitArea, openEditor: openEditor };
});
