/* Battery (nui-api funcNo 3501): exact charge, power draw, time-left estimate and a 24 h chart.
 * Stock firmware only reports 1–4 bars (1001); these readings come from the battery's sysfs nodes,
 * logged every minute by the sidecar so the estimate can use average current, not one noisy sample.
 * current_ma: + = discharging, - = charging. */
(function (W) {
  'use strict';
  var U = W.NUI.ui, API = W.NUI_API, NUI = W.NUI, esc = U.esc, $ = U.$;

  function dur(h) {
    if (!isFinite(h) || h <= 0) return '';
    var m = Math.round(h * 60);
    if (m < 60) return t('{m} minutes', { m: m });
    return t('{h} h {m} min', { h: Math.floor(m / 60), m: m % 60 });
  }
  function hhmm(sec) { var d = new Date(sec * 1000); return ('0' + d.getHours()).slice(-2) + ':' + ('0' + d.getMinutes()).slice(-2); }

  /* What the battery is doing and how long it lasts, from the 30-min average current. */
  function estimate(b) {
    var cur = b.avg30_ma != null ? +b.avg30_ma : b.avg10_ma != null ? +b.avg10_ma : +b.current_ma;
    var mah = +b.design_mah || 0, pct = +b.percent;
    if (+b.usb && pct >= 99) return { state: 'full', label: t('Fully charged'), note: t('Running on USB power.') };
    if (cur < -20 && mah) return { state: 'charging', label: t('Charging'),
      eta: t('About {t} to full', { t: dur((100 - pct) / 100 * mah / -cur) }), note: t('Charging slows down near 100%, so the last part takes longer.') };
    if (cur > 5 && mah) return { state: 'discharging', label: +b.usb ? t('Draining while plugged in') : t('On battery'),
      eta: t('About {t} left at the current use', { t: dur(pct / 100 * mah / cur) }) };
    return { state: 'idle', label: +b.usb ? t('Plugged in') : t('On battery'), note: t('Not enough data for an estimate yet.') };
  }

  /* Single-series line chart, charge % over time. 2 px line, soft area, recessive grid, crosshair tooltip. */
  function chart(box, hist) {
    if (!hist || hist.length < 2) {
      box.innerHTML = '<div class="empty">' + esc(t('Collecting data. The chart fills in over the next hour.')) + '</div>'; return;
    }
    var Wd = Math.max(280, box.clientWidth || 600), H = 180, L = 36, R = 10, T = 10, B = 24;
    var t0 = hist[0][0], t1 = hist[hist.length - 1][0], span = Math.max(1, t1 - t0);
    function X(s) { return L + (s - t0) / span * (Wd - L - R); }
    function Y(p) { return T + (100 - p) / 100 * (H - T - B); }
    var grid = '', i, line = '', area = '', seg = [];
    [0, 50, 100].forEach(function (p) {
      grid += '<line x1="' + L + '" x2="' + (Wd - R) + '" y1="' + Y(p) + '" y2="' + Y(p) + '" class="g"/>' +
        '<text x="' + (L - 6) + '" y="' + (Y(p) + 4) + '" text-anchor="end">' + p + '%</text>';
    });
    // Break the line across gaps > 10 min (reboot, clock change) instead of drawing a fake slope.
    function flush() {
      if (!seg.length) return;
      line += 'M' + seg.join('L');
      area += 'M' + seg[0].split(',')[0] + ',' + Y(0) + 'L' + seg.join('L') + 'L' + seg[seg.length - 1].split(',')[0] + ',' + Y(0) + 'Z';
      seg = [];
    }
    for (i = 0; i < hist.length; i++) {
      if (i && hist[i][0] - hist[i - 1][0] > 600) flush();
      seg.push(X(hist[i][0]).toFixed(1) + ',' + Y(hist[i][1]).toFixed(1));
    }
    flush();
    var xl = '<text x="' + L + '" y="' + (H - 6) + '">' + hhmm(t0) + '</text>' +
      '<text x="' + (Wd - R) + '" y="' + (H - 6) + '" text-anchor="end">' + hhmm(t1) + '</text>';
    var first = hist[0][1], last = hist[hist.length - 1][1];
    box.innerHTML = '<svg class="bchart" viewBox="0 0 ' + Wd + ' ' + H + '" width="100%" height="' + H + '" role="img" aria-label="' +
      esc(t('Charge level went from {a}% to {b}% between {s} and {e}', { a: first, b: last, s: hhmm(t0), e: hhmm(t1) })) + '">' +
      grid + '<path class="a" d="' + area + '"/><path class="l" d="' + line + '"/>' + xl +
      '<line class="x" y1="' + T + '" y2="' + Y(0) + '" visibility="hidden"/><circle class="d" r="4" visibility="hidden"/>' +
      '<rect class="hit" x="' + L + '" y="0" width="' + (Wd - L - R) + '" height="' + H + '"/></svg><div class="btip" hidden></div>';
    var svg = $('svg', box), tip = $('.btip', box), xh = $('.x', box), dot = $('.d', box);
    function show(ev) {
      var r = svg.getBoundingClientRect(), px = (ev.clientX - r.left) / r.width * Wd, best = 0, bd = 1e9;
      for (var k = 0; k < hist.length; k++) { var dd = Math.abs(X(hist[k][0]) - px); if (dd < bd) { bd = dd; best = k; } }
      var h = hist[best], x = X(h[0]), y = Y(h[1]);
      xh.setAttribute('x1', x); xh.setAttribute('x2', x); xh.setAttribute('visibility', 'visible');
      dot.setAttribute('cx', x); dot.setAttribute('cy', y); dot.setAttribute('visibility', 'visible');
      tip.hidden = false;
      tip.innerHTML = '<b>' + h[1] + '%</b> · ' + esc(hhmm(h[0])) + '<br>' + esc(h[2] < 0 ? t('charging {n} mA', { n: -h[2] }) : t('using {n} mA', { n: h[2] }));
      var left = x / Wd * r.width; tip.style.left = Math.min(Math.max(left, 60), r.width - 60) + 'px';
    }
    function hide() { tip.hidden = true; xh.setAttribute('visibility', 'hidden'); dot.setAttribute('visibility', 'hidden'); }
    var hit = $('.hit', box);
    hit.addEventListener('pointermove', show); hit.addEventListener('pointerdown', show); hit.addEventListener('pointerleave', hide);
  }

  NUI.pages.battery = function (view) {
    view.innerHTML = '<div class="page-h"><div><h1>' + esc(t('Battery')) + '</h1><p>' + esc(t('Charge, power use and how long it will last.')) + '</p></div>' +
      '<span class="muted" id="batAge"></span></div><div id="batBody"><div class="card"><div class="empty"><span class="spin"></span></div></div></div>';
    var task = U.task(), data = null;

    function render() {
      var body = $('#batBody', view); if (!body || !data) return;
      var b = data, e = estimate(b), pct = +b.percent;
      var lvl = pct <= 10 ? 'bad' : pct <= 20 ? 'warn' : '';
      var cur = +b.current_ma, watts = Math.abs(cur) * (+b.voltage_mv || 0) / 1e6;
      var avg = b.avg30_ma != null ? +b.avg30_ma : null;
      function row(k, v) { return '<dt>' + esc(k) + '</dt><dd>' + esc(v == null || v === '' ? '—' : v) + '</dd><dd></dd>'; }
      body.innerHTML = '<div class="grid">' +
        '<section class="card c6"><div class="bat-hero"><div class="bat-big">' + pct + '<small>%</small></div>' +
          '<div><span class="pill ' + (e.state === 'charging' || e.state === 'full' ? 'ok' : lvl) + '">' + U.icon(+b.usb ? 'usb' : 'battery') + esc(e.label) + '</span>' +
          (lvl ? '<div class="bat-low ' + lvl + '">' + esc(pct <= 10 ? t('Battery critically low') : t('Battery low')) + '</div>' : '') + '</div></div>' +
          '<div class="meter bat ' + lvl + '"><i style="width:' + Math.max(2, Math.min(100, pct)) + '%"></i></div>' +
          (e.eta ? '<p class="bat-eta">' + esc(e.eta) + '</p>' : '') +
          (e.note ? '<p class="muted">' + esc(e.note) + '</p>' : '') +
          (e.eta ? '<p class="muted small">' + esc(t('Estimated from the last 30 minutes of power use and the {m} mAh battery rating.', { m: b.design_mah })) + '</p>' : '') +
        '</section>' +
        '<section class="card c6"><h2>' + U.icon('battery') + esc(t('Power')) + '</h2><dl class="kv">' +
          row(cur < 0 ? t('Charging current') : t('Power draw'), Math.abs(cur).toFixed(0) + ' mA · ' + watts.toFixed(2) + ' W') +
          row(t('Average (30 min)'), avg == null ? null : (avg < 0 ? t('charging {n} mA', { n: (-avg).toFixed(0) }) : t('using {n} mA', { n: avg.toFixed(0) }))) +
          row(t('Voltage'), (b.voltage_mv / 1000).toFixed(2) + ' V') +
          row(t('Temperature'), (+b.temp_c).toFixed(1) + ' °C') +
          row(t('Health'), b.health ? t(b.health) : null) +
          row(t('Power source'), +b.usb ? t('USB') : t('Battery')) +
          row(t('Battery rating'), b.design_mah ? b.design_mah + ' mAh' : null) +
        '</dl></section>' +
        '<section class="card c12"><h2>' + esc(t('Charge level history')) + '</h2><div class="bchart-wrap" id="batChart"></div></section></div>';
      chart($('#batChart', view), b.history);
      $('#batAge', view).textContent = U.ago(Date.now());
    }
    function load() {
      API.battery().then(function (r) { if (task.dead) return; data = r; render(); }, function (e) {
        if (task.dead) return;
        var body = $('#batBody', view);
        if (e.expired) {
          body.innerHTML = '<div class="card narrow"><div class="alert info">' + U.icon('info') + '<div class="grow"><b>' + esc(t('Sign in again to see battery details')) + '</b>' +
            esc(t('Your session with the hotspot add-on ended (it restarted or it has been 12 hours).')) + '</div><button class="btn sm" id="reauth" type="button">' + esc(t('Sign in')) + '</button></div></div>';
          $('#reauth', view).onclick = function () { NUI.logout && NUI.logout(); };
        } else if (e.unavailable || !API.sms.hasToken()) {
          body.innerHTML = '<div class="card narrow"><div class="alert info">' + U.icon('info') + '<div class="grow"><b>' + esc(t('Battery details need the hotspot add-on')) + '</b>' +
            esc(t('The stock firmware only reports 1 to 4 bars. Sign out and back in once the nui-api add-on is installed.')) + '</div></div></div>';
        } else if (!data) {
          body.innerHTML = '<div class="card"><div class="empty">' + U.icon('clock') + ' ' + esc(t('Hotspot not responding')) + '</div></div>';
        }
      });
    }
    load();
    var iv = setInterval(load, 30000);
    var onResize = function () { if (data) chart($('#batChart', view), data.history); };
    W.addEventListener('resize', onResize);
    return function () { task.cancel(); clearInterval(iv); W.removeEventListener('resize', onResize); };
  };
})(window);
