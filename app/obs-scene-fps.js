(function (root) {
  'use strict';
  var UUID = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
  function createMeter(now) {
    now = now || function () { return performance.now(); };
    var times = [], started = now();
    function reset() { times = []; started = now(); }
    function frame() {
      var time = now();
      if (times.length && (time < times[times.length - 1] || time - times[times.length - 1] >= 2000)) reset();
      times.push(time);
      while (times.length > 1 && times[1] <= time - 3000) times.shift();
    }
    function sample() {
      var time = now(), latest = times.length ? times[times.length - 1] : started;
      if (time - latest >= 2000) return { fps: 0, state: 'stalled' };
      if (times.length < 2 || time <= times[0]) return { fps: null, state: 'waiting' };
      return { fps: Math.round((times.length - 1) * 10000 / (time - times[0])) / 10, state: 'live' };
    }
    return { frame: frame, sample: sample, reset: reset };
  }
  function sceneFromUrl(address, origin) {
    try {
      var url = new URL(address, origin), scene = url.searchParams.get('scene');
      return url.origin === origin && url.pathname === '/app/obs-scene.html' && UUID.test(scene || '') ? scene.toLowerCase() : null;
    } catch (e) { return null; }
  }
  function acceptMessage(event, record, origin) {
    var data = event.data;
    if (event.origin !== origin || event.source !== record.source || !data || data.type !== 'freakshow-obs-fps' || data.scene !== record.scene) return false;
    if (data.state === 'waiting') return data.fps === null;
    if (data.state === 'paused' || data.state === 'stalled') return data.fps === 0;
    return data.state === 'live' && typeof data.fps === 'number' && Number.isFinite(data.fps) && data.fps >= 0 && data.fps <= 240;
  }
  var words = {
    de: { transfer: 'Übertragung', waiting: 'FPS werden gemessen …', paused: 'Vorschau pausiert', stalled: 'Keine Bilder', hint: 'Erfolgreich empfangene Szenenbilder pro Sekunde. Die OBS-Ausgabe kann eine andere Bildrate haben.' },
    en: { transfer: 'Transfer', waiting: 'Measuring FPS …', paused: 'Preview paused', stalled: 'No frames', hint: 'Successfully received scene frames per second. OBS output can use a different frame rate.' },
    es: { transfer: 'Transmisión', waiting: 'Midiendo FPS …', paused: 'Vista previa pausada', stalled: 'Sin imágenes', hint: 'Imágenes de escena recibidas correctamente por segundo. La salida de OBS puede tener otra frecuencia.' }
  };
  function label(language, value) {
    var lang = words[language] ? language : 'de', text = words[lang];
    if (value.fps === null) return text.transfer + ': — FPS · ' + text.waiting;
    var rate = new Intl.NumberFormat(lang, { minimumFractionDigits: 1, maximumFractionDigits: 1 }).format(value.fps);
    return text.transfer + ': ' + rate + ' FPS' + (value.state === 'live' ? '' : ' · ' + (text[value.state] || ''));
  }
  var api = { createMeter: createMeter, sceneFromUrl: sceneFromUrl, acceptMessage: acceptMessage, label: label };
  if (typeof module !== 'undefined' && module.exports) module.exports = api;
  if (!root || !root.document) return;
  if (root.FreakShowObsFps) return;
  root.FreakShowObsFps = api;
  // The actual scene viewer is transparent output. Counters belong only in the control page.
  if (/\/obs-scene\.html$/i.test(root.location.pathname)) return;
  var document = root.document, records = new Map(), timer = null;
  function language() { return words[document.documentElement.lang] ? document.documentElement.lang : 'de'; }
  function render(record) {
    var value = record.value;
    if (record.received !== null && performance.now() - record.received > 2500 && value.state !== 'paused') value = { fps: 0, state: 'stalled' };
    if (record.received === null && performance.now() - record.created > 2500) value = { fps: 0, state: 'stalled' };
    var caption = label(language(), value);
    if (record.badge.textContent !== caption) record.badge.textContent = caption;
    record.badge.setAttribute('aria-label', caption + '. ' + words[language()].hint);
    record.badge.title = words[language()].hint + (value.fps === null ? ' ' + words[language()].waiting : '');
    record.badge.dataset.state = value.state;
  }
  function prune() {
    var reattach = [];
    records.forEach(function (record, frame) {
      if (!frame.isConnected || sceneFromUrl(frame.src, root.location.origin) !== record.scene || record.source !== frame.contentWindow || record.badge.parentNode !== frame.parentElement) {
        record.badge.remove(); records.delete(frame);
        if (frame.isConnected) reattach.push(frame);
      } else render(record);
    });
    reattach.forEach(add);
    if (!records.size && timer !== null) { root.clearInterval(timer); timer = null; }
  }
  function add(frame) {
    if (!frame || frame.tagName !== 'IFRAME') return;
    var scene = sceneFromUrl(frame.src, root.location.origin);
    if (!scene || records.has(frame)) return;
    var parent = frame.parentElement;
    if (!parent) return;
    var badge = document.createElement('output');
    badge.className = 'freakshow-obs-fps'; badge.setAttribute('aria-live', 'off');
    badge.style.cssText = 'position:absolute;right:6px;bottom:6px;z-index:100001;padding:4px 7px;border:1px solid var(--kappi-accent-border,#5f90f2);border-radius:5px;background:var(--t-panel,#161c26);color:var(--t-text,#d8e2f2);font:12px var(--ui-font,Consolas,"Cascadia Mono",monospace);pointer-events:auto;max-width:calc(100% - 14px);overflow:hidden;text-overflow:ellipsis;white-space:nowrap;';
    if (root.getComputedStyle(parent).position === 'static') parent.style.position = 'relative';
    parent.appendChild(badge);
    var record = { source: frame.contentWindow, scene: scene, badge: badge, value: { fps: null, state: 'waiting' }, received: null, created: performance.now() };
    records.set(frame, record); render(record);
    if (timer === null) timer = root.setInterval(prune, 500);
  }
  function scan(node) {
    add(node);
    if (node && node.querySelectorAll) node.querySelectorAll('iframe').forEach(add);
  }
  root.addEventListener('message', function (event) {
    prune();
    records.forEach(function (record) {
      if (acceptMessage(event, record, root.location.origin)) {
        record.value = { fps: event.data.fps, state: event.data.state };
        record.received = performance.now(); render(record);
      }
    });
  });
  function init() {
    scan(document);
    new MutationObserver(function (changes) {
      prune();
      changes.forEach(function (change) {
        if (change.type === 'attributes') add(change.target);
        else change.addedNodes.forEach(scan);
      });
    }).observe(document.body, { childList: true, subtree: true, attributes: true, attributeFilter: ['src'] });
    new MutationObserver(prune).observe(document.documentElement, { attributes: true, attributeFilter: ['lang'] });
  }
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', init, { once: true }); else init();
})(typeof window === 'undefined' ? null : window);
