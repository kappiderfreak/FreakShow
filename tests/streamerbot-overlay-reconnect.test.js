'use strict';

const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const source = fs.readFileSync(path.join(__dirname, '../app/overlay-streamerbot-connection.js'), 'utf8');

async function verify() {
  let time = 0;
  let tick;
  let connects = 0;
  let pings = 0;
  let refuseSubscription = true;
  let silentSocket = false;
  const window = {
    setInterval(callback) { tick = callback; },
    setTimeout(callback, delay) {
      assert.equal(callback, tick);
      assert.equal(delay, 5000);
    },
    clearTimeout() {},
  };
  vm.runInNewContext(source, { window, Date: { now: () => time }, console });
  const client = {
    options: {},
    listeners: [],
    on(event, callback) { this.listeners.push({ events: [event], callback }); },
    connect() {
      connects++;
      this.socket = { readyState: 0 };
      return Promise.resolve();
    },
    get ready() { return this.socket?.readyState === 1; },
    async onOpen() {
      this.options.onConnect?.();
      try { await this.subscribe({ Twitch: ['ChatMessage'], General: ['Custom'] }); } catch {}
    },
    async subscribe() {
      if (refuseSubscription) throw new Error('Subscription denied');
      return { status: 'ok' };
    },
    async request(message) {
      assert.equal(message.request, 'GetInfo');
      pings++;
      if (silentSocket) throw new Error('Socket stopped answering');
    },
    async disconnect() {
      this.options.onDisconnect();
      this.cleanup();
    },
    cleanup() {
      this.socket = undefined;
      this.listeners = [];
    },
  };
  window.client = client;
  const start = window.KappiStreamerBotConnection.prepare(client);
  const received = [];
  client.on('Twitch.ChatMessage', () => received.push('chat'));
  client.on('General.Custom', () => received.push('trigger'));
  start();
  start();
  assert.equal(connects, 1);

  async function open() {
    client.socket.readyState = 1;
    await client.onOpen();
    await new Promise(setImmediate);
  }
  async function advance(to) {
    time = to;
    tick();
    await new Promise(setImmediate);
  }
  await open();
  assert.equal(client.kappiConnected, false, 'a rejected subscription is not a connection');
  await advance(4999);
  assert.equal(connects, 1);
  await advance(5000);
  assert.equal(connects, 2);
  await client.disconnect();
  await advance(10000);
  assert.equal(connects, 3, 'retry survives more than one failure');

  refuseSubscription = false;
  await open();
  assert.equal(client.kappiConnected, true);
  client.listeners.forEach(listener => listener.callback());
  assert.deepEqual(received, ['chat', 'trigger'], 'listeners return once after reconnect');
  await advance(25000);
  await advance(40000);
  assert.equal(pings, 2);
  assert.equal(connects, 3, 'health checks never replace a healthy socket');

  silentSocket = true;
  await advance(55000);
  assert.equal(client.kappiConnected, false, 'a silent socket is disconnected');
  await advance(59999);
  assert.equal(connects, 3);
  await advance(60000);
  assert.equal(connects, 4);
  console.log('Streamer.bot overlay reconnect: OK');
}

verify().catch(error => {
  console.error(error);
  process.exitCode = 1;
});
