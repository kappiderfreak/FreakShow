// Emoji-Regen pro Zuschauer: Schreibt ein konfigurierter, aktiver User im Chat,
// faellt kurz ein Regen aus seinem Profilbild. Konfiguration kommt von der Bridge
// (/emote-rain-users), Test ueber /emote-rain-test. Twitch/YouTube/Kick-Chat.
(function () {
  'use strict';
  if (window.__KAPPI_EMOTE_RAIN_USER_ACTIVE__) return;
  window.__KAPPI_EMOTE_RAIN_USER_ACTIVE__ = true;

  var USERS_URL = location.origin + '/emote-rain-users';
  var TEST_URL = location.origin + '/emote-rain-test';
  var POLL_MS = 3000;
  var TEST_POLL_MS = 1000;
  var COOLDOWN_MS = 4000; // pro User: nicht bei jeder Nachricht neu regnen

  var users = {};          // login(lowercase) -> config
  var lastTestToken = -1;
  var pendingGreetings = Object.create(null);
  var avatarFailures = Object.create(null); // Short failure backoff; never a persisted greeting.
  var cooldown = {};       // login -> Zeitpunkt der letzten Begrüßung (ms)
  var greetMs = 0;         // Begrüßungs-Pause in ms; 0 = jede Nachricht (nur 4s-Spamschutz)
  var GREETLOG_KEY = 'kappi.er.greetlog';
  var didGreetReset = false; // „Bei Stream-Start neu begrüßen": nur EINMAL pro Overlay-Session

  function loadGreetLog() {
    try {
      var raw = window.localStorage.getItem(GREETLOG_KEY);
      var obj = raw ? JSON.parse(raw) : null;
      if (obj && typeof obj === 'object') {
        for (var k in obj) { var t = Number(obj[k]); if (isFinite(t)) cooldown[k] = t; }
      }
    } catch (e) {}
  }
  function saveGreetLog() {
    try {
      var now = Date.now();
      var keep = Math.max(greetMs, 60000); // abgelaufene Einträge verwerfen -> Datei klein halten
      var out = {};
      for (var k in cooldown) { if ((now - cooldown[k]) < keep) out[k] = cooldown[k]; }
      window.localStorage.setItem(GREETLOG_KEY, JSON.stringify(out));
    } catch (e) {}
  }

  function platformName(value) {
    value = String(value || '').toLowerCase();
    return (value === 'youtube' || value === 'kick') ? value : 'twitch';
  }
  function avatarUrl(cfg) {
    cfg = cfg || {};
    var direct = asStr(cfg.avatarUrl) || asStr(cfg.userProfileUrl);
    if (direct) return direct;
    return 'https://unavatar.io/' + platformName(cfg.platform) + '/' + encodeURIComponent(String(cfg.name || '').toLowerCase());
  }
  function clampNum(v, d, min, max) { v = Number(v); if (!isFinite(v)) v = d; return Math.max(min, Math.min(max, v)); }
  function contentScaleOf(cfg) { return clampNum(cfg && cfg.contentScale, 100, 25, 200) / 100; }
  function scaledConfig(cfg) {
    var copy = {};
    for (var key in cfg) { if (Object.prototype.hasOwnProperty.call(cfg, key)) copy[key] = cfg[key]; }
    copy.contentScale = clampNum(cfg && cfg.contentScale, 100, 25, 200);
    copy.size = clampNum(cfg && cfg.size, 64, 16, 240) * (copy.contentScale / 100);
    return copy;
  }
  // Nur echte Strings/Zahlen zurueckgeben -> nie "[object Object]".
  function asStr(v) { return (typeof v === 'string') ? v : (typeof v === 'number' ? String(v) : ''); }

  function ensureStyle() {
    if (document.getElementById('kappi-er-style')) return;
    var s = document.createElement('style');
    s.id = 'kappi-er-style';
    s.textContent =
      '@keyframes kappiErFall{0%{transform:translateY(var(--sy,-40vh)) rotate(0deg)}' +
      '100%{transform:translateY(130vh) rotate(var(--r,0deg))}}' +
      '.kappi-er-p{position:fixed;top:0;left:0;z-index:2000;pointer-events:none;isolation:isolate;' +
      'will-change:transform;animation:kappiErFall linear both}' +
      '.kappi-er-img{width:100%;height:100%;border-radius:50%;object-fit:cover;display:block}' +
      '.kappi-er-tint{position:absolute;inset:0;border-radius:50%;mix-blend-mode:color}' +
      '.kappi-er-name{position:fixed;z-index:2001;pointer-events:none;color:#fff;' +
      'font:700 26px system-ui,Segoe UI,sans-serif;padding:6px 14px;opacity:0;' +
      'transition:opacity .3s ease;text-shadow:0 2px 8px rgba(0,0,0,.95),0 0 3px rgba(0,0,0,.95)}';
    document.head.appendChild(s);
  }

  // Standalone image gate for the emergency CSS renderer.
  function waitForLegacyImage(img, url) {
    var settle, settled = false, decoding = false;
    var ready = new Promise(function (resolve) { settle = resolve; });
    function finish(ok) {
      if (settled) return;
      settled = true; clearTimeout(timer);
      img.removeEventListener('load', loaded); img.removeEventListener('error', failed);
      settle(ok);
    }
    function failed() { finish(false); }
    function loaded() {
      if (settled || decoding) return;
      if (!(img.naturalWidth > 0)) { finish(false); return; }
      decoding = true;
      try {
        Promise.resolve(typeof img.decode === 'function' ? img.decode() : null).then(function () {
          finish(img.complete && img.naturalWidth > 0);
        }, failed);
      } catch (_) { failed(); }
    }
    var timer = setTimeout(failed, 10000);
    ready.cancel = failed;
    img.addEventListener('load', loaded); img.addEventListener('error', failed);
    img.src = url;
    if (img.complete) loaded();
    return ready;
  }


  function showName(cfg, name) {
    ensureStyle();
    var el = document.createElement('div');
    el.className = 'kappi-er-name';
    el.textContent = name;
    var pos = cfg.namePos || 'bottom-left';
    var scale = contentScaleOf(cfg);
    el.style.fontSize = (26 * scale) + 'px';
    el.style.padding = (6 * scale) + 'px ' + (14 * scale) + 'px';
    var m = (28 * scale) + 'px';
    if (pos === 'bottom-left') { el.style.left = m; el.style.bottom = m; }
    else if (pos === 'bottom-right') { el.style.right = m; el.style.bottom = m; }
    else if (pos === 'top-left') { el.style.left = m; el.style.top = m; }
    else if (pos === 'top-right') { el.style.right = m; el.style.top = m; }
    else { el.style.left = '50%'; el.style.top = '50%'; el.style.transform = 'translate(-50%,-50%)'; }
    document.body.appendChild(el);
    var enterFrame = requestAnimationFrame(function () { el.style.opacity = '1'; });
    var removeTimer = 0;
    var hideTimer = setTimeout(function () {
      el.style.opacity = '0';
      removeTimer = setTimeout(function () { if (el.parentNode) el.parentNode.removeChild(el); }, 450);
    }, 3500);
    return function () { cancelAnimationFrame(enterFrame); clearTimeout(hideTimer); clearTimeout(removeTimer); if (el.parentNode) el.parentNode.removeChild(el); };
  }

  function rain(cfg, displayName) {
    if (!cfg || !cfg.name) return;
    cfg = scaledConfig(cfg);
    // Neue, gemeinsame Engine (Animationsarten + Regenbogen/Farbrand). Fällt auf
    // die alte einfache Variante zurück, falls emote-rain-anim.js nicht geladen ist.
    if (window.KappiRainAnim && window.KappiRainAnim.play) {
      return window.KappiRainAnim.play(cfg, document.body, {
        fixed: true,
        avatarUrl: avatarUrl(cfg),
        displayName: asStr(displayName) || asStr(cfg.name)
      });
    }
    ensureStyle();
    var size = clampNum(cfg.size, 64, 16, 240);
    var count = clampNum(cfg.count, 16, 1, 80);
    var mode = cfg.colorMode || 'original';
    var color = /^#[0-9a-f]{6}$/i.test(cfg.colorValue || '') ? cfg.colorValue : '#83f28f';
    var url = avatarUrl(cfg);
    var layer = document.createElement('div'); layer.className = 'kappi-er-layer';
    layer.style.cssText = 'position:fixed;inset:0;pointer-events:none;z-index:2000;visibility:hidden';
    document.body.appendChild(layer);
    var pending = [], particles = [], longest = 0, safetyTimer = 0, cancelName = null, stopped = false;
    function stop() {
      if (stopped) return;
      stopped = true; clearTimeout(safetyTimer);
      pending.forEach(function (ready) { ready.cancel(); });
      if (cancelName) cancelName();
      if (layer.parentNode) layer.parentNode.removeChild(layer);
    }
    layer.cancel = stop;

    for (var i = 0; i < count; i++) {
      var p = document.createElement('span');
      p.className = 'kappi-er-p';
      p.style.animationPlayState = 'paused';
      p.style.width = size + 'px';
      p.style.height = size + 'px';
      p.style.left = (Math.random() * 100) + 'vw';
      var dur = 2.6 + Math.random() * 3.0;
      p.style.animationDuration = dur.toFixed(2) + 's';
      // Start-Zeit UND Start-Hoehe streuen -> rieselt wie echter Regen statt als Block.
      p.style.animationDelay = (Math.random() * 1.8).toFixed(2) + 's';
      // Start klar oberhalb des Bildschirms (inkl. Emoji-Hoehe) -> faellt von oben
      // herein statt als Reihe am oberen Rand zu materialisieren.
      var above = size + 40 + Math.random() * (window.innerHeight * 0.7);
      p.style.setProperty('--sy', '-' + above.toFixed(0) + 'px');
      p.style.setProperty('--r', (Math.random() * 720 - 360).toFixed(0) + 'deg');

      var img = document.createElement('img');
      img.className = 'kappi-er-img';
      img.alt = '';
      pending.push(waitForLegacyImage(img, url));
      if (mode === 'bw') img.style.filter = 'grayscale(1)';
      p.appendChild(img);

      if (mode === 'tint') {
        var ov = document.createElement('span');
        ov.className = 'kappi-er-tint';
        ov.style.background = color;
        p.appendChild(ov);
      }

      p.addEventListener('animationend', function () { if (this.parentNode) this.parentNode.removeChild(this); });
      layer.appendChild(p); particles.push(p); longest = Math.max(longest, dur + 3);
    }

    layer.ready = Promise.all(pending.map(function (ready) { return ready.then(function (ok) { if (!ok) stop(); return ok; }); })).then(function (results) {
      if (stopped || !layer.isConnected || results.some(function (ok) { return !ok; })) { stop(); return false; }
      layer.style.visibility = 'visible';
      particles.forEach(function (part) { part.style.animationPlayState = 'running'; });
      var label = asStr(displayName) || asStr(cfg.name);
      if (cfg.showName && label) cancelName = showName(cfg, label);
      safetyTimer = setTimeout(stop, longest * 1000);
      return true;
    });
    return layer;
  }

  // --- Chat-Nachricht -> Namen bestimmen ---
  function chatUser(data) {
    data = data || {};
    var m = (data.message && typeof data.message === 'object') ? data.message : {};
    var u = (data.user && typeof data.user === 'object') ? data.user : {};
    var uStr = (typeof data.user === 'string') ? data.user : '';
    var login = (asStr(m.username) || asStr(u.login) || asStr(u.name) || uStr ||
                 asStr(data.userName) || asStr(data.username)).toLowerCase();
    var display = asStr(m.displayName) || asStr(u.displayName) || asStr(u.name) ||
                  asStr(data.displayName) || uStr || login;
    return { login: login, display: display };
  }

  function chatPlatform(payload) {
    var source = payload && payload.event ? asStr(payload.event.source).toLowerCase() : '';
    return (source === 'youtube' || source === 'kick' || source === 'twitch') ? source : '';
  }

  // Standard-User: Eintrag mit dem reservierten Namen "*". Er greift fuer JEDEN
  // Schreiber ohne eigenen Eintrag - mit dessen eigenem Profilbild und Namen.
  var STANDARD_KEY = '*';

  function standardConfigFor(login, source) {
    var base = users[STANDARD_KEY];
    if (!base || base.enabled === false) return null;
    var copy = {};
    for (var key in base) { if (base.hasOwnProperty(key)) copy[key] = base[key]; }
    copy.name = login;                 // Profilbild und Anzeigename des Schreibers
    copy.avatarUrl = '';
    copy.userProfileUrl = '';
    if (source) copy.platform = source; // Avatar von der Plattform der Nachricht
    copy.triggerOn = false;             // Streamer.bot-Trigger bleibt Sache des Eintrags selbst
    return copy;
  }

  function onChat(payload) {
    var data = payload && payload.data ? payload.data : payload;
    var cu = chatUser(data);
    if (!cu.login || cu.login === STANDARD_KEY) return;
    var source = chatPlatform(payload);
    var cfg = users[cu.login];
    var isStandard = false;
    if (!cfg) {
      cfg = standardConfigFor(cu.login, source);
      isStandard = true;
      if (!cfg) return;
    }
    if (cfg.enabled === false) return;
    // Eigener Eintrag: gewaehlte Plattform muss passen. Der Standard gilt ueberall.
    if (!isStandard && source && cfg.platform && platformName(cfg.platform) !== source) return;
    var now = Date.now();
    var period = greetMs > 0 ? greetMs : COOLDOWN_MS;
    if (cooldown[cu.login] && (now - cooldown[cu.login]) < period) return;
    if (pendingGreetings[cu.login]) return;
    if (avatarFailures[cu.login] && now - avatarFailures[cu.login] < COOLDOWN_MS) return;
    delete avatarFailures[cu.login];
    pendingGreetings[cu.login] = true;
    var run;
    try { run = rain(cfg, cu.display); } catch (_) { delete pendingGreetings[cu.login]; avatarFailures[cu.login] = Date.now(); return; }
    if (!run) { delete pendingGreetings[cu.login]; avatarFailures[cu.login] = Date.now(); return; }
    // Older external engines without a readiness promise retain their immediate-start contract.
    Promise.resolve(run.ready === undefined ? true : run.ready).then(function (ok) {
      delete pendingGreetings[cu.login];
      if (ok !== true) { avatarFailures[cu.login] = Date.now(); return; }
      delete avatarFailures[cu.login];
      cooldown[cu.login] = Date.now();
      if (greetMs > 0) saveGreetLog();
    }, function () { delete pendingGreetings[cu.login]; avatarFailures[cu.login] = Date.now(); });
  }

  // --- Streamer.bot Custom-Event -> Emoji-Regen fuer den zugeordneten User ---
  // Ausloesen per Schalter (cfg.triggerOn) ueber einen Custom-Event-Namen
  // (cfg.trigger; leer = Username). Streamer.bot sendet { "<trigger>": true }.
  // KEIN Begruessungs-Cooldown hier: ein bewusster Trigger spielt immer.
  function onCustom(payload) {
    var data = payload && payload.data ? payload.data : {};
    // Die lokale Client-Bibliothek verpackt CPH.WebsocketBroadcastJson eine Ebene tief
    // ({event:{...},data:{Trigger:true}}) – eine Ebene auspacken, sonst matcht nichts.
    if (data && data.event && data.event.source === 'General' && data.event.type === 'Custom' &&
        data.data && typeof data.data === 'object') { data = data.data; }
    for (var key in users) {
      if (!users.hasOwnProperty(key)) continue;
      var cfg = users[key];
      if (!cfg || cfg.enabled === false || !cfg.triggerOn) continue;
      var trig = (asStr(cfg.trigger) || asStr(cfg.name)).trim();
      if (trig && data[trig] === true) rain(cfg, cfg.name);
    }
  }

  // --- Konfiguration von der Bridge laden ---
  function loadUsers() {
    try {
      var xhr = new XMLHttpRequest();
      xhr.open('GET', USERS_URL + '?t=' + Date.now(), true);
      xhr.timeout = 2500;
      xhr.onload = function () {
        if (xhr.status < 200 || xhr.status >= 300) return;
        try {
          var r = JSON.parse(xhr.responseText || '{}');
          var arr = Array.isArray(r.users) ? r.users : [];
          var map = {};
          for (var i = 0; i < arr.length; i++) { var u = arr[i]; if (u && u.name) map[String(u.name).toLowerCase()] = u; }
          users = map;
          var gh = Number(r.greetHours); if (!isFinite(gh) || gh < 0) gh = 0; if (gh > 24) gh = 24;
          greetMs = gh * 3600000;
          // „Bei Stream-Start neu begrüßen": beim ERSTEN Laden nach Overlay-Start
          // die gemerkten Begrüßungen einmal leeren -> jeder wird wieder begrüßt.
          if (r.greetResetOnStart && !didGreetReset) {
            didGreetReset = true;
            cooldown = {};
            try { window.localStorage.removeItem(GREETLOG_KEY); } catch (e2) {}
          }
        } catch (e) {}
      };
      xhr.send();
    } catch (e) {}
  }

  // --- Test-Trigger von der Einstellungsseite ---
  function pollTest() {
    try {
      var xhr = new XMLHttpRequest();
      xhr.open('GET', TEST_URL + '?t=' + Date.now(), true);
      xhr.timeout = 1200;
      xhr.onload = function () {
        if (xhr.status < 200 || xhr.status >= 300) return;
        try {
          var r = JSON.parse(xhr.responseText || '{}');
          var token = Number(r.token) || 0;
          if (lastTestToken < 0) { lastTestToken = token; return; }
          if (token > lastTestToken) {
            lastTestToken = token;
            var cfg = users[String(r.name || '').toLowerCase()];
            if (cfg) rain(cfg, cfg.name);
          }
        } catch (e) {}
      };
      xhr.send();
    } catch (e) {}
  }

  function bindChat() {
    if (window.client && typeof window.client.on === 'function') {
      window.client.on('Twitch.ChatMessage', onChat);
      window.client.on('Kick.ChatMessage', onChat);
      window.client.on('YouTube.Message', onChat);
      window.client.on('General.Custom', onCustom); // Streamer.bot-Trigger
    }
  }

  function start() {
    loadGreetLog();
    bindChat();
    loadUsers();
    setInterval(loadUsers, POLL_MS);
    pollTest();
    setInterval(pollTest, TEST_POLL_MS);
  }

  // Fuer Tests von aussen erreichbar.
  window.kappiEmoteRainUsers = {
    reload: loadUsers,
    rainFor: function (name) { var cfg = users[String(name || '').toLowerCase()]; if (cfg) rain(cfg, cfg.name); return !!cfg; },
    status: function () { return { active: true, users: users }; }
  };

  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', start, { once: true });
  else start();
})();
