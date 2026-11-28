(function () {
  var s = document.currentScript;
  var cfg = {
    project: s.dataset.project,
    side: s.dataset.side === 'right' ? 'right' : 'left',
    form: s.dataset.form || 'xXE2Ek'
  };
  if (!cfg.project) { console.warn('awesomefeedback: data-project is required'); return; }

  if (!document.querySelector('script[src*="tally.so/widgets/embed.js"]')) {
    var t = document.createElement('script');
    t.src = 'https://tally.so/widgets/embed.js';
    t.async = true;
    document.head.appendChild(t);
  }

  function mount() {
    var btn = document.createElement('button');
    btn.type = 'button';
    btn.textContent = 'Feedback';
    btn.setAttribute('aria-label', 'Give feedback');

    btn.style.position = 'fixed';
    btn.style.bottom = '16px';
    btn.style[cfg.side] = '16px';
    btn.style.zIndex = '9999';
    btn.style.height = '40px';
    btn.style.padding = '0 16px';
    btn.style.border = 'none';
    btn.style.borderRadius = '20px';
    btn.style.background = '#111';
    btn.style.color = '#fff';
    btn.style.font = '500 14px system-ui, sans-serif';
    btn.style.cursor = 'pointer';
    btn.style.boxShadow = '0 2px 8px rgba(0,0,0,0.25)';

    btn.addEventListener('click', function () {
      if (window.Tally) {
        Tally.openPopup(cfg.form, {
          layout: 'modal',
          width: 480,
          hiddenFields: { project_id: cfg.project }
        });
      }
    });

    document.body.appendChild(btn);
  }

  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', mount);
  } else {
    mount();
  }
})();