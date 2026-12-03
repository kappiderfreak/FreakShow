'use strict';

const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const vm = require('node:vm');

const source = fs.readFileSync(path.join(__dirname, '../app/websocket-diagnose.html'), 'utf8');
function extract(start, end) {
  const first = source.indexOf(start);
  const last = source.indexOf(end, first + start.length);
  assert.ok(first >= 0 && last > first, `Cannot extract ${start}`);
  return source.slice(first, last);
}

function harness(responses) {
  const logs = [], saved = [], sent = [];
  const context = vm.createContext({
    BRIDGE_VIDEO_DELETE_URL: '/video-delete', BRIDGE_CONTROL_TOKEN: 'synthetic-test-token',
    videoOverlayItems: [
      { id: 'a', name: 'Video A', sourceFile: 'media/videos/a.js', videoPath: 'media/videos/a.mp4' },
      { id: 'b', name: 'Video B', videoPath: 'media/videos/b.mp4' },
      { id: 'c', name: 'Video C', videoPath: 'media/videos/c.mp4' }
    ],
    selectedVideoOverlayId: 'b', videoSelectedIds: { a: true, b: true, c: true },
    log(message, data, level) { logs.push({ message, data, level }); },
    saveVideoOverlays() { saved.push(JSON.parse(JSON.stringify(context.videoOverlayItems))); },
    renderVideoOverlayList() {}, syncVideoEditor() {}, stopVideoPreview() {},
    confirmDialog(title, message, confirm, done) { done(); },
    XMLHttpRequest: function () {
      this.open = (method, url) => { assert.equal(method, 'POST'); assert.equal(url, '/video-delete'); };
      this.setRequestHeader = () => {};
      this.send = body => {
        sent.push(JSON.parse(body));
        const response = responses.shift();
        assert.ok(response, 'Unexpected delete request');
        if (response.error) { this[response.error](); return; }
        this.status = response.status;
        this.responseText = response.body;
        this.onload();
      };
    }
  });
  vm.runInContext(extract('function bridgeDeleteVideoFiles(item, done)', 'function stopVideoPreview('), context);
  vm.runInContext(extract('function confirmDeleteVideoIds(ids)', 'function renameVideoGroup('), context);
  return { context, logs, saved, sent };
}

for (const [name, response] of [
  ['HTTP 500', { status: 500, body: '{"ok":true}' }],
  ['timeout', { error: 'ontimeout' }],
  ['network error', { error: 'onerror' }],
  ['malformed body', { status: 200, body: '<html>error</html>' }],
  ['negative result', { status: 200, body: '{"ok":false}' }],
  ['missing confirmation', { status: 200, body: '{}' }]
]) {
  test(`single video delete preserves entry and selection after ${name}`, () => {
    const h = harness([response]);
    h.context.performDeleteVideoOverlay(h.context.videoOverlayItems[1]);
    assert.deepEqual(Array.from(h.context.videoOverlayItems, item => item.id), ['a', 'b', 'c']);
    assert.equal(h.context.selectedVideoOverlayId, 'b');
    assert.equal(h.context.videoSelectedIds.b, true);
    assert.equal(h.saved.length, 0, 'Failed delete must not persist a removed catalog entry');
    assert.equal(h.logs.some(log => log.level === 'ok'), false, 'Failed deletion must never be reported as successful');
    assert.ok(h.logs.some(log => log.level === 'bad' || log.level === 'warn'), 'Deletion failure must be visible');
  });
}

test('confirmed deletion removes only the successful video and its batch selection', () => {
  const h = harness([{ status: 200, body: '{"ok":true}' }]);
  h.context.performDeleteVideoOverlay(h.context.videoOverlayItems[0]);
  assert.deepEqual(Array.from(h.context.videoOverlayItems, item => item.id), ['b', 'c']);
  assert.equal(h.context.selectedVideoOverlayId, 'b');
  assert.equal(h.context.videoSelectedIds.a, undefined);
  assert.equal(h.context.videoSelectedIds.b, true);
  assert.deepEqual(h.saved[0].map(item => item.id), ['b', 'c']);
  assert.ok(h.logs.some(log => log.level === 'ok' && log.message.includes('Video A')));
});

test('mixed batch retains failed entries and selections while persisting only confirmed removals', () => {
  const h = harness([
    { status: 200, body: '{"ok":true}' },
    { status: 500, body: '{"ok":false}' },
    { status: 200, body: '{"ok":true}' }
  ]);
  h.context.confirmDeleteVideoIds(['a', 'b', 'c']);
  assert.deepEqual(h.sent.map(item => item.id), ['a', 'b', 'c']);
  assert.deepEqual(Array.from(h.context.videoOverlayItems, item => item.id), ['b']);
  assert.equal(h.context.selectedVideoOverlayId, 'b');
  assert.deepEqual(Object.keys(h.context.videoSelectedIds), ['b']);
  assert.deepEqual(h.saved[0].map(item => item.id), ['b']);
  assert.ok(h.logs.some(log => log.level === 'ok' && log.message.startsWith('2 Videos')));
  assert.ok(h.logs.some(log => log.level === 'bad' || log.level === 'warn'));
});

test('batch with no successful deletion preserves catalog and avoids a success count', () => {
  const h = harness([{ error: 'ontimeout' }, { status: 200, body: 'invalid' }]);
  h.context.confirmDeleteVideoIds(['a', 'b']);
  assert.deepEqual(Array.from(h.context.videoOverlayItems, item => item.id), ['a', 'b', 'c']);
  assert.deepEqual(Object.keys(h.context.videoSelectedIds), ['a', 'b', 'c']);
  assert.equal(h.context.selectedVideoOverlayId, 'b');
  assert.equal(h.saved.length, 0);
  assert.equal(h.logs.some(log => log.level === 'ok'), false);
});

test('entry without media files is successfully removed without a bridge request', () => {
  const h = harness([]);
  h.context.videoOverlayItems[1].videoPath = '';
  let success;
  h.context.bridgeDeleteVideoFiles(h.context.videoOverlayItems[1], result => { success = result; });
  assert.equal(success, true);
  assert.equal(h.sent.length, 0);
});
