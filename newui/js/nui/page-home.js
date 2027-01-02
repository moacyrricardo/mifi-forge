/* Overview: funcNo 1001 (via shell), 1002, 1003, 1015; toggle = 1004. Internet source (3605, via the shell's
 * NUI.repeater; spec 002): a compact card while the repeater is on, a slim line on 4G only, and a sign-in
 * prompt when the repeater is installed but the sidecar token is missing or expired. */
(function (W) {
  'use strict';
  var U = W.NUI.ui, API = W.NUI_API, NUI = W.NUI, esc = U.esc, $ = U.$, D = document;

  /* watchdog_last: "event=<recovered|fallback_4g|ladder_failed> [count=N] at=<epoch s>". Unknown, empty,
     unparseable or future (device clock ahead by more than 5 min) → left out. */
  var WD = /* i18n */ { recovered: 'Reconnected {t}', fallback_4g: 'Switched to 4G {t}', ladder_failed: 'Reconnect failed {t}' };
  function lastEvent(s) {
    var o = {}; String(s || '').split(/\s+/).forEach(function (kv) { var i = kv.indexOf('='); if (i > 0) o[kv.slice(0, i)] = kv.slice(i + 1); });
    var at = parseInt(o.at, 10), sec = Date.now() / 1000 - at;
    if (!WD[o.event] || !(at > 0) || sec < -300) return '';
    sec = Math.max(0, sec);
    var when = sec < 60 ? t('just now') : sec < 3600 ? t('{n} min ago', { n: Math.round(sec / 60) }) :
      sec < 86400 ? t('{n} h ago', { n: Math.floor(sec / 3600) }) : t('{n} d ago', { n: Math.floor(sec / 86400) });
    return t(WD[o.event], { t: when });
  }
  /* The compact "Internet via Wi-Fi" card (modes wifi / wifi_backup). */
  function srcCard(rp) {
    var act = rp.active, via = act === 'wifi', ch = rp.hotspot_channel || rp.up_channel, ev = lastEvent(rp.watchdog_last);
    var facts = '';
    if (via) {
      facts += '<span id="srcSig" title="' + esc(t('Uplink signal')) + '">' + U.bars(U.dbmBars(rp.up_signal), 5) + '<b>' + esc(rp.up_signal != null ? rp.up_signal + ' dBm' : '—') + '</b></span>';
      if (rp.up_ip) facts += '<span id="srcIp"><span class="k">IP</span>' + esc(rp.up_ip) + '</span>';
      if (ch) facts += '<span id="srcCh">' + esc(t('Channel {c}', { c: ch })) + ' <span class="k">' + esc(t('(shared)')) + '</span></span>';
    }
    if (ev) facts += '<span class="k" id="srcEv">' + U.icon('restart') + esc(ev) + '</span>';
    return '<h2 class="' + (act === 'none' ? 'down' : '') + '">' + U.icon(via ? 'wifi' : act === 'none' ? 'wifioff' : 'signal') +
      esc(via ? t('Internet via Wi-Fi') : act === 'none' ? (rp.mode === 'wifi' ? t('No internet: Wi-Fi uplink down (Wi-Fi only)') : t('Wi-Fi uplink down, reconnecting…')) : t('Internet via 4G')) +
      '<a class="btn ghost sm right" href="#uplink">' + esc(t('Change')) + '</a></h2>' +
      '<div class="src-body"><span class="ssid">' + esc(rp.up_ssid || rp.network || '') + ' <span class="chip me">' + esc(rp.mode === 'wifi' ? t('Wi-Fi only') : t('Wi-Fi, 4G backup')) + '</span></span>' +
      (facts ? '<div class="src-facts">' + facts + '</div>' : '') + '</div>';
  }

  NUI.pages.home = function (view) {
    var st = { wan: null, wanAt: 0, tr: null, trAt: 0, sim: null, simAt: 0, busy: false };
    view.innerHTML =
      '<div class="page-h"><div><h1>' + esc(t('Overview')) + '</h1></div><span class="muted" id="age" style="font-size:13px"></span></div>' +
      '<div id="alerts"></div><div class="grid" id="cards">' +
      '<section class="card c12 src-card" id="srcCard" style="display:none"></section>' +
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
      /* ---- internet source (spec 002) ---- */
      var rp = NUI.repeater, on = !!(rp && rp.repeater_installed && (rp.mode === 'wifi' || rp.mode === 'wifi_backup'));
      if (rp && rp.repeater_installed && !on) {
        a += '<div class="src-line slim" id="src4g">' + U.icon('signal') + '<div class="grow src-4g"><b>' + esc(t('Internet via 4G')) + '</b><span class="muted sep">·</span>' +
          '<a class="go" href="#uplink">' + esc(t('Use a Wi-Fi network instead →')) + '</a></div></div>';
      } else if (!rp && NUI.repSignin && NUI.repInstalled()) {
        a += '<div class="src-line slim" id="srcSignin">' + U.icon('lock') + '<div class="grow"><b>' + esc(t('Sign in again to see the internet source')) + '</b></div>' +
          '<button class="btn ghost sm" type="button" id="srcSigninBtn">' + esc(t('Sign in again')) + '</button></div>';
      }
      $('#alerts', view).innerHTML = a;
      if ($('#srcSigninBtn', view)) $('#srcSigninBtn', view).onclick = function () { NUI.logout && NUI.logout(); };
      var sc = $('#srcCard', view);
      sc.style.display = on ? '' : 'none';
      sc.innerHTML = on ? srcCard(rp) : '';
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
        kv(t('LAN address'), w.wlan_ip) + kv(t('Internet IP'), rp && rp.active === 'wifi' ? rp.up_ip : rp && rp.repeater_installed && rp.active === 'none' ? '' : connected() ? w.IP : '') +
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
      NUI.onRepeater(render),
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
