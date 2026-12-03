'use strict';

const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const vm = require('node:vm');

const root = path.resolve(__dirname, '..');
const settings = fs.readFileSync(path.join(root, 'app/websocket-diagnose.html'), 'utf8');

// Execute production functions, rather than duplicating their implementation.
function extract(source, start, end) {
  const first = source.indexOf(start);
  const last = source.indexOf(end, first + start.length);
  assert.ok(first >= 0 && last > first, `Cannot extract ${start}`);
  return source.slice(first, last);
}

function load(context, start, end) {
  context.syncMediaPositions ||= () => {}; // Group behavior is covered in media-group-position.test.js.
  vm.runInContext(extract(settings, start, end), context, { filename: 'websocket-diagnose.html' });
}

function element(tagName = 'div') {
  const handlers = new Map();
  const classes = new Set();
  return {
    tagName: tagName.toUpperCase(), id: '', children: [], style: {}, dataset: {},
    value: '', checked: false,
    classList: {
      add(name) { classes.add(name); },
      remove(name) { classes.delete(name); },
      toggle(name, on) { if (on) classes.add(name); else classes.delete(name); }
    },
    appendChild(child) { this.children.push(child); child.parentNode = this; return child; },
    setAttribute(name, value) { this[name] = value; },
    closest() { return this; },
    addEventListener(name, callback) { handlers.set(name, callback); },
    dispatch(name) { return handlers.get(name)({ target: this }); }
  };
}

function recordingXHR(requests) {
  return function XMLHttpRequest() {
    this.open = (method, url) => { this.method = method; this.url = url; };
    this.setRequestHeader = () => {};
    this.send = body => { requests.push({ method: this.method, url: this.url, body: JSON.parse(body) }); };
  };
}

test('image normalization retains local and OBS exclusions across editor reload and save', () => {
  const requests = [];
  const context = vm.createContext({ XMLHttpRequest: recordingXHR(requests), BRIDGE_IMAGE_OVERLAYS_URL: '/image-overlays' });
  load(context, 'function normalizeImageOverlay(it)', 'function imageContentScale(im)');
  load(context, 'function saveImageOverlays(done)', '// ===== Bilder-Editor-Bedienelemente');

  context.imageOverlays = [context.normalizeImageOverlay({
    id: 'private-guide', name: 'Guide', path: 'media/images/guide.png',
    enabled: true, showLocal: false, showOutput: false
  })];
  context.saveImageOverlays();

  assert.equal(requests.length, 1);
  assert.equal(requests[0].url, '/image-overlays');
  assert.deepEqual(
    { local: requests[0].body.images[0].showLocal, output: requests[0].body.images[0].showOutput },
    { local: false, output: false }
  );
  const legacy = context.normalizeImageOverlay({ id: 'legacy', path: 'media/images/legacy.png' });
  assert.equal(legacy.showLocal, true, 'Older images remain enabled for the local output');
  assert.equal(legacy.showOutput, true, 'Older images remain enabled for OBS');
});

test('image output switches change and persist only the selected image', () => {
  const requests = [];
  const local = element('input');
  const output = element('input');
  const fields = { 'image-show-local': local, 'image-show-output': output };
  const images = [
    { id: 'first', path: 'media/images/first.png', showLocal: true, showOutput: true },
    { id: 'second', path: 'media/images/second.png', showLocal: true, showOutput: true }
  ];
  const context = vm.createContext({
    byId: id => fields[id], imageOverlays: images, selectedImageId: 'second',
    BRIDGE_IMAGE_OVERLAYS_URL: '/image-overlays', XMLHttpRequest: recordingXHR(requests)
  });
  load(context, 'function imageById(id)', 'function readImageGroups()');
  load(context, 'function saveImageOverlays(done)', '// ===== Bilder-Editor-Bedienelemente');
  load(context, 'function bindImageWhereSwitches()', '// Eigenständiger Streamer.bot-Code');
  context.bindImageWhereSwitches();

  local.checked = false;
  assert.doesNotThrow(() => local.dispatch('change'));
  output.checked = false;
  assert.doesNotThrow(() => output.dispatch('change'));

  assert.equal(requests.length, 2);
  assert.deepEqual(requests[1].body.images.map(image => ({ id: image.id, local: image.showLocal, output: image.showOutput })), [
    { id: 'first', local: true, output: true },
    { id: 'second', local: false, output: false }
  ]);
});

test('note category ordering targets the actual notes parent in the overlay DOM', () => {
  const nodes = [];
  const document = {
    createElement(tag) { const node = element(tag); nodes.push(node); return node; },
    getElementById(id) { return nodes.find(node => node.id === id) || null; },
    // The production category selectors use IDs; resolve against created nodes,
    // not against a hard-coded expected note ID or a source-text assertion.
    querySelectorAll(selector) {
      return selector.split(',').flatMap(part => {
        const node = /^#[\w-]+$/.test(part.trim()) ? this.getElementById(part.trim().slice(1)) : null;
        return node ? [node] : [];
      });
    },
    body: element('body'), head: element('head')
  };
  const context = vm.createContext({ document, LAYER_ID: 'unused' });
  const notes = fs.readFileSync(path.join(root, 'app/endgame-cheatsheet.js'), 'utf8');
  const layers = fs.readFileSync(path.join(root, 'app/overlay-layers.js'), 'utf8');
  vm.runInContext(extract(notes, "var LAYER_ID =", 'var lastKey ='), context);
  vm.runInContext(extract(notes, 'function ensureLayer()', 'function ensureItemEl('), context);
  const noteLayer = context.ensureLayer();
  const imageLayer = document.createElement('div');
  imageLayer.id = 'kappi-image-overlays';
  document.body.appendChild(imageLayer);
  vm.runInContext(extract(layers, 'var CATS =', 'function normalize(order)'), context);
  context.applyOrder(['images', 'endgame', 'overlays', 'emote', 'video']);

  function categoryZIndex(node) {
    const stylesheet = document.getElementById('kappi-layer-priority').textContent;
    const rules = [...stylesheet.matchAll(/([^{}]+)\{\s*z-index:\s*(\d+)\s*!important;\s*\}/g)];
    const rule = rules.find(match => document.querySelectorAll(match[1]).includes(node));
    assert.ok(rule, `No category ordering rule matches actual DOM node #${node.id}`);
    return Number(rule[2]);
  }
  assert.ok(categoryZIndex(imageLayer) > categoryZIndex(noteLayer), 'Images selected above notes must receive a higher category z-index');
  context.applyOrder(['endgame', 'images', 'overlays', 'emote', 'video']);
  assert.ok(categoryZIndex(noteLayer) > categoryZIndex(imageLayer), 'Moving notes above images must reverse their category order');
});

test('video edit survives switching selection before the autosave delay expires', () => {
  const requests = [];
  const timers = new Map();
  const fields = new Map();
  let nextTimer = 0;
  const context = vm.createContext({
    document: { createElement: element },
    byId(id) { if (!fields.has(id)) fields.set(id, element('input')); return fields.get(id); },
    videoOverlayItems: [
      { id: 'a', name: 'A before', videoPath: 'media/videos/a.mp4' },
      { id: 'b', name: 'B before', videoPath: 'media/videos/b.mp4' }
    ],
    selectedVideoOverlayId: 'a', videoSelectedIds: {}, videoSelectMode: false, videoAutoSaveTimer: 0,
    VIDEO_ALIGN_POS: { center: '50% 50%' }, BRIDGE_VIDEO_OVERLAYS_URL: '/video-overlays',
    XMLHttpRequest: recordingXHR(requests),
    setTimeout(callback) { const id = ++nextTimer; timers.set(id, callback); return id; },
    clearTimeout(id) { timers.delete(id); },
    // Presentation and playback are outside this persistence regression. The
    // selection's real click handler, normalizers and form reader run unchanged.
    renderVideoOverlayList() {}, applyGroupTriggersToItems() {}, stopVideoPreview() {},
    setIndexedLabel() {}, videoVisualIndexOf() { return 0; }, log() {},
    syncVideoEditor() {
      const current = context.selectedVideoOverlay();
      context.byId('video-name').value = current.name;
      context.byId('video-path').value = current.videoPath;
    }
  });
  load(context, 'function videoNumber(value, fallback, min, max)', 'function normalizeVideoOverlay(item)');
  load(context, 'function selectedVideoOverlay()', 'function videoMediaUrl(path)');
  load(context, 'function normalizeVideoAlign(value)', 'function syncVideoBubblePositionFields(area)');
  load(context, 'function updateSelectedVideoFromForm()', 'function saveVideoOverlays(skipForm, done)');
  load(context, 'function scheduleVideoAutoSave()', 'function newVideoOverlay()');
  load(context, 'function makeVideoListItem(item)', 'function handleVideoDrop(targetGroup)');

  context.syncVideoEditor();
  context.byId('video-name').value = 'A changed';
  context.scheduleVideoAutoSave();
  context.makeVideoListItem(context.videoOverlayItems[1]).onclick();
  for (const [id, callback] of [...timers]) { timers.delete(id); callback(); }

  assert.equal(context.selectedVideoOverlayId, 'b');
  assert.equal(requests.length, 1);
  assert.deepEqual(requests[0].body.items.map(item => ({ id: item.id, name: item.name })), [
    { id: 'a', name: 'A changed' },
    { id: 'b', name: 'B before' }
  ]);
});
