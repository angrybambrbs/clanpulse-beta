// ClanPulse · обратная связь + уведомления модерации
// Отправка идёт через Edge Function public-intake (rate-limit по IP + опционально Cloudflare Turnstile).
(function () {
  'use strict';

  var KINDS = [
    ['bug', 'Нашли баг'],
    ['suggestion', 'Предложение'],
    ['question', 'Вопрос'],
    ['other', 'Другое']
  ];

  var turnstileWidget = null;
  var turnstileToken = '';
  var turnstileScriptPromise = null;

  function E(s) { return typeof window.esc === 'function' ? window.esc(s) : String(s == null ? '' : s).replace(/[&<>"']/g, function (c) { return ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]; }); }
  function toast(msg, kind) { try { if (typeof window.toast === 'function') window.toast(msg, kind); } catch (e) {} }
  function db() { try { if (typeof sb !== 'undefined' && sb) return sb; } catch (e) {} return window.sb || null; }
  function apiBase() { try { if (typeof SUPABASE_URL !== 'undefined' && SUPABASE_URL) return String(SUPABASE_URL); } catch (e) {} return 'https://jzfaggufycangmgwuuks.supabase.co'; }
  function anonKey() { try { if (typeof SUPABASE_ANON_KEY !== 'undefined' && SUPABASE_ANON_KEY) return String(SUPABASE_ANON_KEY); } catch (e) {} return ''; }
  function turnstileSiteKey() { return String(window.CP_TURNSTILE_SITE_KEY || ''); }

  function loadTurnstile() {
    if (window.turnstile && typeof window.turnstile.render === 'function') return Promise.resolve(window.turnstile);
    if (turnstileScriptPromise) return turnstileScriptPromise;
    turnstileScriptPromise = new Promise(function (resolve, reject) {
      var s = document.createElement('script');
      s.src = 'https://challenges.cloudflare.com/turnstile/v0/api.js?render=explicit';
      s.async = true; s.defer = true;
      s.onload = function () { resolve(window.turnstile); };
      s.onerror = function () { turnstileScriptPromise = null; reject(new Error('Не удалось загрузить проверку капчи')); };
      document.head.appendChild(s);
    });
    return turnstileScriptPromise;
  }

  function mountTurnstile(ov) {
    var key = turnstileSiteKey();
    var box = ov.querySelector('#feedbackTurnstile');
    if (!key || !box) return;
    turnstileToken = '';
    loadTurnstile().then(function (ts) {
      if (!ts || typeof ts.render !== 'function') return;
      try {
        box.innerHTML = '';
        turnstileWidget = ts.render(box, {
          sitekey: key,
          callback: function (token) { turnstileToken = String(token || ''); },
          'expired-callback': function () { turnstileToken = ''; },
          'error-callback': function () { turnstileToken = ''; }
        });
      } catch (e) {}
    }).catch(function () {});
  }

  function openFeedback(kind) {
    kind = kind || 'bug';
    var page = ''; try { page = location.href; } catch (e) {}
    var ov = (typeof window.modal === 'function') ? window.modal('') : null; if (!ov) return;
    ov.classList.add('feedback-modal');
    ov.innerHTML = '<div class="tac-dlg-box feedback-dlg" style="text-align:left">' +
      '<button class="ttk-close" type="button" data-feedback-close aria-label="Закрыть">×</button>' +
      '<h2>Нашли баг?</h2>' +
      '<p class="feedback-sub">Напишите, что произошло. Модерация получит уведомление и разберёт сообщение. Без входа тоже можно.</p>' +
      '<div class="feedback-grid">' +
        '<label class="feedback-field"><span>Тип</span><select id="feedbackKind">' + KINDS.map(function (k) { return '<option value="' + k[0] + '"' + (k[0] === kind ? ' selected' : '') + '>' + E(k[1]) + '</option>'; }).join('') + '</select></label>' +
        '<label class="feedback-field"><span>Контакт <small>необязательно</small></span><input id="feedbackContact" maxlength="200" value="angrybambr (#9497)" placeholder="email / Discord / ник"></label>' +
      '</div>' +
      '<label class="feedback-field"><span>Сообщение</span><textarea id="feedbackMessage" rows="5" maxlength="4000" placeholder="Что не работает, что улучшить, что предложить…" required></textarea></label>' +
      '<label class="feedback-field"><span>Страница</span><input id="feedbackPage" maxlength="1000" value="' + E(page) + '"></label>' +
      '<div class="feedback-turnstile" id="feedbackTurnstile"></div>' +
      '<div class="feedback-actions"><button type="button" class="ghost" data-feedback-close>Отмена</button><button type="button" class="feedback-submit" id="feedbackSubmit">Отправить</button></div>' +
      '<p class="feedback-status" id="feedbackStatus" aria-live="polite"></p>' +
      '</div>';

    var closeBtns = ov.querySelectorAll('[data-feedback-close]');
    closeBtns.forEach(function (b) { b.onclick = function () { if (window.closeModal) window.closeModal(); }; });
    var msgEl = ov.querySelector('#feedbackMessage'); if (msgEl) msgEl.focus();
    var submit = ov.querySelector('#feedbackSubmit'); if (submit) submit.onclick = function () { submitFeedback(ov); };
    mountTurnstile(ov);
  }

  async function submitFeedback(ov) {
    var kindEl = ov.querySelector('#feedbackKind'); var msgEl = ov.querySelector('#feedbackMessage');
    var contactEl = ov.querySelector('#feedbackContact'); var pageEl = ov.querySelector('#feedbackPage'); var statusEl = ov.querySelector('#feedbackStatus');
    var submit = ov.querySelector('#feedbackSubmit');
    var message = msgEl ? String(msgEl.value || '').trim() : '';
    if (message.length < 3) { if (statusEl) statusEl.textContent = 'Напишите хотя бы несколько слов.'; return; }
    var key = anonKey();
    if (!key) { if (statusEl) statusEl.textContent = 'Сервис обратной связи недоступен.'; return; }
    if (turnstileSiteKey() && !turnstileToken) {
      if (statusEl) statusEl.textContent = 'Подожди, идёт проверка капчи…';
      return;
    }
    var row = {
      type: 'feedback',
      kind: kindEl ? kindEl.value : 'bug',
      message: message.slice(0, 4000),
      contact: contactEl ? String(contactEl.value || '').trim().slice(0, 200) || null : null,
      page_url: pageEl ? String(pageEl.value || '').trim().slice(0, 1000) || null : null,
      user_agent: (navigator.userAgent || '').slice(0, 300) || null,
      turnstile_token: turnstileToken || null
    };
    if (submit) { submit.disabled = true; submit.textContent = 'Отправляю…'; }
    if (statusEl) statusEl.textContent = '';
    try {
      var token = null;
      try {
        var client = db();
        if (client && client.auth && typeof client.auth.getSession === 'function') {
          var s = await client.auth.getSession();
          token = (s && s.data && s.data.session && s.data.session.access_token) || null;
        }
      } catch (e) {}
      var res = await fetch(apiBase() + '/functions/v1/public-intake', {
        method: 'POST',
        headers: {
          apikey: key,
          Authorization: 'Bearer ' + (token || key),
          'Content-Type': 'application/json'
        },
        body: JSON.stringify(row)
      });
      var data = null;
      try { data = await res.json(); } catch (e) {}
      if (!res.ok) throw new Error((data && data.error) ? String(data.error) : 'Ошибка отправки');
      if (window.closeModal) window.closeModal();
      toast('Спасибо! Сообщение отправлено модерации.');
    } catch (e) {
      if (statusEl) statusEl.textContent = 'Не удалось отправить: ' + ((e && e.message) ? String(e.message) : 'ошибка');
      if (submit) { submit.disabled = false; submit.textContent = 'Отправить'; }
      if (turnstileWidget && window.turnstile && typeof window.turnstile.reset === 'function') {
        try { window.turnstile.reset(turnstileWidget); } catch (_) {}
        turnstileToken = '';
      }
    }
  }

  document.addEventListener('click', function (ev) {
    var target = ev.target; if (!target || !target.closest) return;
    var btn = target.closest('[data-feedback-open]'); if (!btn) return;
    ev.preventDefault(); openFeedback(btn.getAttribute('data-feedback-kind') || 'bug');
  });

  window.openFeedback = openFeedback;
})();
