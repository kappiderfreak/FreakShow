'use strict';

const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const source = fs.readFileSync(path.join(__dirname, '../app/external-overlay-links.js'), 'utf8');

// Only browser/network boundaries are simulated. The entire production script,
// including boot, polling, visibility, URL rewriting and frame reuse, runs here.
function boot({ bridge = true, full = false } = {}) {
  const events = {};
  const intervals = new Map();
  const requests = [];
  const probes = [];
  const links = [{ id: 'chat', name: 'Chat', url: 'https://example.test/chat', profile: 'none',
    area: full ? { preset: 'full' } : { preset: 'custom', x: 192, y: 108, width: 960, height: 540 } }];
  let preview = { visible: true, monitorWidth: 1920, monitorHeight: 1080,
    area: { preset: 'custom', x: 192, y: 108, width: 960, height: 540 } };
  let monitor = { monitorWidth: 1920, monitorHeight: 1080 };
  let moves = 0;
  let navigations = 0;
  class Element {
    constructor(tag) { this.tagName = tag; this.style = {}; this.children = []; this.parentNode = null; }
    get firstChild() { return this.children[0] || null; }
    appendChild(child) {
      if (child.parentNode) { moves++; child.parentNode.removeChild(child); }
      this.children.push(child); child.parentNode = this; return child;
    }
    insertBefore(child, before) {
      if (child.parentNode) { moves++; child.parentNode.removeChild(child); }
      this.children.splice(this.children.indexOf(before), 0, child); child.parentNode = this;
    }
    removeChild(child) { this.children.splice(this.children.indexOf(child), 1); child.parentNode = null; }
    set innerHTML(value) { assert.equal(value, ''); for (const child of [...this.children]) this.removeChild(child); }
    set src(value) { this._src = value; navigations++; }
    get src() { return this._src; }
    setAttribute() {}
    addEventListener() {}
  }
  const body = new Element('body');
  function find(id, node = body) {
    if (node.id === id) return node;
    for (const child of node.children) { const result = find(id, child); if (result) return result; }
    return null;
  }
  const window = {
    innerWidth: 1920, innerHeight: 1080,
    location: { origin: 'http://127.0.0.1:18080', hostname: '127.0.0.1', search: '' },
    KAPPI_EXTERNAL_OVERLAY_LINKS: links,
    KAPPI_OVERLAY_CONFIG: { host: '127.0.0.1', port: 8081 },
    setInterval(callback, delay) { const id = intervals.size + 1; intervals.set(id, { callback, delay }); return id; },
    clearInterval(id) { intervals.delete(id); }, setTimeout() {},
    addEventListener(type, callback) { (events[type] ||= []).push(callback); },
  };
  class XHR {
    open(method, url) { this.method = method; this.url = url; }
    setRequestHeader() {}
    send() {
      requests.push(this);
      let payload = {};
      if (this.url.includes('/overlay-providers.json')) payload = { providers: [], cloudHosts: [] };
      else if (this.url.includes('/external-links?')) {
        if (!bridge) { this.status = 503; this.onload?.(); return; }
        payload = { ...monitor, links };
      } else if (this.url.includes('/position-preview?')) payload = preview;
      this.status = 200; this.responseText = JSON.stringify(payload);
      this.onload?.(); this.onloadend?.();
    }
  }
  vm.runInNewContext(source, { window, document: { body, readyState: 'complete',
    createElement: tag => new Element(tag), getElementById: id => find(id) },
  location: window.location, XMLHttpRequest: XHR, console: { log() {} },
  fetch: () => new Promise((resolve, reject) => probes.push({ resolve, reject })) });
  return {
    links, probes, window, requests,
    frame: () => find('kappi-external-overlay-layer').firstChild,
    frames: () => [...find('kappi-external-overlay-layer').children],
    preview: () => find('kappi-position-preview-layer').firstChild,
    navigationCount: () => navigations, moveCount: () => moves,
    resize(width, height) { window.innerWidth = width; window.innerHeight = height; this.emit('resize'); },
    emit(type) { for (const callback of events[type] || []) callback({ key: 'kappi.overlay.external.links' }); },
    tick(delay) { for (const { callback, delay: actual } of [...intervals.values()]) if (actual === delay) callback(); },
    monitor(value) { monitor = value; this.tick(1000); },
    setPreview(value) { preview = value; this.tick(450); },
  };
}

const tests = [];
function test(name, run) { tests.push({ name, run }); }
const settle = () => new Promise(setImmediate);

test('resize and browser zoom preserve a running iframe and update its geometry', () => {
  const app = boot();
  const frame = app.frame();
  const navigations = app.navigationCount();
  app.resize(960, 540);
  assert.equal(app.frame(), frame, 'a resize must not replace the iframe');
  assert.equal(frame.style.left, '96px');
  assert.equal(frame.style.top, '54px');
  assert.equal(frame.style.width, '480px');
  assert.equal(frame.style.height, '270px');
  app.resize(768, 432); // Browser zoom changes the CSS viewport in the same way.
  assert.equal(app.frame(), frame);
  assert.equal(frame.style.width, '384px');
  assert.equal(app.navigationCount(), navigations, 'resizing must never reassign src');
  assert.equal(app.moveCount(), 0, 'resizing must never reinsert an iframe');
});

test('full viewport links preserve their iframe before the bridge configuration arrives', () => {
  const app = boot({ bridge: false, full: true });
  const frame = app.frame();
  app.resize(800, 600);
  assert.equal(app.frame(), frame);
  assert.equal(frame.style.width, '100vw');
  assert.equal(frame.style.height, '100vh');
});

test('position preview geometry updates immediately for an unchanged payload on resize', () => {
  const app = boot();
  app.resize(960, 540);
  const preview = app.preview();
  assert.equal(preview.style.left, '96px');
  assert.equal(preview.style.top, '54px');
  assert.equal(preview.style.width, '480px');
  assert.equal(preview.style.height, '270px');
  app.tick(450);
  assert.equal(app.preview().style.width, '480px', 'polling must retain the current viewport geometry');
});

test('successful startup connectivity probe does not reload an already running overlay', async () => {
  const app = boot();
  const frame = app.frame();
  app.probes[0].resolve(); await settle();
  assert.equal(app.frame(), frame, 'success without a preceding failure requires no reload');
});

test('a failed startup probe followed by recovery reloads the overlay once', async () => {
  const app = boot();
  const frame = app.frame();
  app.probes[0].reject(new Error('offline')); await settle();
  assert.equal(app.frame(), frame);
  app.tick(3000);
  app.probes[1].resolve(); await settle();
  assert.notEqual(app.frame(), frame);
  const recovered = app.frame();
  app.tick(5000);
  assert.equal(app.frame(), recovered);
});

test('online recovery and explicit reload still replace frames', async () => {
  const app = boot();
  app.probes[0].resolve(); await settle();
  const frame = app.frame();
  app.emit('online'); app.probes[1].resolve(); await settle();
  assert.notEqual(app.frame(), frame);
  const recovered = app.frame();
  app.window.kappiExternalOverlays.reload();
  assert.notEqual(app.frame(), recovered);
});

test('source and OBS scene changes still navigate to the new document', () => {
  const app = boot();
  const frame = app.frame();
  app.links[0].url = 'https://example.test/other'; app.tick(1000);
  assert.notEqual(app.frame(), frame);
  assert.match(app.frame().src, /^https:\/\/example\.test\/other/);
  app.links[0].url = '/app/obs-scene.html?scene=11111111-1111-1111-1111-111111111111'; app.tick(1000);
  const scene = app.frame();
  app.links[0].url = '/app/obs-scene.html?scene=22222222-2222-2222-2222-222222222222'; app.tick(1000);
  assert.notEqual(app.frame(), scene);
  assert.equal(app.frame().src, app.links[0].url);
});

test('monitor dimensions, cropping and content scale update without losing iframe state', () => {
  const app = boot();
  const frame = app.frame();
  app.monitor({ monitorWidth: 3840, monitorHeight: 2160 });
  assert.equal(app.frame(), frame);
  assert.equal(frame.style.width, '480px');
  app.links[0].crop = { left: 10, right: 10, top: 0, bottom: 0 };
  app.links[0].contentScale = 150; app.tick(1000);
  assert.equal(app.frame(), frame);
  assert.equal(frame.style.width, '600px');
  assert.equal(frame.style.left, '6px'); // (192 - 1200 * .1 * 1.5) * .5
  assert.equal(frame.style.transform, 'scale(1.5)');
  assert.equal(frame.style.clipPath, 'inset(0% 10% 0% 10%)');
  app.links[0].crop = {}; app.links[0].contentScale = 100; app.tick(1000);
  assert.equal(app.frame(), frame);
  assert.equal(frame.style.left, '96px');
  assert.equal(frame.style.width, '480px');
  assert.equal(frame.style.transform, 'none');
  assert.equal(frame.style.clipPath, 'none');
});

test('ordering and hiding one overlay leave the other browsing contexts intact', () => {
  const app = boot();
  const chat = app.frame();
  app.links.push({ id: 'alerts', name: 'Alerts', url: 'https://example.test/alerts', profile: 'none' });
  app.tick(1000);
  const alerts = app.frames()[1];
  const navigations = app.navigationCount();
  app.links.reverse(); app.tick(1000);
  assert.deepEqual(app.frames(), [chat, alerts], 'DOM ordering stays stable to avoid implicit navigation');
  assert.equal(alerts.style.zIndex, '1000');
  assert.equal(chat.style.zIndex, '999');
  app.links[0].enabled = false; app.tick(1000);
  assert.deepEqual(app.frames(), [chat]);
  assert.equal(app.navigationCount(), navigations);
  assert.equal(app.moveCount(), 0);
});

test('document-level background and mute settings retain their existing reload behavior', () => {
  const app = boot();
  const frame = app.frame();
  app.links[0].transparentBg = true; app.tick(1000);
  const transparent = app.frame();
  assert.notEqual(transparent, frame);
  assert.equal(transparent.name, 'freakshow-overlay-nobg');
  app.links[0].muted = true; app.tick(1000);
  assert.notEqual(app.frame(), transparent);
  assert.doesNotMatch(app.frame().allow, /autoplay/);
});

(async () => {
  let failures = 0;
  for (const { name, run } of tests) {
    try { await run(); console.log('PASS:', name); }
    catch (error) { failures++; console.error('FAIL:', name, '\n', error.message.split('\n').slice(0, 3).join('\n')); }
  }
  if (failures) process.exitCode = 1;
  else console.log('external-overlay-lifecycle: OK');
})();
