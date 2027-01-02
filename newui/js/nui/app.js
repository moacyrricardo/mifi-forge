/* App shell for main.html: auth gate, navigation, hash router, header status (funcNo 1001). */
(function (W) {
  'use strict';
  var U = W.NUI.ui, API = W.NUI_API, $ = U.$, esc = U.esc, D = document;
  var NUI = W.NUI;
  NUI.pages = NUI.pages || {};

  /* Login gate. The stock firmware has no server-side session either: this only keeps
     casual visitors on the sign-in page, exactly like the stock UI did. */
  if (U.ss('nui_auth') !== '1') { location.replace('index.html' + location.search); return; }

  var ROUTES = [
    { id: 'home', icon: 'home', label: 'Overview', tab: 'Overview' },
    // Phone tab 2 (spec 002): "Internet" (Internet source) while the repeater is installed, else "Network".
    { id: 'mobile', icon: 'signal', label: 'Mobile network', group: 'Connection', tab: 'Network', tabUnless: 'repeater' },
    { id: 'sim', icon: 'sim', label: 'SIM card', group: 'Connection' },
    { id: 'sms', icon: 'mail', label: 'Messages', group: 'Connection' },
    // Wi-Fi repeater (spec 001). Shown while the repeater is installed: the live 3605 answer, else the one
    // remembered in this browser (spec 002), so a reboot or an expired token doesn't hide it.
    { id: 'uplink', icon: 'globe', label: 'Internet source', group: 'Connection', needs: 'repeater', tab: 'Internet' },
    { id: 'wifi', icon: 'wifi', label: 'Wi-Fi network', group: 'Wi-Fi', tab: 'Wi-Fi' },
    { id: 'devices', icon: 'devices', label: 'Connected devices', group: 'Wi-Fi', tab: 'Devices' },
    { id: 'battery', icon: 'battery', label: 'Battery', group: 'System' },
    { id: 'device', icon: 'chip', label: 'Device', group: 'System' },
    { id: 'password', icon: 'lock', label: 'Admin password', group: 'System' },
    { id: 'help', icon: 'help', label: 'Help', group: 'System' }
  ];
  var current = null, cleanup = null;

  /* ---------- radio/header status: funcNo 1001 every 5 s ---------- */
  var radio = NUI.radio = { data: null, okAt: 0, error: null, subs: [] };
  NUI.onRadio = function (fn) { radio.subs.push(fn); if (radio.data || radio.error) fn(radio); return function () { radio.subs = radio.subs.filter(function (f) { return f !== fn; }); }; };
  NUI.isStale = function (okAt) { return !okAt || Date.now() - okAt > 15000; };
  function pollRadio() {
    return API.get(1001).then(function (r) {
      r.rssi = parseInt(r.rssi, 10) || 0;
      radio.data = r; radio.okAt = Date.now(); radio.error = null;
    }, function (e) { radio.error = e; }).then(function () {
      renderPills(); radio.subs.forEach(function (f) { f(radio); });
    });
  }

  function renderPills() {
    var el = $('#pills'); if (!el || D.hidden) return;
    var r = radio.data, stale = NUI.isStale(radio.okAt);
    if (!r) { el.innerHTML = radio.error ? '<span class="pill warn">' + U.icon('clock') + esc(t('Hotspot not responding')) + '</span>' : ''; return; }
    // Spec 002, header variant B: while the repeater carries the traffic, a Wi-Fi pill goes in front of the
    // unchanged 4G pill, and Online follows the real internet source (Wi-Fi), else 4G data as before.
    // active=none (the Wi-Fi uplink is down and 4G isn't carrying clients: Wi-Fi only, or backup mode still
    // retrying) means Offline even if 4G data is up: clients can't use it (PR #9 review N4).
    var rp = NUI.repeater, up = !!(rp && rp.active === 'wifi'), down = !!(rp && rp.repeater_installed && rp.active === 'none');
    var connected = !down && (up || String(r.netstatus).toLowerCase() === 'connected');
    var rat = (!r.netmode || /unknown/i.test(r.netmode)) ? (r.rssi ? '' : t('No signal')) : r.netmode;
    // Stock main.js: bat_charging "0" = on battery, anything else = charging.
    var lvl = parseInt(r.bat_percent, 10), charging = r.bat_charging != null && String(r.bat_charging) !== '0';
    var pct = lvl >= 1 && lvl <= 4 ? lvl * 25 : 0;
    var h = '';
    if (stale) h += '<span class="pill warn" title="' + esc(U.ago(radio.okAt)) + '">' + U.icon('clock') + '<span class="hide-m">' + esc(t('Hotspot not responding')) + '</span></span>';
    if (up) h += '<span class="pill up" id="upPill" title="' + esc(t('Uplink signal') + (rp.up_signal != null ? ' ' + rp.up_signal + ' dBm' : '')) + '">' + U.icon('wifi') + U.bars(U.dbmBars(rp.up_signal), 5) +
      '<span class="tx hide-m">' + esc(t('Wi-Fi · {s}', { s: rp.up_ssid || rp.network || '' })) + '</span><span class="tx show-m">' + esc(t('Wi-Fi')) + '</span></span>';
    h += '<span class="pill' + (r.rssi ? '' : ' bad') + '" title="' + esc(t('Signal')) + ' ' + r.rssi + '/5">' + U.bars(r.rssi, 5) + esc(rat) + '</span>';
    if (r.oper) h += '<span class="pill hide-m">' + esc(r.oper) + '</span>';
    h += '<span class="pill hide-m ' + (connected ? 'ok' : '') + '"><span class="dot"></span>' + esc(connected ? t('Online') : t('Offline')) + '</span>';
    h += '<span class="pill" title="' + esc(t('Battery')) + (charging ? ' · ' + esc(t('Charging')) : '') + '"><span class="batt"><span class="shell"><span class="lvl" style="width:' + (charging ? 100 : pct) + '%"></span></span>' +
      (charging ? '<span class="hide-m">' + esc(t('Charging')) + '</span>⚡' : '') + '</span></span>';
    el.innerHTML = h;
    el.classList.toggle('stale-dim', false);
  }

  /* ---------- shell ---------- */
  function shell() {
    D.title = '4G MiFi';
    D.body.insertAdjacentHTML('beforeend',
      '<div id="demo"></div>' +
      '<header class="top"><a class="wordmark" href="#home">4G Mi<b>Fi</b></a><span class="spacer"></span>' +
      '<div class="pills" id="pills"></div>' +
      '<div class="seg hide-m" id="langSeg"></div>' +
      '<button class="icon-btn hide-m" id="themeBtn" type="button"></button>' +
      '<button class="icon-btn hide-m" id="logoutBtn" type="button"></button></header>' +
      '<div class="layout"><nav class="side" id="side" aria-label="Main"></nav><main class="view" id="view" tabindex="-1"></main></div>' +
      '<nav class="tabbar" id="tabbar" aria-label="Main"></nav><div id="sheetRoot"></div>');
    $('#logoutBtn').onclick = logout;
    NUI.logout = logout;
    $('#themeBtn').onclick = cycleTheme;
    renderChrome();
    renderDemo();
    API.onModeChange(renderDemo);
  }
  function renderChrome() {
    var side = '', grp = null;
    ROUTES.filter(shown).forEach(function (r) {
      if (r.group && r.group !== grp) { grp = r.group; side += '<div class="nav-group">' + esc(t(grp)) + '</div>'; }
      side += '<a class="nav-item" href="#' + r.id + '" data-r="' + r.id + '">' + U.icon(r.icon) + '<span>' + esc(t(r.label)) + '</span>' + badge(r.id) + '</a>';
    });
    $('#side').innerHTML = side;
    var tb = '';
    ROUTES.filter(isTab).forEach(function (r) {
      tb += '<button type="button" data-r="' + r.id + '" onclick="location.hash=\'' + r.id + '\'">' + U.icon(r.icon) + '<span>' + esc(t(r.tab)) + '</span></button>';
    });
    tb += '<button type="button" id="moreBtn" data-more>' + U.icon('more') + '<span>' + esc(t('More')) + '</span></button>';
    $('#tabbar').innerHTML = tb;
    $('#moreBtn').onclick = openSheet;
    var lang = W.NUI_I18N.lang;
    $('#langSeg').innerHTML = U.langButtons(lang);
    U.$$('[data-l]', $('#langSeg')).forEach(function (b) { b.onclick = function () { setLang(b.getAttribute('data-l')); }; });
    var th = U.theme.get();
    $('#themeBtn').innerHTML = U.icon(U.theme.isDark() ? 'moon' : 'sun');
    $('#themeBtn').title = t('Theme') + ': ' + t(th === 'auto' ? 'Auto' : th === 'dark' ? 'Dark' : 'Light');
    $('#logoutBtn').innerHTML = U.icon('logout'); $('#logoutBtn').title = t('Sign out');
    markNav();
  }
  function shown(r) { return r.needs !== 'repeater' || NUI.repInstalled(); }
  function isTab(r) { return !!r.tab && shown(r) && !(r.tabUnless === 'repeater' && NUI.repInstalled()); }
  function badge(id) {
    if (id === 'password' && U.ss('nui_defpw') === '1') return '<span class="badge bad">!</span>';
    if (id === 'devices' && NUI.clientCount != null) return '<span class="badge">' + NUI.clientCount + '</span>';
    if (id === 'sms' && NUI.smsUnread) return '<span class="badge">' + NUI.smsUnread + '</span>';
    return '';
  }
  var lastBadgeKey = null;
  NUI.refreshBadges = function () {
    // Only rebuild the nav when a badge actually changed (keeps focus, no DOM churn every poll).
    var key = U.ss('nui_defpw') + '|' + NUI.clientCount + '|' + NUI.smsUnread + '|' + NUI.repInstalled();
    if (key === lastBadgeKey) return;
    lastBadgeKey = key; renderChrome();
  };
  function markNav() {
    U.$$('[data-r]').forEach(function (a) { a.classList.toggle('on', a.getAttribute('data-r') === current); });
    var more = $('#moreBtn'); if (more) more.classList.toggle('on', !ROUTES.some(function (r) { return r.id === current && isTab(r); }));
  }
  function openSheet() {
    var root = $('#sheetRoot');
    var h = '<div class="sheet-bg" data-close></div><div class="sheet" role="dialog" aria-label="' + esc(t('More')) + '"><div class="grab"></div>';
    // Mobile network comes first here once it has lost its tab: it's already first in ROUTES after Overview.
    ROUTES.filter(function (r) { return !isTab(r) && shown(r); }).forEach(function (r) {
      h += '<a class="nav-item" href="#' + r.id + '" data-close>' + U.icon(r.icon) + '<span>' + esc(t(r.label)) + '</span>' + badge(r.id) + '</a>';
    });
    var lang = W.NUI_I18N.lang;
    h += '<div class="row" style="padding:10px 10px 4px;justify-content:space-between"><span class="muted">' + esc(t('Language')) + '</span><div class="seg">' + U.langButtons(lang) + '</div></div>';
    var th = U.theme.get();
    h += '<div class="row" style="padding:6px 10px;justify-content:space-between"><span class="muted">' + esc(t('Theme')) + '</span><div class="seg">' +
      ['auto', 'light', 'dark'].map(function (x) { return '<button type="button" data-th="' + x + '" class="' + (th === x ? 'on' : '') + '">' + esc(t(x === 'auto' ? 'Auto' : x === 'light' ? 'Light' : 'Dark')) + '</button>'; }).join('') + '</div></div>';
    h += '<button class="nav-item" type="button" data-logout>' + U.icon('logout') + '<span>' + esc(t('Sign out')) + '</span></button></div>';
    root.innerHTML = h;
    U.$$('[data-close]', root).forEach(function (x) { x.addEventListener('click', function () { root.innerHTML = ''; }); });
    U.$$('[data-l]', root).forEach(function (b) { b.onclick = function () { root.innerHTML = ''; setLang(b.getAttribute('data-l')); }; });
    U.$$('[data-th]', root).forEach(function (b) { b.onclick = function () { U.theme.set(b.getAttribute('data-th')); openSheet(); renderChrome(); }; });
    $('[data-logout]', root).onclick = logout;
  }
  function setLang(l) { W.NUI_I18N.set(l); renderChrome(); renderPills(); renderDemo(); route(true); }
  function cycleTheme() {
    var order = ['auto', 'light', 'dark'], cur = U.theme.get();
    U.theme.set(order[(order.indexOf(cur) + 1) % 3]); renderChrome();
    U.toast(t('Theme') + ': ' + t(U.theme.get() === 'auto' ? 'Auto' : U.theme.get() === 'dark' ? 'Dark' : 'Light'));
  }
  function logout() {
    ['nui_auth', 'nui_defpw', 'conn_mode', 'net_mode', 'imei', 'fwversion', 'nui_sms_token'].forEach(function (k) { U.ss(k, null); });
    location.href = 'index.html';
  }

  /* ---------- demo bar (only in mock mode) ---------- */
  function renderDemo() {
    var el = $('#demo'); if (!el) return;
    if (!API.mock) { el.innerHTML = ''; return; }
    el.innerHTML = NUI.demoBar();
    NUI.bindDemoBar(el);
  }
  NUI.demoBar = function () {
    var opts = W.NUI_MOCK.SCENARIOS.map(function (s) { return '<option' + (s === API.scenario ? ' selected' : '') + '>' + s + '</option>'; }).join('');
    return '<div class="demo-bar" role="note">' + U.icon('info') + '<span>' +
      (API.autoFallback ? 'Hotspot unreachable — DEMO data<span class="long"> (mock /ajax)</span>' : 'DEMO data<span class="long"> (mock /ajax). Nothing is sent to a hotspot.</span>') +
      '</span><label>Scenario <select data-scn>' + opts + '</select></label>' +
      (location.protocol !== 'file:' ? '<button type="button" data-exit>Use real hotspot</button>' : '') + '</div>';
  };
  NUI.bindDemoBar = function (el) {
    var s = $('[data-scn]', el); if (s) s.onchange = function () { API.setScenario(s.value); };
    var x = $('[data-exit]', el); if (x) x.onclick = function () { API.exitMock(); };
  };

  /* ---------- router ---------- */
  function route(force) {
    var id = (location.hash || '#home').slice(1);
    if (!NUI.pages[id]) id = 'home';
    if (id === current && !force) return;
    if (cleanup) { try { cleanup(); } catch (e) {} cleanup = null; }
    current = id; markNav();
    // Each page gets a fresh container: late async renders from the previous page land in a
    // detached node instead of the new page.
    var view = $('#view'), root = D.createElement('div');
    view.innerHTML = ''; view.appendChild(root);
    W.scrollTo(0, 0);
    cleanup = NUI.pages[id](root) || null;
    var r = ROUTES.filter(function (x) { return x.id === id; })[0];
    D.title = (r ? t(r.label) + ' · ' : '') + '4G MiFi';
  }
  NUI.go = function (id) { if (location.hash === '#' + id) route(true); else location.hash = id; };

  /* Close any open row menu on outside click / Escape. */
  D.addEventListener('click', function (e) { if (!e.target.closest('.menu,[data-menu]')) U.$$('.menu.show').forEach(function (m) { m.classList.remove('show'); }); });
  D.addEventListener('keydown', function (e) { if (e.key === 'Escape') { U.$$('.menu.show').forEach(function (m) { m.classList.remove('show'); }); $('#sheetRoot') && ($('#sheetRoot').innerHTML = ''); } });

  /* Wi-Fi repeater status (3605) for the nav, the header, the Overview and the Wi-Fi page channel row.
     NUI.repeater: the last good reply, or null while unknown or while a sign-in is needed (NUI.repSignin:
     no sidecar token, or it expired). "Installed" is remembered in localStorage, so the Internet source
     entry stays in the menu after a reboot or 12 h, when the token is gone (spec 002). */
  var K_REP = 'nui_rep_installed';
  NUI.repeater = null; NUI.repSignin = false;
  var repSubs = [];
  NUI.onRepeater = function (fn) { repSubs.push(fn); return function () { repSubs = repSubs.filter(function (f) { return f !== fn; }); }; };
  // The last explicit answer stays in memory for this page too, so a lost token doesn't flip the tab back
  // to "Network" when browser storage is blocked (PR #9 review N3).
  var repKnown = null;
  NUI.repInstalled = function () { return NUI.repeater ? !!NUI.repeater.repeater_installed : repKnown != null ? repKnown : U.ls(K_REP) === '1'; };
  NUI.setRepeater = function (r, signin) {
    NUI.repeater = r || null; NUI.repSignin = !!signin;
    if (r && r.repeater_installed != null) { repKnown = !!r.repeater_installed; U.ls(K_REP, r.repeater_installed ? '1' : '0'); }
    NUI.refreshBadges(); renderPills(); repSubs.forEach(function (f) { f(); });
  };
  function pollRepeater() {
    if (!API.mock && !API.sms.hasToken()) { NUI.setRepeater(null, true); return Promise.resolve(); }
    return API.repeater.status().then(function (r) { NUI.setRepeater(r); }, function (e) {
      if (e && e.expired) NUI.setRepeater(null, true);
      else if (e && e.reply && e.reply.unavailable) NUI.setRepeater({ repeater_installed: false });
    });
  }
  NUI.pollRepeater = pollRepeater;

  NUI.smsUnread = 0;
  function pollSms() {
    if (!API.sms.hasToken()) return Promise.resolve();
    return API.sms.unread().then(function (n) { if (n !== NUI.smsUnread) { NUI.smsUnread = n; NUI.refreshBadges(); } }, function () {});
  }
  function start() {
    shell();
    W.addEventListener('hashchange', function () { route(); });
    route();
    U.poll(pollRadio, 5000);
    setInterval(renderPills, 5000);
    U.poll(pollSms, 30000);
    U.poll(pollRepeater, 30000);
  }
  if (D.readyState === 'loading') D.addEventListener('DOMContentLoaded', start); else start();
})(window);
