'use strict';

const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const sourcePath = path.join(__dirname, '../app/media-master-audio.js');
const source = fs.existsSync(sourcePath) ? fs.readFileSync(sourcePath, 'utf8') : '';

function fixture(fetchResult) {
  const timers = new Map();
  const listeners = new Map();
  const nodes = [];
  const requests = [];
  let nextTimer = 0;
  let observer;
  class Media {
    constructor() { this.rawVolume = 1; this.rawMuted = false; this.plays = 0; this.pauses = 0; }
    get volume() { return this.rawVolume; }
    set volume(value) { const number = Number(value); if (!Number.isFinite(number) || number < 0 || number > 1) throw new RangeError('volume'); this.rawVolume = number; }
    get muted() { return this.rawMuted; }
    set muted(value) { this.rawMuted = !!value; }
    play() { this.plays++; return Promise.resolve(); }
    pause() { this.pauses++; }
    querySelectorAll() { return []; }
  }
  const originalPlay = Media.prototype.play;
  const document = {
    documentElement: {},
    querySelectorAll: () => nodes,
    addEventListener(name, callback) { listeners.set(name, callback); },
    createElement() { return new Media(); }
  };
  const context = {
    HTMLMediaElement: Media, document, WeakMap, WeakRef, Set, AbortController, URL, Promise,
    location: { origin: 'http://127.0.0.1:18081' },
    setTimeout(callback, ms) { const id = ++nextTimer; timers.set(id, { callback, ms }); return id; },
    clearTimeout(id) { timers.delete(id); },
    addEventListener(name, callback) { listeners.set(name, callback); },
    dispatchEvent(event) { const listener = listeners.get(event.type); if (listener) listener(event); },
    CustomEvent: class { constructor(type, options) { this.type = type; this.detail = options.detail; } },
    MutationObserver: class { constructor(callback) { observer = callback; } observe() {} },
    fetch(url, options) { requests.push({ url, options }); return fetchResult ? fetchResult() : Promise.reject(new Error('offline')); }
  };
  context.window = context;
  vm.createContext(context);
  return {
    context, Media, nodes, timers, requests, originalPlay,
    load() { vm.runInContext(source, context, { filename: sourcePath }); },
    add(element) { nodes.push(element); if (observer) observer([{ addedNodes: [element] }]); },
    event(name, element) { listeners.get(name)({ target: element }); }
  };
}
const flush = async () => { for (let i = 0; i < 10; i++) await Promise.resolve(); };

(async function () {
  const f = fixture();
  const existing = new f.Media(); existing.volume = 0.8; f.nodes.push(existing);
  f.load();
  const api = f.context.FreakShowMasterAudio;
  assert.ok(api, 'Master audio API must initialize');
  await flush();
  assert.equal(existing.rawVolume, 0.8, 'Unavailable bridge defaults to original volume');
  assert.equal(existing.rawMuted, false);
  api.applySettings({ volume: 50, muted: false });
  assert.equal(existing.rawVolume, 0.4, 'Master gain multiplies individual volume');
  assert.equal(existing.volume, 0.8, 'Application reads its individual volume');
  existing.volume = 0.6;
  assert.equal(existing.rawVolume, 0.3, 'Individual changes while playing retain master gain');
  existing.volume *= 0.5;
  assert.equal(existing.rawVolume, 0.15, 'Read-modify-write never compounds master gain');
  api.applySettings({ volume: 50, muted: true });
  assert.equal(existing.rawMuted, true);
  assert.equal(existing.muted, false, 'Master mute does not overwrite individual mute');
  existing.volume = 0.7;
  existing.muted = true;
  api.applySettings({ volume: 25, muted: false });
  assert.equal(existing.rawVolume, 0.175);
  assert.equal(existing.rawMuted, true, 'An individually muted clip stays muted');
  existing.muted = false;
  assert.equal(existing.rawMuted, false);
  assert.equal(existing.pauses, 0, 'Mute never stops video playback');

  api.applySettings({ volume: 20, muted: true });
  const detached = new f.Media(); detached.volume = 0.9;
  assert.equal(detached.rawVolume, 0.18, 'Detached dynamic media is controlled on first assignment');
  assert.equal(detached.rawMuted, true);
  const dynamic = f.context.document.createElement('video');
  await dynamic.play();
  assert.equal(dynamic.rawVolume, 0.2, 'Default-volume media is controlled before native play');
  assert.equal(dynamic.rawMuted, true);
  f.add(dynamic);
  api.applySettings({ volume: 80, muted: false });
  assert.equal(detached.rawVolume, 0.72, 'Detached playing sounds receive subsequent master changes');
  assert.equal(dynamic.rawVolume, 0.8);
  assert.equal(dynamic.rawMuted, false);
  await dynamic.play();
  assert.equal(dynamic.rawVolume, 0.8, 'Repeated playback never compounds gain');
  assert.equal(dynamic.plays, 2);
  assert.throws(() => { dynamic.volume = 2; }, /volume/);
  assert.equal(dynamic.volume, 1, 'Invalid individual values do not corrupt the stored base');
  api.applySettings({ volume: 150 }); assert.equal(dynamic.rawVolume, 1);
  api.applySettings({ volume: -5 }); assert.equal(dynamic.rawVolume, 0);
  api.applySettings({ volume: NaN, muted: 'false' }); assert.equal(dynamic.rawVolume, 0);

  const before = f.context.HTMLMediaElement.prototype.play;
  const requestsBefore = f.requests.length;
  f.load();
  assert.equal(f.context.HTMLMediaElement.prototype.play, before, 'Duplicate inclusion preserves the original wrapper');
  assert.equal(f.requests.length, requestsBefore, 'Duplicate inclusion does not create another poll');
  assert.equal(f.timers.size, 1, 'Only one poll timer remains after a completed request');

  let respond;
  const remote = fixture(() => new Promise(resolve => { respond = resolve; }));
  remote.load();
  const pending = remote.context.FreakShowMasterAudio.refresh();
  await flush();
  assert.equal(remote.requests.length, 1, 'Refresh coalesces an active request');
  remote.context.FreakShowMasterAudio.applySettings({ volume: 35, muted: true });
  respond({ ok: true, json: async () => ({ audio: { volume: 90, muted: false } }) });
  await pending;
  const clip = new remote.Media(); await clip.play();
  assert.equal(clip.rawVolume, 0.35, 'Stale poll must not overwrite an optimistic settings save');
  assert.equal(clip.rawMuted, true);
  assert.equal(remote.requests[0].url, 'http://127.0.0.1:18081/program-settings');
  remote.context.fetch = async () => ({ ok: true, json: async () => ({ audio: { volume: 60, muted: false } }) });
  await remote.context.FreakShowMasterAudio.refresh();
  assert.equal(clip.rawVolume, 0.6);
  assert.equal(clip.rawMuted, false);

  const stalled = fixture(() => new Promise(() => {})); stalled.load();
  const stalledRefresh = stalled.context.FreakShowMasterAudio.refresh();
  const deadline = [...stalled.timers.values()].find(timer => timer.ms === 2000);
  assert.ok(deadline, 'Every request has a two-second deadline');
  deadline.callback(); await stalledRefresh;
  assert.equal(stalled.timers.size, 1, 'A hung fetch allows the next poll after deadline');
  console.log('media-master-audio: OK');
})().catch(error => { console.error(error); process.exitCode = 1; });
