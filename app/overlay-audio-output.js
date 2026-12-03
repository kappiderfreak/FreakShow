(function () {
  'use strict';
  var location = window.location;
  var host = window.chrome && window.chrome.webview;
  if (!host || location.origin !== 'http://127.0.0.1:18081' || /[?&](?:outputViewer|satellite)=1(?:&|$)/.test(location.search)) return;
  var media = window.HTMLMediaElement && window.HTMLMediaElement.prototype;
  var mediaDevices = navigator.mediaDevices;
  var supported = !!(media && media.setSinkId && mediaDevices && mediaDevices.enumerateDevices);
  var devices = [];
  var target = '';
  var active = '';
  var failure = false;
  var discoveryState = '';
  var discoveryRequest = '';
  var updating = null;
  var mediaUpdates = new WeakMap();

  window.KappiOverlayAudio = {
    report: function () {
      return {
        supported: supported, devices: devices, activeDeviceId: active, failed: failure,
        discoveryState: discoveryState, discoveryRequest: discoveryRequest
      };
    }
  };
  if (!supported) return;

  function route(element) {
    var previous = mediaUpdates.get(element) || Promise.resolve();
    var next = previous.then(async function () {
      if (element.sinkId === active) return;
      try {
        await element.setSinkId(active);
      } catch (error) {
        failure = true;
        if (element.sinkId) {
          try { await element.setSinkId(''); } catch (fallbackError) {}
        }
      }
    });
    mediaUpdates.set(element, next);
    return next;
  }

  function withDeadline(promise, timeout) {
    return Promise.race([
      promise,
      new Promise(function (resolve, reject) {
        timeout.addEventListener('abort', function () { reject(timeout.reason); }, { once: true });
      })
    ]);
  }

  async function enumerateOutputs() {
    var available = await withDeadline(mediaDevices.enumerateDevices(), AbortSignal.timeout(2000));
    devices = available.filter(function (item) {
      return item.kind === 'audiooutput' && item.deviceId && item.deviceId !== 'default' && item.deviceId !== 'communications';
    }).map(function (item) { return { id: item.deviceId, label: item.label }; });
  }

  async function discoverOutputs(request) {
    if (!request || request === discoveryRequest || discoveryState === 'searching') return;
    discoveryRequest = request;
    if (document.visibilityState === 'hidden') {
      discoveryState = 'hidden';
      return;
    }
    discoveryState = 'searching';
    var stream;
    try {
      var timeout = AbortSignal.timeout(8000);
      var access = mediaDevices.getUserMedia({ audio: true, video: false }).then(function (input) {
        if (timeout.aborted) input.getTracks().forEach(function (track) { track.stop(); });
        return input;
      });
      stream = await withDeadline(access, timeout);
      await enumerateOutputs();
      discoveryState = 'done';
    } catch (error) {
      discoveryState = error.name === 'NotAllowedError' ? 'denied' :
        error.name === 'NotFoundError' ? 'no-input' : 'failed';
    } finally {
      if (stream) stream.getTracks().forEach(function (track) { track.stop(); });
    }
    // A scan can finish during the current poll. Apply the discovered devices
    // after that poll, without waiting for the next heartbeat interval.
    if (updating) await updating;
    await sync();
  }

  function sync() {
    if (updating) return updating;
    updating = (async function () {
      try {
        var response = await fetch('/audio-output-device', { cache: 'no-store', signal: AbortSignal.timeout(1500) });
        if (response.ok) {
          var config = await response.json();
          target = typeof config.deviceId === 'string' ? config.deviceId : '';
          if (typeof config.discoveryRequest === 'string') discoverOutputs(config.discoveryRequest);
        }
      } catch (error) {}
      if (discoveryState !== 'searching' && document.visibilityState !== 'hidden') {
        try { await enumerateOutputs(); } catch (error) {}
      }
      active = devices.some(function (device) { return device.id === target; }) ? target : '';
      failure = false;
      await Promise.all(Array.from(document.querySelectorAll('audio,video'), route));
    })().finally(function () { updating = null; });
    return updating;
  }

  var nativePlay = media.play;
  var initial = sync();
  media.play = function () {
    var element = this;
    var args = arguments;
    return initial.then(function () { return route(element); }).then(function () {
      return nativePlay.apply(element, args);
    });
  };
  window.setInterval(sync, 3000);
  mediaDevices.addEventListener('devicechange', sync);
})();
