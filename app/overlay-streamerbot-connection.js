(function () {
  'use strict';

  function prepare(client) {
    var retryAt = 0;
    var retryTimer;
    var deadline = 0;
    var closing = false;
    var started = false;
    var confirmed = false;
    var nextHealthCheck = 0;
    var handlers = [];
    var on = client.on.bind(client);
    var onOpen = client.onOpen.bind(client);
    var subscribe = client.subscribe.bind(client);
    var installedListeners = client.listeners;
    client.kappiManaged = true;
    client.kappiConnected = false;

    // The bundled client discards its listeners when it cleans up a socket.
    client.on = function (event, handler) {
      if (event) handlers.push([event, handler]);
      return on(event, handler);
    };

    function retry(now) {
      deadline = 0;
      retryAt = now + 5000;
      window.clearTimeout(retryTimer);
      retryTimer = window.setTimeout(check, 5000);
    }

    client.options.onDisconnect = function () {
      client.kappiConnected = false;
      if (!closing) retry(Date.now());
    };

    function restart(socket) {
      if (closing || socket !== client.socket) return;
      client.kappiConnected = false;
      closing = true;
      retry(Date.now());
      client.disconnect().catch(function () {
        // A socket deprived of its network route may never finish closing.
      }).then(function () {
        if (client.socket === socket) client.cleanup();
        closing = false;
      });
    }

    client.subscribe = async function (events) {
      var socket = client.socket;
      try {
        var result = await subscribe(events);
        if (result.status !== 'ok') throw new Error('Streamer.bot subscription was not confirmed');
        if (socket === client.socket && !closing) confirmed = true;
        return result;
      } catch (error) {
        if (socket && socket.readyState === 1) restart(socket);
        throw error;
      }
    };

    client.onOpen = async function () {
      var socket = client.socket;
      try {
        await onOpen();
      } catch (error) {
        restart(socket);
        return;
      }
      if (closing || !socket || socket !== client.socket || socket.readyState !== 1) return;
      if (!client.ready || !confirmed) {
        restart(socket);
        return;
      }
      deadline = 0;
      retryAt = 0;
      window.clearTimeout(retryTimer);
      nextHealthCheck = Date.now() + 15000;
      client.kappiConnected = true;
      console.info('[FreakShow] Streamer.bot verbunden. Ereignis-Abos bestätigt.');
    };

    function check() {
      if (window.client !== client || closing) return;
      var now = Date.now();
      var socket = client.socket;
      if (client.kappiConnected && socket && socket.readyState === 1) {
        if (now >= nextHealthCheck) {
          nextHealthCheck = now + 15000;
          client.request({ request: 'GetInfo' }, '', 4000).catch(function () { restart(socket); });
        }
        return;
      }
      if (client.kappiConnected) retry(now);
      client.kappiConnected = false;

      if (deadline) {
        if (now < deadline) return;
        restart(socket);
        return;
      }

      if (now < retryAt) return;
      if (installedListeners !== client.listeners) {
        installedListeners = client.listeners;
        handlers.forEach(function (args) {
          var exists = client.listeners.some(function (entry) {
            return entry.callback === args[1] && entry.events.indexOf(args[0]) >= 0;
          });
          if (!exists) on.apply(null, args);
        });
      }

      // connect() only opens the transport. onOpen also waits for the event subscriptions.
      confirmed = false;
      client.info = undefined;
      client.version = undefined;
      client.supportedEvents = undefined;
      client.subscriptions = {};
      deadline = now + 25000;
      var attempt = client.connect(8000);
      var connecting = client.socket;
      attempt.catch(function () {
        if (closing || !deadline || connecting !== client.socket) return;
        if (connecting) restart(connecting);
        else retry(Date.now());
      });
    }

    return function start() {
      if (started) return;
      started = true;
      check();
      window.setInterval(check, 1000);
    };
  }

  window.KappiStreamerBotConnection = { prepare: prepare };
})();
