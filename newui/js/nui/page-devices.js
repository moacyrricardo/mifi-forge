/* Connected devices: funcNo 1011 (clients + DHCP), 1003 (count/limit), 1012 (DNS).
 * Access control uses the proposed add-on funcNo 3001–3005 (see README); hidden when absent. */
(function (W) {
  'use strict';
  var U = W.NUI.ui, API = W.NUI_API, NUI = W.NUI, esc = U.esc, $ = U.$;

  function aliases() { try { return JSON.parse(U.ls('nui_alias') || '{}'); } catch (e) { return {}; } }
  function setAlias(mac, name) { var a = aliases(); if (name) a[mac] = name; else delete a[mac]; U.ls('nui_alias', JSON.stringify(a)); }
  function isIPv4(s) { return /^(25[0-5]|2[0-4]\d|1?\d?\d)(\.(25[0-5]|2[0-4]\d|1?\d?\d)){3}$/.test(s); }

  NUI.pages.devices = function (view) {
    var st = { list: null, dhcp: null, count: null, acl: null, tab: 'on', sort: U.ls('nui_dev_sort') || 'name', at: 0, err: null, dnsDirty: false, task: null };

    view.innerHTML =
      '<div class="page-h"><div><h1>' + esc(t('Connected devices')) + '</h1><p>' + esc(t('Who\'s on your hotspot right now, and who may join.')) + '</p></div>' +
      '<div class="row"><span class="muted" id="age" style="font-size:13px"></span><button type="button" class="btn ghost sm" id="refresh">' + U.icon('restart') + esc(t('Refresh')) + '</button></div></div>' +
      '<div id="err"></div><div id="aclCard"></div>' +
      '<section class="card" id="listCard"><p class="muted">' + esc(t('Loading…')) + '</p></section>' +
      '<section class="card" id="lanCard"></section>';
    $('#refresh', view).onclick = function () { load(true).then(function (ok) { if (ok) U.toast(t('Device list refreshed')); else U.fail(st.err); }); };

    function load(withAcl) {
      // 3001 runs on its own, never inside the list's Promise.all: on stock firmware it answers
      // with an empty body (→ "not supported"), and a slow or failing add-on must not hold up or
      // break the client list. On a transport failure the last known policy is kept.
      if (withAcl || API.acl.available !== false) {
        API.acl.read().then(function (a) { st.acl = a; if (st.list) render(); }, function () { if (st.list) render(); });
      } else st.acl = null;
      return Promise.all([API.get(1011), API.get(1003)]).then(function (r) {
        var d = r[0];
        st.list = (Array.isArray(d.device_arr) ? d.device_arr : []).map(function (c) {
          return { name: c.name || '', ip: c.ip || '', mac: API.normMac(c.mac), media: c.media || '', usb: U.isUsb(c.media) };
        });
        st.dhcp = d; st.count = r[1]; st.at = Date.now(); st.err = null;
        NUI.clientCount = st.list.length; NUI.refreshBadges();   // no-op unless the count changed
        render();
        return true;
      }, function (e) { st.err = e; render(); return false; });  // never rejects: callers chain it freely
    }

    function label(c) { return aliases()[c.mac] || c.name || t('Unknown device'); }
    function isMe(mac) { return !!(st.acl && st.acl.yourMac && st.acl.yourMac === mac); }

    function render() {
      $('#age', view).textContent = st.at ? U.ago(st.at) : '';
      $('#err', view).innerHTML = st.err ? '<div class="alert stale">' + U.icon('clock') + '<div class="grow"><b>' + esc(t('Hotspot not responding')) + '</b>' +
        esc(st.at ? U.ago(st.at) : (st.err.message || '')) + '</div></div>' : '';
      if (!st.list) { if (st.err) $('#listCard', view).innerHTML = '<div class="empty">' + esc(t('Couldn\'t load the device list.')) + '</div>'; return; }
      var acl = st.acl, deny = acl && acl.mode === 'deny';

      /* ---- access mode ---- */
      $('#aclCard', view).innerHTML = acl ?
        '<section class="card"><h2>' + esc(t('Who can join')) + '</h2><div class="opts" role="radiogroup">' +
        opt('deny', t('Block list'), t('Anyone with the Wi-Fi password can join, except blocked devices.'), deny, t('Default')) +
        opt('allow', t('Allow list'), t('Only devices on the list get internet. Others can still join the Wi-Fi, but can\'t go online.'), !deny) +
        '</div></section>' :
        (API.acl.available === false ? '<div class="alert info">' + U.icon('info') + '<div class="grow">' + esc(t('Disconnecting and blocking devices needs the access-control add-on, which isn\'t installed on this hotspot.')) + '</div></div>' : '');
      U.$$('[data-acl]', view).forEach(function (o) { o.onclick = function (e) { e.preventDefault(); if (o.getAttribute('data-acl') !== acl.mode) switchMode(o.getAttribute('data-acl')); }; });

      /* ---- list card ---- */
      var listName = deny ? t('Blocked') : t('Allowed'), aclList = acl ? (deny ? acl.deny : acl.allow) : [];
      if (!acl && st.tab !== 'on') st.tab = 'on';
      var wifiN = st.list.filter(function (c) { return !c.usb; }).length;
      var n = parseInt(st.count && st.count.client_num, 10), max = parseInt(st.count && st.count.maxSta, 10);
      var h = '<div class="tabs" role="tablist"><button type="button" role="tab" data-tab="on" class="' + (st.tab === 'on' ? 'on' : '') + '">' + esc(t('Connected|devices tab')) + '<span class="n">' + st.list.length + '</span></button>' +
        (acl ? '<button type="button" role="tab" data-tab="acl" class="' + (st.tab === 'acl' ? 'on' : '') + '">' + esc(listName) + '<span class="n">' + aclList.length + '</span></button>' : '') + '</div>';
      if (st.tab === 'on') {
        var rows = st.list.slice().sort(function (a, b) {
          if (st.sort === 'ip') return ipNum(a.ip) - ipNum(b.ip);
          return label(a).toLowerCase() < label(b).toLowerCase() ? -1 : 1;
        });
        h += '<div class="row" style="justify-content:space-between;padding:6px 0 2px"><span class="muted" style="font-size:12.5px">' +
          esc(t('{n} of {m} Wi-Fi slots used', { n: isFinite(n) ? n : wifiN, m: isFinite(max) ? max : '?' })) + '</span>' +
          '<label class="muted" style="font-size:12.5px">' + esc(t('Sort')) + ' <select class="inp" id="sort" style="width:auto;min-height:32px;padding:4px 6px;display:inline-block">' +
          '<option value="name"' + (st.sort === 'name' ? ' selected' : '') + '>' + esc(t('Name')) + '</option><option value="ip"' + (st.sort === 'ip' ? ' selected' : '') + '>' + esc(t('IP address')) + '</option></select></label></div>';
        h += rows.length ? '<div>' + rows.map(function (c, i) { return rowOn(c, i, acl); }).join('') + '</div>' : '<div class="empty">' + esc(t('No devices connected.')) + '</div>';
      } else {
        h += aclList.length ? '<div>' + aclList.map(function (x, i) { return rowAcl(x, i, deny); }).join('') + '</div>' :
          '<div class="empty">' + esc(deny ? t('No blocked devices.') : t('The allow list is empty.')) + '</div>';
        h += '<div style="border-top:1px solid var(--line);padding-top:12px;margin-top:4px"><div class="row" style="flex-wrap:nowrap">' +
          '<input class="inp mono" id="macIn" placeholder="3C:28:6D:11:22:33" aria-label="MAC" autocapitalize="characters" spellcheck="false">' +
          '<button type="button" class="btn" id="macAdd">' + esc(deny ? t('Block') : t('Allow')) + '</button></div>' +
          '<small class="muted" style="display:block;font-size:12.5px;margin-top:6px">' + esc(deny ? t('Blocked devices can\'t join your Wi-Fi, even with the right password.') : t('Add a device here before it tries to connect.')) + '</small></div>';
      }
      var card = $('#listCard', view);
      // Don't yank an open menu or a half-typed MAC out from under the user on a background poll.
      var ae = document.activeElement;
      if ($('.menu.show', card) || (ae && ae.id === 'macIn' && ae.value)) return renderLan();
      card.innerHTML = h;
      U.$$('[data-tab]', card).forEach(function (b) { b.onclick = function () { st.tab = b.getAttribute('data-tab'); render(); }; });
      var so = $('#sort', card); if (so) so.onchange = function () { st.sort = so.value; U.ls('nui_dev_sort', so.value); render(); };
      U.$$('[data-menu]', card).forEach(function (b) {
        b.onclick = function (e) { e.stopPropagation(); var m = $('#' + b.getAttribute('data-menu'), card), was = m.classList.contains('show'); U.$$('.menu.show').forEach(function (x) { x.classList.remove('show'); }); if (!was) m.classList.add('show'); };
      });
      U.$$('[data-act]', card).forEach(function (b) { b.onclick = function () { act(b.getAttribute('data-act'), b.getAttribute('data-mac')); }; });
      var add = $('#macAdd', card); if (add) { add.onclick = addMac; $('#macIn', card).onkeydown = function (e) { if (e.key === 'Enter') addMac(); }; }

      renderLan();
    }
    function renderLan() {
      if (!st.dnsDirty) {
        var d = st.dhcp || {};
        $('#lanCard', view).innerHTML = '<h2>' + U.icon('globe') + esc(t('LAN & DHCP')) + '</h2><div class="two">' +
          '<label class="field"><span>' + esc(t('Hotspot address')) + '</span><input class="inp" value="' + esc(d.ip || '') + '" readonly></label>' +
          '<label class="field"><span>' + esc(t('Address pool')) + '</span><input class="inp" value="' + esc((d.range_low || '?') + ' – ' + (d.range_high || '?')) + '" readonly></label>' +
          '<label class="field"><span>' + esc(t('DNS server 1')) + '</span><input class="inp mono" id="dns1" inputmode="decimal" value="' + esc(d.dns1 || '') + '"></label>' +
          '<label class="field"><span>' + esc(t('DNS server 2')) + '</span><input class="inp mono" id="dns2" inputmode="decimal" value="' + esc(d.dns2 || '') + '"></label></div>' +
          '<div class="row" style="justify-content:space-between"><small class="muted" style="font-size:12.5px;flex:1;min-width:200px">' + esc(t('DNS servers handed out to connected devices. The address pool is fixed on this firmware.')) + '</small>' +
          '<button type="button" class="btn" id="dnsSave" disabled>' + esc(t('Save DNS')) + '</button></div>';
        ['dns1', 'dns2'].forEach(function (id) { $('#' + id, view).oninput = function () { st.dnsDirty = true; $('#dnsSave', view).disabled = false; this.classList.remove('bad'); }; });
        $('#dnsSave', view).onclick = saveDns;
      }
    }
    function opt(v, title, sub, on, tag) {
      return '<label class="opt' + (on ? ' on' : '') + '" data-acl="' + v + '"><input type="radio" name="acl"' + (on ? ' checked' : '') + '><b>' + esc(title) + (tag ? ' <span class="tag">' + esc(tag) + '</span>' : '') + '</b><small>' + esc(sub) + '</small></label>';
    }
    function ipNum(ip) { return String(ip).split('.').reduce(function (a, o) { return a * 256 + (+o || 0); }, 0); }
    function rowOn(c, i, acl) {
      var me = isMe(c.mac), lock = me || c.usb, deny = acl && acl.mode === 'deny';
      var why = me ? t('You\'d lose access to this page') : c.usb ? t('USB-tethered devices can\'t be removed over Wi-Fi') : '';
      return '<div class="li"><div class="av">' + U.icon(c.usb ? 'usb' : 'wifi') + '</div><div class="grow">' +
        '<div class="nm">' + esc(label(c)) + (me ? '<span class="chip me">' + esc(t('This device')) + '</span>' : '') + (c.usb ? '<span class="chip n">USB</span>' : '') + '</div>' +
        '<div class="sub">' + esc(c.ip) + ' · <span class="mono">' + esc(c.mac) + '</span>' + (aliases()[c.mac] && c.name ? ' · ' + esc(c.name) : '') + '</div></div>' +
        '<button type="button" class="icon-btn" data-menu="m' + i + '" aria-label="' + esc(t('Actions')) + '" aria-haspopup="menu">' + U.icon('dots') + '</button>' +
        '<div class="menu" id="m' + i + '" role="menu">' +
        '<button type="button" role="menuitem" data-act="rename" data-mac="' + esc(c.mac) + '">' + U.icon('edit') + esc(t('Rename')) + '</button>' +
        '<button type="button" role="menuitem" data-act="copy" data-mac="' + esc(c.mac) + '">' + U.icon('copy') + esc(t('Copy MAC address')) + '</button>' +
        (acl ? '<hr><button type="button" role="menuitem" data-act="kick" data-mac="' + esc(c.mac) + '"' + (lock ? ' disabled title="' + esc(why) + '"' : '') + '>' + U.icon('wifioff') + esc(t('Disconnect')) + '</button>' +
          '<button type="button" role="menuitem" class="red" data-act="' + (deny ? 'block' : 'unallow') + '" data-mac="' + esc(c.mac) + '"' + (lock ? ' disabled title="' + esc(why) + '"' : '') + '>' + U.icon('ban') + esc(deny ? t('Block') : t('Remove from allow list')) + '</button>' : '') +
        '</div></div>';
    }
    function rowAcl(x, i, deny) {
      var me = !deny && isMe(x.mac);
      var nm = aliases()[x.mac] || x.name || t('Unknown device');
      return '<div class="li"><div class="av ' + (deny ? 'bad' : 'ok') + '">' + U.icon(deny ? 'ban' : 'check') + '</div><div class="grow">' +
        '<div class="nm">' + esc(nm) + (me ? '<span class="chip me">' + esc(t('This device')) + '</span>' : '') + '</div><div class="sub mono">' + esc(x.mac) + '</div></div>' +
        '<button type="button" class="btn ghost sm" data-act="' + (deny ? 'unblock' : 'unallow') + '" data-mac="' + esc(x.mac) + '"' + (me ? ' disabled title="' + esc(t('Removing this device would lock you out')) + '"' : '') + '>' + esc(deny ? t('Unblock') : t('Remove')) + '</button></div>';
    }
    function find(mac) { return st.list.filter(function (c) { return c.mac === mac; })[0] || { mac: mac, name: '' }; }

    function act(kind, mac) {
      U.$$('.menu.show').forEach(function (x) { x.classList.remove('show'); });
      var c = find(mac), nm = label(c);
      if (kind === 'copy') return U.copy(mac, 'MAC');
      if (kind === 'rename') {
        return U.modal({ title: t('Rename device'), ok: t('Save'),
          html: '<p>' + esc(t('A nickname saved in this browser only. The device\'s own name ({n}) is unchanged.', { n: c.name || '—' })) + '</p>' +
            '<label class="field"><span>' + esc(t('Nickname')) + '</span><input class="inp" name="alias" maxlength="40" value="' + esc(aliases()[mac] || '') + '" placeholder="' + esc(c.name) + '"></label>'
        }).then(function (v) { if (v) { setAlias(mac, (v.alias || '').trim()); render(); U.toast(t('Device renamed')); } });
      }
      if (kind === 'kick') {
        return API.acl.kick(mac).then(function () {
          U.toast(t('{n} disconnected — it can rejoin', { n: nm }), st.acl.mode === 'deny' ? { action: t('Block it'), onAction: function () { block(c, true); } } : {});
          return load();
        }, function (e) { U.fail(e, t('Disconnect')); });
      }
      if (kind === 'block') return block(c);
      if (kind === 'unblock') return API.acl.remove('deny', mac).then(function () { U.toast(t('{n} unblocked — it can join again', { n: nm })); return load(); }, function (e) { U.fail(e, t('Unblock')); });
      if (kind === 'unallow') {
        return U.modal({ title: t('Remove {n} from the allow list?', { n: nm }), ok: t('Remove'), danger: true,
          html: '<p>' + esc(t('It will be disconnected and can\'t rejoin until you allow it again.')) + '</p>'
        }).then(function (v) { if (v) return API.acl.remove('allow', mac).then(function () { U.toast(t('{n} removed from the allow list', { n: nm })); return load(); }, function (e) { U.fail(e, t('Remove')); }); });
      }
    }
    function block(c, skipConfirm) {
      var nm = label(c);
      var go = skipConfirm ? Promise.resolve({}) : U.modal({ title: t('Block {n}?', { n: nm }), ok: t('Block'), danger: true,
        html: '<p>' + esc(t('It\'s disconnected now and can\'t rejoin, even with the Wi-Fi password. Other devices stay connected. You can unblock it later.')) + '</p><p class="mono">' + esc(c.mac) + '</p>' });
      return go.then(function (v) {
        if (!v) return;
        return API.acl.add('deny', c.mac, c.name || nm).then(function () {
          U.toast(t('{n} blocked', { n: nm }), { action: t('Undo'), onAction: function () { API.acl.remove('deny', c.mac).then(function () { U.toast(t('{n} unblocked — it can join again', { n: nm })); load(); }, U.fail); } });
          return load();
        }, function (e) { U.fail(e, t('Block')); });
      });
    }
    function addMac() {
      var inp = $('#macIn', view), mac = API.normMac(inp.value), deny = st.acl.mode === 'deny';
      if (!API.isMac(mac)) { inp.classList.add('bad'); U.toast(t('Enter a MAC address like 3C:28:6D:11:22:33'), { bad: true }); return; }
      inp.classList.remove('bad');
      if (deny && (isMe(mac) || st.list.some(function (c) { return c.mac === mac && c.usb; }))) { U.toast(t('Can\'t block this device'), { bad: true }); return; }
      var c = find(mac);
      API.acl.add(deny ? 'deny' : 'allow', mac, c.name || '').then(function () {
        inp.value = ''; U.toast(deny ? t('MAC address blocked') : t('MAC address allowed')); return load();
      }, function (e) { U.fail(e); });
    }
    function switchMode(mode) {
      var wifi = st.list.filter(function (c) { return !c.usb; }), me = st.acl.yourMac;
      var html = mode === 'allow' ?
        '<p>' + esc(t('Only listed devices will be able to join your Wi-Fi. The list starts with the {n} Wi-Fi devices connected now, so nobody here is locked out.', { n: wifi.length })) + '</p>' +
        (me ? '' : '<div class="alert warn">' + U.icon('alert') + '<div>' + esc(t('The hotspot couldn\'t identify this device. If you\'re on Wi-Fi, make sure it\'s in the Connected list first.')) + '</div></div>') +
        '<p>' + esc(t('Wi-Fi restarts for a few seconds to apply this.')) + '</p>' :
        '<p>' + esc(t('Anyone with the Wi-Fi password will be able to join again, except blocked devices. Your allow list is kept.')) + '</p><p>' + esc(t('Wi-Fi restarts for a few seconds to apply this.')) + '</p>';
      U.modal({ title: mode === 'allow' ? t('Switch to allow list?') : t('Switch to block list?'), ok: t('Switch & restart Wi-Fi'), html: html }).then(function (v) {
        if (!v) return;
        U.busy.show(t('Applying…'), t('Wi-Fi restarts briefly. This page reconnects automatically.'));
        var seed = Promise.resolve();
        if (mode === 'allow') {
          var have = st.acl.allow.map(function (x) { return x.mac; });
          wifi.concat(me ? [{ mac: me, name: '' }] : []).forEach(function (c) {
            if (have.indexOf(c.mac) < 0) { have.push(c.mac); seed = seed.then(function () { return API.acl.add('allow', c.mac, c.name); }); }
          });
        }
        seed.then(function () { return API.acl.setMode(mode).catch(function (e) { if (!e.transport) throw e; }); })
          .then(function () { return waitBack(60000); })
          .then(function () { U.busy.hide(); U.toast(mode === 'allow' ? t('Allow list active') : t('Block list active')); return load(true); },
            function (e) { U.busy.hide(); U.fail(e, t('Who can join')); load(true); });
      });
    }
    /* After a Wi-Fi restart: poll 3001 until it answers with a real policy again. Cancelled on
       navigation; a null reply ("not supported") counts as not back yet. */
    function waitBack(limit) {
      var t0 = Date.now(), task = st.task = U.task();
      return new Promise(function (resolve, reject) {
        function attempt() {
          API.acl.read().then(function (a) {
            if (task.dead) return;
            if (a) { task.cancel(); resolve(a); } else again(new Error(t('Access control didn\'t come back')));
          }, function (e) { if (!task.dead) again(e); });
        }
        function again(e) { if (Date.now() - t0 > limit) { task.cancel(); reject(e); } else task.after(2000, attempt); }
        task.after(2000, attempt);
      });
    }
    function saveDns() {
      var a = $('#dns1', view), b = $('#dns2', view), ok = true;
      [a, b].forEach(function (i) { var v = i.value.trim(); if (!isIPv4(v)) { i.classList.add('bad'); ok = false; } });
      if (!ok) { U.toast(t('Enter IPv4 addresses like 8.8.8.8'), { bad: true }); return; }
      var btn = $('#dnsSave', view); btn.disabled = true;
      API.set(1012, { dns1: a.value.trim(), dns2: b.value.trim() }).then(function () {
        st.dnsDirty = false; U.toast(t('DNS saved')); return load();
      }, function (e) { btn.disabled = false; U.fail(e, t('DNS')); });
    }

    var stop = U.poll(function () { return load(); }, 10000);
    var ageT = setInterval(function () { var a = $('#age', view); if (a && st.at) a.textContent = U.ago(st.at); }, 1000);
    return function () { stop(); clearInterval(ageT); if (st.task) st.task.cancel(); U.busy.hide(); };
  };
})(window);
