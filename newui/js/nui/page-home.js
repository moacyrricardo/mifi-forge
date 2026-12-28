/* Overview: funcNo 1001 (via shell), 1002, 1003, 1015; toggle = 1004. */
(function (W) {
  'use strict';
  var U = W.NUI.ui, API = W.NUI_API, NUI = W.NUI, esc = U.esc, $ = U.$, D = document;

  NUI.pages.home = function (view) {
    var st = { wan: null, wanAt: 0, tr: null, trAt: 0, sim: null, simAt: 0, busy: false };
    view.innerHTML =
      '<div class="page-h"><div><h1>' + esc(t('Overview')) + '</h1></div><span class="muted" id="age" style="font-size:13px"></span></div>' +
      '<div id="alerts"></div><div class="grid" id="cards">' +
      '<section class="card c12" id="hero" aria-live="polite"></section>' +
      '<section class="card c6" id="wifiCard"></section><section class="card c6" id="hotCard"></section></div>';

    function radio() { return NUI.radio.data; }
    function connected() { var r = radio(); return !!r && String(r.netstatus).toLowerCase() === 'connected'; }

    /* render(true) = user action; polls call render() and leave a focused switch alone. */
    function render(force) {
      var r = radio(), sim = st.sim ? U.simState(st.sim.sim_status) : null;
      var stale = NUI.isStale(NUI.radio.okAt);
      /* ---- alerts ---- */
      var a = '';
      if (NUI.radio.error && (stale || !r)) {
        a += '<div class="alert stale">' + U.icon('clock') + '<div class="grow"><b>' + esc(t('Hotspot not responding')) + '</b>' +
          esc(NUI.radio.okAt ? U.ago(NUI.radio.okAt) + '. ' + t('Values below may be out of date.') : t('Can\'t read status from the hotspot yet.')) + '</div></div>';
      }
      if (sim && !sim.ok) {
        var M = /* i18n */ {
          absent: ['No SIM card detected', 'Power off the hotspot, insert a SIM, then turn it back on. Wi-Fi and these settings keep working without one.'],
          pin: ['SIM card is PIN-locked', 'This firmware can\'t enter a PIN. Put the SIM in a phone, turn off the PIN lock, then put it back.'],
          puk: ['SIM card is blocked (PUK)', 'Get the PUK code from your carrier and unblock the SIM in a phone.'],
          locked: ['SIM not accepted', 'This hotspot is locked to another network.'],
          other: ['SIM status: {s}', '']
        }[sim.key];
        a += '<div class="alert bad">' + U.icon('sim') + '<div class="grow"><b>' + esc(t(M[0], { s: sim.label })) + '</b>' + esc(t(M[1])) + '</div>' +
          '<a class="btn ghost sm" href="#sim">' + esc(t('SIM card')) + '</a></div>';
      }
      if (U.ss('nui_defpw') === '1') {
        a += '<div class="alert warn">' + U.icon('alert') + '<div class="grow"><b>' + esc(t('You\'re using the default admin password')) + '</b>' +
          esc(t('Anyone on your Wi-Fi could sign in here. Change it now.')) + '</div><a class="btn sm" href="#password">' + esc(t('Change')) + '</a></div>';
      }
      var rp = NUI.repeater;
      if (rp && rp.repeater_installed) {
        var viaWifi = rp.active === 'wifi';
        a += '<div class="src-line" id="srcStrip">' + U.icon(viaWifi ? 'wifi' : rp.active === 'none' ? 'wifioff' : 'signal') + '<div class="grow"><b>' +
          esc(viaWifi ? t('Internet via Wi-Fi · {s}', { s: rp.up_ssid || rp.network || '' }) : rp.active === 'none' ? t('No internet: Wi-Fi uplink down (Wi-Fi only)') : t('Internet via 4G')) + '</b>' +
          '<small>' + esc(rp.mode === 'wifi_backup' ? t('Wi-Fi, 4G backup') : rp.mode === 'wifi' ? t('Wi-Fi only') : t('4G only')) + '</small></div>' +
          '<a class="btn ghost sm" href="#uplink">' + esc(t('Change')) + '</a></div>';
      }
      $('#alerts', view).innerHTML = a;
      $('#cards', view).classList.toggle('stale-dim', !!(r && stale));

      /* ---- hero ---- */
      var ring = '', title = t('Checking…'), meta = '', icon = 'globe';
      var connMode = U.ss('conn_mode');
      if (sim && !sim.ok) { ring = 'bad'; icon = 'sim'; title = sim.key === 'absent' ? t('No SIM card') : t('SIM card locked'); meta = t('Insert or unlock a SIM to go online.'); }
      else if (r && connected()) { ring = 'ok'; title = t('Connected'); meta = [r.oper, /unknown/i.test(r.netmode) ? '' : r.netmode].filter(Boolean).join(' · '); }
      else if (r && !r.rssi) { ring = 'warn'; icon = 'signal'; title = t('No signal'); meta = t('No mobile network in range. Try moving the hotspot near a window.'); }
      else if (r && connMode === '1') { title = t('Mobile data off'); meta = t('Wi-Fi still works, but devices have no internet.'); }
      else if (r) { ring = 'warn'; title = t('Not connected'); meta = t('Trying to connect to the mobile network…'); }
      var simOk = sim ? sim.ok : false;   // stays off until 1015 confirms Ready (no flicker)
      var tr = st.tr || {};
      var sw = $('#dataSw', view);
      if (force === true || !(sw && D.activeElement === sw)) $('#hero', view).innerHTML =
        '<div class="hero"><div class="state"><div class="ring ' + ring + '">' + U.icon(icon) + '</div><div><div class="big">' + esc(title) + '</div><div class="meta">' + esc(meta) + '</div></div></div>' +
        '<div class="stats">' +
        stat(U.icon('down') + ' ' + t('Received'), U.fmtKB(tr.down_bytes), t('Raw counter: {n} (unit assumed KB, as in the stock UI)', { n: tr.down_bytes })) +
        stat(U.icon('up') + ' ' + t('Sent'), U.fmtKB(tr.up_bytes), t('Raw counter: {n} (unit assumed KB, as in the stock UI)', { n: tr.up_bytes })) +
        stat(t('Signal'), r ? U.bars(r.rssi, 5) + ' <span style="font-size:15px">' + r.rssi + '/5</span>' : '—', '') +
        '</div></div>' +
        '<div class="toggle-row"><div class="grow"><b>' + esc(t('Mobile data')) + '</b><small>' + esc(simOk ? t('Share your mobile connection over Wi-Fi.') : sim ? t('Unavailable without a ready SIM card.') : t('Checking SIM…')) + '</small></div>' +
        '<label class="switch"><input type="checkbox" id="dataSw" aria-label="' + esc(t('Mobile data')) + '"' + (simOk && connMode !== '1' ? ' checked' : '') + (simOk && !st.busy ? '' : ' disabled') + '><span></span></label></div>';
      if ($('#dataSw', view)) $('#dataSw', view).onchange = toggleData;

      /* ---- Wi-Fi card ---- */
      var w = st.wan || {}, n = parseInt(tr.client_num, 10), max = parseInt(tr.maxSta, 10);
      $('#wifiCard', view).innerHTML =
        '<h2>' + U.icon('wifi') + esc(t('Wi-Fi')) + '<a class="btn ghost sm right" href="#wifi">' + esc(t('Edit')) + '</a></h2>' +
        '<dl class="kv"><dt>' + esc(t('Network')) + '</dt><dd>' + esc(w.ssid || '—') + '</dd><dd></dd>' +
        '<dt>' + esc(t('Devices')) + '</dt><dd>' + (isFinite(n) ? esc(t('{n} of {m} connected', { n: n, m: isFinite(max) ? max : '?' })) : '—') + '</dd>' +
        '<dd class="act"><a class="btn ghost sm" href="#devices">' + esc(t('Manage')) + '</a></dd></dl>' +
        '<div class="meter"><i style="width:' + (isFinite(n) && max ? Math.min(100, n / max * 100) : 0) + '%"></i></div>';

      /* ---- hotspot card ---- */
      var lvl = r ? parseInt(r.bat_percent, 10) : NaN, chg = !!r && r.bat_charging != null && String(r.bat_charging) !== '0';
      var batt = !r ? '—' : chg ? t('Charging') : (lvl >= 1 && lvl <= 4 ? t('{n} of 4 bars', { n: lvl }) : t('Low'));
      $('#hotCard', view).innerHTML =
        '<h2>' + U.icon('chip') + esc(t('Hotspot')) + '</h2><dl class="kv">' +
        '<dt>' + esc(t('Battery')) + '</dt><dd>' + esc(batt) + '</dd><dd class="act"><a class="btn ghost sm" href="#battery">' + esc(t('Details')) + '</a></dd>' +
        kv(t('LAN address'), w.wlan_ip) + kv(t('Internet IP'), connected() ? w.IP : '') +
        kv(t('DNS'), [w.dns1, w.dns2].filter(Boolean).join(', ')) + kv(t('Firmware'), U.ss('fwversion')) + '</dl>';

      $('#age', view).textContent = NUI.radio.okAt ? U.ago(NUI.radio.okAt) : '';
    }
    function stat(label, value, title) { return '<div class="stat"' + (title ? ' title="' + esc(title) + '"' : '') + '><div class="v">' + value + '</div><div class="l">' + label + '</div></div>'; }
    function kv(k, v) { return '<dt>' + esc(k) + '</dt><dd>' + esc(v || '—') + '</dd><dd></dd>'; }

    function toggleData() {
      var on = this.checked, prev = U.ss('conn_mode');
      st.busy = true; render(true);
      API.set(1004, { conn_mode: on ? '0' : '1' }).then(function () {
        U.ss('conn_mode', on ? '0' : '1');
        U.toast(on ? t('Mobile data on') : t('Mobile data off'));
      }, function (e) { U.ss('conn_mode', prev); U.fail(e, t('Mobile data')); })
        .then(function () { st.busy = false; render(true); });
    }

    var stops = [
      NUI.onRadio(render),
      U.poll(function () { return API.get(1003).then(function (r) { st.tr = r; st.trAt = Date.now(); render(); }); }, 5000),
      // Staggered first calls: the vendor /ajax handler is single-threaded.
      U.poll(function () { return API.get(1015).then(function (r) { st.sim = r; st.simAt = Date.now(); render(); }); }, 30000, { delay: 300 }),
      U.poll(function () { return API.get(1002).then(function (r) { st.wan = r; st.wanAt = Date.now(); render(); }); }, 30000, { delay: 700 })
    ];
    var ageT = setInterval(function () { var a = $('#age', view); if (a) a.textContent = NUI.radio.okAt ? U.ago(NUI.radio.okAt) : ''; }, 1000);
    render();
    return function () { stops.forEach(function (f) { f(); }); clearInterval(ageT); };
  };
})(window);
