/* Transport for the stock /ajax funcNo backend, with a mock fallback.
 *
 * Wire format (same as the stock UI's js/utils/ajax.js):
 *   POST /ajax, body = JSON.stringify({funcNo: N, ...fields})
 *   reply = {flag: "1" | other, error_info: "...", results: [ {...} ]}
 *
 * Mode selection:
 *   ?mock / ?mock=<scenario>  → mock (persisted for the browser tab); ?mock=off → device
 *   file:// pages            → mock
 *   otherwise                → device (same-origin /ajax). If the page is NOT served by
 *                              the hotspot (e.g. tools/devserver.py on a laptop) and the very
 *                              first device call fails at the transport level, it falls back
 *                              to mock and says so in the demo bar. Once a device call has
 *                              succeeded, failures are reported as real outages, never faked.
 *
 * Device addresses: the Wi-Fi repeater can move the hotspot's LAN (spec 001 "LAN move") from
 * 192.168.100.1 to 192.168.101.1–192.168.110.1. A page at ANY of them is the device: a failing
 * call there is an outage, never mock data. The sidecar is reached at the page's own host;
 * DEVICE_HOST is only the fallback for local development (file://, localhost).
 */
(function (W) {
  'use strict';
  var DEVICE_HOST = '192.168.100.1';
  var K_MOCK = 'nui_mock', K_AUTO = 'nui_mock_auto', K_OK = 'nui_device_ok';
  function isDeviceHost(h) {
    var m = /^192\.168\.(\d+)\.1$/.exec(String(h || ''));
    return !!m && +m[1] >= 100 && +m[1] <= 110;
  }
  function deviceHost() {
    var h = location.hostname;
    if (isDeviceHost(h)) return h;
    if (location.protocol === 'file:' || !h || h === 'localhost' || /^127\./.test(h)) return DEVICE_HOST;
    return h;
  }

  function ss(k, v) {
    try {
      if (v === undefined) return sessionStorage.getItem(k);
      if (v === null) sessionStorage.removeItem(k); else sessionStorage.setItem(k, v);
    } catch (e) { return null; }
  }

  var m = /[?&]mock(?:=([^&#]*))?/.exec(location.search);
  if (m) {
    if (m[1] === 'off') { ss(K_MOCK, null); ss(K_AUTO, null); }
    else ss(K_MOCK, decodeURIComponent(m[1] || 'normal'));
  }
  if (!ss(K_MOCK) && location.protocol === 'file:') ss(K_MOCK, 'normal');

  function TransportError(msg) { var e = new Error(msg || 'Hotspot unreachable'); e.transport = true; return e; }
  function ApiError(info, reply) { var e = new Error(info || 'Request rejected'); e.api = true; e.reply = reply; return e; }

  function xhr(body, timeout) {
    return new Promise(function (resolve, reject) {
      var x = new XMLHttpRequest();
      x.open('POST', '/ajax', true);
      x.timeout = timeout;
      // Same headers jQuery sent in the stock UI: raw JSON string as a form-encoded body.
      x.setRequestHeader('Content-Type', 'application/x-www-form-urlencoded; charset=UTF-8');
      x.setRequestHeader('X-Requested-With', 'XMLHttpRequest');
      x.onload = function () {
        if (x.status < 200 || x.status >= 300) return reject(TransportError('HTTP ' + x.status));
        // Verified on MF800: an unknown funcNo gets HTTP 200 with an EMPTY body. Treat that as
        // "not supported by this firmware" (a normal rejected reply), not as an outage.
        if (!/\S/.test(x.responseText || '')) return resolve({ flag: '0', error_info: 'Not supported by this firmware', empty: true });
        var data;
        try { data = JSON.parse(x.responseText); } catch (e) { return reject(TransportError('Bad reply from hotspot')); }
        if (!data || typeof data !== 'object') return reject(TransportError('Bad reply from hotspot'));
        resolve(data);
      };
      x.onerror = function () { reject(TransportError()); };
      x.ontimeout = function () { var e = TransportError('Timed out'); e.timeout = true; reject(e); };
      x.send(JSON.stringify(body));
    });
  }

  var listeners = [];
  var API = {
    DEVICE_HOST: DEVICE_HOST,
    isDeviceHost: isDeviceHost,
    get host() { return deviceHost(); },
    TransportError: TransportError,
    get mock() { return !!ss(K_MOCK); },
    get scenario() { return ss(K_MOCK); },
    get autoFallback() { return ss(K_AUTO) === '1'; },
    onModeChange: function (fn) { listeners.push(fn); },
    setScenario: function (s) { ss(K_MOCK, s); if (W.NUI_MOCK) W.NUI_MOCK.reset(); location.reload(); },
    exitMock: function () { ss(K_MOCK, null); ss(K_AUTO, null); location.href = location.pathname + '?mock=off'; },

    /* Raw call → resolves with the whole reply envelope. Rejects only on transport errors. */
    call: function (funcNo, params, opts) {
      opts = opts || {};
      var body = { funcNo: funcNo };
      for (var k in params) if (Object.prototype.hasOwnProperty.call(params, k)) body[k] = params[k];
      if (API.mock) return W.NUI_MOCK.handle(body);
      return xhr(body, opts.timeout || 20000).then(function (r) { ss(K_OK, '1'); return r; }, function (e) {
        if (e.transport && !isDeviceHost(location.hostname) && !ss(K_OK) && !opts.noFallback) {
          ss(K_MOCK, 'normal'); ss(K_AUTO, '1');
          listeners.forEach(function (f) { f(); });
          return W.NUI_MOCK.handle(body);
        }
        throw e;
      });
    },
    /* Read: resolves results[0] (or {}), rejects ApiError when flag != "1". */
    get: function (funcNo, params, opts) {
      return API.call(funcNo, params, opts).then(function (r) {
        if (String(r.flag) !== '1') throw ApiError(r.error_info, r);
        return (r.results && r.results[0]) || {};
      });
    },
    /* Write: resolves the envelope when flag == "1", rejects ApiError otherwise. */
    set: function (funcNo, params, opts) {
      return API.call(funcNo, params, opts).then(function (r) {
        if (String(r.flag) !== '1') throw ApiError(r.error_info, r);
        return r;
      });
    },

    /* ---- Access control (nui-api sidecar funcNo 3001–3005; see README). Same token as Messages. ---- */
    acl: {
      available: null,                     // null = unknown, then true/false after read()
      read: function () {
        if (!API.mock && !SMS.hasToken()) { API.acl.available = false; return Promise.resolve(null); }
        return SMS._call(3001).then(function (r) {
          // No valid policy = add-on absent. (Not a throw: an error here would skip the handler below.)
          if (!r || (r.mode !== 'deny' && r.mode !== 'allow')) { API.acl.available = false; return null; }
          API.acl.available = true;
          return {
            mode: r.mode,
            deny: normList(r.deny_arr), allow: normList(r.allow_arr),
            yourMac: r.your_mac ? normMac(r.your_mac) : ''
          };
        }, function (e) {
          if (e.transport || e.expired) throw e;   // outage or expired session, not absence
          API.acl.available = false;
          return null;
        });
      },
      setMode: function (mode) { return SMS._call(3002, { mode: mode }); },
      add: function (list, mac, name) { return SMS._call(3003, { list: list, mac: mac, name: name || '' }); },
      remove: function (list, mac) { return SMS._call(3004, { list: list, mac: mac }); },
      kick: function (mac) { return SMS._call(3005, { mac: mac }); }
    }
  };

  /* ---- nui-api sidecar (port 8088): SMS + future backend features ----
     Cross-origin to the port-80 UI, so kept a CORS "simple request" (text/plain, no custom
     headers) to avoid an OPTIONS preflight the busybox CGI doesn't answer. Token minted at
     login via 3000 and stored per tab; absent token / sidecar → features degrade cleanly. */
  function sideUrl() { return 'http://' + deviceHost() + ':8088/cgi-bin/api'; }
  function sxhr1(body, timeout) {
    return new Promise(function (resolve, reject) {
      var x = new XMLHttpRequest();
      try { x.open('POST', sideUrl(), true); } catch (e) { return reject(TransportError()); }
      x.timeout = timeout || 15000;
      x.setRequestHeader('Content-Type', 'text/plain;charset=UTF-8');
      x.onload = function () {
        if (x.status < 200 || x.status >= 300) return reject(TransportError('HTTP ' + x.status));
        if (!/\S/.test(x.responseText || '')) return resolve({ flag: '0', error_info: 'Not supported', empty: true });
        var d; try { d = JSON.parse(x.responseText); } catch (e) { return reject(TransportError('Bad reply')); }
        resolve(d);
      };
      x.onerror = function () { reject(TransportError()); };
      x.ontimeout = function () { var e = TransportError('Timed out'); e.timeout = true; reject(e); };
      x.send(JSON.stringify(body));
    });
  }
  /* The sidecar restarts on every LAN move and undo, so in-flight requests can fail: retry once after a
     transport error before reporting it (timeouts are not retried: the request may still be running). */
  function sxhr(body, timeout) {
    return sxhr1(body, timeout).catch(function (e) {
      if (!e.transport || e.timeout) throw e;
      return new Promise(function (r) { setTimeout(r, 1500); }).then(function () { return sxhr1(body, timeout); });
    });
  }
  var SMS = {
    available: null,
    hasToken: function () { return !!ss('nui_sms_token'); },
    auth: function (u, p) {
      if (API.mock) { SMS.available = true; return Promise.resolve(true); }
      return sxhr({ funcNo: 3000, username: u, password: p }).then(function (r) {
        var tk = r && r.results && r.results[0] && r.results[0].token;
        if (String(r.flag) === '1' && tk) { ss('nui_sms_token', tk); SMS.available = true; return true; }
        SMS.available = false; return false;
      }, function () { SMS.available = false; return false; });
    },
    _call: function (fn, params) {
      if (API.mock) return (W.NUI_MOCK && W.NUI_MOCK.sms) ? W.NUI_MOCK.sms(fn, params) : Promise.resolve({});
      var body = { funcNo: fn, token: ss('nui_sms_token') || '' };
      for (var k in params) if (Object.prototype.hasOwnProperty.call(params, k)) body[k] = params[k];
      return sxhr(body).then(function (r) {
        // auth_required: the token expired (reboot, or 12 h of uptime). Drop it so the UI asks for a new sign-in.
        if (r.auth_required) { ss('nui_sms_token', null); var x = ApiError(r.error_info, r); x.expired = true; throw x; }
        if (r.empty) { SMS.available = false; var e = ApiError(r.error_info, r); e.unavailable = true; throw e; }
        if (String(r.flag) !== '1') throw ApiError(r.error_info, r);
        SMS.available = true; return (r.results && r.results[0]) || {};
      });
    },
    inbox: function (limit, offset) { return SMS._call(3401, { limit: limit || 50, offset: offset || 0 }).then(function (r) { return r.messages || []; }); },
    unread: function () { return SMS._call(3405).then(function (r) { return (+r.unread) || 0; }); },
    markRead: function (id) { return SMS._call(3402, { id: id }); },
    del: function (id) { return SMS._call(3403, { id: id }); },
    // req_id: the same id on a retry lets the sidecar answer from its 120 s dedup record instead of sending twice.
    send: function (dest, text, reqId) { return SMS._call(3404, { dest: dest, text: text, req_id: reqId }); }
  };
  API.sms = SMS;
  // Battery (3501): live readings + 24 h history from the sidecar. Same token as Messages.
  API.battery = function () { return SMS._call(3501); };

  /* ---- Wi-Fi repeater (sidecar 3601–3605, spec 001 §4). Same token as Messages. ----
     3602/3604 answer {state:"switching"} only after acceptance; the hotspot then drops for a while.
     Errors carry e.reply.busy / e.reply.busy_upgrade (an update is being installed). */
  API.repeater = {
    status: function () { return SMS._call(3605); },
    scan: function () { return SMS._call(3601); },
    join: function (ssid, password, hidden, mode) { return SMS._call(3602, { ssid: ssid, password: password || '', hidden: hidden ? 1 : 0, mode: mode || '' }); },
    forget: function (ssid) { return SMS._call(3603, { ssid: ssid }); },
    mode: function (mode) { return SMS._call(3604, { mode: mode }); }
  };

  function normMac(s) { return String(s || '').trim().toUpperCase().replace(/-/g, ':'); }
  function normList(a) {
    return (Array.isArray(a) ? a : []).map(function (x) { return { mac: normMac(x.mac), name: x.name || '' }; });
  }
  API.normMac = normMac;
  API.isMac = function (s) { return /^([0-9A-F]{2}:){5}[0-9A-F]{2}$/.test(normMac(s)); };

  W.NUI_API = API;
})(window);
