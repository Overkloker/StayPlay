/* StayPlay landing — vanilla JS, no dependencies. */
(() => {
  'use strict';

  const $ = (s, r = document) => r.querySelector(s);
  const $$ = (s, r = document) => Array.from(r.querySelectorAll(s));
  const reduceMotion = window.matchMedia('(prefers-reduced-motion: reduce)');
  const announcer = $('[data-announcer]');
  const announce = (msg) => { if (announcer) { announcer.textContent = ''; requestAnimationFrame(() => { announcer.textContent = msg; }); } };

  /* ---------- Nav: scrolled state + mobile menu ---------- */
  const nav = $('.nav');
  const toggle = $('.nav__toggle');
  let scrolled = false;
  const onScroll = () => {
    const s = window.scrollY > 8;
    if (s !== scrolled) { scrolled = s; nav.classList.toggle('is-scrolled', s); }
  };
  window.addEventListener('scroll', onScroll, { passive: true });
  onScroll();

  const setMenu = (open) => {
    nav.classList.toggle('is-open', open);
    toggle.setAttribute('aria-expanded', String(open));
    toggle.setAttribute('aria-label', open ? 'Close menu' : 'Open menu');
  };
  toggle.addEventListener('click', () => setMenu(toggle.getAttribute('aria-expanded') !== 'true'));
  $$('#nav-menu a').forEach((a) => a.addEventListener('click', () => setMenu(false)));
  document.addEventListener('keydown', (e) => {
    if (e.key === 'Escape' && nav.classList.contains('is-open')) { setMenu(false); toggle.focus(); }
  });
  document.addEventListener('click', (e) => {
    if (nav.classList.contains('is-open') && !nav.contains(e.target)) setMenu(false);
  });

  /* ---------- Scroll reveal ---------- */
  const revealEls = $$('[data-reveal]');
  if ('IntersectionObserver' in window) {
    // Stagger siblings inside the same grid
    revealEls.forEach((el) => {
      const sibs = Array.from(el.parentElement.children).filter((c) => c.hasAttribute('data-reveal'));
      const i = sibs.indexOf(el);
      if (sibs.length > 1 && i > 0) el.style.setProperty('--d', `${Math.min(i, 5) * 70}ms`);
    });
    const io = new IntersectionObserver((entries) => {
      entries.forEach((en) => {
        if (en.isIntersecting) { en.target.classList.add('is-visible'); io.unobserve(en.target); }
      });
    }, { rootMargin: '0px 0px -8% 0px', threshold: 0.08 });
    revealEls.forEach((el) => io.observe(el));
  } else {
    revealEls.forEach((el) => el.classList.add('is-visible'));
  }

  /* ---------- Shared state (menu mock ↔ demo) ---------- */
  const MODES = {
    music: { name: 'Music Only', hint: 'Keys always go to your music app. Browsers are ignored.', sub: 'Music Only → Spotify', rule: 'Music Only' },
    video: { name: 'Video First', hint: 'An actively playing video in an allowed tab wins; otherwise music.', sub: 'No active video → Spotify', rule: 'Video First: no active video' },
    pin: { name: 'Pinned', hint: 'Locked to Spotify. Nothing overrides a pin.', sub: 'Pinned → Spotify', rule: 'Pin: Spotify' },
  };
  const state = { mode: 'music', pin: null };

  /* ---------- Radio groups with roving tabindex ---------- */
  function radioGroup(root, onChange) {
    const items = $$('[role="radio"]', root);
    const select = (btn, focus) => {
      items.forEach((b) => {
        const on = b === btn;
        b.setAttribute('aria-checked', String(on));
        b.tabIndex = on ? 0 : -1;
      });
      if (focus) btn.focus();
      onChange(btn, items.indexOf(btn));
    };
    items.forEach((b) => b.addEventListener('click', () => select(b, false)));
    root.addEventListener('keydown', (e) => {
      const i = items.indexOf(document.activeElement);
      if (i < 0) return;
      let n = -1;
      if (e.key === 'ArrowRight' || e.key === 'ArrowDown') n = (i + 1) % items.length;
      else if (e.key === 'ArrowLeft' || e.key === 'ArrowUp') n = (i - 1 + items.length) % items.length;
      else if (e.key === 'Home') n = 0;
      else if (e.key === 'End') n = items.length - 1;
      if (n >= 0) { e.preventDefault(); select(items[n], true); }
    });
    return { select: (i) => select(items[i], false) };
  }

  /* ---------- Menu bar mock ---------- */
  const menu = $('#sp-menu');
  const statusBtn = $('.mac__status');
  const seg = $('[data-seg]');
  const hint = $('[data-mode-hint]');
  const hubSub = $('[data-hub-sub]');
  const pinBtns = $$('[data-pins] button');

  const modeKeys = Object.keys(MODES);
  const segCtl = radioGroup(seg, (btn, i) => {
    state.mode = btn.dataset.mode;
    seg.style.setProperty('--i', i);
    hint.textContent = MODES[state.mode].hint;
    if (state.mode !== 'pin' && state.pin !== null) {
      state.pin = null;
      pinBtns.forEach((b) => b.setAttribute('aria-pressed', 'false'));
    }
    updateHub();
  });

  pinBtns.forEach((b) => b.addEventListener('click', () => {
    const was = b.getAttribute('aria-pressed') === 'true';
    pinBtns.forEach((x) => x.setAttribute('aria-pressed', 'false'));
    if (was) {
      state.pin = null;
      segCtl.select(0);
    } else {
      b.setAttribute('aria-pressed', 'true');
      state.pin = b.textContent.trim();
      segCtl.select(modeKeys.indexOf('pin'));
      hint.textContent = `Locked to Spotify · ${state.pin === 'Until unpinned' ? 'until you unpin' : state.pin}.`;
    }
  }));

  statusBtn.addEventListener('click', () => {
    const open = statusBtn.getAttribute('aria-expanded') !== 'true';
    statusBtn.setAttribute('aria-expanded', String(open));
    statusBtn.classList.toggle('is-open', open);
    menu.classList.toggle('is-closed', !open);
  });

  // "Blocked" toast cycle — only while the mock is on screen and the tab is visible.
  const toast = $('[data-toast]');
  const blockedCount = $('[data-blocked-count]');
  const mac = $('.mac');
  let macVisible = false;
  let toastTimer = 0;
  const cycleToast = () => {
    if (!macVisible || document.hidden) return;
    toast.classList.add('is-alert');
    blockedCount.textContent = String(Number(blockedCount.textContent) + 1);
    setTimeout(() => toast.classList.remove('is-alert'), 2600);
  };
  const startToast = () => { if (!toastTimer) { toastTimer = setInterval(cycleToast, 6000); setTimeout(cycleToast, 1600); } };
  const stopToast = () => { clearInterval(toastTimer); toastTimer = 0; };
  if ('IntersectionObserver' in window) {
    new IntersectionObserver(([en]) => {
      macVisible = en.isIntersecting;
      if (macVisible) { mac.classList.add('is-visible'); startToast(); } else stopToast();
    }, { threshold: 0.3 }).observe(mac);
  } else { macVisible = true; mac.classList.add('is-visible'); startToast(); }

  /* ---------- Demo ---------- */
  const demo = $('#demo');
  const tracks = ['Midnight City — M83', 'Intro — The xx', 'Teardrop — Massive Attack', 'Nightcall — Kavinsky'];
  const videos = ['Ad · Skip in 5', 'Cat compilation #12', 'Ad · Skip in 3'];
  const d = { on: true, playing: false, track: 0, video: 0 };

  const el = {
    hub: $('[data-hub]'),
    hubName: $('[data-hub-name]'),
    run: $('.wire__run', demo),
    good: $$('.fork__comet--good', demo),
    bad: $$('.fork__comet--bad', demo),
    shield: $('.fork__shield', demo),
    spotify: $('[data-target="spotify"]'),
    youtube: $('[data-target="youtube"]'),
    spState: $('[data-spotify-state]'),
    ytState: $('[data-youtube-state]'),
    ytBadge: $('[data-youtube-badge]'),
    eqSp: $('[data-target="spotify"] .eq'),
    eqMenu: $('.menu__now .eq'),
    nowTrack: $('[data-now-track]'),
    trace: $('[data-trace]'),
  };

  function updateHub() {
    hubSub.textContent = d.on ? MODES[state.mode].sub : 'Off · macOS decides';
  }

  function renderTargets() {
    const t = tracks[d.track];
    el.spState.textContent = `${d.playing ? 'Playing' : 'Paused'} · ${t.split(' — ')[0]}`;
    el.nowTrack.textContent = t;
    el.eqSp.classList.toggle('is-paused', !d.playing);
    el.eqMenu.classList.toggle('is-paused', !d.playing);
    el.spotify.classList.toggle('is-active', d.on);
    el.youtube.classList.toggle('is-active', !d.on);
    el.ytBadge.textContent = d.on ? 'Blocked' : 'Has keys';
    el.ytState.textContent = d.on ? 'Chrome · tries to take keys' : `Chrome · ${videos[d.video]}`;
  }

  const pad = (n, l = 2) => String(n).padStart(l, '0');
  const stamp = () => {
    const t = new Date();
    return `${pad(t.getHours())}:${pad(t.getMinutes())}:${pad(t.getSeconds())}.${pad(t.getMilliseconds(), 3)}`;
  };
  function log(html) {
    const li = document.createElement('li');
    li.innerHTML = `<time>${stamp()}</time> ${html}`;
    el.trace.prepend(li);
    while (el.trace.children.length > 5) el.trace.lastElementChild.remove();
  }

  const anim = (node, frames, opts) => {
    if (reduceMotion.matches || !node || !node.animate) return null;
    return node.animate(frames, { easing: 'cubic-bezier(.4,0,.2,1)', fill: 'none', ...opts });
  };
  const flash = (node, cls, ms) => {
    node.classList.add(cls);
    setTimeout(() => node.classList.remove(cls), ms);
  };

  const KEY_LABEL = { play: '▶︎❚❚ PlayPause', next: '▶︎▶︎ Next', prev: '◀︎◀︎ Previous' };

  function press(kind) {
    const keyBtn = $(`[data-key="${kind}"]`, demo);
    flash(keyBtn, 'is-down', 140);

    const vertical = window.matchMedia('(max-width: 900px)').matches;
    anim(el.run, vertical
      ? [{ transform: 'translateY(-101%)' }, { transform: 'translateY(101%)' }]
      : [{ transform: 'translateX(-101%)' }, { transform: 'translateX(101%)' }], { duration: 420 });

    setTimeout(() => {
      if (d.on) flash(el.hub, 'is-hit', 220);
      const comet = [{ strokeDashoffset: 16, opacity: 1 }, { strokeDashoffset: -100, opacity: 1 }];
      const blocked = [{ strokeDashoffset: 16, opacity: 1 }, { strokeDashoffset: -38, opacity: 1 }, { strokeDashoffset: -46, opacity: 0 }];
      if (d.on) {
        el.good.forEach((p) => anim(p, comet, { duration: 520 }));
        el.bad.forEach((p) => anim(p, blocked, { duration: 420 }));
        setTimeout(() => flash(el.shield, 'is-hit', 260), 300);
      } else {
        el.bad.forEach((p) => anim(p, comet, { duration: 520 }));
      }
    }, reduceMotion.matches ? 0 : 300);

    const deliverAt = reduceMotion.matches ? 0 : 760;
    setTimeout(() => {
      if (d.on) {
        if (kind === 'play') d.playing = !d.playing;
        else { d.track = (d.track + (kind === 'next' ? 1 : tracks.length - 1)) % tracks.length; d.playing = true; }
        flash(el.spotify, 'is-hit', 240);
        const what = kind === 'play' ? (d.playing ? 'play' : 'pause') : kind === 'next' ? 'nextTrack' : 'previousTrack';
        log(`${KEY_LABEL[kind]} <span class="rule">rule: ${MODES[state.mode].rule}</span> → <span class="ok">Spotify.${what}</span> · <span class="bad">Chrome/YouTube ignored</span>`);
        blockedCount.textContent = String(Number(blockedCount.textContent) + 1);
      } else {
        if (kind !== 'play') d.video = (d.video + 1) % videos.length;
        flash(el.youtube, 'is-hit', 240);
        log(`${KEY_LABEL[kind]} → macOS Now Playing = <span class="bad">Chrome (YouTube)</span> · your music stays paused`);
      }
      renderTargets();
    }, deliverAt);
  }

  $$('[data-key]', demo).forEach((b) => b.addEventListener('click', () => press(b.dataset.key)));

  radioGroup($('[data-demo-switch]'), (btn) => {
    d.on = btn.dataset.on === '1';
    demo.classList.toggle('is-off', !d.on);
    el.hubName.textContent = d.on ? 'StayPlay' : 'StayPlay (off)';
    updateHub();
    renderTargets();
    log(d.on
      ? '<span class="ok">Event tap active</span> · keys are routed by your rules'
      : '<span class="bad">Event tap off</span> · macOS sends keys to whoever claimed Now Playing last');
  });

  // Real keyboard: F7/F8/F9 & media keys anywhere; Space only while the demo is in view.
  let demoInView = false;
  if ('IntersectionObserver' in window) {
    new IntersectionObserver(([en]) => { demoInView = en.isIntersecting; }, { threshold: 0.45 }).observe($('.demo__panel'));
  }
  const KEYMAP = { MediaPlayPause: 'play', F8: 'play', MediaTrackNext: 'next', F9: 'next', MediaTrackPrevious: 'prev', F7: 'prev' };
  document.addEventListener('keydown', (e) => {
    if (e.metaKey || e.ctrlKey || e.altKey || e.repeat) return;
    const t = e.target;
    if (t && (t.isContentEditable || /^(INPUT|TEXTAREA|SELECT)$/.test(t.tagName))) return;
    let kind = KEYMAP[e.key];
    if (!kind && e.key === ' ' && demoInView && !(t && t.closest && t.closest('button, a, summary'))) kind = 'play';
    if (!kind) return;
    if (!demoInView && e.key === ' ') return;
    e.preventDefault();
    press(kind);
  });

  updateHub();
  renderTargets();

  /* ---------- Copy buttons ---------- */
  async function copyText(text) {
    try {
      if (navigator.clipboard && window.isSecureContext) { await navigator.clipboard.writeText(text); return true; }
    } catch (_) { /* fall through */ }
    const ta = document.createElement('textarea');
    ta.value = text;
    ta.setAttribute('readonly', '');
    ta.style.cssText = 'position:fixed;top:0;left:0;opacity:0;pointer-events:none';
    document.body.appendChild(ta);
    ta.select();
    let ok = false;
    try { ok = document.execCommand('copy'); } catch (_) { ok = false; }
    ta.remove();
    return ok;
  }
  $$('[data-copy]').forEach((btn) => {
    const label = $('span', btn);
    const use = $('use', btn);
    let t = 0;
    btn.addEventListener('click', async () => {
      const ok = await copyText(btn.dataset.copy);
      clearTimeout(t);
      btn.classList.toggle('is-done', ok);
      label.textContent = ok ? 'Copied' : 'Press ⌘C';
      use.setAttribute('href', ok ? '#i-check' : '#i-copy');
      announce(ok ? 'Copied to clipboard' : 'Copy failed. Select the text and press Command C.');
      if (!ok) {
        const code = btn.parentElement.querySelector('code');
        if (code) { const r = document.createRange(); r.selectNodeContents(code); const s = getSelection(); s.removeAllRanges(); s.addRange(r); }
      }
      t = setTimeout(() => {
        btn.classList.remove('is-done');
        label.textContent = 'Copy';
        use.setAttribute('href', '#i-copy');
      }, 1800);
    });
  });
})();
