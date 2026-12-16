/* hi山财 · 项目主页 — 少量交互：顶栏阴影、截图放大、复制命令 */
(function () {
  'use strict';

  // 顶栏滚动阴影
  var header = document.getElementById('siteHeader');
  if (header) {
    var onScroll = function () {
      header.classList.toggle('scrolled', window.scrollY > 8);
    };
    window.addEventListener('scroll', onScroll, { passive: true });
    onScroll();
  }

  // 截图放大预览
  var dlg = document.getElementById('lightbox');
  var lbImg = document.getElementById('lbImg');
  var lbTitle = document.getElementById('lbTitle');
  var lbDesc = document.getElementById('lbDesc');
  var lbClose = document.getElementById('lbClose');

  if (dlg && typeof dlg.showModal === 'function') {
    document.querySelectorAll('.shot-btn').forEach(function (btn) {
      btn.addEventListener('click', function () {
        lbImg.src = btn.getAttribute('data-full');
        lbImg.alt = btn.getAttribute('data-title') || '截图预览';
        lbTitle.textContent = btn.getAttribute('data-title') || '';
        lbDesc.textContent = btn.getAttribute('data-desc') || '';
        dlg.showModal();
      });
    });
    lbClose.addEventListener('click', function () { dlg.close(); });
    dlg.addEventListener('click', function (e) {
      if (e.target === dlg) dlg.close();
    });
    dlg.addEventListener('close', function () {
      lbImg.removeAttribute('src');
    });
  }

  // 复制构建命令
  var copyBtn = document.getElementById('copyBtn');
  var buildCode = document.getElementById('buildCode');
  if (copyBtn && buildCode) {
    var fallbackCopy = function (text) {
      var ta = document.createElement('textarea');
      ta.value = text;
      ta.setAttribute('readonly', '');
      ta.style.position = 'fixed';
      ta.style.opacity = '0';
      document.body.appendChild(ta);
      ta.select();
      try { document.execCommand('copy'); } catch (err) { /* ignore */ }
      document.body.removeChild(ta);
    };
    copyBtn.addEventListener('click', function () {
      var text = buildCode.textContent;
      var done = function () {
        copyBtn.textContent = '已复制 ✓';
        setTimeout(function () { copyBtn.textContent = '复制命令'; }, 1600);
      };
      if (navigator.clipboard && navigator.clipboard.writeText) {
        navigator.clipboard.writeText(text).then(done, function () {
          fallbackCopy(text);
          done();
        });
      } else {
        fallbackCopy(text);
        done();
      }
    });
  }
})();
