(function (root, factory) {
  'use strict';
  if (typeof module === 'object' && module.exports) module.exports = factory(require('./position-overview.js'));
  else root.FreakShowPositionOverviewAdapter = factory(root.FreakShowPositionOverview);
})(typeof window !== 'undefined' ? window : this, function (geometry) {
  'use strict';
  var fields = { overlay: ['area', 'contentScale'], image: ['x', 'y', 'width', 'height','contentScale'], video: ['freePosition', 'videoArea'], note:['x','y','width','height','contentScale'] };
  function sourceFor(state,kind){return (kind==='overlay'?state.links:kind==='image'?state.images:kind==='video'?state.videos:state.notes)||[];}
  function createAdapter(options) {
    function get() {
      var state = options.getState(), monitor = state.monitor, entries = [];
      ['overlay', 'image', 'video','note'].forEach(function (kind) {
        var source = sourceFor(state,kind);
        source.forEach(function (item, index) {
          if (kind === 'overlay' && !item.persistent) return;
          var group = kind === 'overlay' ? options.groupOf(item.id) : options.groupOfKind ? options.groupOfKind(kind,item) : '';
          var controller=kind==='overlay'?options.groups():options.mediaGroups&&options.mediaGroups(kind),rule=group&&controller&&controller.get(group);
          var effective = rule ? Object.assign({}, item, { contentScale: 100 }) : item;
          if(rule)Object.assign(effective,geometry.patch(kind,effective,rule,monitor,true));
          var binding = rule ? kind+'-group:' + group : '', area = geometry.readArea(kind, effective, monitor), factor = kind === 'video' ? 1 : Math.max(25, Math.min(200, Number(effective.contentScale) || 100)) / 100;
          var entry = { key: kind + ':' + item.id, kind: kind, id: item.id, name: item.name || item.id, enabled: kind==='note'?item.enabled===true:item.enabled !== false, area: area, binding: binding, group: group, autoHeight:kind==='note'&&!(Number(effective.height)>0), allowOutside: kind === 'video' && item.freePositionOutside === true };
          if (!item.id || source.filter(function (candidate) { return candidate.id === item.id; }).length !== 1) { entry.key += ':ambiguous:' + index; entry.readOnly = true; }
          entry.minWidth = kind === 'video' ? monitor.width * .08 : kind === 'note'?monitor.width*.05*factor:kind === 'image' ? monitor.width * .01 * factor : factor;
          entry.minHeight = kind === 'video' ? monitor.height * .08 : kind === 'note'?monitor.height*.04*factor:kind === 'image' ? monitor.height * .01 * factor : factor;
          entry.maxWidth = monitor.width * factor*(kind==='note'?.9:1); entry.maxHeight = monitor.height * factor*(kind==='note'?.95:1);
          if (kind === 'image') entry.preview = options.mediaUrl ? options.mediaUrl(item.path || '') : (item.path || '');
          entry.signature = JSON.stringify([kind, item.id, item.url || item.path || item.videoPath || '', binding, area, item.contentScale, item.freePosition, item.freePositionOutside, item.targetMonitor, entry.autoHeight, monitor]);
          entries.push(entry);
        });
      });
      return { monitor: Object.assign({}, monitor), entries: entries };
    }
    async function save(changes) {
      var saved = [], conflict = false;
      options.lock(true);
      try {
        for (var kind of ['overlay', 'image', 'video','note']) {
          var batch = changes.filter(function (entry) { return entry.kind === kind; }); if (!batch.length) continue;
          var latest = get(), valid = batch.every(function (entry) { var now = latest.entries.find(function (e) { return e.key === entry.key; }); return now && !now.readOnly && now.signature === entry.signature; });
          if (!valid) { conflict = true; continue; }
          var state = options.getState(), source = sourceFor(state,kind),controller=kind==='overlay'?options.groups():options.mediaGroups&&options.mediaGroups(kind);
          var before = source.map(function (item) { var values = {}; fields[kind].forEach(function (key) { values[key] = item[key] && typeof item[key] === 'object' ? Object.assign({}, item[key]) : item[key]; }); return { item: item, values: values }; });
          var restoreStorage = options.beforeSave ? options.beforeSave(kind) : null;
          async function commit() {
            batch.forEach(function (entry) {
              var item = source.find(function (candidate) { return candidate.id === entry.id; }), value = geometry.patch(kind, item, entry.area, state.monitor,entry.forceFixed);
              if (kind === 'overlay') options.setOverlayArea(item, value.area);
              else if(controller&&controller.get(options.groupOfKind(kind,item)))controller.update(item,entry.area);
              else { if (kind === 'video') value.videoArea = options.normalizeVideo(value.videoArea, item.freePositionOutside); Object.assign(item, value); }
            });
            await new Promise(function (resolve, reject) {
              var timer = setTimeout(function () { reject(new Error('Position save not confirmed')); }, options.timeoutMs || 8000);
              function finish(ok) { clearTimeout(timer); if (ok) resolve(); else reject(new Error('Position save not confirmed')); }
              try { options.save[kind](finish); } catch (error) { clearTimeout(timer); reject(error); }
            });
          }
          try {
            if (controller) await controller.transaction(commit); else await commit();
            saved.push.apply(saved, batch.map(function (entry) { return entry.key; }));
          } catch (_) {
            before.forEach(function (record) { fields[kind].forEach(function (key) { if (record.values[key] === undefined) delete record.item[key]; else record.item[key] = record.values[key]; }); });
            if (restoreStorage) { try { restoreStorage(); } catch (_) {} }
          }
          options.render(kind);
        }
      } finally { options.lock(false); }
      return { savedKeys: saved, conflict: conflict };
    }
    return { get: get, save: save };
  }
  return { createAdapter: createAdapter };
});
