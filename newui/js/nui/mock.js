/* Mock /ajax backend for offline development. Replies use the stock funcNo field names.
 * State lives in sessionStorage so writes survive page navigation within the tab.
 *
 * Scenarios (?mock=<name>):
 *   normal    SIM ready, 4/5 bars, connected, 5 clients (one USB), access-control add-on present
 *   nosim     SIM absent, zero bars, disconnected
 *   nosignal  SIM ready but zero bars, disconnected
 *   pin       SIM needs a PIN
 *   empty     no clients connected
 *   reject    every write returns flag "0" (rejected save)
 *   noacl     stock firmware only: funcNo 3001–3005 unknown
 *   stale     everything works for 15 s, then the hotspot stops answering
 *   norepeater  the Wi-Fi repeater isn't installed (3605 repeater_installed:false)
 *   expired   the sidecar session ended (reboot or 12 h): every 3000+ call answers auth_required
 *   repeating the Wi-Fi repeater is on: "HomeNet" in "Wi-Fi, 4G backup", last watchdog event 2 h ago
 *
 * Wi-Fi repeater (3601–3605): starts on "4G only" with nothing saved. In the scan list, "HomeNet"
 * joins with the password "correct-horse" (anything else: wrong password, rolled back), "Cafe-Free"
 * is open, and "Weak-Signal" accepts any 8+ character password at -78 dBm.
 */
(function (W) {
  'use strict';
  var K = 'nui_mock_state';
  var SCENARIOS = ['normal', 'nosim', 'nosignal', 'pin', 'empty', 'reject', 'noacl', 'stale', 'norepeater', 'expired', 'repeating'];

  function base() {
    return {
      // Types mirror live MF800 replies (dumps/ajax-live/): numbers stay numbers, strings stay strings.
      login: { username: 'admin', password: 'admin' },
      conn_mode: '0', net_mode: 0,
      sim: { sim_status: 'Ready', imsi: '724051234567890', iccid: '8955051234567890123' },
      radio: { bat_percent: 3, netmode: 'LTE', rssi: 4, bat_charging: '0', oper: 'Demo Mobile', netstatus: 'Connected' },
      wan: { IP: '10.143.22.87', mask: '255.255.255.0', dns1: '8.8.8.8', dns2: '8.8.4.4' },
      wifi: { wifi_status: '1', ssid_flag: '1', mode: '4', maxSta: '10', ip: '192.168.100.1', mac: '02:00:00:4A:69:01', ssid: '4G - MIFI-469', encryp_type: 4, pwd: '1234567890' },
      traffic: { up: 217088, down: 1929216 },
      dhcp: { ip: '192.168.100.1', dns1: '8.8.8.8', dns2: '8.8.8.8', range_low: '192.168.100.100', range_high: '192.168.100.200' },
      clients: [
        { name: 'Pixel-8', ip: '192.168.100.101', mac: '3C:28:6D:4A:91:0E', media: 'wifi' },
        { name: 'MacBook-Air', ip: '192.168.100.102', mac: 'F4:D4:88:7B:22:C1', media: 'wifi' },
        { name: 'LGwebOSTV', ip: '192.168.100.104', mac: 'A8:23:FE:10:5D:77', media: 'wifi' },
        { name: 'ESP_3A1F2B', ip: '192.168.100.107', mac: '24:0A:C4:3A:1F:2B', media: 'wifi' },
        { name: 'DESKTOP-7Q2K', ip: '192.168.100.100', mac: '02:1A:11:F0:00:01', media: 'usb' }
      ],
      apn: { profile_num: '0', info_arr: [{ no: '1', name: 'Demo Mobile', apn: 'internet.demo', user: '', pwd: '', auth: '0' }] },
      fw: { imei: '861234567890147', fwversion: 'MF800-V2.4', manufacture: 'Qualcomm Technology' },
      acl: { mode: 'deny', deny_arr: [{ mac: '5C:E8:EB:02:66:9A', name: 'Galaxy-A14' }], allow_arr: [], your_mac: '3C:28:6D:4A:91:0E' },
      offlineUntil: 0, created: Date.now()
    };
  }
  function scenario() { try { return sessionStorage.getItem('nui_mock') || 'normal'; } catch (e) { return 'normal'; } }
  function make(sc) {
    var s = base();
    var noRadio = { rssi: 0, netmode: 'UNKNOWN', oper: '', netstatus: 'Disconnected' };
    if (sc === 'nosim' || sc === 'pin') {
      // Live: an absent SIM returns only {sim_status:"Absent"} — no imsi/iccid keys at all.
      s.sim = sc === 'nosim' ? { sim_status: 'Absent' } : { sim_status: 'Pin Required', iccid: '8955051234567890123' };
      merge(s.radio, noRadio); s.wan.IP = ''; s.traffic = { up: 0, down: 0 };
    }
    if (sc === 'nosignal') { merge(s.radio, noRadio); s.radio.oper = ''; s.wan.IP = ''; }
    if (sc === 'empty') s.clients = [];
    return s;
  }
  function merge(a, b) { for (var k in b) a[k] = b[k]; return a; }
  function load() {
    try { var j = sessionStorage.getItem(K); if (j) return JSON.parse(j); } catch (e) {}
    var s = make(scenario()); save(s); return s;
  }
  function save(s) { try { sessionStorage.setItem(K, JSON.stringify(s)); } catch (e) {} }
  function ok(r) { return { flag: '1', error_info: 'none', results: r ? [r] : [] }; }
  function fail(msg) { return { flag: '0', error_info: msg }; }
  // What api.js turns the device's EMPTY body (unknown funcNo, verified live) into.
  var EMPTY = { flag: '0', error_info: 'Not supported by this firmware', empty: true };
  var WRITES = [1004, 1005, 1007, 1010, 1012, 1013, 1014, 1017, 1018, 1020, 1022, 2003, 2004, 3002, 3003, 3004, 3005];

  function route(q, s, sc) {
    var f = +q.funcNo;
    if (sc === 'reject' && WRITES.indexOf(f) >= 0) return fail('Operation failed (mock: rejected save)');
    if (sc === 'noacl' && f >= 3001 && f <= 3005) return EMPTY;
    var simReady = String(s.sim.sim_status).toLowerCase() === 'ready';
    switch (f) {
      case 1000:
        if (q.username !== s.login.username || q.password !== s.login.password) return fail('Username or password error');
        return ok({ conn_mode: s.conn_mode, net_mode: s.net_mode, imei: s.fw.imei, fwversion: s.fw.fwversion });
      case 1001: {
        // counters tick while connected
        if (s.radio.netstatus === 'Connected') { s.traffic.down += 40 + Math.round(Math.random() * 900); s.traffic.up += 5 + Math.round(Math.random() * 80); }
        return ok(merge({}, s.radio));
      }
      case 1002: return ok({ IP: s.wan.IP, mask: s.wan.mask, dns1: s.wan.dns1, dns2: s.wan.dns2, ssid: s.wifi.ssid, wlan_ip: s.wifi.ip, pwd: s.wifi.pwd });
      case 1003: return ok({ up_bytes: s.traffic.up, maxSta: +s.wifi.maxSta, client_num: s.clients.filter(function (c) { return c.media !== 'usb'; }).length, down_bytes: s.traffic.down });
      case 1004:
        s.conn_mode = String(q.conn_mode);
        if (simReady && s.radio.rssi > 0) { s.radio.netstatus = s.conn_mode === '0' ? 'Connected' : 'Disconnected'; s.wan.IP = s.conn_mode === '0' ? '10.143.22.87' : ''; }
        return ok();
      case 1005:
        s.net_mode = String(q.net_mode);
        if (simReady && s.radio.rssi > 0) s.radio.netmode = q.net_mode == 1 ? 'WCDMA' : 'LTE';
        return ok();
      case 1006: return ok(merge({ client_num: String(s.clients.length) }, s.wifi));
      case 1007:
        if (!q.ssid || q.ssid.length > 32) return fail('Invalid SSID');
        s.wifi.ssid = q.ssid; s.offlineUntil = Date.now() + 7000; return ok();
      case 1009: return ok({ encryp_type: s.wifi.encryp_type, pwd: s.wifi.pwd });
      case 1010:
        s.wifi.encryp_type = +q.encryp_type; if (q.pwd) s.wifi.pwd = q.pwd; s.offlineUntil = Date.now() + 7000; return ok();
      case 1011: return ok(merge({ device_arr: s.clients.slice() }, s.dhcp));
      case 1012: s.dhcp.dns1 = q.dns1; s.dhcp.dns2 = q.dns2; return ok();
      case 1013: s.offlineUntil = Date.now() + 15000; return ok();
      case 1014: { var fresh = make(sc); fresh.offlineUntil = Date.now() + 15000; merge(s, fresh); return ok(); }
      case 1015: return ok(merge({}, s.sim));
      case 1016: return ok({ profile_num: s.apn.profile_num, info_arr: s.apn.info_arr.slice() });
      case 1017: {
        if (!q.name || !q.apn) return fail('Name and APN are required');
        var arr = s.apn.info_arr.filter(function (p) { return String(p.no) !== String(q.no); });
        arr.push({ no: String(q.no), name: q.name, apn: q.apn, user: q.user || '', pwd: q.pwd || '', auth: String(q.auth || '0') });
        arr.sort(function (a, b) { return a.no - b.no; }); s.apn.info_arr = arr; return ok();
      }
      case 1018: s.apn.profile_num = String(q.profile_num); return ok();
      case 1020:
        if (q.oldpwd !== s.login.password) return fail('Old password is incorrect');
        s.login.password = q.newpwd; return ok();
      case 1029: return ok(merge({}, s.fw));
      /* ---- proposed access-control add-on ---- */
      case 3001: return ok({ mode: s.acl.mode, deny_arr: s.acl.deny_arr.slice(), allow_arr: s.acl.allow_arr.slice(), your_mac: s.acl.your_mac });
      case 3002:
        if (q.mode !== 'deny' && q.mode !== 'allow') return fail('Bad mode');
        s.acl.mode = q.mode;
        if (q.mode === 'allow') { var allowed = s.acl.allow_arr.map(function (x) { return x.mac; }); s.clients = s.clients.filter(function (c) { return c.media === 'usb' || allowed.indexOf(c.mac) >= 0; }); }
        s.offlineUntil = Date.now() + 3000; return ok();
      case 3003: {
        var L = q.list === 'allow' ? s.acl.allow_arr : s.acl.deny_arr;
        if (!L.some(function (x) { return x.mac === q.mac; })) L.unshift({ mac: q.mac, name: q.name || '' });
        if (q.list === 'deny') s.clients = s.clients.filter(function (c) { return c.mac !== q.mac || c.media === 'usb'; });
        return ok();
      }
      case 3004: {
        var key = q.list === 'allow' ? 'allow_arr' : 'deny_arr';
        s.acl[key] = s.acl[key].filter(function (x) { return x.mac !== q.mac; });
        if (q.list === 'allow' && s.acl.mode === 'allow') s.clients = s.clients.filter(function (c) { return c.mac !== q.mac || c.media === 'usb'; });
        return ok();
      }
      case 3005: s.clients = s.clients.filter(function (c) { return c.mac !== q.mac; }); return ok();
      default: return EMPTY;
    }
  }

  /* ---- Wi-Fi repeater mock (3601–3605): same reply shapes as nui-api; state per tab ---- */
  var KR = 'nui_mock_rep';
  var NETS = [
    { ssid: 'HomeNet', signal: -58, channel: 6, security: 'wpa2', supported: true, reason: '', pw: 'correct-horse', lan: '192.168.1' },
    { ssid: 'Cafe-Free', signal: -66, channel: 11, security: 'open', supported: true, reason: '', pw: '', lan: '10.20.0' },
    { ssid: 'Weak-Signal', signal: -78, channel: 1, security: 'wpa2', supported: true, reason: '', pw: '*', lan: '192.168.100' },
    { ssid: 'Office-5G', signal: -61, channel: 36, security: 'wpa2', supported: false, reason: '5 GHz' },
    { ssid: 'Corp-Secure', signal: -70, channel: 6, security: 'enterprise', supported: false, reason: 'Enterprise (802.1X)' }
  ];
  function rload() {
    try { var j = sessionStorage.getItem(KR); if (j) return JSON.parse(j); } catch (e) {}
    if (scenario() === 'repeating') return { mode: 'wifi_backup', network: 'HomeNet', saved: ['HomeNet'], result: 'code=ok at=' + (rnow() - 7800), pendingUntil: 0, pending: null, lan: '192.168.100' };
    return { mode: '4g', network: null, saved: [], result: '', pendingUntil: 0, pending: null, lan: '192.168.100' };
  }
  function rsave(r) { try { sessionStorage.setItem(KR, JSON.stringify(r)); } catch (e) {} }
  function rerr(msg, extra) { var e = new Error(msg); e.api = true; e.reply = Object.assign({ flag: '0', error_info: msg }, extra || {}); return e; }
  function rnow() { return Math.floor(Date.now() / 1000); }
  function repeater(fn, q) {
    var r = rload(), now = Date.now();
    if (r.pending && now >= r.pendingUntil) {      // the background transaction finishes
      var p = r.pending; r.pending = null;
      if (p.kind === 'join') {
        var n = NETS.filter(function (x) { return x.ssid === p.ssid; })[0];
        var ok = n && n.supported && (n.pw === '*' ? (p.password || '').length >= 8 : (n.pw || '') === (p.password || ''));
        if (ok) {
          r.mode = p.mode; r.network = n.ssid; if (r.saved.indexOf(n.ssid) < 0) r.saved.push(n.ssid);
          r.lan = n.lan === '192.168.100' ? '192.168.101' : '192.168.100'; r.result = 'code=ok at=' + rnow();
        } else {
          r.result = 'code=' + (n ? 'wrong_password' : 'network_not_found') + ' step=7 restored=' + (r.network && r.mode !== '4g' ? 'prev' : 'stock') + ' recovery=verified at=' + rnow();
        }
      } else if (p.kind === 'mode') {
        r.mode = p.mode; if (p.mode === '4g') r.lan = '192.168.100'; r.result = 'code=ok mode=' + p.mode + ' at=' + rnow();
      } else if (p.kind === 'forget') {
        r.mode = '4g'; r.network = null; r.saved = r.saved.filter(function (x) { return x !== p.ssid; }); r.lan = '192.168.100'; r.result = 'code=ok forgot at=' + rnow();
      }
    }
    var busy = !!r.pending;
    function accept(p) { if (r.holdErr) throw rerr('An update is being installed', { busy_upgrade: true }); if (busy) throw rerr('A switch is in progress. Try again in a moment.', { busy: true }); r.pending = p; r.pendingUntil = now + 2500; rsave(r); return { state: 'switching' }; }
    var out;
    switch (fn) {
      case 3605: {
        var act = r.network && r.mode !== '4g' && !r.pending && !r.down ? 'wifi' : (r.mode === 'wifi' ? 'none' : '4g');
        if (r.active) act = r.active;   // test hook: e.g. 'none' in Wi-Fi with 4G backup while the uplink retries, before 4G takes over
        var cur = NETS.filter(function (x) { return x.ssid === r.network; })[0];
        out = { repeater_installed: true, mode: r.mode, mode_pending: r.pending ? (r.pending.mode || '') : '', active: act,
          network: r.network, up_ssid: act === 'wifi' ? r.network : null, up_signal: act === 'wifi' && cur ? cur.signal : null,
          up_ip: act === 'wifi' ? (cur.lan === '192.168.100' ? '192.168.100.77' : cur.lan + '.57') : '', up_gateway: act === 'wifi' ? cur.lan + '.1' : '',
          up_channel: act === 'wifi' ? cur.channel : null, hotspot_channel: act === 'wifi' ? cur.channel : 11,
          lan_address: r.lan + '.1', result: r.result, recovery: r.result ? 'verified' : '', hold: false,
          resume_blocked: '', guard_state: 'ok', guard_last: '', clients: 4, backoff_next: null,
          // demo: the watchdog brought the uplink back about 2 h ago (kept in the state so the age advances)
          watchdog_last: r.mode !== '4g' ? 'event=recovered at=' + (r.wdAt || (r.wdAt = rnow() - 7500)) : '' };
        break;
      }
      case 3601:
        out = { available: !!(r.network && r.mode !== '4g'), networks: NETS.map(function (n) { return { ssid: n.ssid, signal: n.signal, channel: n.channel, security: n.security, supported: n.supported, reason: n.reason }; }) };
        out.available = true;   // mock: scanning always works, so the flows can be exercised from 4G only
        break;
      case 3602:
        if (!q.ssid || String(q.ssid).length > 32) throw rerr('bad ssid');
        if (q.password && (q.password.length < 8 || q.password.length > 63)) throw rerr('Password must be 8 to 63 characters');
        out = accept({ kind: 'join', ssid: q.ssid, password: q.password, mode: q.mode || (r.mode === '4g' ? 'wifi_backup' : r.mode) });
        break;
      case 3603:
        if (r.network === q.ssid && r.mode !== '4g') out = accept({ kind: 'forget', ssid: q.ssid });
        else { r.saved = r.saved.filter(function (x) { return x !== q.ssid; }); if (r.network === q.ssid) r.network = null; out = { state: 'done' }; }
        break;
      case 3604:
        if (['4g', 'wifi', 'wifi_backup'].indexOf(q.mode) < 0) throw rerr('bad mode');
        if (q.mode === r.mode) { out = { state: 'done' }; break; }
        if (q.mode !== '4g' && !r.network) throw rerr('no_network');
        out = accept({ kind: 'mode', mode: q.mode });
        break;
    }
    rsave(r);
    return out;
  }

  /* Sidecar (funcNo 3000+) mock. 3501 battery: a plausible discharge over the last 6 h. */
  function side(fn, params) {
    if (scenario() === 'expired') {   // what api.js turns an auth_required reply into
      return new Promise(function (resolve, reject) { setTimeout(function () { var e = rerr('auth_required'); e.expired = true; reject(e); }, 150); });
    }
    if (fn >= 3601 && fn <= 3605) {
      return new Promise(function (resolve, reject) {
        setTimeout(function () {
          if (scenario() === 'norepeater') {
            if (fn === 3605) return resolve({ repeater_installed: false });
            return reject(rerr('Repeater not installed', { unavailable: true }));
          }
          try { resolve(repeater(fn, params || {})); } catch (e) { reject(e); }
        }, fn === 3601 ? 900 : 150);
      });
    }
    if (fn >= 3001 && fn <= 3005) {  // access control: the stock-mock state machine, same timing, errors propagate
      var q = { funcNo: fn }; for (var k2 in (params || {})) q[k2] = params[k2];
      return W.NUI_MOCK.handle(q).then(function (r) { return (r && r.results && r.results[0]) || {}; });
    }
    return new Promise(function (resolve) {
      setTimeout(function () {
        if (fn === 3501) {
          var now = Math.floor(Date.now() / 1000), hist = [], sc = scenario(), charging = sc === 'nosim';
          for (var k = 72; k >= 0; k--) {
            var p = charging ? Math.min(100, 38 + Math.round((72 - k) * 0.8)) : Math.max(5, 64 - Math.round((72 - k) * 0.33));
            hist.push([now - k * 300, p, charging ? -620 : 310 + Math.round(Math.sin(k / 3) * 40)]);
          }
          var last = hist[hist.length - 1];
          return resolve({ percent: last[1], current_ma: last[2], voltage_mv: charging ? 4012 : 3801, ocv_mv: charging ? 3950 : 3836,
            temp_c: 33.4, usb: charging ? 1 : 0, design_mah: 2100, status: charging ? 'Charging' : 'Discharging', health: 'Good',
            charge_type: charging ? 'Fast' : 'N/A', profile: 'qrd_skui_4v35_2100mah',
            avg10_ma: charging ? -615 : 322, avg30_ma: charging ? -630 : 318, samples: hist.length, history: hist });
        }
        if (fn === 3401) return resolve({ messages: [] });
        if (fn === 3405) return resolve({ unread: 0 });
        resolve({});
      }, 150);
    });
  }

  W.NUI_MOCK = {
    SCENARIOS: SCENARIOS,
    sms: side,
    reset: function () { try { sessionStorage.removeItem(K); sessionStorage.removeItem(KR); } catch (e) {} },
    handle: function (q) {
      return new Promise(function (resolve, reject) {
        setTimeout(function () {
          var s = load(), sc = scenario(), now = Date.now();
          if (now < s.offlineUntil || (sc === 'stale' && now - s.created > 15000 && +q.funcNo !== 1000)) {
            var e = new Error('Hotspot unreachable'); e.transport = true; return reject(e);
          }
          var r = route(q, s, sc); save(s); resolve(r);
        }, 120 + Math.random() * 260);
      });
    }
  };
})(window);
