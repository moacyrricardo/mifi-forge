/* Internet source (Wi-Fi repeater, spec 001 §5): where the hotspot gets its internet. nui-api 3601–3605.
 * Design: specs/001-assets/wifi-repeater-mockup.html. Changes from the mockup (spec §5): the uplink signal is
 * prominent with a warning below -70 dBm; every switch first warns that the page may move to 192.168.10x.1;
 * after a switch the result is read from 3605 and a rollback is explained; Wi-Fi only without an uplink says
 * clients have no internet by design. The page is hidden when repeater_installed is false (app.js).
 * Spec 002: without a sidecar token (or once it expires) the page asks to sign in again, like Messages; on a
 * phone it links to Mobile network, which lost its tab to this page. */
(function (W) {
  'use strict';
  var U = W.NUI.ui, API = W.NUI_API, NUI = W.NUI, esc = U.esc, $ = U.$, $$ = U.$$;

  var MODE = /* i18n */ {
    '4g': ['4G only', 'Use the SIM\'s mobile data. The hotspot picks its own Wi-Fi channel.'],
    wifi_backup: ['Wi-Fi, 4G backup', 'Use Wi-Fi while it\'s in range. Switch to 4G automatically if it drops.'],
    wifi: ['Wi-Fi only', 'Use another Wi-Fi network. Mobile data is never used, even if that network drops.']
  };
  var WEAK_DBM = -70;   // the tests ran at -62..-75 dBm, and that range lined up with the instability

  var bars = U.dbmBars;
  /* result: "code=<c> [step=N] [restored=prev|stock] [recovery=..] at=<epoch>" */
  function parseResult(s) {
    var o = {}; String(s || '').split(/\s+/).forEach(function (kv) { var i = kv.indexOf('='); if (i > 0) o[kv.slice(0, i)] = kv.slice(i + 1); });
    return o;
  }
  var WHY = /* i18n */ {
    wrong_password: 'Wrong password: the network rejected it.',
    hotspot_security_unsupported: 'Your hotspot must use WPA2-AES security to share a Wi-Fi uplink. Change it on the Wi-Fi network page first.',
    no_free_subnet: 'This network uses every address range the hotspot can move to, so it can\'t be shared.',
    network_not_found: 'The network didn\'t answer. Check that it\'s in range and on 2.4 GHz.',
    no_dhcp_lease: 'The network didn\'t give the hotspot an address.',
    upstream_router_silent: 'The network\'s router didn\'t answer.',
    dns_failed: 'The network has no working internet (name lookups failed). It may need a sign-in page.',
    nocell_unavailable: 'Wi-Fi only isn\'t available on this firmware (it can\'t block mobile data for clients).',
    fallback_4g: 'The Wi-Fi uplink was lost for about 5 minutes, so the hotspot went back to 4G. It keeps retrying.',
    lan_moved_on_renewal: 'The Wi-Fi network changed its addresses, so the hotspot moved to a new address.',
    interrupted: 'The last switch was interrupted (restart or power loss) and was undone.',
    reset: 'The reset button returned the hotspot to its stock settings.'
  };
  function explain(r) {
    var w = WHY[r.code] ? t(WHY[r.code]) : t('Switch failed ({c}).', { c: r.code || '?' });
    var how = r.restored === 'prev' ? t('The previous Wi-Fi network was restored.') : r.restored === 'stock' ? t('The hotspot is back on its own internet source.') : '';
    return w + (how ? ' ' + how : '');
  }
  function errText(e) {
    if (e && e.reply && e.reply.busy_upgrade) return t('An update is being installed. Try again when it finishes.');
    if (e && e.reply && e.reply.busy) return t('A switch is in progress. Try again in a moment.');
    if (e && e.reply && /no_network/.test(e.reply.error_info || '')) return t('Pick a Wi-Fi network to use first.');
    return e && e.transport ? t('Hotspot not responding') : (e && e.message) || t('Save failed');
  }
  function moveWarning() {
    return '<p class="muted small">' + esc(t('If the new network uses the hotspot\'s own addresses, this page moves to http://192.168.101.1/ (or the next free 192.168.10x.1) and you sign in again there. Reconnecting and opening your gateway address always works.')) + '</p>';
  }

  NUI.pages.uplink = function (view) {
    view.innerHTML = '<div class="page-h"><div><h1>' + esc(t('Internet source')) + '</h1><p>' + esc(t('Where the hotspot gets its internet: your SIM (4G) or another Wi-Fi network.')) + '</p></div></div>' +
      '<div class="narrow" id="srcBody"><div class="card"><div class="empty"><span class="spin"></span></div></div></div>';
    var task = U.task(), st = null, scan = null, scanBusy = false, switching = false;

    /* Phone only (CSS): the way to Mobile network now that "Internet" took its tab. */
    function mobSub() {
      var r = NUI.radio.data || {};
      return [r.oper, !r.netmode || /unknown/i.test(r.netmode) ? '' : r.netmode, t('network mode, APN')].filter(Boolean).join(' · ');
    }
    function mobLink() {
      return '<a class="card link-row" id="mobLink" href="#mobile"><div class="li"><div class="av">' + U.icon('signal') + '</div><div class="grow"><div class="nm">' +
        esc(t('Mobile network details')) + '</div><div class="sub">' + esc(mobSub()) + '</div></div>' + U.icon('back', 'chev') + '</div></a>';
    }
    function signin() {
      var body = $('#srcBody', view); if (!body) return;
      st = null;
      if ($('#srcSignin', body)) return;
      body.innerHTML = '<div class="card narrow" id="srcSignin"><div class="alert info">' + U.icon('info') + '<div class="grow"><b>' + esc(t('Sign in again to see the internet source')) + '</b>' +
        esc(t('Your session with the hotspot add-on ended. Sign in again to see and change the internet source.')) + '</div>' +
        '<button class="btn sm" id="reauthBtn" type="button">' + esc(t('Sign in again')) + '</button></div></div>' + mobLink();
      $('#reauthBtn', body).onclick = function () { NUI.logout && NUI.logout(); };
    }

    function render() {
      var body = $('#srcBody', view); if (!body || !st) return;
      if (!st.repeater_installed) {
        body.innerHTML = '<div class="card"><div class="alert info">' + U.icon('info') + '<div class="grow"><b>' + esc(t('The Wi-Fi repeater isn\'t installed')) + '</b>' +
          esc(t('Re-run the installer from a PC with Java to add it.')) + '</div></div></div>'; return;
      }
      var res = parseResult(st.result), mode = st.mode || '4g', active = st.active;
      var a = '';
      if (st.hold) a += '<div class="alert warn">' + U.icon('clock') + '<div class="grow"><b>' + esc(t('An update is being installed')) + '</b>' + esc(t('Changes are paused until it finishes.')) + '</div></div>';
      if (st.guard_state === 'failclosed') a += '<div class="alert bad" id="guardClosed">' + U.icon('alert') + '<div class="grow"><b>' + esc(t('Uplink paused for safety')) + '</b>' + esc(t('The firewall guard couldn\'t repair its rules, so it cut traffic until it can. It resumes by itself once they\'re back.')) + '</div></div>';
      if (st.recovery === 'pending') a += '<div class="alert warn">' + U.icon('restart') + '<div class="grow"><b>' + esc(t('Restoring the hotspot…')) + '</b>' + esc(t('The last switch failed and the hotspot is coming back on its own.')) + '</div></div>';
      if (st.recovery === 'failed') {
        /* After recovery=failed the repeater doesn't resume on its own until a user action or a reboot (spec 001 S3). */
        var retry = st.resume_blocked === 'recovery_failed' && mode !== '4g';
        a += '<div class="alert bad" id="recFailed">' + U.icon('alert') + '<div class="grow"><b>' + esc(t('The hotspot couldn\'t restore itself')) + '</b>' +
          esc(retry ? t('Wi-Fi repeating stays off until you try again or restart the hotspot. If Wi-Fi doesn\'t come back, restart the hotspot with its power button.')
                    : t('If Wi-Fi doesn\'t come back, restart the hotspot with its power button.')) + '</div>' +
          (retry ? '<button class="btn sm" type="button" id="retryBtn">' + esc(t('Try again')) + '</button>' : '') + '</div>';
      }
      if (res.code && res.code !== 'ok' && !/^lease_renewed$/.test(res.code)) {
        a += '<div class="alert ' + (res.restored ? 'warn' : 'info') + '" id="lastResult">' + U.icon(res.restored ? 'alert' : 'info') + '<div class="grow"><b>' + esc(t('Last change')) + '</b>' + esc(explain(res)) + '</div></div>';
      }
      if (mode === 'wifi' && active !== 'wifi') {
        a += '<div class="alert bad" id="noUplink">' + U.icon('wifioff') + '<div class="grow"><b>' + esc(t('No internet: “{s}” isn\'t connected', { s: st.network || '' })) + '</b>' +
          esc(t('In Wi-Fi only, devices have no internet while the uplink is down, by design. Retrying automatically. Choose “Wi-Fi, 4G backup” to let 4G take over.')) + '</div>' +
          '<button class="btn sm" type="button" data-mode-go="wifi_backup">' + esc(t('Use 4G backup')) + '</button></div>';
      }
      if (st.lan_address && API.isDeviceHost(location.hostname) && st.lan_address !== location.hostname) {
        a += '<div class="alert info">' + U.icon('info') + '<div class="grow"><b>' + esc(t('The hotspot\'s address is now {a}', { a: st.lan_address })) + '</b>' +
          esc(t('Open http://{a}/ and sign in again there.', { a: st.lan_address })) + '</div></div>';
      }
      var now = active === 'wifi' ? t('Wi-Fi · {s}', { s: st.up_ssid || st.network || '' }) : active === 'none' ? t('nothing') : t('4G');
      var h = a + '<section class="card"><h2>' + U.icon('globe') + esc(t('Internet source')) +
        '<span class="right muted" style="font-weight:500;font-size:13px">' + esc(t('Now using: {n}', { n: now })) + '</span></h2><div class="opts" role="radiogroup">' +
        ['4g', 'wifi_backup', 'wifi'].map(function (k) {
          var on = (st.mode_pending || mode) === k;
          return '<label class="opt' + (on ? ' on' : '') + '" data-mode="' + k + '"><input type="radio" name="src"' + (on ? ' checked' : '') + '><b>' + esc(t(MODE[k][0])) +
            (k === 'wifi_backup' ? ' <span class="tag">' + esc(t('Recommended')) + '</span>' : '') + '</b><small>' + esc(t(MODE[k][1])) + '</small></label>';
        }).join('') + '</div><p class="muted small" style="margin:10px 0 0">' + esc(t('Changing the source restarts the hotspot\'s Wi-Fi for about 30 seconds.')) + '</p></section>' + mobLink();

      h += '<section class="card"><h2>' + U.icon('wifi') + esc(t('Wi-Fi uplink')) + '<button type="button" class="btn ghost sm right" id="scanBtn"' + (scanBusy ? ' disabled' : '') + '>' +
        U.icon('restart') + esc(scan ? t('Scan again') : t('Scan')) + '</button></h2>';
      if (st.network) {
        var used = active === 'wifi';
        var chip = used ? ['', t('Connected|network')] : mode === '4g' ? ['n', t('Saved, not in use')] : ['w', t('Not connected|network')];
        h += '<div class="li" style="border-top:0;padding-top:0"><div class="av ' + (used ? 'ok' : '') + '">' + U.icon(used || mode === '4g' ? 'wifi' : 'wifioff') + '</div><div class="grow"><div class="nm">' +
          esc(st.network) + ' <span class="chip ' + chip[0] + '">' + esc(chip[1]) + '</span></div><div class="sub">' + esc(t('2.4 GHz')) + (st.up_channel ? ' · ' + esc(t('Channel {c}', { c: st.up_channel })) : '') + '</div></div></div>';
        if (used) {
          var weak = st.up_signal != null && st.up_signal < WEAK_DBM;
          h += '<div class="sig-big' + (weak ? ' weak' : '') + '" id="upSignal">' + U.bars(bars(st.up_signal), 5) + '<b>' + esc(st.up_signal != null ? st.up_signal + ' dBm' : '—') + '</b><span class="muted">' + esc(t('Uplink signal')) + '</span></div>' +
            (weak ? '<div class="alert warn" id="weakWarn">' + U.icon('alert') + '<div class="grow"><b>' + esc(t('Weak signal')) + '</b>' + esc(t('Below -70 dBm the uplink tends to drop. Move the hotspot closer to the router if you can.')) + '</div></div>' : '') +
            '<dl class="kv" style="margin:4px 0 14px"><dt>' + esc(t('IP address')) + '</dt><dd>' + esc(st.up_ip || '—') + '</dd><dd></dd><dt>' + esc(t('Gateway')) + '</dt><dd>' + esc(st.up_gateway || '—') + '</dd><dd></dd>' +
            '<dt>' + esc(t('Hotspot channel')) + '</dt><dd>' + esc(st.hotspot_channel || '—') + '</dd><dd class="act"><span class="locked">' + U.icon('lock') + esc(t('Set by uplink')) + '</span></dd></dl>';
        }
        h += '<div class="row end"><button type="button" class="btn danger ghost sm" id="forgetBtn">' + esc(t('Forget network')) + '</button></div>';
      } else {
        h += '<p class="muted" style="margin:0">' + esc(t('Not connected to any Wi-Fi network. Scan to find one nearby.')) + '</p>';
      }
      if (scanBusy) h += '<div class="scanning"><span class="spin"></span>' + esc(t('Scanning for 2.4 GHz networks… The hotspot stays up.')) + '</div>';
      if (scan && !scanBusy) {
        if (!scan.available) {
          h += '<div class="alert info" style="margin-top:12px">' + U.icon('info') + '<div class="grow">' + esc(t('Scanning works only while a Wi-Fi uplink is in use. Enter the network name instead.')) + '</div></div>';
        } else {
          h += '<div class="scan-h">' + esc(t('Nearby networks')) + '<span class="right muted" style="font-weight:400">' + esc(t('{n} found', { n: scan.networks.length })) + '</span></div><div id="scanList">';
          scan.networks.forEach(function (n, i) {
            var cur = st.network === n.ssid, off = !n.supported;
            h += '<div class="li net' + (off ? ' off' : '') + (cur ? ' cur' : '') + '" data-net="' + i + '" role="button" tabindex="' + (off ? -1 : 0) + '"><div class="av">' + U.icon(n.security === 'open' ? 'wifi' : 'lock') + '</div>' +
              '<div class="grow"><div class="nm">' + esc(n.ssid) + (cur ? ' <span class="chip">' + esc(active === 'wifi' ? t('Connected|network') : t('Saved|network')) + '</span>' : '') +
              (n.security === 'open' ? ' <span class="chip w">' + esc(t('Open')) + '</span>' : '') + '</div><div class="sub">' +
              esc(off ? t('Not supported: {r}', { r: t(n.reason) }) : (n.security.toUpperCase() + ' · ' + t('Channel {c}', { c: n.channel }) + ' · ' + n.signal + ' dBm')) + '</div></div><div class="sig">' + U.bars(bars(n.signal), 5) + '</div></div>';
          });
          h += '</div>';
        }
        h += '<div class="row" style="margin-top:8px"><button type="button" class="btn ghost sm" id="otherBtn">' + U.icon('plus') + esc(t('Hidden network…')) + '</button></div>';
      }
      h += '<div class="alert info" style="margin:16px 0 0">' + U.icon('info') + '<div><b>' + esc(t('This hotspot has one 2.4 GHz radio')) + '</b><ul class="facts">' +
        '<li>' + esc(t('While a Wi-Fi uplink is in use, your hotspot runs on the uplink\'s channel. You can\'t pick it.')) + '</li>' +
        '<li>' + esc(t('Speed is low: the radio relays every packet twice.')) + '</li>' +
        '<li>' + esc(t('5 GHz, WPA3-only and enterprise networks can\'t be joined.')) + '</li></ul></div></div></section>';
      body.innerHTML = h;
      bind(body);
    }

    function bind(body) {
      $$('[data-mode]', body).forEach(function (o) { o.onclick = function (e) { e.preventDefault(); pickMode(o.getAttribute('data-mode')); }; });
      $$('[data-mode-go]', body).forEach(function (b) { b.onclick = function () { pickMode(b.getAttribute('data-mode-go')); }; });
      $('#scanBtn', body).onclick = startScan;
      if ($('#retryBtn', body)) $('#retryBtn', body).onclick = function () {
        if (switching) return;
        accepted(API.repeater.mode(st.mode), t('Retrying: the repeater may resume within a minute'));
      };
      if ($('#forgetBtn', body)) $('#forgetBtn', body).onclick = forget;
      if ($('#otherBtn', body)) $('#otherBtn', body).onclick = function () { joinModal({ ssid: '', security: 'wpa2', hidden: true }); };
      $$('[data-net]', body).forEach(function (r) {
        var n = scan.networks[+r.getAttribute('data-net')];
        if (!n.supported) return;
        r.onclick = function () {
          if (st.network === n.ssid && st.active === 'wifi') return U.toast(t('Already connected to “{s}”', { s: n.ssid }));
          joinModal(n);
        };
        r.onkeydown = function (e) { if (e.key === 'Enter') r.onclick(); };
      });
    }

    function load() {
      if (!API.mock && !API.sms.hasToken()) { NUI.setRepeater(null, true); signin(); return Promise.resolve(); }
      return API.repeater.status().then(function (r) { if (task.dead) return; st = r; NUI.setRepeater(r); if (!switching) render(); }, function (e) {
        if (task.dead) return;
        if (e && e.expired) { NUI.setRepeater(null, true); signin(); return; }
        if (st) return;
        var body = $('#srcBody', view);
        body.innerHTML = '<div class="card"><div class="empty">' + U.icon('clock') + ' ' + esc(t('Hotspot not responding')) + '</div></div>';
      });
    }
    function startScan() {
      scanBusy = true; render();
      API.repeater.scan().then(function (r) { scan = r; }, function (e) { U.toast(errText(e), { bad: true }); }).then(function () { scanBusy = false; if (!task.dead) render(); });
    }

    /* After "switching": poll 3605 until the switch is over, then read the result. Transport errors are
       expected (the hotspot restarts, maybe at a new address), so they never end the wait early. */
    function follow(okMsg) {
      switching = true;
      U.busy.show(t('Switching internet source…'), t('The hotspot\'s Wi-Fi restarts. If this device is on Wi-Fi, it rejoins by itself and this page checks on its own.'));
      var t0 = Date.now(), misses = 0;
      return new Promise(function (resolve) {
        function tick() {
          if (task.dead) { U.busy.hide(); return resolve(); }
          API.repeater.status().then(function (r) {
            misses = 0;
            if (r.mode_pending) return later();
            st = r; switching = false; U.busy.hide(); NUI.setRepeater(r);
            var res = parseResult(r.result);
            if (res.code === 'ok') U.toast(okMsg);
            else U.toast(explain(res), { bad: true });
            render(); resolve();
          }, function () {
            misses++;
            if (misses >= 4) U.busy.update(null, t('If this page stops answering, reconnect to the hotspot and try http://192.168.100.1/ first, then http://192.168.101.1/.'));
            later();
          });
        }
        function later() {
          if (Date.now() - t0 > 7.5 * 60 * 1000) { switching = false; U.busy.hide(); U.toast(t('Still switching. Check back in a minute.'), { bad: true }); return resolve(); }
          setTimeout(tick, 3000);
        }
        setTimeout(tick, 1500);
      });
    }
    function accepted(p, okMsg) {
      return p.then(function (r) {
        if (r && r.state === 'switching') return follow(okMsg);
        return load().then(function () { U.toast(okMsg); });
      }, function (e) { U.toast(errText(e), { bad: true }); return load(); });
    }

    function pickMode(k) {
      if (!st || k === (st.mode || '4g') || switching) return;
      if (k !== '4g' && !st.network) { U.toast(t('Pick a Wi-Fi network to use first')); if (!scan) startScan(); return; }
      U.modal({ title: t('Switch internet source to “{m}”?', { m: t(MODE[k][0]) }), ok: t('Switch & restart Wi-Fi'),
        html: '<p>' + esc(t('Wi-Fi restarts for about 30 seconds. Every connected device drops off and rejoins by itself.')) + '</p>' +
          (k === 'wifi' ? '<p><b>' + esc(t('If “{s}” drops, devices will have no internet: 4G won\'t take over.', { s: st.network })) + '</b></p>' : '') +
          (k !== '4g' ? moveWarning() : '') }).then(function (ok) {
        if (!ok) return;
        accepted(API.repeater.mode(k), t('Verified: internet source is {m}', { m: t(MODE[k][0]) }));
      });
    }
    function forget() {
      var inUse = (st.mode || '4g') !== '4g';
      U.modal({ title: t('Forget “{s}”?', { s: st.network }), ok: inUse ? t('Forget & restart Wi-Fi') : t('Forget'), danger: true,
        html: '<p>' + esc(inUse ? t('The internet source goes back to 4G only. Wi-Fi restarts for about 30 seconds.') : t('The saved password is deleted from the hotspot.')) + '</p>' }).then(function (ok) {
        if (!ok) return;
        accepted(API.repeater.forget(st.network), t('Network forgotten'));
      });
    }
    function joinModal(n) {
      var open = n.security === 'open';
      var target = (st.mode || '4g') === '4g' ? 'wifi_backup' : st.mode;
      var html = (n.hidden ? '<label class="field"><span>' + esc(t('Network name (SSID)')) + '</span><input class="inp" name="ssid" id="jSsid" maxlength="32" autocomplete="off"></label>' : '') +
        (open ? '<div class="alert warn" style="margin-bottom:12px">' + U.icon('alert') + '<div>' + esc(t('Open network: traffic between the hotspot and this network isn\'t encrypted. Public networks may also need a sign-in page that the hotspot can\'t complete.')) + '</div></div>'
          : '<label class="field"><span>' + esc(n.hidden ? t('Password') : t('Password for “{s}”', { s: n.ssid })) + '</span><div class="pw"><input class="inp" name="password" id="jPw" type="password" maxlength="63" autocomplete="off"><button type="button" class="icon-btn" data-peek="jPw"></button></div><small>' + esc(t('8–63 characters.')) + '</small></label>') +
        '<p><b>' + esc(n.hidden || !n.channel ? t('Your hotspot will move to that network\'s channel.') : t('Your hotspot will use channel {c} to match this network.', { c: n.channel })) + '</b> ' +
        esc(t('Every connected device drops off for about 30 seconds and rejoins by itself.')) + '</p>' + moveWarning() +
        (n.signal != null && n.signal < WEAK_DBM ? '<div class="alert warn">' + U.icon('alert') + '<div>' + esc(t('Weak signal ({d} dBm): the uplink may drop often.', { d: n.signal })) + '</div></div>' : '');
      var p = U.modal({ title: n.hidden ? t('Join a hidden network') : t('Join “{s}”?', { s: n.ssid }), ok: t('Join & restart Wi-Fi'), html: html,
        validate: function (bg) {
          var pw = $('#jPw', bg), ss = $('#jSsid', bg), good = true;
          if (pw && (pw.value.length < 8 || pw.value.length > 63 || /[^\x20-\x7e]/.test(pw.value))) { pw.classList.add('bad'); good = false; }
          if (ss && !ss.value.trim()) { ss.classList.add('bad'); good = false; }
          return good;
        } });
      setTimeout(function () { var m = $('.modal'); if (m && U.bindPeek) U.bindPeek(m); }, 40);
      p.then(function (v) {
        if (!v) return;
        var ssid = n.hidden ? String(v.ssid || '').trim() : n.ssid;
        accepted(API.repeater.join(ssid, open ? '' : v.password, !!n.hidden, target), t('Connected to “{s}”. Internet now comes via Wi-Fi.', { s: ssid }));
      });
    }

    var offRadio = NUI.onRadio(function () { var s = $('#mobLink .sub', view); if (s) s.textContent = mobSub(); });
    load();
    var iv = setInterval(function () { if (!switching) load(); }, 15000);
    return function () { task.cancel(); clearInterval(iv); offRadio(); if (switching) U.busy.hide(); };
  };
})(window);
