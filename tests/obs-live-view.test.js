const test = require('node:test'), assert = require('node:assert/strict'), zlib = require('node:zlib');
const api = require('../app/obs-live-view.js');

const MiB = 1048576;
const SCENE = '00000000-0000-0000-0000-000000000001';
const TOKEN = 'ab'.repeat(32);

function concat(...parts) {
  const out = new Uint8Array(parts.reduce((n, p) => n + p.length, 0));
  let offset = 0;
  for (const part of parts) { out.set(part, offset); offset += part.length; }
  return out;
}
function header(o = {}) {
  const v = { magic: 'FSV2', version: 2, size: 64, flags: 0, width: 4, height: 2, jpegLength: 100, alphaLength: 0, sequence: 1, tsLow: 5, tsHigh: 0, epochLow: 7, epochHigh: 1, fps: 30, den: 1, quality: 95, reserved: 0, ...o };
  const b = Buffer.alloc(64);
  b.write(v.magic, 0, 'latin1');
  b.writeUInt16LE(v.version, 4); b.writeUInt16LE(v.size, 6);
  [v.flags, v.width, v.height, v.jpegLength, v.alphaLength, v.sequence, v.tsLow, v.tsHigh, v.epochLow, v.epochHigh, v.fps, v.den, v.quality, v.reserved]
    .forEach((value, i) => b.writeUInt32LE(value, 8 + i * 4));
  return new Uint8Array(b);
}
function jpeg({ width = 4, height = 2, marker = 0xC0, comps = 3, sampling = 0x11, precision = 8, extra = [] } = {}) {
  const sof = [0xFF, marker, 0, 8 + 3 * comps, precision, height >> 8, height & 255, width >> 8, width & 255, comps];
  for (let i = 0; i < comps; i++) sof.push(i + 1, sampling, 0);
  return Uint8Array.from([0xFF, 0xD8, ...extra, ...sof, 0xFF, 0xDA, 0, 12, 3, 1, 0, 2, 0, 3, 0, 0, 63, 0, 1, 2, 3, 0xFF, 0xD9]);
}
function packet({ sequence = 1, epochLow = 1, epochHigh = 0, width = 4, height = 2, alpha = null, rawAlpha = null, jpegOptions = {} } = {}) {
  const j = jpeg({ width, height, ...jpegOptions });
  const a = rawAlpha || (alpha ? Uint8Array.from(zlib.deflateSync(Buffer.from(alpha))) : new Uint8Array(0));
  return concat(header({ width, height, jpegLength: j.length, alphaLength: a.length, flags: a.length ? 1 : 0, sequence, epochLow, epochHigh }), j, a);
}
function frameOf(bytes) {
  let out = null;
  const parser = api.createParser(f => { out = f; });
  parser.push(bytes); parser.finish();
  return out;
}
const flush = async () => { for (let i = 0; i < 12; i++) await new Promise(r => setImmediate(r)); };

test('parseHeader reads every field from Uint8Array and offset DataView', () => {
  const h = header({ flags: 1, alphaLength: 9, jpegLength: 50, width: 3840, height: 2160, sequence: 0xFFFFFFFF, tsHigh: 1, tsLow: 5, fps: 60, quality: 100 });
  const expected = { width: 3840, height: 2160, jpegLength: 50, alphaLength: 9, sequence: 0xFFFFFFFF, epoch: '00000001:00000007', timestamp: 4294967301, fps: 60, quality: 100, flags: 1 };
  const fields = parsed => Object.fromEntries(Object.keys(expected).map(k => [k, parsed[k]]));
  assert.deepEqual(fields(api.parseHeader(h)), expected);
  const padded = new Uint8Array(80); padded.set(h, 10);
  assert.deepEqual(fields(api.parseHeader(new DataView(padded.buffer, 10, 64))), expected);
  assert.deepEqual(fields(api.parseHeader(Buffer.from(h))), expected);
});

test('parseHeader accepts the documented maximum sizes and 64-bit epochs compare as strings', () => {
  const max = api.parseHeader(header({ flags: 1, jpegLength: 32 * MiB, alphaLength: 9 * MiB }));
  assert.equal(max.jpegLength + max.alphaLength, 41 * MiB);
  const a = api.parseHeader(header({ epochHigh: 0xFFFFFFFF, epochLow: 1 })), b = api.parseHeader(header({ epochHigh: 0xFFFFFFFF, epochLow: 1 })), c = api.parseHeader(header({ epochHigh: 0xFFFFFFFE, epochLow: 1 }));
  assert.equal(a.epoch, b.epoch);
  assert.notEqual(a.epoch, c.epoch);
});

test('parseHeader rejects malformed or out-of-contract headers', () => {
  const bad = {
    magic: { magic: 'FSV1' }, version: { version: 1 }, headerSize: { size: 32 }, unknownFlag: { flags: 2 }, alphaPlusUnknownFlag: { flags: 3, alphaLength: 5 },
    reserved: { reserved: 1 }, widthZero: { width: 0 }, widthTooLarge: { width: 3841 }, heightZero: { height: 0 }, heightTooLarge: { height: 2161 },
    jpegZero: { jpegLength: 0 }, jpegTooLarge: { jpegLength: 32 * MiB + 1 }, alphaTooLarge: { flags: 1, alphaLength: 9 * MiB + 1 },
    flagWithoutAlpha: { flags: 1, alphaLength: 0 }, alphaWithoutFlag: { flags: 0, alphaLength: 5 },
    denominator: { den: 2 }, denominatorZero: { den: 0 }, fpsZero: { fps: 0 }, fpsTooHigh: { fps: 241 }, qualityZero: { quality: 0 }, qualityTooHigh: { quality: 101 }
  };
  for (const [name, override] of Object.entries(bad)) assert.throws(() => api.parseHeader(header(override)), /FSV2/, name);
  assert.throws(() => api.parseHeader(header().subarray(0, 63)), /truncated/);
  assert.throws(() => api.parseHeader('FSV2'), /Uint8Array/);
  assert.throws(() => api.parseHeader(header().buffer), /Uint8Array/);
});

test('parser reassembles frames from arbitrary fragments without keeping the input chunks', () => {
  const p1 = packet({ sequence: 1, alpha: [0, 1, 2, 3, 4, 5, 6, 7] }), p2 = packet({ sequence: 2 });
  const h1 = api.parseHeader(p1);
  const patterns = [[1], [3, 5, 64, 1], [p1.length + p2.length], [63, 1, 65], [7, 13, 29, 64], [64, 1000]];
  for (const pattern of patterns) {
    const stream = concat(p1, p2), frames = [];
    const parser = api.createParser(f => frames.push(f));
    let pos = 0, i = 0;
    while (pos < stream.length) {
      const n = Math.min(pattern[i++ % pattern.length], stream.length - pos);
      parser.push(stream.subarray(pos, pos + n));
      pos += n;
    }
    parser.finish();
    stream.fill(0);
    assert.equal(frames.length, 2, pattern.join(','));
    assert.deepEqual(frames.map(f => f.header.sequence), [1, 2]);
    assert.deepEqual([...frames[0].jpeg], [...p1.subarray(64, 64 + h1.jpegLength)]);
    assert.deepEqual([...frames[0].alpha], [...p1.subarray(64 + h1.jpegLength)]);
    assert.equal(frames[0].jpeg.buffer, frames[0].alpha.buffer);
    assert.equal(frames[0].jpeg.buffer.byteLength, h1.jpegLength + h1.alphaLength);
    assert.equal(frames[1].alpha.length, 0);
    assert.equal(frames[0].jpeg.length, h1.jpegLength);
  }
});

test('parser finish rejects truncated streams and accepts clean boundaries', () => {
  const p = packet({ sequence: 1 });
  const clean = api.createParser(() => {});
  clean.finish();
  const whole = api.createParser(() => {});
  whole.push(p); whole.finish();
  for (const cut of [10, 64, 64 + 5, p.length - 1]) {
    const parser = api.createParser(() => assert.fail('no complete frame expected'));
    parser.push(p.subarray(0, cut));
    assert.throws(() => parser.finish(), /inside a frame/, String(cut));
  }
});

test('parser fails permanently on an invalid header and never reaches payload allocation', () => {
  let frames = 0;
  const parser = api.createParser(() => { frames++; });
  assert.throws(() => parser.push(header({ jpegLength: 32 * MiB + 1 })), /bad JPEG length/);
  assert.throws(() => parser.push(packet()), /bad JPEG length/);
  assert.throws(() => parser.finish(), /bad JPEG length/);
  assert.equal(frames, 0);
  assert.throws(() => api.createParser(() => {}).push(new ArrayBuffer(64)), /Uint8Array/);
});

test('validateJpeg accepts a baseline 4:4:4 RGB JPEG and tolerates fill bytes and APP0', () => {
  const h = api.parseHeader(header({ width: 4, height: 2, jpegLength: jpeg().length }));
  assert.deepEqual(api.validateJpeg(jpeg(), h), { width: 4, height: 2, components: 3, precision: 8 });
  assert.equal(api.validateJpeg(jpeg({ extra: [0xFF] })).width, 4);
  assert.equal(api.validateJpeg(jpeg({ extra: [0xFF, 0xE0, 0, 16, 74, 70, 73, 70, 0, 1, 1, 0, 0, 1, 0, 1, 0, 0] })).height, 2);
});

test('validateJpeg rejects unsupported, inconsistent or out-of-bounds JPEG data before decoding', () => {
  const ok = jpeg();
  const cases = {
    noStart: Uint8Array.from([1, 2, ...ok.subarray(2)]),
    noEnd: ok.subarray(0, ok.length - 1),
    tooShort: Uint8Array.from([0xFF, 0xD8, 0xFF]),
    progressive: jpeg({ marker: 0xC2 }),
    lossless: jpeg({ marker: 0xC3 }),
    extendedSequential: jpeg({ marker: 0xC1 }),
    grayscale: jpeg({ comps: 1 }),
    subsampled: jpeg({ sampling: 0x22 }),
    twelveBit: jpeg({ precision: 12 }),
    zeroHeight: jpeg({ height: 0 }),
    tooWide: jpeg({ width: 3841 }),
    exif: jpeg({ extra: [0xFF, 0xE1, 0, 8, 0x45, 0x78, 0x69, 0x66, 0, 0] }),
    scanFirst: Uint8Array.from([0xFF, 0xD8, 0xFF, 0xDA, 0, 12, 3, 1, 0, 2, 0, 3, 0, 0, 63, 0, 0xFF, 0xD9]),
    segmentPastEnd: Uint8Array.from([0xFF, 0xD8, 0xFF, 0xE0, 0x7F, 0xFF, 0, 0, 0xFF, 0xD9]),
    segmentTooSmall: Uint8Array.from([0xFF, 0xD8, 0xFF, 0xE0, 0, 1, 0, 0, 0xFF, 0xD9]),
    garbageAfterStart: Uint8Array.from([0xFF, 0xD8, 1, 2, 3, 4, 0xFF, 0xD9])
  };
  for (const [name, bytes] of Object.entries(cases)) assert.throws(() => api.validateJpeg(bytes), /FSV2/, name);
  assert.throws(() => api.validateJpeg(ok, { width: 5, height: 2 }), /differ from header/);
  assert.throws(() => api.validateJpeg(ok, { width: 4, height: 3 }), /differ from header/);
  assert.throws(() => api.validateJpeg(ok, { width: 4, height: 2, jpegLength: ok.length + 1 }), /length/);
  assert.throws(() => api.validateJpeg('jpeg'), /Uint8Array/);
});

// ---- renderer with fake GL / 2D contexts ----
function fakeGl() {
  const calls = [], consts = {};
  let next = 1;
  const base = { isContextLost: () => false, getShaderParameter: () => true, getProgramParameter: () => true, getAttribLocation: () => 0 };
  const gl = new Proxy(base, {
    get(target, name) {
      if (typeof name !== 'string') return undefined;
      if (name in target) return target[name];
      if (/^[A-Z][A-Z0-9_]*$/.test(name)) return consts[name] ?? (consts[name] = 0x1000 + next++);
      return (...args) => {
        const result = name.startsWith('create') ? { kind: name } : undefined;
        calls.push({ name, args, result });
        return result;
      };
    }
  });
  return { gl, calls };
}
function fakeCanvas(contexts) {
  const canvas = { width: 300, height: 150, requested: [], getContext(type, attrs) { canvas.requested.push({ type, attrs }); return contexts[type] || null; }, addEventListener() {}, removeEventListener() {} };
  return canvas;
}
function bitmaps(w, h, defer = false) {
  const f = { calls: [], made: [], gates: [], fn(blob, options) {
    f.calls.push({ blob, options });
    const bitmap = { width: w, height: h, closed: 0, close() { bitmap.closed++; } };
    f.made.push(bitmap);
    return defer ? new Promise(resolve => f.gates.push(() => resolve(bitmap))) : Promise.resolve(bitmap);
  } };
  return f;
}
const names = list => list.map(c => c.name);
function glRenderer(w = 3, h = 2, defer = false) {
  const { gl, calls } = fakeGl(), canvas = fakeCanvas({ webgl: gl }), f = bitmaps(w, h, defer);
  const renderer = api.createRenderer(canvas, { createImageBitmap: f.fn, requestFrame: fn => fn() });
  return { gl, calls, canvas, f, renderer };
}

test('WebGL renderer uploads JPEG and straight alpha with alignment 1 and draws premultiplied output', async () => {
  const { gl, calls, canvas, f, renderer } = glRenderer();
  assert.equal(renderer.mode, 'webgl');
  assert.equal(canvas.requested[0].attrs.premultipliedAlpha, true);
  assert.equal(canvas.requested[0].attrs.preserveDrawingBuffer, false);
  assert.ok(calls.some(c => c.name === 'shaderSource' && /\*al/.test(c.args[1])), 'shader multiplies rgb by alpha');
  const alpha = [0, 51, 102, 153, 204, 255], before = calls.length;
  assert.equal(await renderer.draw(frameOf(packet({ width: 3, height: 2, alpha }))), true);
  const used = calls.slice(before);
  assert.deepEqual(f.calls[0].options, { premultiplyAlpha: 'none', colorSpaceConversion: 'none' });
  assert.equal(f.calls[0].blob.type, 'image/jpeg');
  assert.deepEqual([canvas.width, canvas.height], [3, 2]);
  const rgb = used.find(c => c.name === 'texImage2D' && c.args.length === 6), plane = used.find(c => c.name === 'texImage2D' && c.args.length === 9);
  assert.equal(rgb.args[5], f.made[0]);
  assert.deepEqual([rgb.args[2], rgb.args[3]], [gl.RGBA, gl.RGBA]);
  assert.deepEqual([plane.args[2], plane.args[3], plane.args[4], plane.args[6]], [gl.LUMINANCE, 3, 2, gl.LUMINANCE]);
  assert.deepEqual([...plane.args[8]], alpha);
  const align = used.findIndex(c => c.name === 'pixelStorei' && c.args[0] === gl.UNPACK_ALIGNMENT && c.args[1] === 1);
  assert.ok(align >= 0 && align < used.indexOf(rgb));
  for (const key of ['UNPACK_FLIP_Y_WEBGL', 'UNPACK_PREMULTIPLY_ALPHA_WEBGL']) assert.ok(used.some(c => c.name === 'pixelStorei' && c.args[0] === gl[key] && c.args[1] === false), key);
  assert.ok(used.some(c => c.name === 'viewport' && c.args.join() === '0,0,3,2'));
  assert.equal(names(used).filter(n => n === 'drawArrays').length, 1);
  assert.equal(f.made[0].closed, 1);
});

test('fully opaque frames use the constant 255 alpha texture and skip decompression', async () => {
  const { gl, calls, f, renderer } = glRenderer(4, 2);
  const textures = calls.filter(c => c.name === 'createTexture').map(c => c.result);
  const constant = calls.find(c => c.name === 'texImage2D' && c.args.length === 9);
  assert.deepEqual([constant.args[3], constant.args[4], [...constant.args[8]]], [1, 1, [255]]);
  const before = calls.length;
  assert.equal(await renderer.draw(frameOf(packet({ width: 4, height: 2 }))), true);
  const used = calls.slice(before);
  assert.equal(used.filter(c => c.name === 'texImage2D' && c.args.length === 9).length, 0);
  const lastBind = used.filter(c => c.name === 'bindTexture' && c.args[1]).pop();
  assert.equal(lastBind.args[1], textures[2]);
  assert.equal(f.made[0].closed, 1);
});

test('presentation happens in the animation-frame callback, not before', async () => {
  const { gl, calls } = fakeGl(), canvas = fakeCanvas({ webgl: gl }), f = bitmaps(4, 2);
  let callback = null;
  const renderer = api.createRenderer(canvas, { createImageBitmap: f.fn, requestFrame: fn => { callback = fn; } });
  let done = false;
  const pending = renderer.draw(frameOf(packet())).then(v => { done = v; });
  await flush();
  assert.equal(done, false);
  assert.ok(!names(calls).includes('drawArrays'));
  callback();
  await pending;
  assert.equal(done, true);
  assert.ok(names(calls).includes('drawArrays'));
});

test('wrong alpha planes clear the canvas, are never drawn opaque and release the bitmap', async () => {
  const bad = {
    inflationBomb: Uint8Array.from(zlib.deflateSync(Buffer.alloc(4 * MiB))),
    tooShort: Uint8Array.from(zlib.deflateSync(Buffer.from([1, 2, 3, 4, 5]))),
    garbage: Uint8Array.from([0x78, 0x9c, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10]),
    truncated: Uint8Array.from(zlib.deflateSync(Buffer.from([1, 2, 3, 4, 5, 6]))).subarray(0, 6)
  };
  for (const [name, rawAlpha] of Object.entries(bad)) {
    const { calls, f, renderer } = glRenderer(3, 2), before = calls.length;
    await assert.rejects(renderer.draw(frameOf(packet({ width: 3, height: 2, rawAlpha }))), Error, name);
    const used = names(calls.slice(before));
    assert.ok(!used.includes('drawArrays'), name);
    assert.ok(used.includes('clear'), name);
    assert.equal(f.made[0].closed, 1, name);
  }
  assert.ok(bad.inflationBomb.length < 100 * 1024, 'bomb stays tiny while inflating far beyond the frame');
});

test('invalid JPEG metadata is rejected before the browser decoder is invoked', async () => {
  const { f, renderer } = glRenderer(4, 2);
  await assert.rejects(renderer.draw(frameOf(packet({ jpegOptions: { marker: 0xC2 } }))), /progressive/);
  await assert.rejects(renderer.draw(frameOf(packet({ jpegOptions: { sampling: 0x22 } }))), /subsampling/);
  assert.equal(f.calls.length, 0);
  const mismatch = frameOf(packet());
  mismatch.alpha = new Uint8Array(3);
  await assert.rejects(renderer.draw(mismatch), /alpha payload/);
  assert.equal(f.calls.length, 0);
});

test('a decoded bitmap with different dimensions is rejected and closed', async () => {
  const { calls, f, renderer } = glRenderer(2, 4);
  await assert.rejects(renderer.draw(frameOf(packet({ width: 4, height: 2 }))), /decoded size/);
  assert.equal(f.made[0].closed, 1);
  assert.ok(!names(calls).includes('drawArrays'));
});

test('only the newest overlapping draw is presented and every bitmap is closed', async () => {
  const { calls, f, renderer } = glRenderer(4, 2, true);
  const first = renderer.draw(frameOf(packet({ sequence: 1 }))), second = renderer.draw(frameOf(packet({ sequence: 2 })));
  await flush();
  f.gates.forEach(open => open());
  assert.equal(await first, false);
  assert.equal(await second, true);
  assert.deepEqual(f.made.map(b => b.closed), [1, 1]);
  assert.equal(names(calls).filter(n => n === 'drawArrays').length, 1);
});

test('guard callback, clear and dispose discard late draws and dispose frees GL resources', async () => {
  const { calls, f, renderer } = glRenderer(4, 2, true);
  const guarded = renderer.draw(frameOf(packet()), () => false);
  const cleared = renderer.draw(frameOf(packet({ sequence: 2 })));
  renderer.clear();
  await flush();
  f.gates.forEach(open => open());
  assert.equal(await guarded, false);
  assert.equal(await cleared, false);
  const inflight = renderer.draw(frameOf(packet({ sequence: 3 })));
  await flush();
  renderer.dispose();
  f.gates[2]();
  assert.equal(await inflight, false);
  assert.deepEqual(f.made.map(b => b.closed), [1, 1, 1]);
  const used = names(calls);
  assert.equal(used.filter(n => n === 'drawArrays').length, 0);
  assert.equal(used.filter(n => n === 'deleteTexture').length, 3);
  for (const n of ['deleteBuffer', 'deleteProgram']) assert.equal(used.filter(x => x === n).length, 1, n);
  assert.equal(used.filter(n => n === 'deleteShader').length, 2);
  assert.equal(await renderer.draw(frameOf(packet())), false);
  renderer.dispose(); renderer.clear();
});

test('2D fallback writes the decoded alpha plane into the canvas pixels', async () => {
  const log = [];
  const ctx = {
    globalCompositeOperation: 'source-over',
    drawImage: (b, x, y) => log.push(['drawImage', b, x, y, ctx.globalCompositeOperation]),
    getImageData: (x, y, w, h) => { log.push(['getImageData', w, h]); return { data: new Uint8ClampedArray(w * h * 4).fill(200) }; },
    putImageData: image => log.push(['putImageData', image]),
    clearRect: () => log.push(['clearRect'])
  };
  const canvas = fakeCanvas({ webgl: null, '2d': ctx }), f = bitmaps(3, 2);
  const renderer = api.createRenderer(canvas, { createImageBitmap: f.fn, requestFrame: null });
  assert.equal(renderer.mode, '2d');
  const alpha = [0, 10, 20, 30, 40, 255];
  assert.equal(await renderer.draw(frameOf(packet({ width: 3, height: 2, alpha }))), true);
  const put = log.find(e => e[0] === 'putImageData')[1].data;
  assert.deepEqual(alpha.map((_, i) => put[i * 4 + 3]), alpha);
  assert.deepEqual([...put.slice(0, 3)], [200, 200, 200]);
  assert.equal(log.find(e => e[0] === 'drawImage')[4], 'copy');
  log.length = 0;
  assert.equal(await renderer.draw(frameOf(packet({ width: 3, height: 2 }))), true);
  assert.deepEqual(log.map(e => e[0]), ['drawImage']);
  assert.deepEqual([f.made[0].closed, f.made[1].closed], [1, 1]);
  await assert.rejects(renderer.draw(frameOf(packet({ width: 3, height: 2, rawAlpha: Uint8Array.from([1, 2, 3, 4, 5, 6, 7]) }))));
  assert.equal(log.at(-1)[0], 'clearRect');
  assert.throws(() => api.createRenderer(fakeCanvas({})), /context/);
});

// ---- start(): session, stream, visibility, reconnect ----
function timers() {
  let now = 0, id = 0;
  const queue = new Map();
  return {
    setTimeout(fn, ms) { queue.set(++id, { at: now + ms, fn }); return id; },
    clearTimeout(i) { queue.delete(i); },
    advance(ms) {
      const end = now + ms;
      for (;;) {
        let best = null;
        for (const entry of queue) if (entry[1].at <= end && (!best || entry[1].at < best[1].at)) best = entry;
        if (!best) break;
        queue.delete(best[0]); now = Math.max(now, best[1].at); best[1].fn();
      }
      now = end;
    }
  };
}
function events() {
  const map = {};
  return {
    addEventListener(type, fn) { (map[type] = map[type] || new Set()).add(fn); },
    removeEventListener(type, fn) { if (map[type]) map[type].delete(fn); },
    fire(type) { for (const fn of [...(map[type] || [])]) fn({ type }); },
    count() { return Object.values(map).reduce((n, s) => n + s.size, 0); }
  };
}
function makeStream(signal) {
  const chunks = [];
  let waiter = null, closed = false, failure = null;
  const wake = () => { if (waiter) { const w = waiter; waiter = null; w(); } };
  signal.addEventListener('abort', () => { failure = Object.assign(new Error('aborted'), { name: 'AbortError' }); wake(); });
  const read = () => new Promise((resolve, reject) => {
    const attempt = () => {
      if (failure) return reject(failure);
      if (chunks.length) return resolve({ done: false, value: chunks.shift() });
      if (closed) return resolve({ done: true });
      waiter = attempt;
    };
    attempt();
  });
  return { push(bytes) { chunks.push(bytes); wake(); }, close() { closed = true; wake(); }, body: { getReader: () => ({ read }) } };
}
const json = (status, body) => ({ ok: status >= 200 && status < 300, status, text: async () => JSON.stringify(body) });
const session = (extra = {}) => json(200, { protocol: 2, url: 'http://127.0.0.1:18084/stream/' + SCENE, token: TOKEN, expiresIn: 60, ...extra });
function fakeRenderer() {
  const r = { draws: [], guards: [], pending: [], clears: 0, disposed: 0, mode: 'webgl', auto: true, failing: 0,
    draw(frame, guard) {
      r.draws.push(frame); r.guards.push(guard);
      if (r.failing) { if (r.failing !== Infinity) r.failing--; return Promise.reject(new Error('bad frame')); }
      return r.auto ? Promise.resolve(true) : new Promise(resolve => r.pending.push(resolve));
    },
    clear() { r.clears++; }, dispose() { r.disposed++; } };
  return r;
}
function harness(answer = session()) {
  const t = timers(), renderer = fakeRenderer(), states = [], frames = [];
  const doc = Object.assign(events(), { visibilityState: 'visible', set(value) { this.visibilityState = value; this.fire('visibilitychange'); } }), host = events();
  const net = { calls: [], streams: [], session: answer, fetch(url, init) {
    net.calls.push({ url, init });
    if (url.startsWith('/obs/session')) return Promise.resolve(typeof net.session === 'function' ? net.session(init) : net.session);
    const stream = makeStream(init.signal);
    net.streams.push(stream);
    return Promise.resolve({ ok: true, status: 200, headers: { get: () => 'application/x-freakshow-frames' }, body: stream.body });
  } };
  const location = { href: 'http://127.0.0.1:18081/app/obs-scene.html?scene=' + SCENE, hostname: '127.0.0.1', protocol: 'http:' };
  const handle = api.start({ scene: SCENE.toUpperCase(), renderer, fetch: net.fetch, timers: t, document: doc, host, location, onState: s => states.push(s), onFrame: f => frames.push(f) });
  return { t, renderer, states, frames, doc, host, net, handle };
}
const sessionCalls = net => net.calls.filter(c => c.url.startsWith('/obs/session')).length;

test('session {protocol:1} reports legacy once and stops without opening a stream', async () => {
  const h = harness(json(200, { protocol: 1 }));
  await flush();
  assert.deepEqual(h.states, ['waiting', 'legacy']);
  assert.equal(h.net.calls.length, 1);
  assert.equal(h.net.calls[0].url, '/obs/session?scene=' + SCENE);
  h.t.advance(60000); await flush();
  h.doc.set('hidden'); h.doc.set('visible'); await flush();
  assert.equal(h.net.calls.length, 1);
  assert.equal(h.doc.count() + h.host.count(), 0);
  h.handle.stop();
});

test('session 503 is stalled and retried after 5s, never interpreted as legacy', async () => {
  const h = harness(json(503, { error: 'busy' }));
  await flush();
  assert.deepEqual(h.states, ['waiting', 'stalled']);
  h.t.advance(4999); await flush();
  assert.equal(sessionCalls(h.net), 1);
  h.t.advance(1); await flush();
  assert.equal(sessionCalls(h.net), 2);
  assert.ok(!h.states.includes('legacy'));
  h.handle.stop();
});

test('stream request carries the bearer token in a header only and live follows real presentation', async () => {
  const h = harness();
  h.renderer.auto = false;
  await flush();
  const request = h.net.calls[1];
  assert.equal(request.url, 'http://127.0.0.1:18084/stream/' + SCENE);
  assert.ok(!request.url.includes(TOKEN));
  assert.equal(request.init.headers.Authorization, 'Bearer ' + TOKEN);
  assert.equal(request.init.credentials, 'omit');
  h.net.streams[0].push(packet({ sequence: 1, width: 4, height: 2 }));
  await flush();
  assert.deepEqual(h.states, ['waiting']);
  assert.equal(h.frames.length, 0);
  h.renderer.pending[0](true);
  await flush();
  assert.deepEqual(h.states, ['waiting', 'live']);
  assert.equal(h.frames.length, 1);
  assert.deepEqual([h.frames[0].width, h.frames[0].height, h.frames[0].sequence, h.frames[0].hasAlpha], [4, 2, 1, false]);
  h.handle.stop();
});

test('at most one decode runs and only the newest waiting frame survives', async () => {
  const h = harness();
  h.renderer.auto = false;
  await flush();
  h.net.streams[0].push(concat(packet({ sequence: 1 }), packet({ sequence: 2 }), packet({ sequence: 3 })));
  await flush();
  assert.deepEqual(h.renderer.draws.map(f => f.header.sequence), [1]);
  h.renderer.pending[0](true); await flush();
  assert.deepEqual(h.renderer.draws.map(f => f.header.sequence), [1, 3]);
  h.renderer.pending[1](true); await flush();
  assert.deepEqual(h.frames.map(f => f.sequence), [1, 3]);
  h.handle.stop();
});

test('old, duplicate and wrapped sequence numbers follow modulo-2^32 ordering within an epoch', async () => {
  const h = harness();
  await flush();
  const feed = (sequence, epochLow = 1) => { h.net.streams[0].push(packet({ sequence, epochLow })); return flush(); };
  for (const seq of [5, 5, 4, 6]) await feed(seq);
  assert.deepEqual(h.renderer.draws.map(f => f.header.sequence), [5, 6]);
  await feed(1, 2);
  await feed(0xFFFFFFFE, 3); await feed(0xFFFFFFFF, 3); await feed(0, 3); await feed(0xFFFFFFFF, 3);
  assert.deepEqual(h.renderer.draws.map(f => f.header.sequence), [5, 6, 1, 0xFFFFFFFE, 0xFFFFFFFF, 0]);
  h.handle.stop();
});

test('stream end clears stale image within 2s and reconnects exactly once after 5s', async () => {
  const h = harness();
  await flush();
  h.net.streams[0].close();
  await flush();
  assert.deepEqual(h.states, ['waiting', 'stalled']);
  assert.equal(h.renderer.clears, 0);
  h.t.advance(1999); assert.equal(h.renderer.clears, 0);
  h.t.advance(1); assert.equal(h.renderer.clears, 1);
  h.t.advance(2999); await flush();
  assert.equal(sessionCalls(h.net), 1);
  h.t.advance(1); await flush();
  assert.equal(sessionCalls(h.net), 2);
  assert.equal(h.net.streams.length, 2);
  h.t.advance(4000); await flush();
  assert.equal(h.net.streams.length, 2);
  h.handle.stop();
});

test('an invalid packet header aborts the stream and schedules a reconnect', async () => {
  const h = harness();
  await flush();
  h.net.streams[0].push(header({ magic: 'XXXX' }));
  await flush();
  assert.equal(h.states.at(-1), 'stalled');
  assert.equal(h.net.calls[1].init.signal.aborted, true);
  h.t.advance(5000); await flush();
  assert.equal(h.net.streams.length, 2);
  h.handle.stop();
});

test('the watchdog fires after 5s without frames and each frame re-arms it', async () => {
  const h = harness();
  await flush();
  h.t.advance(3000);
  h.net.streams[0].push(packet({ sequence: 1 }));
  await flush();
  h.t.advance(4999); await flush();
  assert.equal(h.states.at(-1), 'live');
  h.t.advance(1); await flush();
  assert.equal(h.states.at(-1), 'stalled');
  assert.equal(h.net.calls[1].init.signal.aborted, true);
  h.handle.stop();
});

test('a silent session request times out after 5s', async () => {
  const h = harness((init) => new Promise((resolve, reject) => init.signal.addEventListener('abort', () => reject(new Error('aborted')))));
  await flush();
  h.t.advance(5000); await flush();
  assert.deepEqual(h.states, ['waiting', 'stalled']);
  assert.equal(h.net.calls[0].init.signal.aborted, true);
  h.handle.stop();
});

test('hidden page and pagehide cancel the stream, clear the image and resume with a fresh session', async () => {
  const h = harness();
  await flush();
  h.doc.set('hidden');
  assert.equal(h.states.at(-1), 'paused');
  assert.equal(h.net.calls[1].init.signal.aborted, true);
  assert.ok(h.renderer.clears >= 1);
  h.t.advance(60000); await flush();
  assert.equal(h.net.calls.length, 2);
  h.doc.set('visible'); await flush();
  assert.equal(sessionCalls(h.net), 2);
  assert.equal(h.net.streams.length, 2);
  h.host.fire('pagehide');
  assert.equal(h.states.at(-1), 'paused');
  assert.equal(h.net.calls[3].init.signal.aborted, true);
  h.host.fire('pageshow'); await flush();
  assert.equal(h.net.streams.length, 3);
  h.handle.stop();
});

test('a decode finishing after the page was hidden is discarded', async () => {
  const h = harness();
  h.renderer.auto = false;
  await flush();
  h.net.streams[0].push(packet({ sequence: 1 }));
  await flush();
  assert.equal(h.renderer.guards[0](), true);
  h.doc.set('hidden');
  assert.equal(h.renderer.guards[0](), false);
  h.renderer.pending[0](true); await flush();
  assert.equal(h.frames.length, 0);
  assert.deepEqual(h.states, ['waiting', 'paused']);
  h.handle.stop();
});

test('a page that starts hidden stays paused until it becomes visible', async () => {
  const t = timers(), doc = Object.assign(events(), { visibilityState: 'hidden' }), calls = [], states = [];
  const handle = api.start({ scene: SCENE, renderer: fakeRenderer(), fetch: async url => { calls.push(url); return json(503, {}); }, timers: t, document: doc, host: events(), location: { href: 'http://h/x', hostname: 'h', protocol: 'http:' }, onState: s => states.push(s) });
  await flush();
  assert.deepEqual(states, ['paused']);
  assert.equal(calls.length, 0);
  handle.stop();
});

test('session answers pointing to another host, path or carrying odd URL parts never receive the token', async () => {
  const urls = ['http://evil.example:18084/stream/' + SCENE, 'http://127.0.0.1:18084/stream/' + '00000000-0000-0000-0000-000000000002', 'http://127.0.0.1:18084/stream/' + SCENE + '?token=' + TOKEN, 'ftp://127.0.0.1/stream/' + SCENE, 'http://user:pw@127.0.0.1:18084/stream/' + SCENE];
  for (const url of urls) {
    const h = harness(session({ url }));
    await flush();
    assert.equal(h.net.calls.length, 1, url);
    assert.equal(h.states.at(-1), 'stalled', url);
    h.handle.stop();
  }
  for (const bad of [{ token: 'short' }, { protocol: 3 }, { protocol: 2, token: undefined }]) {
    const h = harness(session(bad));
    await flush();
    assert.equal(h.net.calls.length, 1);
    h.handle.stop();
  }
});

test('rejected draws clear the picture, recover on the next frame and reconnect after repeated failures', async () => {
  const h = harness();
  h.renderer.failing = 1;
  await flush();
  h.net.streams[0].push(packet({ sequence: 1 })); await flush();
  assert.equal(h.states.at(-1), 'stalled');
  assert.ok(h.renderer.clears >= 1);
  h.net.streams[0].push(packet({ sequence: 2 })); await flush();
  assert.equal(h.states.at(-1), 'live');
  h.renderer.failing = Infinity;
  for (let seq = 3; seq < 8; seq++) { h.net.streams[0].push(packet({ sequence: seq })); await flush(); }
  assert.equal(h.net.calls[1].init.signal.aborted, true);
  h.t.advance(5000); await flush();
  assert.equal(h.net.streams.length, 2);
  h.handle.stop();
});

test('stop aborts the connection, removes listeners and never reconnects', async () => {
  const h = harness();
  await flush();
  h.handle.stop(); h.handle.stop();
  assert.equal(h.net.calls[1].init.signal.aborted, true);
  assert.equal(h.doc.count() + h.host.count(), 0);
  h.t.advance(60000); await flush();
  h.doc.set('hidden'); h.doc.set('visible'); await flush();
  assert.equal(h.net.calls.length, 2);
  assert.deepEqual(h.states, ['waiting']);
});

test('an invalid scene id never touches the network', () => {
  const states = [];
  let touched = false;
  const handle = api.start({ scene: 'not-a-uuid', renderer: fakeRenderer(), fetch: () => { touched = true; }, document: events(), host: events(), location: { href: 'http://h/', hostname: 'h', protocol: 'http:' }, onState: s => states.push(s) });
  assert.equal(touched, false);
  assert.deepEqual(states, ['stalled']);
  handle.stop();
});
