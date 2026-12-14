'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const preferences = require('../app/program-settings-ui.js');
const html = fs.readFileSync(path.join(__dirname, '../app/websocket-diagnose.html'), 'utf8');
const start = html.indexOf('function initAudioOutputSettings()');
const end = html.indexOf('function initUiSettings()', start);
assert.ok(start >= 0 && end > start);
const code = html.slice(start, end);
const flush = () => new Promise(resolve => setImmediate(resolve));

async function fixture(initial, language = 'en', hostname = '127.0.0.1') {
  let config = initial, lang = language, failure = false;
  const observers = [], intervals = [], requests = [], fields = {};
  const document = { documentElement: { lang } };
  for (const id of ['audio-output-device-card', 'workspace-view-settings', 'audio-output-device-title', 'audio-output-device-label', 'audio-output-device-status']) fields[id] = { hidden: false, textContent: '', setAttribute() {} };
  const select = {
    options: [], value: '', dataset: {}, disabled: true,
    replaceChildren(...options) { this.options = options; }, add(option) { this.options.push(option); },
    get lastElementChild() { return this.options[this.options.length - 1]; },
    get selectedOptions() { return this.options.filter(option => option.value === this.value); },
    addEventListener(name, callback) { this[name] = callback; }
  };
  fields['set-audio-output-device'] = select;
  function Option(label, value) {
    this.textContent = label; this.value = value; this.dataset = {}; this.attributes = {};
    this.setAttribute = (name, value) => { this.attributes[name] = value; };
  }
  const initialOption = /<select id="set-audio-output-device"[^>]*>\s*<option([^>]*)>([^<]*)<\/option>/.exec(html);
  assert.ok(initialOption, 'Audio picker initial option is required');
  const placeholder = new Option(initialOption[2], '');
  const initialKey = /data-audio-text="([^"]+)"/.exec(initialOption[1]);
  if (initialKey) placeholder.dataset.audioText = initialKey[1];
  select.options = [placeholder];
  const window = { BRIDGE_ORIGIN: 'http://fixture', BRIDGE_CONTROL_TOKEN: 'synthetic', location: { hostname },
    FreakShowPreferences: preferences, setInterval(callback) { intervals.push(callback); } };
  const context = vm.createContext({ window, document, byId: id => fields[id], currentLang: () => lang, Option,
    AbortSignal, MutationObserver: function (callback) { this.observe = (target, options) => observers.push({ callback, target, options }); },
    fetch: async (url, options) => { requests.push({ url, options }); if (failure) throw new Error('offline'); if(config===undefined)return new Promise(()=>{}); return { ok: true, json: async () => config }; }
  });
  vm.runInContext(code, context);
  context.initAudioOutputSettings();
  await flush();
  return { fields, select, requests,
    async update(value) { config = value; intervals[0](); await flush(); },
    language(value) { lang = value; document.documentElement.lang = value; for (const item of observers) if (item.target === document.documentElement) item.callback([{ type: 'attributes', attributeName: 'lang' }]); },
    fail(value) { failure = value; },
    async change(value) { select.value = value; await select.change(); await flush(); }
  };
}
const normal = { deviceId: '', runtime: { supported: true, devices: [] } };

test('initial loading state and Windows default option translate before the bridge responds', async () => {
  const h = await fixture(undefined);
  assert.equal(h.fields['audio-output-device-status'].textContent, 'Loading output devices …');
  assert.equal(h.select.options[0].textContent, 'Windows default');
  h.language('es');
  assert.equal(h.fields['audio-output-device-status'].textContent, 'Cargando dispositivos de salida …');
  assert.equal(h.select.options[0].textContent, 'Predeterminado de Windows');
  assert.equal(h.select.disabled, true);
});

test('audio output card and existing options translate immediately without translating system device labels', async () => {
  const h = await fixture({ deviceId: 'missing', runtime: { supported: true, devices: [
    { id: 'named', label: 'Lautsprecher – My Hardware' }, { id: 'unnamed', label: '' }
  ] } });
  assert.equal(h.fields['audio-output-device-title'].textContent, 'Audio output');
  assert.equal(h.fields['audio-output-device-label'].textContent, 'Windows output device');
  assert.deepEqual(h.select.options.map(option => option.textContent), ['Windows default', 'Lautsprecher – My Hardware', 'Audio device 2', 'Saved device (unavailable)', 'Find more output devices …']);
  assert.ok(Object.hasOwn(h.select.options[1].attributes, 'data-i18n-ignore'));
  const requests = h.requests.length;
  h.language('es');
  assert.equal(h.fields['audio-output-device-title'].textContent, 'Salida de audio');
  assert.deepEqual(h.select.options.map(option => option.textContent), ['Predeterminado de Windows', 'Lautsprecher – My Hardware', 'Dispositivo de audio 2', 'Dispositivo guardado (no disponible)', 'Buscar más dispositivos de salida …']);
  assert.equal(h.select.value, 'missing');
  h.language('de');
  assert.equal(h.fields['audio-output-device-label'].textContent, 'Windows-Ausgabegerät');
  assert.equal(h.select.options[2].textContent, 'Audiogerät 2');
  assert.equal(h.requests.length, requests, 'Language changes must not fetch or save settings');
});

test('discovery and runtime errors use complete EN/ES translations and relocalize existing status', async () => {
  const cases = [
    [{ discoveryRequest: 'scan' }, 'FreakShow is searching for playback devices …', 'FreakShow está buscando dispositivos de reproducción …'],
    [{ runtime: null }, 'Waiting for the local FreakShow output.', 'Esperando la salida local de FreakShow.'],
    [{ runtime: { supported: false, devices: [] } }, 'This WebView2 runtime does not support device selection.', 'Esta versión de WebView2 no admite la selección de dispositivos.'],
    [{ runtime: { supported: true, devices: [], failed: true } }, 'Device change failed. Windows default is being used.', 'No se pudo cambiar de dispositivo. Se utiliza el predeterminado de Windows.'],
    [{ runtime: { supported: true, devices: [], discoveryState: 'hidden' } }, 'Activate the FreakShow output window and try the search again.', 'Activa la ventana de salida de FreakShow y repite la búsqueda.'],
    [{ runtime: { supported: true, devices: [], discoveryState: 'denied' } }, 'Windows denied audio input access. Check microphone access for desktop apps.', 'Windows denegó el acceso a la entrada de audio. Revisa el acceso al micrófono para aplicaciones de escritorio.'],
    [{ runtime: { supported: true, devices: [], discoveryState: 'no-input' } }, 'Windows reports no audio input. FreakShow needs a default audio input for the complete device list.', 'Windows no detecta ninguna entrada de audio. FreakShow necesita una entrada de audio predeterminada para mostrar la lista completa.'],
    [{ runtime: { supported: true, devices: [], discoveryState: 'failed' } }, 'Device discovery failed. Try the search again.', 'La búsqueda de dispositivos ha fallado. Vuelve a intentarlo.'],
    [{}, 'No additional output devices found.', 'No se encontraron más dispositivos de salida.']
  ];
  for (const [override, en, es] of cases) {
    const h = await fixture({ ...normal, ...override });
    assert.equal(h.fields['audio-output-device-status'].textContent, en);
    h.language('es');
    assert.equal(h.fields['audio-output-device-status'].textContent, es);
  }
});

test('saved and failed device changes keep their translated status when the language changes', async () => {
  const config = { deviceId: 'speaker', runtime: { supported: true, devices: [{ id: 'speaker', label: 'Hardware' }] } };
  const h = await fixture(config);
  await h.change('speaker');
  assert.equal(h.fields['audio-output-device-status'].textContent, 'Output device saved.');
  h.language('es');
  assert.equal(h.fields['audio-output-device-status'].textContent, 'Dispositivo de salida guardado.');
  h.fail(true);
  await h.change('speaker');
  assert.equal(h.fields['audio-output-device-status'].textContent, 'No se pudo guardar el dispositivo de salida.');
  h.language('en');
  assert.equal(h.fields['audio-output-device-status'].textContent, 'Output device could not be saved.');
});

test('a completed search without matching output response relocalizes its retry message', async () => {
  const h = await fixture({ ...normal, discoveryRequest: 'scan-1' });
  await h.update(normal);
  assert.equal(h.fields['audio-output-device-status'].textContent, 'The FreakShow output did not respond. Try the search again.');
  h.language('es');
  assert.equal(h.fields['audio-output-device-status'].textContent, 'La salida de FreakShow no ha respondido. Repite la búsqueda.');
});

test('LAN offers device discovery and unreachable output messages translate', async () => {
  const remote = await fixture(normal, 'en', '192.0.2.1');
  assert.ok(remote.select.options.some(option => option.value === '__discover__'));
  await remote.change('__discover__');
  assert.ok(remote.requests.some(request => request.url.endsWith('/discover') && request.options.method === 'POST'));
  remote.language('es');
  assert.equal(remote.fields['audio-output-device-status'].textContent, 'No se encontraron más dispositivos de salida.');
  remote.fail(true); await remote.update(normal);
  assert.equal(remote.fields['audio-output-device-status'].textContent, 'Los ajustes de audio no están disponibles en este momento.');
  remote.language('en');
  assert.equal(remote.fields['audio-output-device-status'].textContent, 'Audio settings are currently unavailable.');
});
