/* Persistent bilingual copy, platform gallery, accessible native-dialog preview. */
(function () {
  var KEY = 'pstv_lang';
  var lang = 'en';
  try { if (localStorage.getItem(KEY) === 'zh') lang = 'zh'; } catch (e) {}
  var q = (location.search.match(/[?&]lang=(en|zh)/i) || [])[1];
  if (q) lang = q.toLowerCase();
  var lb = document.getElementById('lb');
  var lbImg = document.getElementById('lbImg');
  var activeImage;
  var returnFocus;
  function caption() {
    if (activeImage) document.getElementById('lbCap').textContent = activeImage.getAttribute('data-cap-' + lang) || activeImage.alt;
  }
  function apply(next) {
    lang = next;
    document.documentElement.lang = lang === 'zh' ? 'zh-CN' : 'en';
    document.title = lang === 'zh' ? '鹦鹉跟读 · Mac 与 Android TV 英语影子跟读' : 'ShadowingTalk · English shadowing on Mac & Android TV';
    document.querySelector('meta[name="description"]').content = lang === 'zh' ? '鹦鹉跟读：Mac 与 Android TV 原生英语跟读应用。查看真实界面、逐句练习与 Mac v2.2.1 下载。' : 'ShadowingTalk — native English shadowing on Mac and Android TV. Explore real app screenshots, sentence-by-sentence practice and the Mac v2.2.1 release.';
    document.querySelectorAll('[data-en][data-zh]').forEach(function (el) {
      var value = el.getAttribute('data-' + lang);
      if (el.namespaceURI && el.namespaceURI.indexOf('svg') !== -1) el.textContent = value;
      else el.innerHTML = value;
    });
    var btn = document.getElementById('langBtn');
    btn.textContent = lang === 'en' ? '中文' : 'EN';
    btn.setAttribute('aria-label', lang === 'en' ? '切换到中文' : 'Switch to English');
    caption();
    try { localStorage.setItem(KEY, lang); } catch (e) {}
  }
  document.getElementById('langBtn').addEventListener('click', function () { apply(lang === 'en' ? 'zh' : 'en'); });
  document.querySelectorAll('[data-platform]').forEach(function (btn) {
    btn.addEventListener('click', function () {
      document.querySelectorAll('[data-platform]').forEach(function (other) { other.setAttribute('aria-pressed', String(other === btn)); });
      document.querySelectorAll('.platform-panel').forEach(function (panel) { panel.hidden = panel.id !== 'gallery-' + btn.dataset.platform; });
    });
  });
  document.querySelectorAll('[data-lightbox]').forEach(function (link) {
    link.addEventListener('click', function (e) {
      if (e.metaKey || e.ctrlKey || e.shiftKey || e.altKey || typeof lb.showModal !== 'function') return;
      e.preventDefault();
      returnFocus = link;
      activeImage = link.querySelector('img');
      lbImg.src = link.href;
      lbImg.alt = activeImage.alt;
      document.getElementById('lbOriginal').href = link.href;
      caption();
      lb.showModal();
      document.body.style.overflow = 'hidden';
      document.getElementById('lbClose').focus();
    });
  });
  document.getElementById('lbClose').addEventListener('click', function () { lb.close(); });
  lb.addEventListener('click', function (e) { if (e.target === lb) lb.close(); });
  lb.addEventListener('close', function () {
    document.body.style.overflow = '';
    if (returnFocus) returnFocus.focus({ preventScroll: true });
  });
  apply(lang);
})();
