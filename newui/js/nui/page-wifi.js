/* Wi-Fi: read 1006 + 1009; save SSID 1007 and security 1010 as separate changes.
 * Either save restarts Wi-Fi, so after the call we wait for the hotspot to answer again and
 * verify the change with the matching read (1006 / 1009) before declaring success. */
(function (W) {
  'use strict';
  var U = W.NUI.ui, API = W.NUI_API, NUI = W.NUI, esc = U.esc, $ = U.$;
  // encryp_type values used by the stock form.
  var SEC = /* i18n */ [
    { v: 4, name: 'WPA2 · AES', sub: 'Works with all modern devices.', tag: ['Recommended', ''] },
    { v: 3, name: 'WPA2 · TKIP', sub: 'Only if a device can\'t join with AES.', tag: ['Legacy', 'w'] },
    { v: 2, name: 'WPA · AES', sub: 'For very old devices.', tag: ['Legacy', 'w'] },
    { v: 1, name: 'WPA · TKIP', sub: 'Oldest option. Slow and weak.', tag: ['Legacy', 'w'] },
    { v: 0, name: 'Open', sub: 'No password. Anyone nearby can join and use your data.', tag: ['Unsafe', 'b'] }
  ];
  var PW_RE = /^[A-Za-z0-9]{8,63}$/;   // stock form accepted letters and digits only

  NUI.pages.wifi = function (view) {
    var st = { w: null, s: null, err: null, sec: null, task: null };
    view.innerHTML =
      '<div class="page-h"><div><h1>' + esc(t('Wi-Fi network')) + '</h1><p>' + esc(t('Name, security and password for your hotspot.')) + '</p></div></div>' +
      '<div class="narrow"><div id="err"></div><section class="card" id="nameCard"><p class="muted">' + esc(t('Loading…')) + '</p></section><section class="card" id="secCard"></section>' +
      '<div class="alert info" style="margin-top:16px">' + U.icon('info') + '<div>' + esc(t('Each save restarts Wi-Fi. Devices — including this one, if it\'s on Wi-Fi — disconnect and must rejoin. This page then checks the change automatically.')) + '</div></div></div>';

    function load() {
      return Promise.all([API.get(1006), API.get(1009)]).then(function (r) {
        st.w = r[0]; st.s = r[1]; st.err = null;
        st.sec = parseInt(st.s.encryp_type, 10); if (!isFinite(st.sec)) st.sec = 0;
        render();
      }, function (e) { st.err = e; $('#err', view).innerHTML = '<div class="alert stale">' + U.icon('clock') + '<div class="grow"><b>' + esc(t('Hotspot not responding')) + '</b>' + esc(e.message) + '</div></div>'; });
    }

    function render() {
      var w = st.w, s = st.s;
      var off = String(w.wifi_status) === '0';   // firmware may send a number or a string
      $('#err', view).innerHTML = off ? '<div class="alert warn">' + U.icon('wifioff') + '<div>' + esc(t('Wi-Fi is turned off on the hotspot.')) + '</div></div>' : '';
      $('#nameCard', view).innerHTML =
        '<h2>' + U.icon('wifi') + esc(t('Network name')) + '</h2>' +
        '<label class="field"><span>' + esc(t('Network name (SSID)')) + ' <span class="counter" id="ssidCnt"></span></span><input class="inp" id="ssid" maxlength="32" autocapitalize="none" spellcheck="false" value="' + esc(w.ssid || '') + '"><small id="ssidHint"></small></label>' +
        '<dl class="kv" style="margin-bottom:14px"><dt>' + esc(t('Status')) + '</dt><dd>' + esc(off ? t('Off') : t('On')) + '</dd><dd></dd>' +
        '<dt>' + esc(t('Max devices')) + '</dt><dd>' + esc(w.maxSta || '—') + '</dd><dd></dd>' +
        '<dt>MAC</dt><dd class="mono">' + esc(w.mac || '—') + '</dd><dd></dd>' +
        (NUI.repeater && NUI.repeater.active === 'wifi' ? '<dt>' + esc(t('Channel')) + '</dt><dd>' + esc(NUI.repeater.hotspot_channel || '—') + '</dd><dd class="act"><span class="locked" id="chLocked">' + U.icon('lock') + esc(t('Set by uplink')) + '</span></dd>' : '') +
        '</dl>' +
        (NUI.repeater && NUI.repeater.active === 'wifi' ? '<p class="muted small" style="margin:-4px 0 14px">' + esc(t('One radio serves both the uplink and this hotspot, so they share a channel. Change it on that network\'s router, or switch to 4G only on the Internet source page.')) + '</p>' : '') +
        '<div class="row end"><button type="button" class="btn" id="saveName" disabled>' + esc(t('Save name')) + '</button></div>';
      var ssid = $('#ssid', view);
      ssid.oninput = function () { checkSsid(); };
      checkSsid();
      $('#saveName', view).onclick = saveName;

      $('#secCard', view).innerHTML =
        '<h2>' + U.icon('lock') + esc(t('Security')) + '</h2><div class="opts" role="radiogroup" id="secOpts">' +
        SEC.map(function (o) {
          var on = st.sec === o.v;
          return '<label class="opt' + (on ? ' on' : '') + '" data-sec="' + o.v + '"><input type="radio" name="sec"' + (on ? ' checked' : '') + '><b>' + esc(t(o.name)) + ' <span class="tag ' + o.tag[1] + '">' + esc(t(o.tag[0])) + '</span></b><small>' + esc(t(o.sub)) + '</small></label>';
        }).join('') + '</div>' +
        '<div class="alert bad" id="openWarn" style="margin:14px 0 0" hidden>' + U.icon('alert') + '<div>' + esc(t('An open network lets anyone nearby use your data allowance and see unencrypted traffic.')) + '</div></div>' +
        '<label class="field" id="pwField" style="margin-top:14px"><span>' + esc(t('Wi-Fi password')) + '</span>' +
        '<div class="pw"><input class="inp" id="wpw" type="password" maxlength="63" autocomplete="new-password" autocapitalize="none" spellcheck="false" value="' + esc(s.pwd || '') + '"><button type="button" class="icon-btn" data-peek="wpw"></button></div>' +
        '<div class="strength" id="str"><i></i><i></i><i></i><i></i></div><small id="pwHint"></small></label>' +
        '<div class="row end"><button type="button" class="btn" id="saveSec" disabled>' + esc(t('Save security')) + '</button></div>';
      U.bindPeek(view);
      U.$$('[data-sec]', view).forEach(function (o) { o.onclick = function (e) { e.preventDefault(); st.sec = +o.getAttribute('data-sec'); U.$$('[data-sec]', view).forEach(function (x) { x.classList.toggle('on', x === o); }); checkSec(); }; });
      $('#wpw', view).oninput = checkSec;
      $('#saveSec', view).onclick = saveSec;
      checkSec();
    }

    function checkSsid() {
      var v = $('#ssid', view).value, n = v.length, hint = $('#ssidHint', view);
      $('#ssidCnt', view).textContent = n + '/32';
      var bad = n < 1 || n > 32;
      hint.className = bad ? 'err' : ''; hint.textContent = bad ? t('1–32 characters.') : '';
      $('#saveName', view).disabled = bad || v === st.w.ssid;
      return !bad;
    }
    function strength(v) {
      var s = 0; if (v.length >= 8) s++; if (v.length >= 12) s++;
      if (/[a-z]/.test(v) && /[A-Z]/.test(v) && /\d/.test(v)) s++; if (v.length >= 16) s++;
      if (/^(\d+|[a-z]+)$/i.test(v) && v.length < 12) s = Math.min(s, 1);
      if (/^(12345678|123456789|1234567890|password|qwerty)/i.test(v)) s = Math.min(s, 1);
      return s;
    }
    function checkSec() {
      var open = st.sec === 0, v = $('#wpw', view).value;
      $('#openWarn', view).hidden = !open; $('#pwField', view).hidden = open;
      var ok = open || PW_RE.test(v), s = strength(v), col = ['var(--line)', 'var(--bad)', 'var(--warn)', 'var(--ok)', 'var(--ok)'][s];
      U.$$('#str i', view).forEach(function (x, i) { x.style.background = i < s ? col : 'var(--line)'; });
      var hint = $('#pwHint', view);
      if (!open) {
        hint.className = ok ? '' : 'err';
        hint.textContent = ok ? [t('Weak — easy to guess'), t('Weak — easy to guess'), t('Fair'), t('Good'), t('Strong')][s] + ' · ' + v.length + '/63' :
          t('8–63 letters and digits (A–Z, a–z, 0–9). Symbols aren\'t supported by this firmware.');
        $('#wpw', view).classList.toggle('bad', !ok && v.length > 0);
      }
      var changed = st.sec !== parseInt(st.s.encryp_type, 10) || (!open && v !== st.s.pwd);
      $('#saveSec', view).disabled = !ok || !changed;
    }

    function saveName() {
      if (!checkSsid()) return;
      var ssid = $('#ssid', view).value;
      confirmRestart(t('Rename Wi-Fi to “{s}”?', { s: ssid }), t('Reconnect your devices to “{s}” with the same password.', { s: ssid })).then(function (ok) {
        if (!ok) return;
        apply(function () { return API.set(1007, { ssid: ssid }, { timeout: 25000 }); }, function () {
          return API.get(1006).then(function (r) { return r.ssid === ssid ? null : t('The hotspot still reports “{s}”.', { s: r.ssid }); });
        }, ssid);
      });
    }
    function saveSec() {
      var v = st.sec === 0 ? '' : $('#wpw', view).value, enc = st.sec, ssid = st.w.ssid;
      var msg = enc === 0 ? t('Devices can rejoin “{s}” without a password.', { s: ssid }) : t('Rejoin “{s}” with the new password on each device.', { s: ssid });
      confirmRestart(t('Change Wi-Fi security?'), msg, enc === 0).then(function (ok) {
        if (!ok) return;
        apply(function () { return API.set(1010, { encryp_type: String(enc), pwd: v }, { timeout: 25000 }); }, function () {
          return API.get(1009).then(function (r) {
            if (parseInt(r.encryp_type, 10) !== enc) return t('The hotspot reports a different security mode.');
            if (enc !== 0 && r.pwd !== v) return t('The hotspot reports a different password.');
            return null;
          });
        }, ssid);
      });
    }
    function confirmRestart(title, reconnect, danger) {
      return U.modal({ title: title, ok: t('Save & restart Wi-Fi'), danger: !!danger,
        html: '<p>' + esc(t('Wi-Fi restarts for about 30 seconds. Every connected device drops off.')) + '</p><p><b>' + esc(reconnect) + '</b></p>' });
    }

    /* Save → (Wi-Fi drops) → poll until the hotspot answers → verify with the read. */
    function apply(doSave, verify, ssid) {
      var t0 = Date.now(), LIMIT = 120000, task = st.task = U.task();
      U.busy.show(t('Saving…'), t('Sending the change to the hotspot.'), true);
      doSave().then(function () { if (!task.dead) wait(); }, function (e) {
        if (task.dead) return;
        if (e.transport) return wait();             // expected: Wi-Fi restarted under the request
        task.cancel(); U.busy.hide(); U.fail(e, t('Save failed'));
      });
      function wait() {
        U.busy.update(t('Wi-Fi is restarting…'), t('If this device is on Wi-Fi, reconnect it to “{s}”. This page checks automatically.', { s: ssid }));
        U.busy.actions('');
        (function tick() {
          if (task.dead) return;
          U.busy.progress((Date.now() - t0) / LIMIT);
          if (Date.now() - t0 > LIMIT) return giveUp();
          task.after(3000, function () {
            verify().then(function (problem) {
              if (task.dead) return;
              task.cancel(); U.busy.hide();
              if (problem) U.modal({ title: t('Change not confirmed'), ok: t('OK'), html: '<p>' + esc(problem) + '</p><p>' + esc(t('Try saving again.')) + '</p>' });
              else U.toast(t('Verified — Wi-Fi settings applied'));
              load();
            }, function (e) {
              if (task.dead) return;
              if (e.transport) tick(); else { task.cancel(); U.busy.hide(); U.fail(e); load(); }
            });
          });
        })();
      }
      function giveUp() {
        U.busy.update(t('Can\'t reach the hotspot'), t('Make sure this device is connected to “{s}”, then check again.', { s: ssid }));
        var a = U.busy.actions('<button type="button" class="btn" data-again>' + esc(t('Check again')) + '</button> <button type="button" class="btn ghost" data-close>' + esc(t('Close')) + '</button>');
        $('[data-again]', a).onclick = function () { t0 = Date.now(); wait(); };
        $('[data-close]', a).onclick = function () { task.cancel(); U.busy.hide(); };
      }
    }

    load();
    return function () { if (st.task) st.task.cancel(); U.busy.hide(); };
  };
})(window);
