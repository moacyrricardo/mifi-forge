/* Messages (SMS): backend via the nui-api sidecar — funcNo 3401 (inbox), 3402 (read),
 * 3403 (delete), 3405 (unread), 3404 (send, degrades until the send helper is installed).
 * SIM state via stock funcNo 1015. Desktop master-detail; mobile single-pane drill-down.
 * Degrades cleanly when the sidecar, the token, or a SIM is absent. */
(function (W) {
  'use strict';
  var U = W.NUI.ui, API = W.NUI_API, NUI = W.NUI, esc = U.esc, $ = U.$, D = document;

  function clock(ts) { var d = new Date(+ts || 0); function p(n) { return (n < 10 ? '0' : '') + n; } return p(d.getHours()) + ':' + p(d.getMinutes()); }
  function isNum(s) { return /^[+0-9*#\s-]+$/.test(String(s || '')); }
  function initials(s) { s = String(s || '?'); if (isNum(s)) return '#'; var p = s.trim().split(/\s+/); return ((p[0] || '?')[0] + (p[1] ? p[1][0] : '')).toUpperCase(); }

  NUI.pages.sms = function (view) {
    var st = { msgs: null, cur: null, loading: true, err: null, detail: false, simAbsent: false };

    view.innerHTML =
      '<div class="page-h"><div><h1>' + esc(t('Messages')) + '</h1><p id="smsSub" class="muted" style="font-size:14px"></p></div>' +
      '<button class="btn" id="newBtn" type="button">' + U.icon('plus') + esc(t('New message')) + '</button></div>' +
      '<div id="smsBody"></div>';

    /* ---- data ---- */
    function load() {
      st.loading = true; st.err = null; render();
      API.get(1015).then(function (r) { st.simAbsent = /absent/i.test(r.sim_status || ''); }, function () {}).then(function () {
        if (!API.sms.hasToken() && !API.mock) { st.loading = false; st.err = 'noaddon'; render(); return; }
        return API.sms.inbox().then(function (list) {
          st.loading = false; st.msgs = groupThreads(list); render();
          API.sms.unread().then(function (n) { NUI.smsUnread = n; NUI.refreshBadges && NUI.refreshBadges(); }, function () {});
        }, function (e) {
          st.loading = false; st.err = e.expired ? 'expired' : e.unavailable ? 'noaddon' : (e.transport ? 'offline' : 'error'); render();
        });
      });
    }

    function groupThreads(list) {
      var by = {}, order = [];
      (list || []).forEach(function (m) {
        var k = m.address || '?';
        if (!by[k]) { by[k] = { address: k, msgs: [], unread: 0, date: 0, last: m }; order.push(k); }
        by[k].msgs.push(m);
        if (!+m.read && +m.type === 1) by[k].unread++;
        if (+m.date >= by[k].date) { by[k].date = +m.date; by[k].last = m; }
      });
      var th = order.map(function (k) { by[k].msgs.sort(function (a, b) { return a.date - b.date; }); return by[k]; });
      th.sort(function (a, b) { return b.date - a.date; });
      return th;
    }

    /* ---- render ---- */
    function render() {
      var sub = $('#smsSub'); if (sub) sub.textContent = st.simAbsent ? t('No SIM card inserted') : (st.msgs ? (st.msgs.length + ' ' + t('conversations')) : t('SMS on the inserted SIM'));
      var body = $('#smsBody'); if (!body) return;

      if (st.loading) { body.innerHTML = '<div class="card"><div class="empty"><span class="spin"></span></div></div>'; return; }
      if (st.err === 'noaddon') {
        body.innerHTML = '<div class="card narrow"><div class="alert info">' + U.icon('info') +
          '<div class="grow"><b>' + esc(t('Messaging add-on not active')) + '</b>' +
          esc(t('The SMS backend is not installed, or your session has no messaging token. Sign out and back in to enable it.')) + '</div></div></div>';
        return;
      }
      if (st.err === 'expired') {
        body.innerHTML = '<div class="card narrow"><div class="alert info">' + U.icon('info') +
          '<div class="grow"><b>' + esc(t('Sign in again to use Messages')) + '</b>' +
          esc(t('Your messaging session ended (the hotspot restarted or it has been 12 hours).')) + '</div>' +
          '<button class="btn sm" id="reauthBtn" type="button">' + esc(t('Sign in')) + '</button></div></div>';
        $('#reauthBtn').onclick = function () { NUI.logout && NUI.logout(); };
        return;
      }
      if (st.err === 'offline') { body.innerHTML = '<div class="card"><div class="empty">' + U.icon('clock') + ' ' + esc(t('Hotspot not responding')) + '</div></div>'; return; }
      if (st.err) { body.innerHTML = '<div class="card"><div class="empty">' + esc(t('Could not load messages')) + '</div></div>'; return; }
      if (!st.msgs || !st.msgs.length) {
        body.innerHTML = '<div class="card narrow"><div class="empty">' + U.icon('sim') +
          '<div style="font-weight:650;color:var(--ink-2);margin-top:8px">' + esc(st.simAbsent ? t('Insert a SIM to use messaging') : t('No messages yet')) + '</div>' +
          '<p style="margin:6px 0 0">' + esc(st.simAbsent ? t('Messaging needs a SIM with an active plan. Your inbox will appear here.') : t('Received and sent messages will appear here.')) + '</p></div></div>';
        return;
      }

      D.body.classList.toggle('showing-detail', !!st.detail);
      body.innerHTML = '<div class="sms-wrap"><div class="card sms-list" id="tlist"></div><div class="card sms-detail" id="tdetail"></div></div>';
      renderList(); renderDetail();
    }

    function renderList() {
      var el = $('#tlist'); if (!el) return; var h = '';
      st.msgs.forEach(function (th, i) {
        var carrier = !isNum(th.address);
        h += '<div class="li thread' + (th.unread ? ' unread' : '') + (st.cur === th ? ' on' : '') + '" data-i="' + i + '">' +
          '<div class="av' + (carrier ? ' carrier' : '') + '">' + esc(initials(th.address)) + '</div>' +
          '<div class="grow" style="min-width:0"><div class="nm">' + esc(th.address) + '<span class="sms-time">' + esc(U.when(th.date)) + '</span></div>' +
          '<div class="sub" style="white-space:nowrap;overflow:hidden;text-overflow:ellipsis">' + esc(th.last.body) + '</div></div>' +
          (th.unread ? '<span class="badge">' + th.unread + '</span>' : '') + '</div>';
      });
      el.innerHTML = h;
      U.$$('.thread', el).forEach(function (row) { row.onclick = function () { openThread(st.msgs[+row.getAttribute('data-i')]); }; });
    }

    function renderDetail() {
      var el = $('#tdetail'); if (!el) return;
      if (!st.cur) { el.innerHTML = '<div class="empty" style="margin:auto">' + esc(t('Select a conversation')) + '</div>'; return; }
      var th = st.cur, b = '';
      th.msgs.forEach(function (m) {
        b += '<div class="bub ' + (+m.type === 2 ? 'out' : 'in') + '">' + esc(m.body) + '<time>' + esc(clock(m.date)) + (+m.type === 2 ? ' · ' + esc(t('Sent')) : '') + '</time></div>';
      });
      el.innerHTML =
        '<div class="conv-h"><button class="icon-btn back" id="backBtn" type="button">' + U.icon('back') + '</button>' +
        '<div class="av' + (!isNum(th.address) ? ' carrier' : '') + '">' + esc(initials(th.address)) + '</div>' +
        '<div class="grow"><div class="nm" style="font-weight:700">' + esc(th.address) + '</div></div>' +
        '<button class="icon-btn" id="delBtn" type="button" title="' + esc(t('Delete conversation')) + '">' + U.icon('trash') + '</button></div>' +
        '<div class="bubbles" id="bubbles">' + b + '</div>' +
        '<div class="composer"><textarea class="inp" id="ta" rows="1" placeholder="' + esc(t('Text message')) + '"></textarea>' +
        '<div class="seg-info"><span class="grow mono" id="segc">0/160 · GSM-7</span><span id="segn">1 SMS</span>' +
        '<button class="btn sm" id="sendBtn" type="button">' + U.icon('send') + esc(t('Send')) + '</button></div></div>';
      var bb = $('#bubbles'); if (bb) bb.scrollTop = bb.scrollHeight;
      $('#backBtn').onclick = function () { st.detail = false; st.cur = null; render(); };
      $('#delBtn').onclick = function () { delThread(th); };
      $('#ta').oninput = count; $('#sendBtn').onclick = sendMsg; count();
    }

    /* ---- actions ---- */
    function openThread(th) {
      st.cur = th; st.detail = true;
      if (th.unread) {
        var toRead = th.msgs.filter(function (m) { return !+m.read && +m.type === 1; });
        th.unread = 0; toRead.forEach(function (m) { m.read = 1; if (!API.mock) API.sms.markRead(m.id).catch(function () {}); });
        NUI.smsUnread = Math.max(0, (NUI.smsUnread || 0) - toRead.length); NUI.refreshBadges && NUI.refreshBadges();
      }
      render();
    }
    function delThread(th) {
      U.modal({ title: t('Delete conversation'), ok: t('Delete'), danger: true, html: '<p>' + esc(t('Delete all messages with {n}?', { n: th.address })) + '</p>' }).then(function (v) {
        if (!v) return;
        th.msgs.forEach(function (m) { if (!API.mock) API.sms.del(m.id).catch(function () {}); });
        st.msgs = st.msgs.filter(function (x) { return x !== th; }); st.cur = null; st.detail = false; render(); U.toast(t('Conversation deleted'));
      });
    }
    function sendMsg() {
      var ta = $('#ta'); if (!ta || !ta.value.trim()) return;
      if (st.simAbsent) { U.toast(t('Insert a SIM to send messages'), { bad: true }); return; }
      var txt = ta.value, dest = st.cur.address, sb = $('#sendBtn'); sb.disabled = true;
      // One req_id per message: retrying the same text to the same number reuses it, so a send that
      // timed out or is "not confirmed yet" is never sent twice.
      var key = dest + '\n' + txt; if (st.reqKey !== key) { st.reqKey = key; st.reqId = Date.now(); }
      API.sms.send(dest, txt, st.reqId).then(function () {
        st.reqKey = null;
        st.cur.msgs.push({ id: 'local' + Date.now(), type: 2, read: 1, date: Date.now(), body: txt });
        renderDetail(); U.toast(t('Message sent'));
      }, function (e) {
        sb.disabled = false;
        if (e.expired) { st.err = 'expired'; st.cur = null; st.detail = false; render(); return; }
        U.toast(e.unavailable ? t('Sending needs the SMS send helper (not yet installed)') : (e.message || t('Send failed')), { bad: true });
      });
    }

    /* ---- GSM-7 vs UCS-2 segment counter ---- */
    var GSM = '@£$¥èéùìòÇ\nØø\rÅåΔ_ΦΓΛΩΠΨΣΘΞ ÆæßÉ !"#¤%&\'()*+,-./0123456789:;<=>?¡ABCDEFGHIJKLMNOPQRSTUVWXYZÄÖÑÜ§¿abcdefghijklmnopqrstuvwxyzäöñüà';
    var EXT = '^{}\\[~]|€';
    function count() {
      var ta = $('#ta'); if (!ta) return; var s = ta.value, gsm = true, n = 0, i, c;
      for (i = 0; i < s.length; i++) { c = s[i]; if (GSM.indexOf(c) < 0 && EXT.indexOf(c) < 0) { gsm = false; break; } n += EXT.indexOf(c) >= 0 ? 2 : 1; }
      if (!gsm) n = s.length;
      var one = gsm ? 160 : 70, mul = gsm ? 153 : 67, enc = gsm ? 'GSM-7' : 'UCS-2';
      var seg = n === 0 ? 1 : (n <= one ? 1 : Math.ceil(n / mul)), per = seg === 1 ? one : mul;
      $('#segc').textContent = n + '/' + (seg * per) + ' · ' + enc;
      $('#segn').textContent = seg + (seg > 1 ? ' ' + t('SMS (multipart)') : ' SMS');
    }

    $('#newBtn').onclick = function () {
      if (st.simAbsent) { U.toast(t('Insert a SIM to send messages'), { bad: true }); return; }
      if (st.msgs && st.msgs.length) { openThread(st.msgs[0]); var ta = $('#ta'); if (ta) ta.focus(); }
      else U.toast(t('No conversations yet — reply to an incoming message to start one.'));
    };

    load();
    return function () { D.body.classList.remove('showing-detail'); };
  };
})(window);
