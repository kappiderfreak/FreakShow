(function (root) {
  'use strict';
  var g = typeof globalThis !== 'undefined' ? globalThis : (root || {});
  var UUID = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
  var TOKEN = /^[0-9a-f]{64}$/i;
  var HEADER_SIZE = 64, MAX_WIDTH = 3840, MAX_HEIGHT = 2160, MAX_PIXELS = 8294400;
  var MAX_JPEG = 32 * 1048576, MAX_ALPHA = 9 * 1048576, MAX_PAYLOAD = 41 * 1048576;
  var REQUEST_TIMEOUT = 5000, WATCHDOG = 5000, RETRY_DELAY = 5000, STALE_DELAY = 2000, FRAME_FALLBACK = 250;
  var MAX_DRAW_FAILURES = 5;

  function invalid(message) { return new Error('FSV2: ' + message); }
  function isBytes(value) { return Object.prototype.toString.call(value) === '[object Uint8Array]'; }
  function hex8(value) { return ('00000000' + value.toString(16)).slice(-8); }
  function noop() {}

  function parseHeader(view) {
    var bytes;
    if (isBytes(view)) bytes = view;
    else if (Object.prototype.toString.call(view) === '[object DataView]') bytes = new Uint8Array(view.buffer, view.byteOffset, view.byteLength);
    else throw invalid('header must be a Uint8Array or DataView');
    if (bytes.length < HEADER_SIZE) throw invalid('header truncated');
    var dv = new DataView(bytes.buffer, bytes.byteOffset, HEADER_SIZE);
    if (dv.getUint32(0, true) !== 0x32565346) throw invalid('bad magic'); // "FSV2"
    if (dv.getUint16(4, true) !== 2) throw invalid('unsupported version');
    if (dv.getUint16(6, true) !== HEADER_SIZE) throw invalid('bad header size');
    var flags = dv.getUint32(8, true), width = dv.getUint32(12, true), height = dv.getUint32(16, true);
    var jpegLength = dv.getUint32(20, true), alphaLength = dv.getUint32(24, true), sequence = dv.getUint32(28, true);
    var timestamp = dv.getUint32(36, true) * 4294967296 + dv.getUint32(32, true);
    var epoch = hex8(dv.getUint32(44, true)) + ':' + hex8(dv.getUint32(40, true));
    var fpsNumerator = dv.getUint32(48, true), fpsDenominator = dv.getUint32(52, true), quality = dv.getUint32(56, true);
    if ((flags & ~1) !== 0) throw invalid('unknown flags');
    if (dv.getUint32(60, true) !== 0) throw invalid('reserved field set');
    if (width < 1 || width > MAX_WIDTH || height < 1 || height > MAX_HEIGHT || width * height > MAX_PIXELS) throw invalid('bad dimensions');
    if (jpegLength < 1 || jpegLength > MAX_JPEG) throw invalid('bad JPEG length');
    if (alphaLength > MAX_ALPHA || jpegLength + alphaLength > MAX_PAYLOAD) throw invalid('bad alpha length');
    if (((flags & 1) !== 0) !== (alphaLength > 0)) throw invalid('alpha flag and length disagree');
    if (fpsDenominator !== 1 || fpsNumerator < 1 || fpsNumerator > 240) throw invalid('bad frame rate');
    if (quality < 1 || quality > 100) throw invalid('bad quality');
    return {
      width: width, height: height, jpegLength: jpegLength, alphaLength: alphaLength, sequence: sequence,
      epoch: epoch, timestamp: timestamp, fps: fpsNumerator, quality: quality, flags: flags, hasAlpha: alphaLength > 0
    };
  }

  function createParser(onFrame) {
    if (typeof onFrame !== 'function') throw new TypeError('onFrame required');
    var head = new Uint8Array(HEADER_SIZE), headLength = 0, header = null, payload = null, filled = 0;
    var failure = null, finished = false;
    function abort(error) { failure = error; throw error; }
    function push(chunk) {
      if (failure) throw failure;
      if (finished) throw invalid('parser finished');
      if (!isBytes(chunk)) abort(new TypeError('chunk must be a Uint8Array'));
      var pos = 0, size = chunk.length, take;
      while (pos < size) {
        if (!header) {
          take = Math.min(HEADER_SIZE - headLength, size - pos);
          head.set(chunk.subarray(pos, pos + take), headLength);
          headLength += take; pos += take;
          if (headLength < HEADER_SIZE) continue;
          try { header = parseHeader(head); } catch (error) { abort(error); }
          payload = new Uint8Array(header.jpegLength + header.alphaLength); // single bounded allocation per frame
          filled = 0;
        } else {
          take = Math.min(payload.length - filled, size - pos);
          payload.set(chunk.subarray(pos, pos + take), filled);
          filled += take; pos += take;
        }
        if (header && filled === payload.length) {
          var frame = { header: header, jpeg: payload.subarray(0, header.jpegLength), alpha: payload.subarray(header.jpegLength) };
          header = null; payload = null; headLength = 0; filled = 0;
          try { onFrame(frame); } catch (error) { abort(error); }
        }
      }
    }
    function finish() {
      if (failure) throw failure;
      finished = true;
      if (header || headLength > 0) { failure = invalid('stream ended inside a frame'); throw failure; }
    }
    return { push: push, finish: finish };
  }

  function validateJpeg(jpeg, header) {
    if (!isBytes(jpeg)) throw invalid('JPEG must be a Uint8Array');
    var n = jpeg.length;
    if (n < 4 || jpeg[0] !== 0xFF || jpeg[1] !== 0xD8) throw invalid('JPEG start marker missing');
    if (jpeg[n - 2] !== 0xFF || jpeg[n - 1] !== 0xD9) throw invalid('JPEG end marker missing');
    if (header && header.jpegLength !== undefined && header.jpegLength !== n) throw invalid('JPEG length differs from header');
    var limit = n - 2, p = 2;
    for (;;) {
      if (p >= limit || jpeg[p] !== 0xFF) throw invalid('JPEG marker expected before frame header');
      while (p < limit && jpeg[p] === 0xFF) p++;
      if (p >= limit) throw invalid('JPEG truncated before frame header');
      var marker = jpeg[p++];
      if (marker === 0x01) continue;
      if (marker === 0x00 || marker === 0xD8 || (marker >= 0xD0 && marker <= 0xD7) || marker === 0xD9 || marker === 0xDA) throw invalid('JPEG scan before frame header');
      if (p + 2 > limit) throw invalid('JPEG segment truncated');
      var length = (jpeg[p] << 8) | jpeg[p + 1];
      if (length < 2 || p + length > limit) throw invalid('JPEG segment exceeds bounds');
      if (marker === 0xE1 && length >= 8 && jpeg[p + 2] === 0x45 && jpeg[p + 3] === 0x78 && jpeg[p + 4] === 0x69 && jpeg[p + 5] === 0x66) throw invalid('JPEG carries EXIF data');
      if (marker >= 0xC0 && marker <= 0xCF && marker !== 0xC4 && marker !== 0xC8 && marker !== 0xCC) {
        if (marker === 0xC2) throw invalid('progressive JPEG not supported');
        if (marker !== 0xC0) throw invalid('only baseline JPEG supported');
        if (length !== 17 || jpeg[p + 2] !== 8) throw invalid('JPEG must be 8-bit with three components');
        var height = (jpeg[p + 3] << 8) | jpeg[p + 4], width = (jpeg[p + 5] << 8) | jpeg[p + 6];
        if (jpeg[p + 7] !== 3) throw invalid('JPEG must have three components');
        if (width < 1 || width > MAX_WIDTH || height < 1 || height > MAX_HEIGHT || width * height > MAX_PIXELS) throw invalid('JPEG dimensions out of range');
        var ids = {};
        for (var i = 0; i < 3; i++) {
          var at = p + 8 + i * 3;
          if (jpeg[at + 1] !== 0x11) throw invalid('JPEG must not use chroma subsampling');
          if (ids[jpeg[at]]) throw invalid('JPEG component ids repeat');
          ids[jpeg[at]] = true;
        }
        if (header && (header.width !== width || header.height !== height)) throw invalid('JPEG dimensions differ from header');
        return { width: width, height: height, components: 3, precision: 8 };
      }
      p += length;
    }
  }

  // Inflates a zlib stream into exactly `expected` bytes; any further output cancels the stream.
  async function inflateAlpha(data, expected, Inflate) {
    if (!Inflate || typeof g.ReadableStream !== 'function') throw invalid('DecompressionStream unavailable');
    var source = new g.ReadableStream({ start: function (controller) { controller.enqueue(data); controller.close(); } });
    var reader = source.pipeThrough(new Inflate('deflate')).getReader();
    var out = new Uint8Array(expected), offset = 0;
    try {
      for (;;) {
        var step = await reader.read();
        if (step.done) break;
        if (offset + step.value.length > expected) throw invalid('alpha plane larger than frame');
        out.set(step.value, offset);
        offset += step.value.length;
      }
    } catch (error) {
      reader.cancel().catch(noop);
      throw error;
    }
    if (offset !== expected) throw invalid('alpha plane smaller than frame');
    return out;
  }

  function settle(promise) {
    return promise.then(function (value) { return { ok: true, value: value }; }, function (error) { return { ok: false, error: error }; });
  }

  var VERTEX = 'attribute vec2 p;varying vec2 t;void main(){t=vec2(p.x*0.5+0.5,0.5-p.y*0.5);gl_Position=vec4(p,0.0,1.0);}';
  var FRAGMENT = '#ifdef GL_FRAGMENT_PRECISION_HIGH\nprecision highp float;\n#else\nprecision mediump float;\n#endif\n' +
    'varying vec2 t;uniform sampler2D c;uniform sampler2D a;void main(){float al=texture2D(a,t).r;gl_FragColor=vec4(texture2D(c,t).rgb*al,al);}';

  function createRenderer(canvas, options) {
    options = options || {};
    if (!canvas || typeof canvas.getContext !== 'function') throw new TypeError('canvas required');
    var makeBitmap = options.createImageBitmap || (typeof g.createImageBitmap === 'function' ? function (blob, settings) { return g.createImageBitmap(blob, settings); } : null);
    var Inflate = options.DecompressionStream || g.DecompressionStream;
    var scheduleFrame = 'requestFrame' in options ? options.requestFrame : (typeof g.requestAnimationFrame === 'function' ? function (fn) { g.requestAnimationFrame(fn); } : null);
    var gl = null, ctx = null, gpu = null, version = 0, disposed = false;

    function compile(type, source) {
      var shader = gl.createShader(type);
      gl.shaderSource(shader, source);
      gl.compileShader(shader);
      if (!gl.getShaderParameter(shader, gl.COMPILE_STATUS)) { var log = gl.getShaderInfoLog(shader); gl.deleteShader(shader); throw new Error('WebGL shader failed: ' + log); }
      return shader;
    }
    function makeTexture(unit) {
      var texture = gl.createTexture();
      gl.activeTexture(gl.TEXTURE0 + unit);
      gl.bindTexture(gl.TEXTURE_2D, texture);
      gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.NEAREST);
      gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.NEAREST);
      gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE);
      gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
      return texture;
    }
    function initGl() {
      var vertex = compile(gl.VERTEX_SHADER, VERTEX), fragment = compile(gl.FRAGMENT_SHADER, FRAGMENT);
      var program = gl.createProgram();
      gl.attachShader(program, vertex); gl.attachShader(program, fragment); gl.linkProgram(program);
      if (!gl.getProgramParameter(program, gl.LINK_STATUS)) throw new Error('WebGL program failed: ' + gl.getProgramInfoLog(program));
      gl.useProgram(program);
      gl.uniform1i(gl.getUniformLocation(program, 'c'), 0);
      gl.uniform1i(gl.getUniformLocation(program, 'a'), 1);
      var buffer = gl.createBuffer(), place = gl.getAttribLocation(program, 'p');
      gl.bindBuffer(gl.ARRAY_BUFFER, buffer);
      gl.bufferData(gl.ARRAY_BUFFER, new Float32Array([-1, -1, 1, -1, -1, 1, 1, 1]), gl.STATIC_DRAW);
      gl.enableVertexAttribArray(place);
      gl.vertexAttribPointer(place, 2, gl.FLOAT, false, 0, 0);
      var color = makeTexture(0), alpha = makeTexture(1), opaque = makeTexture(1);
      gl.pixelStorei(gl.UNPACK_ALIGNMENT, 1);
      gl.texImage2D(gl.TEXTURE_2D, 0, gl.LUMINANCE, 1, 1, 0, gl.LUMINANCE, gl.UNSIGNED_BYTE, new Uint8Array([255]));
      gl.disable(gl.BLEND);
      return { program: program, shaders: [vertex, fragment], buffer: buffer, color: color, alpha: alpha, opaque: opaque };
    }
    function releaseGl() {
      if (!gl || !gpu || gl.isContextLost()) { gpu = null; return; }
      gl.deleteTexture(gpu.color); gl.deleteTexture(gpu.alpha); gl.deleteTexture(gpu.opaque);
      gl.deleteBuffer(gpu.buffer); gl.deleteProgram(gpu.program);
      gpu.shaders.forEach(function (shader) { gl.deleteShader(shader); });
      gpu = null;
    }
    function onLost(event) { if (event && event.preventDefault) event.preventDefault(); version++; gpu = null; }
    function onRestored() { if (disposed) return; try { gpu = initGl(); } catch (error) { gpu = null; } }

    if (options.context !== '2d') gl = canvas.getContext('webgl', { alpha: true, premultipliedAlpha: true, antialias: false, depth: false, stencil: false, preserveDrawingBuffer: false });
    if (gl) {
      gpu = initGl();
      if (canvas.addEventListener) { canvas.addEventListener('webglcontextlost', onLost); canvas.addEventListener('webglcontextrestored', onRestored); }
    } else {
      ctx = canvas.getContext('2d', { willReadFrequently: true });
      if (!ctx) throw new Error('No canvas context available');
    }

    function wipe() {
      if (gl) {
        if (gpu && !gl.isContextLost()) { gl.clearColor(0, 0, 0, 0); gl.clear(gl.COLOR_BUFFER_BIT); }
      } else if (ctx) ctx.clearRect(0, 0, canvas.width, canvas.height);
    }
    function resize(w, h) {
      if (canvas.width !== w) canvas.width = w;
      if (canvas.height !== h) canvas.height = h;
    }
    function paintGl(bitmap, alpha, w, h) {
      if (!gpu || gl.isContextLost()) throw new Error('WebGL context lost');
      resize(w, h);
      gl.viewport(0, 0, w, h);
      gl.pixelStorei(gl.UNPACK_ALIGNMENT, 1);
      gl.pixelStorei(gl.UNPACK_FLIP_Y_WEBGL, false);
      gl.pixelStorei(gl.UNPACK_PREMULTIPLY_ALPHA_WEBGL, false);
      gl.pixelStorei(gl.UNPACK_COLORSPACE_CONVERSION_WEBGL, gl.NONE);
      gl.activeTexture(gl.TEXTURE0);
      gl.bindTexture(gl.TEXTURE_2D, gpu.color);
      gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, bitmap);
      gl.activeTexture(gl.TEXTURE1);
      if (alpha) {
        gl.bindTexture(gl.TEXTURE_2D, gpu.alpha);
        gl.texImage2D(gl.TEXTURE_2D, 0, gl.LUMINANCE, w, h, 0, gl.LUMINANCE, gl.UNSIGNED_BYTE, alpha);
      } else gl.bindTexture(gl.TEXTURE_2D, gpu.opaque);
      gl.drawArrays(gl.TRIANGLE_STRIP, 0, 4);
    }
    function paint2d(bitmap, alpha, w, h) {
      resize(w, h);
      ctx.globalCompositeOperation = 'copy';
      ctx.drawImage(bitmap, 0, 0);
      if (!alpha) return;
      var image = ctx.getImageData(0, 0, w, h), pixels = image.data;
      for (var i = 0, j = 3; i < alpha.length; i++, j += 4) pixels[j] = alpha[i];
      ctx.putImageData(image, 0, 0);
    }
    function nextFrame() {
      if (!scheduleFrame) return Promise.resolve();
      return new Promise(function (resolve) {
        var done = false, timer = null;
        function finish() { if (done) return; done = true; if (timer !== null) g.clearTimeout(timer); resolve(); }
        timer = g.setTimeout(finish, FRAME_FALLBACK);
        scheduleFrame(finish);
      });
    }
    async function decodeJpeg(jpeg) {
      if (!makeBitmap) throw new Error('createImageBitmap unavailable');
      return makeBitmap(new g.Blob([jpeg], { type: 'image/jpeg' }), { premultiplyAlpha: 'none', colorSpaceConversion: 'none' });
    }

    // Resolves true once the frame was drawn, false when it was superseded, cleared or disposed meanwhile.
    async function draw(frame, isCurrent) {
      if (disposed) return false;
      var mine = ++version, bitmap = null;
      function alive() { return !disposed && version === mine && (!isCurrent || isCurrent() !== false); }
      try {
        var header = frame && frame.header;
        if (!header || !frame.jpeg || !frame.alpha) throw invalid('incomplete frame');
        validateJpeg(frame.jpeg, header);
        if (!isBytes(frame.alpha) || frame.alpha.length !== header.alphaLength) throw invalid('alpha payload differs from header');
        var w = header.width, h = header.height;
        var decoded = await Promise.all([
          settle(decodeJpeg(frame.jpeg)),
          settle(frame.alpha.length ? inflateAlpha(frame.alpha, w * h, Inflate) : Promise.resolve(null))
        ]);
        if (decoded[0].ok) bitmap = decoded[0].value;
        if (!decoded[0].ok) throw decoded[0].error;
        if (!decoded[1].ok) throw decoded[1].error;
        if (!alive()) return false;
        if (bitmap.width !== w || bitmap.height !== h) throw invalid('decoded size differs from header');
        await nextFrame();
        if (!alive()) return false;
        if (gl) paintGl(bitmap, decoded[1].value, w, h); else paint2d(bitmap, decoded[1].value, w, h);
        return true;
      } catch (error) {
        if (alive()) wipe();
        throw error;
      } finally {
        if (bitmap && typeof bitmap.close === 'function') bitmap.close();
      }
    }
    function clear() { if (disposed) return; version++; wipe(); }
    function dispose() {
      if (disposed) return;
      wipe();
      disposed = true; version++;
      if (gl && canvas.removeEventListener) { canvas.removeEventListener('webglcontextlost', onLost); canvas.removeEventListener('webglcontextrestored', onRestored); }
      releaseGl();
    }
    return { draw: draw, clear: clear, dispose: dispose, mode: gl ? 'webgl' : '2d' };
  }

  function newer(next, last) {
    var distance = (next - last) >>> 0;
    return distance !== 0 && distance < 0x80000000;
  }

  function streamTarget(session, scene, page) {
    if (!session || typeof session.url !== 'string' || !TOKEN.test(session.token || '')) throw invalid('bad session answer');
    var url = new URL(session.url, page.href);
    var sameHost = url.hostname === page.hostname && (url.protocol === 'https:' || page.protocol !== 'https:');
    if ((url.protocol !== 'http:' && url.protocol !== 'https:') || url.username || url.password || url.search || url.hash || !sameHost || url.pathname.toLowerCase() !== '/stream/' + scene) throw invalid('session points to an unexpected stream');
    return url.href;
  }

  function start(options) {
    options = options || {};
    var scene = String(options.scene || '').toLowerCase();
    var onFrame = typeof options.onFrame === 'function' ? options.onFrame : noop;
    var onState = typeof options.onState === 'function' ? options.onState : noop;
    var doc = options.document || g.document || null;
    var host = options.host || (typeof g.addEventListener === 'function' ? g : null);
    var page = options.location || g.location;
    var fetcher = options.fetch || (typeof g.fetch === 'function' ? function (url, init) { return g.fetch(url, init); } : null);
    var timers = options.timers || { setTimeout: function (fn, ms) { return g.setTimeout(fn, ms); }, clearTimeout: function (id) { g.clearTimeout(id); } };
    var state = null, stopped = false, paused = false, conn = null, retryTimer = null, staleTimer = null, renderer = null;

    function setState(next) {
      if (state === next) return;
      state = next;
      try { onState(next); } catch (error) { /* a failing observer must not break the stream */ }
    }
    if (!UUID.test(scene) || !fetcher || !page) { setState('stalled'); return { stop: noop }; }
    var ownRenderer = !options.renderer;
    try { renderer = options.renderer || createRenderer(options.canvas, options.rendererOptions); } catch (error) { setState('stalled'); return { stop: noop }; }

    function hidden() { return !!doc && doc.visibilityState === 'hidden'; }
    function clearStale() { if (staleTimer !== null) { timers.clearTimeout(staleTimer); staleTimer = null; } }
    function armStale() {
      if (staleTimer !== null) return;
      staleTimer = timers.setTimeout(function () { staleTimer = null; renderer.clear(); }, STALE_DELAY);
    }
    function teardown() {
      if (retryTimer !== null) { timers.clearTimeout(retryTimer); retryTimer = null; }
      if (!conn) return;
      var old = conn;
      conn = null; old.dead = true; old.pending = null;
      if (old.timer !== null) { timers.clearTimeout(old.timer); old.timer = null; }
      try { old.ctl.abort(); } catch (error) { /* already aborted */ }
    }
    function arm(c, ms, reason) {
      if (c.dead) return;
      if (c.timer !== null) timers.clearTimeout(c.timer);
      c.timer = timers.setTimeout(function () { c.timer = null; fail(c, new Error(reason)); }, ms);
    }
    function fail(c, error) {
      if (c.dead) return;
      teardown();
      setState('stalled');
      armStale();
      retryTimer = timers.setTimeout(function () { retryTimer = null; connect(); }, RETRY_DELAY);
    }
    function pause() {
      if (paused || stopped) return;
      paused = true;
      teardown(); clearStale();
      renderer.clear();
      setState('paused');
    }
    function resume() {
      if (!paused || stopped || hidden()) return;
      paused = false;
      connect();
    }
    function finish() {
      if (stopped) return;
      stopped = true;
      teardown(); clearStale();
      if (doc && doc.removeEventListener) doc.removeEventListener('visibilitychange', onVisibility);
      if (host && host.removeEventListener) { host.removeEventListener('pagehide', pause); host.removeEventListener('pageshow', resume); }
      if (ownRenderer) renderer.dispose(); else renderer.clear();
    }
    function onVisibility() { if (hidden()) pause(); else resume(); }

    function shown(c, frame) {
      c.failures = 0;
      clearStale();
      setState('live');
      var header = frame.header;
      try { onFrame({ header: header, width: header.width, height: header.height, sequence: header.sequence, epoch: header.epoch, hasAlpha: header.hasAlpha, mode: renderer.mode }); } catch (error) { /* observer error */ }
    }
    async function drawLoop(c, frame) {
      c.busy = true;
      var current = function () { return !c.dead; };
      while (frame && !c.dead) {
        var presented = false, failure = null;
        try { presented = await renderer.draw(frame, current); } catch (error) { failure = error; }
        if (c.dead) return;
        if (failure) {
          renderer.clear();
          setState('stalled');
          if (++c.failures >= MAX_DRAW_FAILURES) { fail(c, failure); return; }
        } else if (presented) shown(c, frame);
        frame = c.pending; c.pending = null;
      }
      c.busy = false;
    }
    function accept(c, frame) {
      if (c.dead) return;
      arm(c, WATCHDOG, 'no frames');
      var header = frame.header;
      if (c.epoch === header.epoch && !newer(header.sequence, c.sequence)) return;
      c.epoch = header.epoch; c.sequence = header.sequence;
      if (c.busy) c.pending = frame; else drawLoop(c, frame);
    }

    async function fetchSession(c) {
      var response = await fetcher('/obs/session?scene=' + scene, { cache: 'no-store', credentials: 'same-origin', signal: c.ctl.signal });
      // 503 and every other failure retry later; only an explicit {protocol:1} answer means legacy.
      if (!response.ok) throw new Error('session answer ' + response.status);
      var text = await response.text();
      if (text.length > 8192) throw new Error('session answer too large');
      return JSON.parse(text);
    }
    async function run(c) {
      try {
        arm(c, REQUEST_TIMEOUT, 'session timeout');
        var session = await fetchSession(c);
        if (c.dead) return;
        if (session && session.protocol === 1) { teardown(); setState('legacy'); finish(); return; }
        if (!session || session.protocol !== 2) throw new Error('unknown session protocol');
        var address = streamTarget(session, scene, page);
        arm(c, REQUEST_TIMEOUT, 'stream timeout');
        var response = await fetcher(address, {
          method: 'GET', headers: { Authorization: 'Bearer ' + session.token }, cache: 'no-store', credentials: 'omit',
          mode: 'cors', redirect: 'error', referrerPolicy: 'no-referrer', signal: c.ctl.signal
        });
        if (c.dead) return;
        var type = response.headers && response.headers.get ? response.headers.get('content-type') || '' : '';
        if (!response.ok || !response.body || type.toLowerCase().indexOf('application/x-freakshow-frames') !== 0) throw new Error('unexpected stream answer');
        arm(c, WATCHDOG, 'no frames');
        var parser = createParser(function (frame) { accept(c, frame); });
        var reader = response.body.getReader();
        for (;;) {
          var step = await reader.read();
          if (c.dead) return;
          if (step.done) break;
          parser.push(step.value);
        }
        parser.finish();
        throw new Error('stream closed');
      } catch (error) {
        fail(c, error);
      }
    }
    function connect() {
      teardown();
      if (stopped || paused) return;
      var c = { dead: false, ctl: new g.AbortController(), timer: null, busy: false, pending: null, epoch: null, sequence: 0, failures: 0 };
      conn = c;
      if (state === null || state === 'paused') setState('waiting');
      run(c);
    }

    if (doc && doc.addEventListener) doc.addEventListener('visibilitychange', onVisibility);
    if (host && host.addEventListener) { host.addEventListener('pagehide', pause); host.addEventListener('pageshow', resume); }
    if (hidden()) { paused = true; setState('paused'); } else connect();
    return { stop: finish };
  }

  var api = { parseHeader: parseHeader, createParser: createParser, validateJpeg: validateJpeg, createRenderer: createRenderer, start: start };
  if (typeof module !== 'undefined' && module.exports) module.exports = api;
  if (root) root.FreakShowObsLive = api;
})(typeof window === 'undefined' ? null : window);
