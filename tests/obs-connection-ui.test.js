'use strict';
const assert = require('node:assert/strict');
const ui = require('../app/obs-connection-ui.js');
assert.deepEqual(ui.resolution('native'), {maxWidth:3840,maxHeight:2160});
assert.deepEqual(ui.resolution('1080'), {maxWidth:1920,maxHeight:1080});
assert.deepEqual(ui.resolution('720'), {maxWidth:1280,maxHeight:720});
for (const lang of ['de','en','es']) {
  for (const key of ['title','host','password','quality','fps','lan','save','disconnect','legacy','ready','retrying','hint']) assert.ok(ui.words[lang][key], lang+': '+key);
}
assert.equal(ui.stateLabel('de',{state:'connected',ready:true}),ui.words.de.ready);
assert.equal(ui.stateLabel('en',{state:'retrying'}),ui.words.en.retrying);
assert.equal(ui.stateLabel('es',{configured:false}),ui.words.es.legacy);
console.log('OBS connection UI: translations, quality presets and connection states passed');
