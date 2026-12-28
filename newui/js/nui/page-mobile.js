/* Mobile network: preference 1005; APN read 1016, save 1017, select 1018. */
(function (W) {
  'use strict';
  var U = W.NUI.ui, API = W.NUI_API, NUI = W.NUI, esc = U.esc, $ = U.$;
  var AUTH = /* i18n */ ['None', 'PAP', 'CHAP', 'CHAP/PAP'];
  var SLOTS = 5;

  NUI.pages.mobile = function (view) {
    var st = { apn: null, open: null, err: null };
    view.innerHTML =
      '<div class="page-h"><div><h1>' + esc(t('Mobile network')) + '</h1><p>' + esc(t('Radio preference and your carrier\'s access point (APN).')) + '</p></div></div>' +
      '<div class="narrow"><section class="card" id="modeCard"></section><section class="card" id="apnCard"><p class="muted">' + esc(t('Loading…')) + '</p></section></div>';

    /* ---------- network mode (1005) ---------- */
    function renderMode() {
      var pref = U.ss('net_mode'), r = NUI.radio.data;
      var cur = r && r.netmode && !/unknown/i.test(r.netmode) ? r.netmode : t('none');
      var O = [['0', t('Automatic'), t('Uses 4G when available and falls back to 3G.'), t('Recommended')],
        ['2', t('4G only'), t('Fastest, but no service where LTE isn\'t available.')],
        ['1', t('3G only'), t('For poor LTE coverage or 3G-only plans.')]];
      $('#modeCard', view).innerHTML = '<h2>' + U.icon('signal') + esc(t('Network mode')) + '<span class="right muted" style="font-weight:500;font-size:13px">' + esc(t('Now on: {x}', { x: cur })) + '</span></h2>' +
        '<div class="opts" role="radiogroup">' + O.map(function (o) {
          var on = pref === o[0];
          return '<label class="opt' + (on ? ' on' : '') + '" data-nm="' + o[0] + '"><input type="radio" name="nm"' + (on ? ' checked' : '') + '><b>' + esc(o[1]) + (o[3] ? ' <span class="tag">' + esc(o[3]) + '</span>' : '') + '</b><small>' + esc(o[2]) + '</small></label>';
        }).join('') + '</div>' +
        (pref == null ? '<p class="muted" style="font-size:12.5px;margin:10px 0 0">' + esc(t('This firmware doesn\'t report the saved preference. Pick one to set it.')) + '</p>' : '');
      U.$$('[data-nm]', view).forEach(function (o) {
        o.onclick = function (e) {
          e.preventDefault(); var v = o.getAttribute('data-nm'); if (v === U.ss('net_mode')) return;
          o.style.opacity = '.6';
          API.set(1005, { net_mode: v }).then(function () { U.ss('net_mode', v); U.toast(t('Network mode saved')); }, function (e) { U.fail(e, t('Network mode')); })
            .then(renderMode);
        };
      });
    }

    /* ---------- APN (1016/1017/1018) ---------- */
    function load() {
      return API.get(1016).then(function (r) {
        var byNo = {};
        (Array.isArray(r.info_arr) ? r.info_arr : []).forEach(function (p) { byNo[String(p.no)] = p; });
        st.apn = { active: String(r.profile_num == null ? '0' : r.profile_num), byNo: byNo }; st.err = null; renderApn();
      }, function (e) { st.err = e; renderApn(); });
    }
    function renderApn() {
      var card = $('#apnCard', view);
      if (!st.apn) { card.innerHTML = st.err ? '<div class="alert stale">' + U.icon('clock') + '<div class="grow">' + esc(t('Couldn\'t read APN profiles.')) + ' ' + esc(st.err.message) + '</div></div>' : ''; return; }
      var a = st.apn, h = '<h2>' + U.icon('globe') + esc(t('APN profiles')) + '</h2>' +
        '<p class="muted" style="font-size:13.5px;margin:-4px 0 12px">' + esc(t('Most SIMs work with Automatic. Only add a profile if your carrier gave you APN details.')) + '</p>';
      h += '<div class="apn"><div class="apn-h" data-use="0"><span class="radio-dot' + (a.active === '0' ? ' on' : '') + '"></span><div class="grow"><div class="nm" style="font-weight:650">' + esc(t('Automatic')) +
        (a.active === '0' ? ' <span class="chip">' + esc(t('In use')) + '</span>' : '') + '</div><div class="sub muted" style="font-size:12.5px">' + esc(t('APN provided by the SIM / network')) + '</div></div></div></div>';
      for (var n = 1; n <= SLOTS; n++) {
        var p = a.byNo[String(n)], has = p && (p.name || p.apn), on = a.active === String(n), open = st.open === String(n);
        h += '<div class="apn">';
        if (has) {
          h += '<div class="apn-h" data-toggle="' + n + '"><span class="radio-dot' + (on ? ' on' : '') + '" data-use="' + n + '" role="radio" aria-checked="' + on + '" title="' + esc(t('Use this profile')) + '"></span>' +
            '<div class="grow"><div class="nm" style="font-weight:650;overflow-wrap:anywhere">' + esc(p.name || t('Profile {n}', { n: n })) + (on ? ' <span class="chip">' + esc(t('In use')) + '</span>' : '') + '</div>' +
            '<div class="sub muted" style="font-size:12.5px;overflow-wrap:anywhere">' + esc(p.apn) + ' · ' + esc(t(AUTH[+p.auth] || 'None')) + '</div></div><span class="muted" style="font-size:13px">' + esc(open ? '▴' : t('Edit') + ' ▾') + '</span></div>';
        } else {
          h += '<div class="apn-h" data-toggle="' + n + '"><span style="width:20px;text-align:center;color:var(--brand)">' + U.icon('plus') + '</span><div class="grow"><div style="font-weight:650;color:var(--brand)">' + esc(t('Add profile')) + '</div><div class="muted" style="font-size:12.5px">' + esc(t('Empty slot {n} of {m}', { n: n, m: SLOTS })) + '</div></div></div>';
        }
        if (open) h += form(n, p || {}, has, on);
        h += '</div>';
      }
      card.innerHTML = h;
      U.$$('[data-toggle]', card).forEach(function (el) { el.onclick = function (e) { if (e.target.closest('[data-use]')) return; var n = el.getAttribute('data-toggle'); st.open = st.open === n ? null : n; renderApn(); if (st.open) { var f = $('#apn-name', card); f && f.focus(); } }; });
      U.$$('[data-use]', card).forEach(function (el) { el.onclick = function (e) { e.stopPropagation(); use(el.getAttribute('data-use')); }; });
      var save = $('#apnSave', card); if (save) save.onclick = function () { saveProfile(save.getAttribute('data-n')); };
      var useBtn = $('#apnUse', card); if (useBtn) useBtn.onclick = function () { use(useBtn.getAttribute('data-n')); };
      U.bindPeek(card);
    }
    function form(n, p, has, on) {
      return '<div class="apn-b"><div class="two">' +
        '<label class="field"><span>' + esc(t('Profile name')) + '</span><input class="inp" id="apn-name" maxlength="32" value="' + esc(p.name || '') + '"></label>' +
        '<label class="field"><span>APN</span><input class="inp" id="apn-apn" maxlength="64" autocapitalize="none" spellcheck="false" value="' + esc(p.apn || '') + '"></label>' +
        '<label class="field"><span>' + esc(t('Username')) + ' <i class="muted" style="font-weight:400">' + esc(t('optional')) + '</i></span><input class="inp" id="apn-user" autocapitalize="none" value="' + esc(p.user || '') + '"></label>' +
        '<label class="field"><span>' + esc(t('Password')) + ' <i class="muted" style="font-weight:400">' + esc(t('optional')) + '</i></span><div class="pw"><input class="inp" id="apn-pwd" type="password" autocomplete="off" value="' + esc(p.pwd || '') + '"><button type="button" class="icon-btn" data-peek="apn-pwd"></button></div></label>' +
        '<label class="field"><span>' + esc(t('Authentication')) + '</span><select class="inp" id="apn-auth">' + AUTH.map(function (x, i) { return '<option value="' + i + '"' + (String(p.auth || '0') === String(i) ? ' selected' : '') + '>' + esc(t(x)) + '</option>'; }).join('') + '</select></label></div>' +
        '<div class="row end"><button type="button" class="btn ghost" id="apnSave" data-n="' + n + '">' + esc(t('Save')) + '</button>' +
        (has && !on ? '<button type="button" class="btn" id="apnUse" data-n="' + n + '">' + esc(t('Use this profile')) + '</button>' : '') + '</div>' +
        '<p class="muted" style="font-size:12.5px;margin:8px 0 0">' + esc(t('Saving doesn\'t switch to this profile. Use it afterwards to connect with it.')) + '</p></div>';
    }
    function saveProfile(n) {
      var g = function (id) { return $('#apn-' + id, view); };
      var name = g('name').value.trim(), apn = g('apn').value.trim();
      g('name').classList.toggle('bad', !name); g('apn').classList.toggle('bad', !apn);
      if (!name || !apn) { U.toast(t('Profile name and APN are required'), { bad: true }); return; }
      var b = $('#apnSave', view); b.disabled = true;
      API.set(1017, { no: String(n), name: name, apn: apn, user: g('user').value.trim(), pwd: g('pwd').value, auth: g('auth').value })
        .then(function () { U.toast(t('Profile saved')); return load(); }, function (e) { b.disabled = false; U.fail(e, t('APN')); });
    }
    function use(n) {
      if (st.apn && st.apn.active === String(n)) return;
      var p = st.apn && st.apn.byNo[n], nm = n === '0' ? t('Automatic') : (p && p.name) || t('Profile {n}', { n: n });
      U.modal({ title: t('Use “{n}”?', { n: nm }), ok: t('Use this profile'),
        html: '<p>' + esc(t('Mobile data reconnects with this APN. Devices may lose internet for a few seconds.')) + '</p>' }).then(function (v) {
        if (!v) return;
        API.set(1018, { profile_num: String(n) }).then(function () { U.toast(t('Now using “{n}”', { n: nm })); st.open = null; return load(); }, function (e) { U.fail(e, t('APN')); });
      });
    }

    var stopR = NUI.onRadio(renderMode);
    renderMode(); load();
    return function () { stopR(); };
  };
})(window);
