'use strict';

const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const root = path.join(__dirname, '..');
const html = fs.readFileSync(path.join(root, 'app/overlay-output.html'), 'utf8');
const source = fs.readFileSync(path.join(root, 'app/media-master-audio.js'), 'utf8');
const listeners = new Map();
const intervals = [];
const gains = [];
const oscillators = [];
const frame = { style: {}, src: '' };
let token = 1;

class AudioContext {
  constructor() { this.state = 'running'; this.currentTime = 10; this.destination = {}; }
  createGain() {
    const node = {
      gain: { value: 1, values: [], setValueAtTime(value) { this.value = value; this.values.push(value); }, exponentialRampToValueAtTime(value) { this.values.push(value); } },
      connect(target) { this.target = target; }
    };
    gains.push(node); return node;
  }
  createOscillator() {
    const node = { frequency: { setValueAtTime() {} }, connect(target) { this.target = target; }, start() { this.started = true; }, stop() { this.stops = (this.stops || 0) + 1; } };
    oscillators.push(node); return node;
  }
}
const context = {
  AudioContext, AbortController, CustomEvent: class { constructor(type, options) { this.type = type; this.detail = options.detail; } },
  location: { origin: 'http://127.0.0.1:18081', search: '' },
  document: { querySelectorAll: () => [], getElementById: () => frame },
  addEventListener(type, handler) { const callbacks = listeners.get(type) || []; callbacks.push(handler); listeners.set(type, callbacks); },
  dispatchEvent(event) { (listeners.get(event.type) || []).forEach(handler => handler(event)); },
  setInterval(callback, ms) { intervals.push({ callback, ms }); },
  setTimeout() { return 1; }, clearTimeout() {},
  fetch: async url => ({ ok: true, json: async () => url.includes('/program-settings') ? { audio: { volume: 40, muted: false } } : url.includes('/output-sound-test') ? { token, bootId: 'test' } : { monitorWidth: 1920, monitorHeight: 1080 } })
};
context.window = context;
vm.createContext(context);
const flush = async () => { for (let i = 0; i < 15; i++) await Promise.resolve(); };

(async function () {
  vm.runInContext(source, context);
  vm.runInContext([...html.matchAll(/<script>([\s\S]*?)<\/script>/g)].map(match => match[1]).join('\n'), context);
  await flush();
  token = 2;
  intervals.find(interval => interval.ms === 350).callback();
  await flush();
  assert.equal(oscillators.length, 2, 'The output still produces its two-note test sound');
  const envelope = oscillators[0].target;
  const master = envelope.target;
  assert.ok(master && master.gain, 'Sound envelopes route through a dedicated master gain');
  assert.equal(master.gain.value, 0.4, 'Persisted volume controls WebAudio sound tests');
  assert.deepEqual(envelope.gain.values, [0.0001, 0.16, 0.0001], 'The existing sound envelope is preserved');
  context.FreakShowMasterAudio.applySettings({ volume: 75, muted: true });
  assert.equal(master.gain.value, 0, 'Master mute silences an already playing oscillator');
  context.FreakShowMasterAudio.applySettings({ volume: 25, muted: false });
  assert.equal(master.gain.value, 0.25, 'Unmuting restores the selected master volume');
  assert.equal(oscillators[0].stops, 1, 'Master mute does not stop or restart the sound timeline');
  token = 3; intervals.find(interval => interval.ms === 350).callback(); await flush();
  assert.equal(oscillators[2].target.target, master, 'Subsequent tests share exactly one master gain');
  assert.equal(gains.length, 3, 'One master and one envelope per test avoid stacked gains');
  console.log('media-master-output: OK');
})().catch(error => { console.error(error); process.exitCode = 1; });
