/* SIM (1015), Device info (1029) + restart (1013) / factory reset (1014),
 * Admin password (1020), Help. Factory/debug calls (2000/2001/2003/2004) are deliberately absent. */
(function (W) {
  'use strict';
  var U = W.NUI.ui, API = W.NUI_API, NUI = W.NUI, esc = U.esc, $ = U.$;

  function head(title, sub) { return '<div class="page-h"><div><h1>' + esc(title) + '</h1>' + (sub ? '<p>' + esc(sub) + '</p>' : '') + '</div></div>'; }
  function copyBtn(v, label) { return v ? '<button type="button" class="icon-btn" data-copy="' + esc(v) + '" data-label="' + esc(label) + '" title="' + esc(t('Copy')) + '">' + U.icon('copy') + '</button>' : ''; }
  function bindCopy(root) { U.$$('[data-copy]', root).forEach(function (b) { b.onclick = function () { U.copy(b.getAttribute('data-copy'), b.getAttribute('data-label')); }; }); }
  function stale(e) { return '<div class="alert stale">' + U.icon('clock') + '<div class="grow"><b>' + esc(t('Hotspot not responding')) + '</b>' + esc(e && e.message || '') + '</div></div>'; }

  /* ---------------- SIM ---------------- */
  NUI.pages.sim = function (view) {
    view.innerHTML = head(t('SIM card'), t('Card status and which SIM the hotspot uses.')) +
      '<div class="grid"><section class="card c6" id="simCard"><p class="muted">' + esc(t('Loading…')) + '</p></section>' +
      '<section class="card c6"><h2>' + esc(t('Active SIM')) + '</h2><div class="opts">' +
      '<label class="opt on"><input type="radio" checked disabled><b>' + esc(t('Physical SIM')) + '</b><small>' + esc(t('Card in the slot.')) + '</small></label>' +
      '<label class="opt disabled" title="' + esc(t('Not available on this unit')) + '"><input type="radio" disabled><b>eSIM <span class="tag n">' + esc(t('Not available')) + '</span></b><small>' + esc(t('No eSIM is provisioned on this device.')) + '</small></label>' +
      '</div></section></div>';
    function load() {
      return API.get(1015).then(function (r) {
        var s = U.simState(r.sim_status);
        $('#simCard', view).innerHTML = '<h2>' + U.icon('sim') + esc(t('Status')) + '<span class="pill right ' + (s.ok ? 'ok' : 'bad') + '"><span class="dot"></span>' + esc(s.label) + '</span></h2>' +
          '<dl class="kv"><dt>IMSI</dt><dd class="mono">' + esc(r.imsi || '—') + '</dd><dd class="act">' + copyBtn(r.imsi, 'IMSI') + '</dd>' +
          '<dt>ICCID</dt><dd class="mono">' + esc(r.iccid || '—') + '</dd><dd class="act">' + copyBtn(r.iccid, 'ICCID') + '</dd></dl>' +
          (s.key === 'absent' ? '<p class="muted" style="font-size:13px;margin:12px 0 0">' + esc(t('Power off the hotspot before inserting a SIM.')) + '</p>' : '');
        bindCopy(view);
      }, function (e) { $('#simCard', view).innerHTML = stale(e); });
    }
    return U.poll(load, 15000);
  };

  /* ---------------- Device + maintenance ---------------- */
  NUI.pages.device = function (view) {
    view.innerHTML = head(t('Device'), t('Hardware details and maintenance.')) +
      '<div class="grid"><section class="card c6" id="about"><p class="muted">' + esc(t('Loading…')) + '</p></section>' +
      '<section class="card c6"><h2>' + esc(t('Maintenance')) + '</h2>' +
      '<div class="op"><div class="grow"><b>' + esc(t('Restart')) + '</b><small>' + esc(t('Reboots the hotspot. Takes about a minute.')) + '</small></div><button type="button" class="btn ghost" id="reboot">' + U.icon('restart') + esc(t('Restart')) + '</button></div>' +
      '<div class="op"><div class="grow"><b>' + esc(t('Factory reset')) + '</b><small>' + esc(t('Erases Wi-Fi name and password, APN profiles and the admin password.')) + '</small></div><button type="button" class="btn danger ghost" id="reset">' + esc(t('Reset…')) + '</button></div>' +
      '</section></div>';
    API.get(1029).then(function (r) {
      function row(k, v, c) { return '<dt>' + esc(k) + '</dt><dd' + (c ? ' class="mono"' : '') + '>' + esc(v || t('Unavailable')) + '</dd><dd class="act">' + (c && v ? copyBtn(v, k) : '') + '</dd>'; }
      $('#about', view).innerHTML = '<h2>' + U.icon('chip') + esc(t('About')) + '</h2><dl class="kv">' +
        row(t('Manufacturer'), r.manufacture) + row(t('Firmware'), r.fwversion || U.ss('fwversion')) + row('IMEI', r.imei || U.ss('imei'), true) + '</dl>';
      bindCopy(view);
    }, function (e) { $('#about', view).innerHTML = stale(e); });

    var task = null;
    $('#reboot', view).onclick = function () {
      U.modal({ title: t('Restart hotspot?'), ok: t('Restart'), html: '<p>' + esc(t('All connected devices lose internet for about a minute. This page reconnects when the hotspot is back.')) + '</p>' })
        .then(function (v) { if (v) task = maintenance(1013, t('Restarting…'), t('The hotspot will be back in about a minute.'), false); });
    };
    $('#reset', view).onclick = function () {
      U.modal({ title: t('Factory reset?'), ok: t('Erase & reset'), danger: true, confirmText: 'RESET',
        html: '<p>' + esc(t('This erases your Wi-Fi name and password, APN profiles and admin password. Afterwards, join the Wi-Fi network printed on the device label and sign in with the default login.')) + '</p>' })
        .then(function (v) { if (v) task = maintenance(1014, t('Restoring factory settings…'), t('Then join the Wi-Fi network printed on the device label.'), true); });
    };
    return function () { if (task) task.cancel(); U.busy.hide(); };
  };

  /* Fire the request, then wait for the hotspot to go away and come back (1001 answers). */
  /* Returns a task; the page cancels it on navigation so the 3 s probe doesn't outlive the page.
     While the busy overlay is up, U.poll pauses the shell's 1001 poller: this is the only caller. */
  function maintenance(funcNo, title, sub, isReset) {
    var t0 = Date.now(), LIMIT = 180000, wentDown = false, task = U.task();
    U.busy.show(title, sub, true);
    API.set(funcNo, {}, { timeout: 15000 }).then(next, function (e) {
      if (task.dead) return;
      if (e.transport) next(); else { task.cancel(); U.busy.hide(); U.fail(e); }
    });
    function next() { task.after(5000, tick); }
    function tick() {
      U.busy.progress((Date.now() - t0) / 90000);
      if (Date.now() - t0 > LIMIT) {
        task.cancel();
        U.busy.update(t('Still waiting for the hotspot'), isReset ? t('Join the Wi-Fi network printed on the device label, then reload.') : t('Check that the hotspot is powered on, then reload.'));
        U.busy.actions('<button type="button" class="btn" onclick="location.reload()">' + esc(t('Reload')) + '</button>');
        return;
      }
      API.get(1001, {}, { timeout: 4000, noFallback: true }).then(function () {
        if (task.dead) return;
        // Require an observed outage (or 30 s) so we don't report "back" before it went down.
        if (!wentDown && Date.now() - t0 < 30000) return task.after(3000, tick);
        task.cancel(); U.busy.hide(); U.toast(t('Hotspot is back online'));
        if (isReset) { U.ss('nui_auth', null); U.ss('nui_defpw', null); location.href = 'index.html'; }
      }, function () { if (task.dead) return; wentDown = true; task.after(3000, tick); });
    }
    return task;
  }

  /* ---------------- Admin password ---------------- */
  NUI.pages.password = function (view) {
    view.innerHTML = head(t('Admin password'), t('Protects this settings page. It\'s not your Wi-Fi password.')) +
      '<form class="card narrow" id="f" novalidate>' +
      '<label class="field"><span>' + esc(t('Current password')) + '</span><div class="pw"><input class="inp" type="password" id="pw0" autocomplete="current-password"><button type="button" class="icon-btn" data-peek="pw0"></button></div></label>' +
      '<div class="two"><label class="field"><span>' + esc(t('New password')) + '</span><div class="pw"><input class="inp" type="password" id="pw1" maxlength="64" autocomplete="new-password"><button type="button" class="icon-btn" data-peek="pw1"></button></div></label>' +
      '<label class="field"><span>' + esc(t('Confirm new password')) + '</span><input class="inp" type="password" id="pw2" maxlength="64" autocomplete="new-password"><small id="pwm"></small></label></div>' +
      '<div class="row end"><button class="btn" id="save" type="submit" disabled>' + esc(t('Update password')) + '</button></div></form>';
    U.bindPeek(view);
    var a = $('#pw0', view), b = $('#pw1', view), c = $('#pw2', view), m = $('#pwm', view), save = $('#save', view);
    function check() {
      var msg = '', ok = false;
      if (b.value && b.value.length < 6) msg = t('Use at least 6 characters.');
      else if (b.value && a.value && b.value === a.value) msg = t('The new password must be different.');
      else if (c.value && b.value !== c.value) msg = t('Passwords don\'t match.');
      else if (a.value && b.value && c.value) { ok = true; msg = '✓ ' + t('Passwords match'); }
      m.className = ok ? '' : 'err'; m.textContent = msg; save.disabled = !ok; return ok;
    }
    [a, b, c].forEach(function (i) { i.oninput = check; });
    $('#f', view).onsubmit = function (e) {
      e.preventDefault(); if (!check()) return;
      save.disabled = true;
      API.set(1020, { oldpwd: a.value, newpwd: b.value }).then(function () {
        U.ss('nui_defpw', null); NUI.refreshBadges(); a.value = b.value = c.value = ''; m.textContent = '';
        U.toast(t('Admin password updated'));
      }, function (err) { a.classList.add('bad'); U.fail(err, t('Admin password')); save.disabled = false; });
    };
  };

  /* ---------------- Help ---------------- */
  NUI.pages.help = function (view) {
    view.innerHTML = head(t('Help'), t('User manual and quick answers.')) +
      '<div class="grid"><section class="card c6"><h2>' + U.icon('book') + esc(t('User manual')) + '</h2><div class="row">' +
      '<a class="btn ghost" href="USER_Manual_en.pdf" target="_blank" rel="noopener">English (PDF)</a><a class="btn ghost" href="USER_Manual_zh.pdf" target="_blank" rel="noopener">中文 (PDF)</a></div></section>' +
      '<section class="card c6"><h2>' + esc(t('Common fixes')) + '</h2><dl class="kv" style="grid-template-columns:1fr">' +
      '<dd style="font-weight:400"><b>' + esc(t('No internet?')) + '</b> ' + esc(t('Check the SIM card page, then Mobile network → APN profiles.')) + '</dd>' +
      '<dd style="font-weight:400"><b>' + esc(t('Forgot the Wi-Fi password?')) + '</b> ' + esc(t('Sign in from a device on USB, or factory-reset and use the password on the label.')) + '</dd>' +
      '<dd style="font-weight:400"><b>' + esc(t('Locked out of this page?')) + '</b> ' + esc(t('A factory reset restores the login printed on the device label.')) + '</dd>' +
      '</dl></section></div>';
  };
})(window);
