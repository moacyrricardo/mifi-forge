/* Shared UI helpers: DOM, escaping, icons, toasts, modals, busy overlay, formatting, polling. */
(function (W) {
  'use strict';
  var D = document;
  var U = {};

  U.$ = function (s, r) { return (r || D).querySelector(s); };
  U.$$ = function (s, r) { return Array.prototype.slice.call((r || D).querySelectorAll(s)); };
  U.esc = function (s) {
    return String(s == null ? '' : s).replace(/[&<>"']/g, function (c) {
      return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c];
    });
  };
  U.ls = function (k, v) {
    try {
      if (v === undefined) return localStorage.getItem(k);
      if (v === null) localStorage.removeItem(k); else localStorage.setItem(k, v);
    } catch (e) { return null; }
  };
  U.ss = function (k, v) {
    try {
      if (v === undefined) return sessionStorage.getItem(k);
      if (v === null) sessionStorage.removeItem(k); else sessionStorage.setItem(k, v);
    } catch (e) { return null; }
  };

  /* ---------- icons (inline SVG sprite, no image requests) ---------- */
  var P = {
    home: '<path d="M3 11l9-7 9 7v9a1 1 0 0 1-1 1h-5v-6H9v6H4a1 1 0 0 1-1-1z"/>',
    signal: '<path d="M4 20v-3M9 20v-7M14 20v-11M19 20V4"/>',
    globe: '<circle cx="12" cy="12" r="9"/><path d="M3 12h18M12 3a14 14 0 0 1 0 18M12 3a14 14 0 0 0 0 18"/>',
    sim: '<path d="M7 3h7l5 5v12a1 1 0 0 1-1 1H7a1 1 0 0 1-1-1V4a1 1 0 0 1 1-1z"/><rect x="9" y="11" width="6" height="6" rx="1"/>',
    wifi: '<path d="M2 9a15 15 0 0 1 20 0M5 12.5a10 10 0 0 1 14 0M8.5 16a5 5 0 0 1 7 0"/><circle cx="12" cy="19.5" r="1"/>',
    wifioff: '<path d="M3 3l18 18M8.5 16a5 5 0 0 1 7 0M5 12.5a10 10 0 0 1 4.5-2.4M14.5 10.1A10 10 0 0 1 19 12.5M2 9a15 15 0 0 1 4.3-2.8M11 5a15 15 0 0 1 11 4"/><circle cx="12" cy="19.5" r="1"/>',
    devices: '<rect x="2" y="4" width="14" height="10" rx="1.5"/><path d="M6 18h6"/><rect x="17" y="8" width="5" height="12" rx="1"/>',
    chip: '<rect x="6" y="6" width="12" height="12" rx="2"/><path d="M9 2v4M15 2v4M9 18v4M15 18v4M2 9h4M2 15h4M18 9h4M18 15h4"/>',
    lock: '<rect x="4" y="10" width="16" height="11" rx="2"/><path d="M8 10V7a4 4 0 0 1 8 0v3"/>',
    help: '<circle cx="12" cy="12" r="9"/><path d="M9.5 9a2.5 2.5 0 1 1 3.5 2.3c-.6.3-1 .9-1 1.6V14M12 17.5v.01"/>',
    logout: '<path d="M15 4h4a1 1 0 0 1 1 1v14a1 1 0 0 1-1 1h-4M10 16l-4-4 4-4M6 12h10"/>',
    alert: '<path d="M12 3l10 18H2z"/><path d="M12 10v4M12 17.5v.01"/>',
    info: '<circle cx="12" cy="12" r="9"/><path d="M12 11v6M12 7.5v.01"/>',
    eye: '<path d="M2 12s4-7 10-7 10 7 10 7-4 7-10 7S2 12 2 12z"/><circle cx="12" cy="12" r="3"/>',
    eyeoff: '<path d="M3 3l18 18M10.6 5.1A10 10 0 0 1 12 5c6 0 10 7 10 7a17 17 0 0 1-3.2 3.9M6.6 6.6C3.8 8.3 2 12 2 12s4 7 10 7a9.6 9.6 0 0 0 5.4-1.6M9.9 9.9a3 3 0 0 0 4.2 4.2"/>',
    copy: '<rect x="9" y="9" width="12" height="12" rx="2"/><path d="M5 15H4a1 1 0 0 1-1-1V4a1 1 0 0 1 1-1h10a1 1 0 0 1 1 1v1"/>',
    down: '<path d="M12 4v16M5 13l7 7 7-7"/>', up: '<path d="M12 20V4M5 11l7-7 7 7"/>',
    restart: '<path d="M3 12a9 9 0 1 0 3-6.7L3 8M3 3v5h5"/>',
    book: '<path d="M4 4h6a3 3 0 0 1 3 3v13a2 2 0 0 0-2-2H4zM20 4h-6a3 3 0 0 0-1 .2M20 4v14h-7"/>',
    more: '<circle cx="5" cy="12" r="1"/><circle cx="12" cy="12" r="1"/><circle cx="19" cy="12" r="1"/>',
    dots: '<circle cx="12" cy="5" r="1"/><circle cx="12" cy="12" r="1"/><circle cx="12" cy="19" r="1"/>',
    check: '<path d="M5 12l5 5 9-10"/>', x: '<path d="M6 6l12 12M18 6L6 18"/>',
    ban: '<circle cx="12" cy="12" r="9"/><path d="M5.6 5.6l12.8 12.8"/>',
    edit: '<path d="M4 20h4L19 9l-4-4L4 16z"/>',
    usb: '<path d="M12 3v15M9 6l3-3 3 3M12 13l-4-2V8M12 15l4-2v-3"/><circle cx="12" cy="19.5" r="1.5"/>',
    sun: '<circle cx="12" cy="12" r="4"/><path d="M12 2v2M12 20v2M4.9 4.9l1.4 1.4M17.7 17.7l1.4 1.4M2 12h2M20 12h2M4.9 19.1l1.4-1.4M17.7 6.3l1.4-1.4"/>',
    moon: '<path d="M21 12.8A9 9 0 1 1 11.2 3a7 7 0 0 0 9.8 9.8z"/>',
    plus: '<path d="M12 5v14M5 12h14"/>', clock: '<circle cx="12" cy="12" r="9"/><path d="M12 7v5l3 2"/>',
    battery: '<rect x="2" y="7" width="18" height="10" rx="2"/><path d="M22 11v2"/>',
    mail: '<rect x="3" y="5" width="18" height="14" rx="2"/><path d="M3 7l9 6 9-6"/>',
    send: '<path d="M22 2L11 13M22 2l-7 20-4-9-9-4z"/>',
    trash: '<path d="M4 7h16M9 7V5a1 1 0 0 1 1-1h4a1 1 0 0 1 1 1v2M6 7l1 13a1 1 0 0 0 1 1h8a1 1 0 0 0 1-1l1-13"/>',
    back: '<path d="M15 18l-6-6 6-6"/>'
  };
  U.icon = function (n, cls) {
    return '<svg class="i' + (cls ? ' ' + cls : '') + '" aria-hidden="true"><use xlink:href="#i-' + n + '" href="#i-' + n + '"/></svg>';
  };
  function injectSprite() {
    var s = '<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" style="position:absolute;width:0;height:0" aria-hidden="true">';
    for (var k in P) s += '<symbol id="i-' + k + '" viewBox="0 0 24 24">' + P[k] + '</symbol>';
    D.body.insertAdjacentHTML('afterbegin', s + '</svg>');
  }

  /* ---------- theme ---------- */
  U.theme = {
    get: function () { return U.ls('nui_theme') || 'auto'; },
    set: function (t) { U.ls('nui_theme', t === 'auto' ? null : t); U.theme.apply(); },
    apply: function () {
      var t = U.theme.get();
      if (t === 'auto') D.documentElement.removeAttribute('data-theme'); else D.documentElement.setAttribute('data-theme', t);
    },
    isDark: function () {
      var t = U.theme.get();
      return t === 'dark' || (t === 'auto' && W.matchMedia && W.matchMedia('(prefers-color-scheme: dark)').matches);
    }
  };
  U.theme.apply();

  /* ---------- toasts ---------- */
  U.toast = function (msg, opts) {
    opts = opts || {};
    var box = U.$('#toasts');
    if (!box) { box = D.createElement('div'); box.id = 'toasts'; box.className = 'toasts'; box.setAttribute('aria-live', 'polite'); D.body.appendChild(box); }
    var el = D.createElement('div');
    el.className = 'toast' + (opts.bad ? ' bad' : '');
    el.innerHTML = U.icon(opts.bad ? 'x' : 'check') + '<span>' + U.esc(msg) + '</span>';
    if (opts.action) {
      var b = D.createElement('button'); b.type = 'button'; b.textContent = opts.action;
      b.onclick = function () { el.remove(); opts.onAction(); };
      el.appendChild(b);
    }
    box.appendChild(el);
    setTimeout(function () { el.remove(); }, opts.action ? 6000 : (opts.bad ? 4500 : 2600));
  };
  U.fail = function (e, prefix) {
    var msg = e && e.transport ? t('Hotspot not responding') : (e && e.message) || t('Save failed');
    U.toast((prefix ? prefix + ': ' : '') + msg, { bad: true });
  };

  /* ---------- modal ---------- */
  /* U.modal({title, html, ok, danger, confirmText}) → Promise<root element | null> */
  U.modal = function (o) {
    return new Promise(function (resolve) {
      var bg = D.createElement('div');
      bg.className = 'modal-bg';
      bg.innerHTML = '<div class="modal" role="dialog" aria-modal="true" aria-labelledby="mdl-t"><h2 id="mdl-t">' + U.esc(o.title) + '</h2>' + (o.html || '') +
        (o.confirmText ? '<label class="field"><span>' + U.esc(t('Type {w} to confirm', { w: o.confirmText })) + '</span><input class="inp" data-confirm autocomplete="off" autocapitalize="characters"></label>' : '') +
        '<div class="acts"><button type="button" class="btn ghost" data-x>' + U.esc(o.cancel || t('Cancel')) + '</button>' +
        '<button type="button" class="btn' + (o.danger ? ' danger' : '') + '" data-ok>' + U.esc(o.ok || 'OK') + '</button></div></div>';
      D.body.appendChild(bg);
      var okBtn = U.$('[data-ok]', bg), conf = U.$('[data-confirm]', bg);
      if (conf) { okBtn.disabled = true; conf.oninput = function () { okBtn.disabled = conf.value.trim().toUpperCase() !== o.confirmText; }; }
      function done(v) { D.removeEventListener('keydown', key); bg.remove(); resolve(v); }
      function key(e) { if (e.key === 'Escape') done(null); }
      D.addEventListener('keydown', key);
      U.$('[data-x]', bg).onclick = function () { done(null); };
      bg.onclick = function (e) { if (e.target === bg) done(null); };
      okBtn.onclick = function () {
        if (o.validate && !o.validate(bg)) return;
        var vals = {}; U.$$('input,select', bg).forEach(function (i) { if (i.name) vals[i.name] = i.value; });
        done(vals);
      };
      setTimeout(function () { var f = U.$('input', bg) || okBtn; f.focus(); }, 30);
    });
  };

  /* ---------- busy overlay ---------- */
  U.busy = {
    el: null,
    show: function (title, sub, withBar) {
      if (!U.busy.el) { U.busy.el = D.createElement('div'); U.busy.el.className = 'busy'; U.busy.el.setAttribute('role', 'status'); D.body.appendChild(U.busy.el); }
      U.busy.el.innerHTML = '<div class="box"><span class="spin"></span><br><b></b><p></p>' + (withBar ? '<div class="bar"><i></i></div>' : '') + '<div class="acts" style="margin-top:14px"></div></div>';
      U.busy.update(title, sub);
    },
    update: function (title, sub) {
      if (!U.busy.el) return;
      if (title != null) U.$('b', U.busy.el).textContent = title;
      if (sub != null) U.$('p', U.busy.el).textContent = sub;
    },
    progress: function (f) { var i = U.busy.el && U.$('.bar i', U.busy.el); if (i) i.style.width = Math.max(0, Math.min(100, f * 100)) + '%'; },
    actions: function (html) { var a = U.busy.el && U.$('.acts', U.busy.el); if (a) a.innerHTML = html; return a; },
    hide: function () { if (U.busy.el) { U.busy.el.remove(); U.busy.el = null; } }
  };

  /* ---------- clipboard (works on plain http where navigator.clipboard is unavailable) ---------- */
  U.copy = function (text, label) {
    function fallback() {
      var ta = D.createElement('textarea'); ta.value = text; ta.setAttribute('readonly', '');
      ta.style.cssText = 'position:fixed;top:-1000px;opacity:0'; D.body.appendChild(ta); ta.select();
      var ok = false; try { ok = D.execCommand('copy'); } catch (e) {}
      ta.remove(); return ok;
    }
    var p = (navigator.clipboard && W.isSecureContext) ? navigator.clipboard.writeText(text).then(function () { return true; }, fallback) : Promise.resolve(fallback());
    p.then(function (ok) { U.toast(ok ? (label ? label + ' — ' : '') + t('Copied') : text, { bad: !ok }); });
  };

  /* ---------- formatting ---------- */
  /* Stock UI appends "KB" to the 1003 counters; units are unverified, we follow it. */
  /* Fixed decimals in the UI language (pt-BR: decimal comma). No thousands grouping, like toFixed. */
  U.num = function (x, digits) {
    var v = +x;
    try { return v.toLocaleString(U.locale(), { minimumFractionDigits: digits, maximumFractionDigits: digits, useGrouping: false }); }
    catch (e) { return v.toFixed(digits); }
  };
  U.fmtKB = function (kb) {
    var n = Number(kb);
    if (!isFinite(n) || n < 0) return '—';
    if (n < 1024) return Math.round(n) + ' KB';
    if (n < 1024 * 1024) return U.num(n / 1024, n < 10240 ? 1 : 0) + ' MB';
    return U.num(n / 1048576, 2) + ' GB';
  };
  U.ago = function (ts) {
    if (!ts) return '';
    var s = Math.round((Date.now() - ts) / 1000);
    if (s < 5) return t('Updated just now');
    if (s < 60) return t('Updated {n} s ago', { n: s });
    if (s < 3600) return t('Updated {n} min ago', { n: Math.round(s / 60) });
    if (s < 86400) return t('Updated {n} h ago', { n: Math.floor(s / 3600) });
    return t('Updated {n} d ago', { n: Math.floor(s / 86400) });
  };
  /* When something happened (message lists): "now", "5 min", "3 h", "Yesterday", weekday within a
     week, else a short date. Not "Updated …": that wording is for data freshness. */
  U.when = function (ts) {
    if (!ts) return '';
    var d = new Date(+ts), now = new Date(), s = Math.round((now - d) / 1000);
    if (s < 60) return t('now');
    if (s < 3600) return t('{n} min', { n: Math.floor(s / 60) });
    var day0 = new Date(now.getFullYear(), now.getMonth(), now.getDate()).getTime();
    if (+d >= day0) return t('{n} h', { n: Math.floor(s / 3600) });
    if (+d >= day0 - 86400000) return t('Yesterday');
    var loc = U.locale();
    if (+d >= day0 - 6 * 86400000) return d.toLocaleDateString(loc, { weekday: 'short' });
    var o = { month: 'short', day: 'numeric' }; if (d.getFullYear() !== now.getFullYear()) o.year = 'numeric';
    return d.toLocaleDateString(loc, o);
  };
  /* BCP 47 tag of the UI language (en, pt-BR, zh-CN) for toLocale*String. */
  U.locale = function () { return (W.NUI_I18N && W.NUI_I18N.locale) || 'en'; };
  /* The EN · PT · 中文 segmented control (header, More sheet; index.html has the same markup). */
  U.langButtons = function (cur) {
    return [['en', 'EN', ''], ['pt-BR', 'PT', 'Português (Brasil)'], ['zh', '中文', '']].map(function (l) {
      return '<button type="button" data-l="' + l[0] + '" lang="' + (l[0] === 'zh' ? 'zh-CN' : l[0]) + '"' + (l[2] ? ' title="' + l[2] + '"' : '') +
        ' class="' + (cur === l[0] ? 'on' : '') + '">' + l[1] + '</button>';
    }).join('');
  };
  U.bars = function (n, of) {
    var h = '<span class="bars" aria-label="' + n + '/' + of + '">';
    for (var i = 1; i <= of; i++) h += '<i class="' + (i <= n ? 'on' : '') + '"></i>';
    return h + '</span>';
  };
  /* Wi-Fi uplink signal (dBm) → 0–5 bars, for the Internet source page and the header Wi-Fi pill.
     ≥ -55 → 5, ≥ -62 → 4, ≥ -70 → 3, ≥ -78 → 2, weaker → 1, unknown → 0. -70 is where the MF800's
     uplink started to drop in the spec 001 tests (the page's weak-signal warning), so 3 bars and up is "fine". */
  U.dbmBars = function (dbm) {
    if (dbm == null || dbm === '' || !isFinite(+dbm)) return 0;
    dbm = +dbm;
    return dbm >= -55 ? 5 : dbm >= -62 ? 4 : dbm >= -70 ? 3 : dbm >= -78 ? 2 : 1;
  };
  U.simState = function (s) {
    var v = String(s || '').toLowerCase();
    if (v === 'ready') return { key: 'ready', label: t('Ready'), ok: true };
    if (v === 'absent' || v === '') return { key: 'absent', label: t('Absent') };
    if (v === 'pin required') return { key: 'pin', label: t('PIN required') };
    if (v === 'puk required') return { key: 'puk', label: t('PUK required') };
    if (v === 'network locked') return { key: 'locked', label: t('Network locked') };
    return { key: 'other', label: String(s) };
  };
  U.isUsb = function (media) { return /usb|rndis|wired|eth|lan/i.test(String(media || '')); };

  /* ---------- polling ----------
     U.poll(fn, ms, {delay}) → stop(). Skips ticks while the tab is hidden AND while the busy
     overlay is up (a restart/Wi-Fi recovery owns the line then: one poller, not three, hitting a
     377 MB device that is rebooting). `delay` staggers the first call. */
  U.poll = function (fn, ms, opts) {
    var timer = null, stopped = false;
    function tick() {
      if (stopped) return;
      if (D.hidden || U.busy.el) { timer = setTimeout(tick, ms); return; }
      Promise.resolve().then(fn).catch(function () {}).then(function () { if (!stopped) timer = setTimeout(tick, ms); });
    }
    if (opts && opts.delay) timer = setTimeout(tick, opts.delay); else tick();
    return function () { stopped = true; clearTimeout(timer); };
  };
  /* A cancellable timer chain for recovery loops. Pages cancel it in their cleanup so nothing
     keeps polling after you navigate away. Promise callbacks must check task.dead. */
  U.task = function () {
    var tm = null, dead = false;
    return {
      get dead() { return dead; },
      after: function (ms, fn) { if (dead) return; clearTimeout(tm); tm = setTimeout(function () { if (!dead) fn(); }, ms); },
      cancel: function () { dead = true; clearTimeout(tm); }
    };
  };

  /* ---------- password reveal buttons ---------- */
  U.bindPeek = function (root) {
    U.$$('[data-peek]', root).forEach(function (b) {
      b.innerHTML = U.icon('eye'); b.setAttribute('aria-label', t('Show password'));
      b.onclick = function () {
        var i = U.$('#' + b.getAttribute('data-peek'), root) || D.getElementById(b.getAttribute('data-peek'));
        var show = i.type === 'password'; i.type = show ? 'text' : 'password';
        b.innerHTML = U.icon(show ? 'eyeoff' : 'eye');
      };
    });
  };

  if (D.readyState === 'loading') D.addEventListener('DOMContentLoaded', injectSprite); else injectSprite();
  W.NUI = W.NUI || {};
  W.NUI.ui = U;
})(window);
