/* Sign-in page (index.html): funcNo 1000 {username, password}. */
(function (W) {
  'use strict';
  var U = W.NUI.ui, API = W.NUI_API, $ = U.$;

  function paint() {
    U.$$('[data-t]').forEach(function (e) { e.textContent = t(e.getAttribute('data-t')); });
    U.$$('[data-l]').forEach(function (b) { b.classList.toggle('on', b.getAttribute('data-l') === W.NUI_I18N.lang); });
    var demo = $('#demo');
    if (API.mock) { demo.innerHTML = W.NUI.demoBar ? W.NUI.demoBar() : ''; $('#foot').textContent = 'Demo login: admin / admin'; }
  }
  /* The demo bar markup lives in app.js on main.html; give login a minimal one. */
  W.NUI.demoBar = function () {
    var opts = W.NUI_MOCK.SCENARIOS.map(function (s) { return '<option' + (s === API.scenario ? ' selected' : '') + '>' + s + '</option>'; }).join('');
    return '<div class="demo-bar" role="note">' + U.icon('info') + '<span>' + (API.autoFallback ? 'Hotspot unreachable — DEMO data<span class="long"> (mock /ajax)</span>' : 'DEMO data<span class="long"> (mock /ajax). Nothing is sent to a hotspot.</span>') +
      '</span><label>Scenario <select data-scn>' + opts + '</select></label>' + (location.protocol !== 'file:' ? '<button type="button" data-exit>Use real hotspot</button>' : '') + '</div>';
  };
  function bindDemo() {
    var s = U.$('[data-scn]'); if (s) s.onchange = function () { API.setScenario(s.value); };
    var x = U.$('[data-exit]'); if (x) x.onclick = function () { API.exitMock(); };
  }
  API.onModeChange(function () { paint(); bindDemo(); });

  function showErr(msg) { var e = $('#err'); e.hidden = !msg; e.textContent = msg || ''; }

  function submit(ev) {
    ev.preventDefault();
    var u = $('#u').value.trim(), p = $('#p').value;
    if (!u || !p) { showErr(t('Please enter username and password.')); return; }
    showErr('');
    var btn = $('#go'); btn.disabled = true; btn.innerHTML = '<span class="spin"></span>' + U.esc(t('Signing in…'));
    API.get(1000, { username: u, password: p }).then(function (r) {
      U.ss('nui_auth', '1');
      U.ss('nui_defpw', (u === 'admin' && p === 'admin') ? '1' : null);
      // Same values the stock UI cached in $.session; 1004/1005 have no read-back call.
      ['conn_mode', 'net_mode', 'imei', 'fwversion'].forEach(function (k) { if (r[k] != null) U.ss(k, String(r[k])); });
      // Mint the nui-api messaging token (best-effort; SMS just degrades if the sidecar is absent).
      return API.sms.auth(u, p).catch(function () {});
    }).then(function () {
      location.href = 'main.html';
    }, function (e) {
      showErr(e.transport ? t('Hotspot not responding') : (e.message || t('Login failed')));
      btn.disabled = false; btn.textContent = t('Sign in');
    });
  }

  function start() {
    if (U.ss('nui_auth') === '1') { location.replace('main.html'); return; }
    U.$$('[data-l]').forEach(function (b) { b.onclick = function () { W.NUI_I18N.set(b.getAttribute('data-l')); paint(); bindDemo(); }; });
    $('#f').addEventListener('submit', submit);
    U.bindPeek(document);
    paint(); bindDemo();
    // Off-device (dev server / laptop): probe once so an unreachable hotspot switches to demo
    // data before anyone types a password. On the hotspot itself this is skipped.
    if (!API.mock && location.hostname !== API.DEVICE_HOST) API.call(1001).catch(function () {});
    $('#u').focus();
  }
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', start); else start();
})(window);
