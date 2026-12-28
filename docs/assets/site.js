/* mifi-forge site: shared by index.html, pt-br/index.html and zh/index.html. No external requests.
   Theme switch, copy buttons, install variants. Strings follow <html lang>. */
(function () {
  'use strict';
  var D = document, root = D.documentElement;
  var L = {
    en: {
      copy: 'Copy', copied: 'Copied', select: 'Select the text to copy it',
      all: '# everything: UI, devices, SMS, battery, Wi-Fi repeater',
      norep: '# without the Wi-Fi repeater (a repeater already installed is kept)',
      nosms: '# without the SMS pieces'
    },
    'pt-BR': {
      copy: 'Copiar', copied: 'Copiado', select: 'Selecione o texto para copiar',
      all: '# tudo: interface, dispositivos, SMS, bateria, repetidor Wi-Fi',
      norep: '# sem o repetidor Wi-Fi (um repetidor já instalado é mantido)',
      nosms: '# sem as partes de SMS'
    },
    'zh-CN': {
      copy: '复制', copied: '已复制', select: '请选中文本后复制',
      all: '# 全部：界面、设备、短信、电池、Wi-Fi 中继',
      norep: '# 不含 Wi-Fi 中继（已安装的中继会保留）',
      nosms: '# 不含短信组件'
    }
  };
  var S = L[root.lang] || L.en;

  // ---- language links: index.html works from the file system; on a web server use the folder URL ----
  if (/^https?:$/.test(location.protocol)) {
    D.querySelectorAll('a[hreflang]').forEach(function (a) { a.setAttribute('href', a.getAttribute('href').replace(/index\.html$/, '') || './'); });
  }

  // ---- theme: auto (system) / light / dark, like the UI's own switch ----
  function dark() { var t = root.getAttribute('data-theme'); return t ? t === 'dark' : matchMedia('(prefers-color-scheme: dark)').matches; }
  function paint() { D.querySelector('#themeBtn use').setAttribute('href', dark() ? '#i-moon' : '#i-sun'); }
  try { var saved = localStorage.getItem('mf_theme'); if (saved) root.setAttribute('data-theme', saved); } catch (e) {}
  D.getElementById('themeBtn').onclick = function () {
    var next = dark() ? 'light' : 'dark'; root.setAttribute('data-theme', next);
    try { localStorage.setItem('mf_theme', next); } catch (e) {}
    paint();
  };
  paint();

  // ---- toast + copy ----
  var tt;
  function toast(m) { var t = D.getElementById('toast'); t.textContent = m; t.classList.add('on'); clearTimeout(tt); tt = setTimeout(function () { t.classList.remove('on'); }, 1400); }
  D.addEventListener('click', function (e) {
    var b = e.target.closest('.copy'); if (!b) return;
    var box = b.parentNode.cloneNode(true); box.removeChild(box.querySelector('.copy'));
    var text = box.textContent.split('\n').filter(function (l) { return l.trim() && l.trim().charAt(0) !== '#'; }).join('\n');
    (navigator.clipboard ? navigator.clipboard.writeText(text) : Promise.reject()).then(
      function () { toast(S.copied); }, function () { toast(S.select); });
  });

  // ---- install variants ----
  var cmds = {
    all: '<span class="c">' + S.all + '</span>\n./install.sh --reboot',
    norep: '<span class="c">' + S.norep + '</span>\n./install.sh --reboot --no-repeater',
    nosms: '<span class="c">' + S.nosms + '</span>\n./install.sh --no-sms'
  };
  var seg = D.getElementById('instSeg'), code = D.getElementById('instCode');
  function set(v) {
    seg.querySelectorAll('button').forEach(function (b) { b.classList.toggle('on', b.getAttribute('data-v') === v); });
    code.innerHTML = '<button class="btn ghost sm copy" type="button">' + S.copy + '</button>' + cmds[v];
  }
  seg.addEventListener('click', function (e) { var v = e.target.getAttribute('data-v'); if (v) set(v); });
  set('all');
  D.querySelectorAll('.top .links a').forEach(function (a) { a.addEventListener('click', function () { D.getElementById('nav').classList.remove('open'); }); });
})();
