'use strict';

const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

const html = fs.readFileSync(path.join(__dirname, '../app/websocket-diagnose.html'), 'utf8');
const start = html.indexOf('      function addObsScene(');
const end = html.indexOf('      function openLinkAddModal(', start);
assert.ok(start >= 0 && end > start, 'OBS scenes can be added through the overlay UI');

const uuid = '59b50a58-1273-4099-bd8d-f55a4aa2871a';
let saves = 0;
let renders = 0;
const context = {
  linkItems: [],
  createLinkId: () => 'new-overlay',
  normalizeArea: area => area,
  saveStoredLinks: () => saves++,
  renderLinks: () => renders++,
};
vm.runInNewContext(html.slice(start, end), context);
context.addObsScene(uuid, 'Szene 🎮');
assert.equal(context.linkItems.length, 1);
const item = context.linkItems[0];
assert.equal(item.name, 'Szene 🎮');
assert.equal(item.url, '/app/obs-scene.html?scene=' + uuid);
assert.equal(item.persistent, true);
assert.equal(item.enabled, true);
assert.equal(item.profile, 'none');
assert.equal(item.area.preset, 'full');
assert.equal(saves, 1);
assert.equal(renders, 1);

item.enabled = false;
item.area = { preset: 'custom', x: 25 };
context.addObsScene(uuid, 'Umbenannt');
assert.equal(context.linkItems.length, 1);
assert.equal(item.area.x, 25, 'adding again preserves existing placement');
assert.equal(item.enabled, true, 'adding again makes the scene visible');
assert.equal(context.selectedLinkId, item.id);
assert.equal(saves, 2);

context.addObsScene('../other', 'Invalid');
assert.equal(context.linkItems.length, 1);
assert.equal(saves, 2);
console.log('OBS scene overlay persistence: OK');
