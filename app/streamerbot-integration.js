(function (root, factory) {
  if (typeof module === 'object' && module.exports) module.exports = factory();
  else root.FreakShowStreamerbot = factory();
}(typeof window !== 'undefined' ? window : this, function () {
  'use strict';
  var required = ['FreakShow - Chat Sender', 'FreakShow - Output Receiver Live', 'FreakShow - Resolve Output', 'FreakShow - Process Event', 'FreakShow - Just Chatting', 'FreakShow - Integration Status'];
  var events = ['chat.result', 'process.result', 'manual.result', 'integration.status'];
  function createClient(options) {
    options = options || {};
    var pending = Object.create(null), counter = 0, inspection = 0;
    var nonce = options.nonce || Date.now().toString(36) + Math.random().toString(36).slice(2);
    var setTimer = options.setTimer || setTimeout, clearTimer = options.clearTimer || clearTimeout;
    var state = { phase: 'unknown', version: '', botVersion: '', capabilities: [], missing: [], disabled: [] };
    function snapshot() { return { phase: state.phase, version: state.version, botVersion: state.botVersion, capabilities: state.capabilities.slice(), missing: state.missing.slice(), disabled: state.disabled.slice() }; }
    function change(phase) { state.phase = phase; if (options.onState) options.onState(snapshot()); }
    function finish(id, result) {
      var entry = pending[id]; if (!entry) return false;
      delete pending[id]; clearTimer(entry.timer);
      if (entry.done) entry.done(result);
      return true;
    }
    function request(action, args, kind, done) {
      if (events.indexOf(kind) < 0) throw new Error('Unknown FreakShow result kind');
      var prefix = kind === 'chat.result' ? 'chat-send' : kind === 'process.result' ? 'process-event' : 'integration';
      var id = 'freakshow-' + prefix + '-' + nonce + '-' + (++counter);
      var entry = { kind: kind, done: done, timer: null };
      pending[id] = entry;
      entry.timer = setTimer(function () { finish(id, { ok: false, code: 'timeout', error: 'No action result received.' }); }, options.timeoutMs || 12000);
      var values = Object.assign({}, args || {}, { freakShowRequestId: id });
      try {
        if (!options.send || options.send({ request: 'DoAction', id: id, action: { name: action }, args: values }) === false) {
          finish(id, { ok: false, code: 'disconnected', error: 'Streamer.bot is not connected.' }); return false;
        }
      } catch (error) {
        finish(id, { ok: false, code: 'disconnected', error: 'Streamer.bot request could not be sent.' }); return false;
      }
      return id;
    }
    function unwrap(payload) {
      for (var depth = 0, data = payload; data && typeof data === 'object' && depth < 5; depth++, data = data.data) {
        if (typeof data.freakShowEvent === 'string') return data;
      }
      return null;
    }
    function handle(payload) {
      var data = unwrap(payload);
      if (data) {
        var id = typeof data.freakShowRequestId === 'string' ? data.freakShowRequestId : '';
        var entry = pending[id];
        if (!entry) return false;
        if (entry.kind !== data.freakShowEvent) return finish(id, { ok: false, code: 'protocol', error: 'Unexpected action result kind.' });
        if (data.freakShowProtocol !== 1) return finish(id, { ok: false, code: 'protocol', error: 'Unsupported import protocol.' });
        var result = data.freakShowResult;
        if (!result || typeof result.success !== 'boolean' || typeof result.result !== 'string' || typeof data.freakShowImportVersion !== 'string') return finish(id, { ok: false, code: 'protocol', error: 'Malformed action result.' });
        var copy = Object.assign({}, result, { freakShowImportVersion: data.freakShowImportVersion, error: typeof result.error === 'string' ? result.error.slice(0, 500) : '' });
        return finish(id, { ok: result.success === true, code: 'result', data: copy, error: copy.error });
      }
      var entry = payload && pending[String(payload.id || '')];
      if (!entry || (payload.status !== 'ok' && payload.status !== 'error')) return false;
      if (payload.status === 'error') finish(String(payload.id), { ok: false, code: 'rejected', error: String(payload.error || payload.message || 'Action rejected.').slice(0, 500) });
      // An accepted DoAction only confirms queuing, not completion or delivery.
      return true;
    }
    function inspectActions(actions) {
      var generation = ++inspection;
      var active = Object.create(null);
      (Array.isArray(actions) ? actions : []).forEach(function (action) {
        if (!action || typeof action.name !== 'string') return;
        active[action.name] = active[action.name] === true || action.enabled !== false;
      });
      state.missing = required.filter(function (name) { return !Object.prototype.hasOwnProperty.call(active, name); });
      state.disabled = required.filter(function (name) { return active[name] === false; });
      state.version = ''; state.botVersion = ''; state.capabilities = [];
      if (!active['FreakShow - Integration Status']) { change(state.disabled.indexOf('FreakShow - Integration Status') >= 0 ? 'disabled' : 'old'); return; }
      change('checking');
      request('FreakShow - Integration Status', {}, 'integration.status', function (result) {
        if (generation !== inspection) return;
        if (!result.ok || !result.data || result.data.result !== 'ready') { change(result.code === 'protocol' ? 'unsupported' : 'unavailable'); return; }
        state.version = result.data.freakShowImportVersion;
        state.botVersion = typeof result.data.botVersion === 'string' ? result.data.botVersion.slice(0, 80) : '';
        state.capabilities = Array.isArray(result.data.capabilities) ? result.data.capabilities.filter(function (c) { return typeof c === 'string'; }).slice(0, 20) : [];
        change(state.capabilities.indexOf('chat-result-v1') < 0 || state.capabilities.indexOf('process-result-v1') < 0 ? 'unsupported' : state.missing.length || state.disabled.length ? 'incomplete' : 'ready');
      });
    }
    function disconnect() {
      inspection++;
      var ids = Object.keys(pending);
      state.version = ''; state.botVersion = ''; state.capabilities = []; state.missing = []; state.disabled = [];
      change('disconnected');
      ids.forEach(function (id) { finish(id, { ok: false, code: 'disconnected', error: 'Streamer.bot connection closed.' }); });
    }
    return { request: request, handle: handle, inspectActions: inspectActions, disconnect: disconnect, getState: snapshot };
  }
  return { createClient: createClient };
}));
