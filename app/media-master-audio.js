(function () {
  'use strict';
  if (window.FreakShowMasterAudio) return;

  var settings = { volume: 100, muted: false };
  var revision = 0;
  var bases = new WeakMap();
  // Weak references also cover detached new Audio() sounds without retaining
  // every finished clip for the lifetime of the renderer.
  var elements = new Set();
  var prototype = window.HTMLMediaElement && window.HTMLMediaElement.prototype;
  var volume = prototype && Object.getOwnPropertyDescriptor(prototype, 'volume');
  var muted = prototype && Object.getOwnPropertyDescriptor(prototype, 'muted');
  var canControlMedia = volume && volume.get && volume.set && volume.configurable &&
    muted && muted.get && muted.set && muted.configurable;
  var inFlight = null;
  var pollTimer = null;

  function getSettings() { return { volume: settings.volume, muted: settings.muted }; }

  function apply(element, base) {
    var effectiveVolume = base.volume * settings.volume / 100;
    var effectiveMuted = base.muted || settings.muted;
    if (volume.get.call(element) !== effectiveVolume) volume.set.call(element, effectiveVolume);
    if (muted.get.call(element) !== effectiveMuted) muted.set.call(element, effectiveMuted);
  }

  function remember(element) {
    var base = bases.get(element);
    if (!base) {
      base = { volume: volume.get.call(element), muted: muted.get.call(element) };
      bases.set(element, base);
      if (typeof WeakRef === 'function') elements.add(new WeakRef(element));
      else elements.add(element);
    }
    return base;
  }

  function control(element) {
    if (canControlMedia && element instanceof window.HTMLMediaElement) apply(element, remember(element));
  }

  function scan(node) {
    control(node);
    if (node && node.querySelectorAll) Array.prototype.forEach.call(node.querySelectorAll('audio,video'), control);
  }

  function applySettings(next) {
    if (!next || typeof next !== 'object') return;
    revision++;
    if (typeof next.volume === 'number' && isFinite(next.volume)) settings.volume = Math.max(0, Math.min(100, next.volume));
    if (typeof next.muted === 'boolean') settings.muted = next.muted;
    if (canControlMedia) {
      scan(document);
      elements.forEach(function (reference) {
        var element = typeof reference.deref === 'function' ? reference.deref() : reference;
        if (!element) elements.delete(reference);
        else apply(element, bases.get(element));
      });
    }
    window.dispatchEvent(new CustomEvent('freakshow-master-audio-change', { detail: getSettings() }));
  }

  function schedulePoll() {
    if (pollTimer !== null) window.clearTimeout(pollTimer);
    pollTimer = window.setTimeout(function () { pollTimer = null; refresh(); }, 2000);
  }

  function refresh() {
    if (inFlight) return inFlight;
    if (pollTimer !== null) { window.clearTimeout(pollTimer); pollTimer = null; }
    var startedRevision = revision;
    var controller = new AbortController();
    var deadline;
    var timeout = new Promise(function (resolve, reject) {
      deadline = window.setTimeout(function () { controller.abort(); reject(new Error('Audio settings deadline')); }, 2000);
    });
    // Include response parsing in the deadline: an answered request can still
    // stall while its response body is arriving.
    var request = Promise.resolve().then(function () {
      var origin = String(window.BRIDGE_ORIGIN || window.location.origin || '').replace(/\/+$/, '');
      return window.fetch(origin + '/program-settings', { cache: 'no-store', signal: controller.signal });
    }).then(function (response) { return response.ok ? response.json() : null; });
    inFlight = Promise.race([request, timeout]).then(function (config) {
      if (startedRevision === revision && config && config.audio) applySettings(config.audio);
    }).catch(function () {
      // Offline startup keeps 100%/unmuted; a later outage keeps the last
      // successfully applied settings instead of unexpectedly unmuting sound.
    }).finally(function () {
      window.clearTimeout(deadline);
      inFlight = null;
      schedulePoll();
    });
    return inFlight;
  }

  window.FreakShowMasterAudio = { applySettings: applySettings, refresh: refresh, getSettings: getSettings };

  if (canControlMedia) {
    Object.defineProperty(prototype, 'volume', {
      configurable: volume.configurable, enumerable: volume.enumerable,
      get: function () { return remember(this).volume; },
      set: function (value) {
        var number = Number(value);
        // Let the existing setter produce its native validation error.
        if (!isFinite(number) || number < 0 || number > 1) { volume.set.call(this, number); return; }
        var base = remember(this);
        base.volume = number;
        apply(this, base);
      }
    });
    Object.defineProperty(prototype, 'muted', {
      configurable: muted.configurable, enumerable: muted.enumerable,
      get: function () { return remember(this).muted; },
      set: function (value) { var base = remember(this); base.muted = !!value; apply(this, base); }
    });
    // Preserve wrappers installed by other modules, including sink routing and
    // the satellite guard. No media is paused or restarted by master settings.
    var previousPlay = prototype.play;
    prototype.play = function () { control(this); return previousPlay.apply(this, arguments); };
    document.addEventListener('play', function (event) { control(event.target); }, true);
    document.addEventListener('loadedmetadata', function (event) { control(event.target); }, true);
    if (window.MutationObserver && document.documentElement) {
      new MutationObserver(function (records) {
        records.forEach(function (record) { Array.prototype.forEach.call(record.addedNodes, scan); });
      }).observe(document.documentElement, { childList: true, subtree: true });
    }
    scan(document);
  }
  refresh();
})();
