/* Mercurius AI: the homepage's scroll film (index.html; docs/marketing-home-v2.md)
   on self-hosted GSAP 3 + ScrollTrigger, with Lenis smoothing the wheel on
   desktop (STORY sizes, fine pointer). No network requests; no word changed.
   Without JS or GSAP, under reduced motion or with Data Saver on, the page
   stays static. Every timeline is gated by gsap.matchMedia() and undone by its
   cleanup; html.motion (600px up) turns on home.css's sticky tracks. Never
   transform the "bank" card or its ancestors: its map draws at the width it
   measures. */
(() => {
  'use strict';
  const { gsap, ScrollTrigger } = window;
  const main = document.querySelector('main.home');
  if (!gsap || !ScrollTrigger || !main || !window.matchMedia) return;
  gsap.registerPlugin(ScrollTrigger);
  gsap.defaults({ ease: 'power2.out' });
  ScrollTrigger.config({ ignoreMobileResize: true });

  const root = document.documentElement;
  const header = document.querySelector('.site-header');
  const $ = (sel, scope = main) => scope.querySelector(sel);
  const $$ = (sel, scope = main) => [...scope.querySelectorAll(sel)];
  const CALM = '(prefers-reduced-motion: no-preference)';
  const MOTION = `(min-width: 600px) and ${CALM}`;
  const HERO_FILM = `(min-width: 1024px) and (min-height: 640px) and ${CALM}`;
  const FILM = `(min-width: 900px) and (min-height: 740px) and ${CALM}`;
  const RAIL = `(min-width: 1024px) and ${CALM}`;
  // v3 (docs/marketing-home-v2.md, "v3 motion: one continuous shot"): the
  // one-shot story runs here; below it, the v2 film or the static flow.
  const STORY = `(min-width: 1024px) and (min-height: 740px) and ${CALM}`;
  // Lenis smooths the wheel only on a fine pointer; touch stays native.
  const SMOOTH = window.Lenis ? `${STORY} and (pointer: fine)` : 'not all';
  // Data Saver: the static page, like reduced motion.
  const QUIET = Boolean(navigator.connection && navigator.connection.saveData);
  // Merc's opening shot (intro.js, docs/merc-intro.md §5.5), when it's on the
  // page: the lesson holds under it, and the hero's foot fades in through its
  // veil. Without it, everything here behaves as before.
  const intro = window.mercIntro || null;

  // Wraps each word of els (not in .sr-only) in span.cls: [words, undo].
  const split = (els, cls) => {
    const saved = els.map((el) => el.innerHTML);
    const words = [];
    const walk = (node) => [...node.childNodes].forEach((n) => {
      if (n.nodeType === 1) return n.classList.contains('sr-only') || walk(n);
      if (n.nodeType !== 3) return;
      const frag = document.createDocumentFragment();
      n.nodeValue.split(/(\s+)/).forEach((w) => {
        if (!w.trim()) return w && frag.append(w);
        const s = frag.appendChild(document.createElement('span'));
        s.className = cls;
        words.push(Object.assign(s, { textContent: w }));
      });
      node.replaceChild(frag, n);
    });
    els.forEach(walk);
    return [words, () => els.forEach((el, i) => { el.innerHTML = saved[i]; })];
  };
  const run = (fns) => () => fns.forEach((fn) => fn());
  const mm = gsap.matchMedia();
  // Every motion context goes through add(); with Data Saver on, none run.
  const add = (q, fn) => QUIET || mm.add(q, fn);

  // ---- The scene kit (v3) ----
  // A scene is one ScrollTrigger whose render(p) is a pure function of its
  // progress, called on every update and every refresh: reversible and
  // refresh-safe, no from-states to keep. No scrub: Lenis does the smoothing.
  // Beats are smoothstep windows: beat(p, a, w) runs 0 → 1 over [a, a + w].
  const clamp01 = (v) => (v < 0 ? 0 : v > 1 ? 1 : v);
  const smooth = (t) => t * t * (3 - 2 * t);
  const beat = (p, a, w) => smooth(clamp01((p - a) / w));
  // measure(st), if given, re-reads the scene's geometry before each refresh's render.
  const scene = ({ trigger, endTrigger, start = 'top top', end = 'bottom bottom', measure, render }) => ScrollTrigger.create({
    trigger, start, end, ...(endTrigger ? { endTrigger } : {}),
    onUpdate: (st) => render(st.progress, st),
    onRefresh: (st) => { if (measure) measure(st); render(st.progress, st); },
  });
  // Style writes, rounded, and skipped when the value hasn't changed.
  const written = new WeakMap();
  const put = (el, prop, value) => {
    let last = written.get(el);
    if (!last) written.set(el, (last = {}));
    if (last[prop] === value) return;
    last[prop] = value;
    if (prop.startsWith('--')) el.style.setProperty(prop, value); else el.style[prop] = value;
  };
  const r = (v, k = 100) => Math.round(v * k) / k;
  // pose(el, { x, y, s, o }): a translate/scale transform, and opacity if given.
  const pose = (el, { x = 0, y = 0, s = 1, o }) => {
    put(el, 'transform', `translate3d(${r(x)}px, ${r(y)}px, 0) scale(${r(s, 1000)})`);
    if (o !== undefined) put(el, 'opacity', String(r(o, 1000)));
  };
  // Whether the hero phone shows the lesson (the story dips it out of frame);
  // the lesson's replay plays only while it does.
  let lessonShown = true;
  const lessonWatch = new Set();
  const showLesson = (v) => {
    if (v === lessonShown) return;
    lessonShown = v;
    lessonWatch.forEach((fn) => fn());
  };
  // The story's stage phone (v3): one phone with three screens (the
  // lesson, the chat, the screenshots) on a fixed stage behind the
  // sections. Each scene that moves it writes its part here and calls
  // dock.render(), which composes them (their scroll ranges never overlap):
  // hero ({ x, y, s, o } in the stage), surface and exit (progress 0–1).
  const dock = { el: null, hero: null, surface: 0, exit: 0, render() {} };
  // Seeks the hero's lesson to its last frame (set by its replay).
  let lessonEnd = null;
  // The chapter indicator, while the story runs (its heads report to it).
  let chapters = null;
  const reach = (i, v) => { if (chapters) chapters.reach(i, v); };
  // Called with the phone's EXIT progress (the film's last caption and
  // #inside's head key their beats to the dip).
  const exitWatch = new Set();
  // The film's title cards (#modes, #app): a viewport-tall box whose head
  // sticks at header + 26vh. The head's window (HEAD) runs from the card's
  // top entering (100%) to its bottom at 30%, 170vh; headP(f) is the
  // progress at which the card's top is at f of the viewport. The head
  // comes up in flow right behind whatever leaves before it (its own
  // threshold) and leaves (HEAD_OUT) as the card's bottom reaches 75%,
  // where the first block's copy comes in. #modes's lesson → chat handover
  // keeps the card's middle window (TITLE: top 55% → bottom 30%).
  const TITLE = { start: 'top 55%', end: 'bottom 30%' };
  const HEAD = { start: 'top bottom', end: 'bottom 30%' };
  const headP = (f) => (1 - f) / 1.7;
  const HEAD_OUT = headP(-0.25);
  // Mode copy and captions: in as their block's window opens, out at 98.5%,
  // as the next block's opens (spatially apart: one stuck high, the next
  // coming up from below), so no frame is without words.
  const COPY_IN = 0.005;
  const COPY_OUT = 0.985;
  // The text grammar (home.css .tg): the class at progress p for a beat
  // that enters at a and leaves at b; CSS plays the move.
  const text = (el, p, a, b) => {
    el.classList.toggle('is-in', p >= a && p < b);
    el.classList.toggle('is-out', p >= b);
  };
  const unpose = (els) => els.forEach((el) => {
    written.delete(el);
    el.style.removeProperty('transform');
    el.style.removeProperty('opacity');
  });

  // Lenis (STORY, fine pointer): the wheel glides (lerp 0.09) and drives
  // ScrollTrigger from GSAP's ticker. Keyboard, touch, find-in-page and
  // scrollIntoView stay native; Lenis follows them (and drops any glide
  // still running when one of them moves the page).
  let lenis = null;
  add(SMOOTH, () => {
    lenis = new window.Lenis({ lerp: 0.09, smoothWheel: true, syncTouch: false, autoRaf: false });
    lenis.on('scroll', ScrollTrigger.update);
    // Lenis keeps its own clock (performance.now), so GSAP keeps its lag
    // smoothing: after a hidden tab or a long stall, time-based tweens (the
    // hero's lesson) resume where they were instead of jumping to the end.
    const tick = () => lenis.raf(performance.now());
    gsap.ticker.add(tick);
    // In-page links glide too (#demo, the skip link). Lenis lands them where
    // the browser would (it reads html's scroll-padding-top: the header and a
    // gap); then a real fragment navigation runs, so focus, history and a
    // second use of the same link work as they always have. From the
    // keyboard (Enter: a click with no detail) the browser jumps natively,
    // so focus moves at once. "Try it" scrolls itself (tokenizer.js) and is
    // left alone.
    let going = null;   // the glide to an anchor under way: { el, href }
    const arrive = () => {
      if (!going) return;
      const { href } = going;
      going = null;
      location.href = href;   // navigates even when the hash is unchanged
    };
    const onClick = (e) => {
      if (e.button !== 0 || e.metaKey || e.ctrlKey || e.shiftKey || e.altKey) return;
      const a = e.target.closest && e.target.closest('a[href^="#"]');
      if (!a) return;
      // A link that scrolls itself: drop any glide still running, so Lenis
      // follows that scroll instead of pulling against it.
      if (e.defaultPrevented) { going = null; lenis.reset(); return; }
      let el = null;
      try { el = a.hash.length > 1 && document.getElementById(decodeURIComponent(a.hash.slice(1))); } catch (err) { el = null; }
      if (!el) return;
      going = null;
      lenis.reset();
      if (e.detail === 0) return;   // the keyboard: the browser's own jump
      e.preventDefault();
      lenis.resize();   // its page height can lag a refresh by a moment
      going = { el, href: a.href };
      lenis.scrollTo(el, { duration: 1.2, onComplete: arrive });
    };
    document.addEventListener('click', onClick);
    // While a glide runs, Lenis ignores native scrolls. A key (Space, the
    // arrows, Tab moving focus) ends the glide where it is, so the
    // browser's own scroll goes through and Lenis follows it; a glide to an
    // anchor lands at once instead, so Tab starts from the target. Modifier
    // keys alone (screen-reader commands) leave it be.
    const MODS = ['Shift', 'Control', 'Alt', 'Meta', 'CapsLock'];
    const onKey = (e) => {
      if (MODS.includes(e.key)) return;
      if (going) {
        const { el } = going;
        lenis.scrollTo(el, { immediate: true, force: true });
        arrive();
      }
      if (lenis.isScrolling === 'smooth') lenis.reset();
    };
    window.addEventListener('keydown', onKey, true);
    // A grab of the scrollbar, or anything else that moves the page during a
    // glide's tail (find-in-page, autoscroll): the page goes where it was
    // sent and Lenis follows, instead of pulling it back.
    const onGrab = (e) => { if (e.target === root && lenis.isScrolling === 'smooth') { going = null; lenis.reset(); } };
    const onScroll = () => {
      if (lenis.isScrolling === 'smooth' && Math.abs(window.scrollY - lenis.animatedScroll) > 150) { going = null; lenis.reset(); }
    };
    window.addEventListener('pointerdown', onGrab, true);
    window.addEventListener('scroll', onScroll, { passive: true });
    // Its page height follows the tracks: re-measure whenever ScrollTrigger
    // does (load, fonts, resize), not just when its own observer fires.
    const measure = () => lenis.resize();
    ScrollTrigger.addEventListener('refresh', measure);
    // The reel strip scrolls sideways: a sideways swipe over it stays native.
    const rows = $$('.reel-row');
    rows.forEach((row) => row.setAttribute('data-lenis-prevent-horizontal', ''));
    return () => {
      rows.forEach((row) => row.removeAttribute('data-lenis-prevent-horizontal'));
      document.removeEventListener('click', onClick);
      window.removeEventListener('keydown', onKey, true);
      window.removeEventListener('pointerdown', onGrab, true);
      window.removeEventListener('scroll', onScroll);
      ScrollTrigger.removeEventListener('refresh', measure);
      gsap.ticker.remove(tick);
      going = null;
      lenis.destroy();
      lenis = null;
    };
  });
  // A jump that Lenis won't undo on its next frame (nor clamp to a stale
  // page height).
  const jumpTo = (y) => {
    if (lenis) { lenis.resize(); lenis.scrollTo(y, { immediate: true, force: true }); }
    else window.scrollTo({ top: y, behavior: 'instant' });
  };

  // html.motion: the sticky tracks.
  add(MOTION, () => {
    root.classList.add('motion');
    return () => root.classList.remove('motion');
  });

  // The chapter indicator (v3; motion-diag-0 §E): fixed in the left gutter
  // on the story stage (aria-hidden; home.css shows it from 1280px), the
  // chapters' own numerals on a 1px line whose fill follows each chapter's
  // progress, and from 1440px the active chapter's own eyebrow beside it.
  // No new words: both are read from the chapters. It shows from #demo's
  // entrance and leaves as #debate, the section after the last chapter,
  // comes up. The active chapter changes on the story's clock: when that chapter's head comes in (reach(i, true)
  // from the head's own text beat), so numeral and title change together.
  const indicator = () => {
    const secs = ['#demo', '#modes', '#app', '#inside', '#cast', '.proof-band'].map((q) => $(q));
    const after = $('#debate');
    if (!after || !secs.every((sec) => sec && $('.ch-num', sec) && $('.eyebrow', sec))) return null;
    const words = (q) => secs.map((sec) => $(q, sec).textContent.trim());
    const el = document.createElement('div');
    el.className = 'story-chapters';
    el.innerHTML = '<i class="sc-line"><i class="sc-fill"></i></i><ol class="sc-nums"></ol><div class="sc-eyebrows"></div>';
    const fill = $('.sc-fill', el);
    const nums = words('.ch-num').map((t) => Object.assign($('.sc-nums', el).appendChild(document.createElement('li')), { textContent: t }));
    const brows = words('.eyebrow').map((t) => Object.assign($('.sc-eyebrows', el).appendChild(document.createElement('span')), { textContent: t }));
    const cp = secs.map(() => 0);
    const reached = secs.map(() => false);
    const vis = { in: 0, out: 0 };
    let on = -1;
    const render = () => {
      put(el, 'opacity', String(r(vis.in * (1 - vis.out), 1000)));
      let at = 0;
      reached.forEach((v, i) => { if (v) at = i; });
      put(fill, 'transform', `scaleY(${r((at + cp[at]) / cp.length, 1000)})`);
      if (at === on) return;
      on = at;
      nums.forEach((n, i) => n.classList.toggle('is-on', i === at));
      brows.forEach((b, i) => { b.classList.toggle('is-in', i === at); b.classList.toggle('is-out', i < at); });
    };
    return {
      el,
      bloom: (v) => el.classList.toggle('is-bloom', v),
      reach: (i, v) => {
        if (reached[i] === v) return;
        reached[i] = v;
        render();
      },
      scenes: () => {
        scene({ trigger: secs[0], start: 'top 88%', end: 'top 58%', render: (p) => { vis.in = p; render(); } });
        scene({ trigger: after, start: 'top 80%', end: 'top 50%', render: (p) => { vis.out = p; render(); } });
        secs.forEach((sec, i) => scene({ trigger: sec, start: 'top 50%', end: 'bottom 50%', render: (p) => { cp[i] = p; render(); } }));
      },
    };
  };

  // html.story: the v3 story's layout (home.css), at STORY sizes only, and
  // its stage: div.story-stage, main's last child (so section.hero is still
  // followed by #demo), fixed under the header and behind every section.
  // The hero's phone moves into it, and the film phone's chat and
  // screenshot screens become two more screens of that phone, under the
  // lesson. This runs before the lesson's replay measures the phone, and
  // its cleanup puts every piece back where it was.
  //   hero      DOCK → PEEK → DIPPED (the hero scene's part)
  //   #demo     DIPPED; it SURFACES as Merc's question (.tok-next) leaves,
  //             carried up 1:1, 64px under it, showing the lesson's last
  //             frame, until it docks in the film's column
  //   #modes    the lesson fades to the chat mid title card
  //   the film  DOCK; the film's scenes play its screens
  //   #inside   DIPPED as the film's track ends
  // The stage also holds the page's one sky (the deep night, the proof's
  // bloom, the end card's glow, the hero's stars drifting up) and the
  // chapter indicator.
  add(STORY, () => {
    root.classList.add('story');
    const phone = $('[data-hero-phone]');
    const lesson = phone && $('[data-ph-lesson]', phone);
    const chat = $('[data-ph-chat]');
    const shots = $('[data-ph-shots]');
    const shell = chat && chat.parentNode;   // the film's phone: its column stays, hidden
    const tokNext = $('#demo .tok-next');
    const film = $('[data-film]');
    const card = $('#modes .ch-title');
    if (![lesson, chat, shots, shell, tokNext, film, card].every(Boolean)) return () => root.classList.remove('story');
    const stage = document.createElement('div');
    stage.className = 'story-stage';
    stage.setAttribute('aria-hidden', 'true');
    stage.innerHTML = '<div class="story-sky"><div class="sky-deep"></div><div class="sky-bloom"></div><div class="sky-glow"></div></div><div class="story-dock"></div>';
    const sky = $('.story-sky', stage);
    const deep = $('.sky-deep', stage);
    const bloom = $('.sky-bloom', stage);
    const glow = $('.sky-glow', stage);
    const el = $('.story-dock', stage);
    // The hero's stars become the whole page's (over the deep night and the
    // proof's blue, under the phone).
    const stars = $('[data-hero-stage] .stars');
    const homes = [phone, chat, shots, stars].filter(Boolean).map((n) => [n, n.parentNode, n.nextSibling]);
    main.append(stage);
    if (stars) sky.insertBefore(stars, glow);
    el.append(phone);
    phone.insertBefore(chat, lesson);
    phone.insertBefore(shots, lesson);
    chapters = indicator();
    if (chapters) stage.append(chapters.el);

    // The film's dock, in the stage: the hidden film phone's place in its
    // sticky column (centred in the stage's height). Measured before every
    // refresh works out where the triggers start.
    const g = { fx: 0, fy: 0, h: 0, top: 0 };
    const measure = () => {
      g.h = stage.clientHeight;
      g.top = stage.getBoundingClientRect().top;
      g.fx = shell.getBoundingClientRect().left;
      g.fy = (g.h - el.offsetHeight) / 2;
    };
    measure();
    ScrollTrigger.addEventListener('refreshInit', measure);
    const lerp = (a, b, k) => a + (b - a) * k;
    dock.el = el;
    dock.render = () => {
      let x = g.fx;
      let y = g.fy;
      let s = 1;
      let o = 1;
      if (dock.exit > 0) y = lerp(g.fy, g.h * 1.1, smooth(dock.exit));
      else if (dock.surface > 0) y = lerp(g.h + 64, g.fy, dock.surface);
      else if (dock.hero) ({ x, y, s, o } = dock.hero);
      else y = g.h * 1.1;
      pose(el, { x, y, s, o });
    };
    // Where the phone has finished coming up: Merc's question 64px above
    // the dock's top (in the viewport).
    const docked = () => `bottom ${Math.round(stage.getBoundingClientRect().top + g.fy - 64)}px`;
    // SURFACE: linear, so the phone rides up with the page.
    scene({
      trigger: tokNext,
      start: 'bottom bottom',
      end: docked,
      render: (p) => {
        dock.surface = p;
        if (p > 0 && lessonEnd) lessonEnd();
        dock.render();
      },
    });
    // The lesson hands over to the chat in the middle of #modes's title card
    // (the phone has docked by then), in two beats back to back so two
    // screens' words never show at once and the blank screen never holds:
    // the lesson's content goes (its status bar stays, the same on both
    // screens), then the emptied screen fades off the chat,
    // which waits on the question with the Socratic pill on.
    const leaving = [...lesson.children].filter((n) => !n.classList.contains('ph-status'));
    scene({
      trigger: card,
      ...TITLE,
      render: (p) => {
        const out = String(r(1 - beat(p, 0.24, 0.1), 1000));
        leaving.forEach((n) => put(n, 'opacity', out));
        put(lesson, 'opacity', String(r(1 - beat(p, 0.34, 0.1), 1000)));
      },
    });
    // EXIT: the phone dips over the last 30vh, as the film's track ends and
    // #inside's title comes up; the last caption leaves halfway through.
    scene({
      trigger: film,
      start: 'bottom bottom',
      end: 'bottom 70%',
      render: (p) => { dock.exit = p; dock.render(); exitWatch.forEach((fn) => fn(p)); },
    });
    // The sky (motion-diag-0 §D), one for the whole page, opacity and
    // transform only. #demo and #inside fade to the deeper night over 40vh
    // as they come in, and back as they leave.
    const depth = new Map();
    [$('#demo'), $('#inside')].filter(Boolean).forEach((sec) => scene({
      trigger: sec,
      start: 'top bottom',
      end: 'bottom top',
      render: (p, st) => {
        const vh = window.innerHeight;
        const y = st.start + p * (st.end - st.start);
        depth.set(sec, beat(y, st.start, vh * 0.4) * (1 - beat(y, st.end - vh, vh * 0.4)));
        put(deep, 'opacity', String(r(Math.max(...depth.values()), 1000)));
      },
    }));
    // Layers that ride with a section (the stage is fixed, so they're moved
    // to where it is): its top in the stage, from the scene's progress, with
    // no layout read per frame. render(top, y, st, vh) poses the layer.
    const ride = (sec, render, measure) => sec && scene({
      trigger: sec,
      start: 'top bottom',
      end: 'bottom top',
      measure,
      render: (p, st) => {
        const vh = window.innerHeight;
        const y = st.start + p * (st.end - st.start);
        render(st.start + vh - y - g.top, y, st, vh);
      },
    });
    // The proof's blue is a bloom in the sky, not a band: soft-edged, riding
    // with its section, in as the section comes up (top 100% → 55%) and out
    // as it goes (bottom 60% → 15%). White text reads on both grounds.
    const proof = $('.proof-band');
    const fringe = () => Math.round(window.innerHeight * 0.08);
    ride(proof, (top, y, st, vh) => {
      const k = beat(y, st.start, vh * 0.45) * (1 - beat(y, st.end - vh * 0.6, vh * 0.45));
      // Out of sight, it isn't moved (no writes while it's at 0).
      if (k > 0) pose(bloom, { y: top - fringe(), o: k }); else put(bloom, 'opacity', '0');
      if (chapters) chapters.bloom(k > 0.5);
    }, () => put(bloom, 'height', `${proof.offsetHeight + 2 * fringe()}px`));
    // The glow comes back behind the end card's logo as the card comes up:
    // where, and as strong as, the card's own glow without the story (0.22,
    // so the tagline keeps its contrast).
    const end = $('#cta');
    let endH = 0;
    ride(end, (top, y, st, vh) => {
      pose(glow, { y: top + endH * 0.34, o: 0.22 * beat(y, st.start, vh * 0.5) });
    }, () => { endH = end.offsetHeight; });
    // The stars drift up 40vh over the whole page, slower than anything else.
    if (stars) {
      scene({
        trigger: root,
        start: 'top top',
        end: 'bottom bottom',
        // Whole device pixels: frames where it hasn't moved a pixel write
        // nothing (home.css gives it its own layer, so it isn't redrawn).
        render: (p) => {
          const dpr = window.devicePixelRatio || 1;
          put(stars, 'transform', `translate3d(-50%, ${Math.round(-0.4 * window.innerHeight * p * dpr) / dpr}px, 0)`);
        },
      });
    }
    if (chapters) chapters.scenes();
    dock.render();
    return () => {
      chapters = null;
      ScrollTrigger.removeEventListener('refreshInit', measure);
      Object.assign(dock, { el: null, hero: null, surface: 0, exit: 0, render() {} });
      homes.reverse().forEach(([n, parent, next]) => parent.insertBefore(n, next && next.parentNode === parent ? next : null));
      unpose([lesson, ...leaving].concat(stars ? [stars] : []));
      stage.remove();
      root.classList.remove('story');
    };
  });

  // Hero: the phone plays the recorded lesson (about 11s), with a
  // pause/replay button, paused while off screen or dipped out of frame.
  add(CALM, () => {
    const phone = $('[data-hero-phone]');
    const screen = phone && $('[data-ph-lesson]', phone);
    const button = $('[data-phone-control]');
    if (!screen || !button) return;
    const q = (name) => $$(`[data-ph="${name}"]`, screen);
    const thread = $('[data-ph-thread]', screen);
    const scroller = $('[data-ph-scroll]', screen);
    const streams = $$('[data-ph-stream]', screen);
    const parts = streams.map((p) => split([p], 'ph-w'));
    // The thread is bottom-aligned (the last frame); earlier turns push it
    // down. yPercent of its own height holds at any size (the phone scales).
    const tr = thread.getBoundingClientRect();
    const sr = scroller.getBoundingClientRect();
    const top = Math.max(0, sr.height - tr.height);
    const show = (el) => Math.max(0, Math.min(top, sr.height - (el.getBoundingClientRect().bottom - sr.top) - tr.height * 0.04)) / sr.height * 100;
    // Each bubble's ground grows to the end of what has streamed in.
    const bgs = q('bg');
    const grow = bgs.map((bg) => {
      const box = bg.parentNode;
      const pad = parseFloat(getComputedStyle(box).paddingBottom) || 0;
      return (el) => { const b = box.getBoundingClientRect(); return Math.min(0, (el.getBoundingClientRect().bottom + pad - b.bottom) / b.height * 100); };
    });
    const last = streams.length - 1;
    const at = { key: show(q('key')[0]), quiz: show(q('quiz')[0]), student: show(q('student')[0]), streams: streams.map(show) };

    const tl = gsap.timeline({ paused: true });
    const scrollTo = (y, t) => tl.to(scroller, { yPercent: y, duration: 0.55, ease: 'power2.inOut' }, t);
    const rise = (el, t, d = 0.4) => tl.from(el, { opacity: 0, y: 10, duration: d }, t);
    const fit = (k, el, t) => tl.to(bgs[k], { yPercent: grow[k](el), duration: 0.35 }, t);
    const stream = (i, t) => {
      scrollTo(at.streams[i], t);
      fit(i < last ? 0 : 1, streams[i], t);
      tl.from(parts[i][0], { opacity: 0, duration: 0.12, stagger: 0.045, ease: 'none' }, t);
      return t + parts[i][0].length * 0.045 + 0.15;
    };
    gsap.set(scroller, { yPercent: top / sr.height * 100 });
    gsap.set(bgs[0], { yPercent: grow[0](streams[0]) });
    gsap.set(bgs[1], { yPercent: grow[1](streams[last]) });
    const who = q('who');
    const bubble = q('bubble');
    rise(who[0], 0.3, 0.3);
    rise(bubble[0], 0.5, 0.35);
    let t = 0.7;
    for (let i = 0; i < last; i++) t = stream(i, t);
    fit(0, q('cut1')[0], t + 0.05); rise(q('cut1'), t + 0.1, 0.3);
    scrollTo(at.key, t + 0.3); fit(0, q('key')[0], t + 0.3); rise(q('key'), t + 0.35, 0.5);
    fit(0, q('cut2')[0], t + 0.95); rise(q('cut2'), t + 1, 0.3);
    scrollTo(at.quiz, t + 1.2); fit(0, q('quiz')[0], t + 1.2); rise(q('quiz'), t + 1.25, 0.5);
    tl.from(q('opt'), { opacity: 0, x: -8, duration: 0.35, stagger: 0.12 }, t + 1.5);
    t += 2.9;   // the tap on B: a ripple, then the row grades green
    tl.fromTo(q('tap'), { opacity: 0.55, scale: 0.2 }, { opacity: 0, scale: 2.6, duration: 0.6, ease: 'power1.out' }, t)
      .from(q('graded'), { opacity: 0, duration: 0.3 }, t + 0.12)
      .fromTo($('.ph-opt--right .ph-letter > span', screen), { opacity: 1 }, { opacity: 0, duration: 0.3 }, t + 0.12)
      .from(q('ok'), { opacity: 0, duration: 0.3 }, t + 0.12)
      .from(q('mark'), { opacity: 0, scale: 0.4, duration: 0.35, ease: 'back.out(2)' }, t + 0.15);
    scrollTo(at.student, t + 0.7); rise(q('student'), t + 0.75, 0.45);
    rise(who[1], t + 1.45, 0.3); rise(bubble[1], t + 1.6, 0.35);
    t = stream(last, t + 1.8);
    fit(1, q('cut3')[0], t + 0.05); rise(q('cut3'), t + 0.1, 0.3); scrollTo(0, t + 0.1);

    let onScreen = false;
    let held = false;   // paused by the visitor
    const verb = { playing: 'Pause', paused: 'Play', ended: 'Replay' };
    const render = (state) => { button.dataset.state = state; button.setAttribute('aria-label', `${verb[state]} the lesson on the phone`); };
    const sync = () => {
      if (tl.progress() === 1) return render('ended');
      if (onScreen && lessonShown && !held && !(intro && intro.holdsLesson())) tl.play(); else tl.pause();
      return render(held ? 'paused' : 'playing');
    };
    tl.eventCallback('onComplete', () => render('ended'));
    const onClick = () => {
      if (tl.progress() === 1) { held = false; tl.restart(); if (!onScreen || !lessonShown) tl.pause(); render('playing'); return; }
      held = !held;
      sync();
    };
    button.addEventListener('click', onClick);
    button.hidden = false;
    // On screen: from the phone's slot entering to the hero's bottom leaving
    // (on desktop the phone rides the sticky stage to the end of the track;
    // at STORY sizes it lives on the fixed story stage, so its own box says
    // nothing about the screen, and the slot it left in the hero is used).
    const seen = ScrollTrigger.create({ trigger: $('[data-hero-move]') || phone, start: 'top bottom', endTrigger: $('[data-hero]') || phone, end: 'bottom top', onToggle: (self) => { onScreen = self.isActive; sync(); } });
    onScreen = seen.isActive;
    lessonWatch.add(sync);
    if (intro) intro.onEnd(sync);
    sync();
    // The story brings the phone back after #demo on the lesson's last frame.
    lessonEnd = () => {
      if (tl.progress() === 1) return;
      held = false;
      tl.progress(1);
      sync();
    };
    return () => {
      lessonEnd = null;
      lessonWatch.delete(sync);
      button.removeEventListener('click', onClick);
      button.hidden = true;
      delete button.dataset.state;
      button.setAttribute('aria-label', 'Pause the lesson on the phone');
      parts.forEach((p) => p[1]());
    };
  });

  // Hero + statement. At STORY sizes, one scene over a 320vh track (220vh of
  // scroll while the stage sticks), every value a function of p
  // (docs/marketing-home-v2.md, v3; motion-diag-0 §C·0):
  //   0–14   HOLD: the lesson plays, the copy drifts up 12px (the story
  //          stage drifts the stars)
  //   14–28  copy, Merc, pause control and caption exit (rise and fade); the
  //          lesson holds still once its control has gone
  //   18–40  phone DOCK → PEEK: to the centre, its top just under the coda,
  //          scale 0.92, opacity 0.6 (its glow dims with it)
  //   34–50  line 1, word by word; 46–62 line 2; HOLD
  //   72–82  the coda; HOLD
  //   92–100 statement, coda and the ring arcs exit; phone PEEK → DIPPED
  //          (below the frame) while the stage lets go and #demo comes up
  // The copy is gone before the first word arrives: never text over text.
  // Below STORY (1024px up, 640–739px tall) the v2 timeline runs instead.
  // Scrubbed exits reverse on the way back up (docs/marketing-design.md 10.1).
  add({ film: HERO_FILM, story: STORY, smooth: SMOOTH }, ({ conditions: c }) => {
    if (!c.film) return undefined;
    root.classList.add('motion');
    const hero = $('[data-hero]');
    const stage = $('[data-hero-stage]');
    const statement = $('[data-hero-statement]');
    if (!hero || !stage || !statement) return;
    const copy = $('[data-hero-copy]');
    const device = $('[data-hero-device]');
    const move = $('[data-hero-move]');
    const merc = $('[data-hero-merc]', move);
    const foot = $$('.phone-control, .hero-device-cap', device);
    const scrim = $('[data-hs-scrim]', statement);
    const parts = $$('[data-hs-words]', statement).map((l) => split([l], 'hs-w'));
    const coda = $('[data-hs-coda]', statement);
    const undo = [() => parts.forEach((p) => p[1]())];
    // Where an element sits in the stage, by layout (transforms ignored).
    const inStage = (el) => {
      let x = 0;
      let y = 0;
      for (let n = el; n && n !== stage; n = n.offsetParent) { x += n.offsetLeft; y += n.offsetTop; }
      return { x, y, w: el.offsetWidth, h: el.offsetHeight };
    };
    const centre = () => { const b = inStage(move); return stage.offsetWidth / 2 - (b.x + b.w / 2); };
    // Keyboard: focus coming back to the faded copy, or to the phone's
    // pause control, brings beat 1 back.
    let start = () => 0;
    const onFocus = (e) => {
      if ((copy.contains(e.target) || device.contains(e.target)) && window.pageYOffset > start() + 4) jumpTo(start());
    };
    hero.addEventListener('focusin', onFocus);
    undo.push(() => hero.removeEventListener('focusin', onFocus));

    if (c.story) {
      // (The stars are the story stage's now; it drifts them.)
      const low = $('.stars .s-low');
      // The ring arcs stay in the hero's stage: they leave with the
      // statement, so the sky doesn't change when the stage lets go.
      const rings = $('.rings', stage);
      const words = [parts[0][0], parts[1][0]];
      // Geometry, measured at every refresh: the centring shift, and the
      // PEEK and DIPPED offsets (the phone scales from its top centre).
      const g = { x: 0, y: 0, cx: 0, peek: 0, dip: 0 };
      const measure = () => {
        const b = inStage(move);
        // The slot's exact place (offsets round to whole pixels at each step).
        const sr = stage.getBoundingClientRect();
        const wr = move.getBoundingClientRect();
        g.x = wr.left - sr.left;
        g.y = wr.top - sr.top;
        const s = inStage(statement);
        const codaBottom = s.y + coda.offsetTop + coda.offsetHeight;
        const h = stage.clientHeight;
        g.cx = centre();
        g.peek = Math.max(h * 0.72, codaBottom + 32) - b.y;
        g.dip = h * 1.1 - b.y;
      };
      // Words rise 36px into place, staggered across the window [a, a + w].
      const enter = (list, p, a, w) => list.forEach((el, i) => {
        const k = beat(p, a + (list.length > 1 ? (w * 0.45 * i) / (list.length - 1) : 0), w * 0.55);
        pose(el, { y: 36 * (1 - k), o: k });
      });
      const render = (p) => {
        const out = beat(p, 0.14, 0.14);       // copy and its company leave
        const peek = beat(p, 0.18, 0.22);      // DOCK → PEEK
        const dip = beat(p, 0.92, 0.08);       // PEEK → DIPPED, statement out
        pose(copy, { y: -12 * beat(p, 0, 0.14) - 32 * out, o: 1 - out });
        const veil = intro ? intro.veil : 1;
        foot.forEach((el) => pose(el, { y: -32 * out, o: (1 - out) * veil }));

        const phone = {
          x: g.cx * peek,
          y: g.peek * peek + (g.dip - g.peek) * dip,
          s: 1 - 0.08 * peek,
          o: 1 - 0.4 * peek,
        };
        // The phone is on the story stage (its slot here keeps its place):
        // the same pose, moved into the stage.
        if (dock.el) {
          dock.hero = { ...phone, x: g.x + phone.x, y: g.y + phone.y };
          dock.render();
        } else pose(move, phone);
        // Merc stays at the phone's corner as he goes (he was in its slot).
        if (merc) {
          pose(merc, dock.el ? { x: phone.x, y: phone.y + 16 * out, o: 1 - out } : { y: 16 * out, o: 1 - out });
          // Faded out, Merc (a replay button) is neither clickable nor a Tab stop.
          put(merc, 'visibility', out >= 1 ? 'hidden' : '');
        }
        if (rings) put(rings, 'opacity', String(r(1 - dip, 1000)));
        // On the story stage the stars stay for the whole page; the two
        // that sat low in the hero's middle leave with its copy.
        if (low) put(low, 'opacity', String(r(1 - out, 1000)));
        enter(words[0], p, 0.34, 0.16);
        enter(words[1], p, 0.46, 0.16);
        const ck = beat(p, 0.72, 0.1);
        pose(coda, { y: 28 * (1 - ck), o: ck });
        pose(statement, { y: -32 * dip, o: 1 - dip });
        // The lesson plays only while the phone shows it and its pause
        // control is on screen: in PEEK it holds still under the statement.
        showLesson(out < 1 && dip < 0.98);
      };
      // The scene runs on 15vh past the stage's release, so the statement's
      // exit overlaps #demo coming up from below (spatially apart): "01"
      // arrives as the last words leave, with no empty frame between.
      const st = scene({
        trigger: hero,
        start: () => `top ${header ? header.offsetHeight : 0}px`,
        end: 'bottom 85%',
        measure,
        render,
      });
      start = () => st.start;
      move.style.transformOrigin = '50% 0';
      measure();
      render(st.progress);
      // While the opening shot plays, it fades the foot in through its veil.
      const rerender = () => render(st.progress);
      if (intro) { intro.owner = 'motion'; intro.onFrame(rerender); }
      undo.push(() => {
        if (intro) { intro.owner = null; intro.offFrame(rerender); }
        if (merc) { written.delete(merc); merc.style.removeProperty('visibility'); }
        unpose([copy, ...foot, move, coda, statement, ...words[0], ...words[1]].concat(merc ? [merc] : []));
        move.style.removeProperty('transform-origin');
        dock.hero = null;
        if (low) unpose([low]);
        if (rings) unpose([rings]);
        showLesson(true);
      });
      return run(undo);
    }

    // v2 (short windows): the copy drifts off, the phone sinks and fades out
    // behind the statement and its scrim, and the statement plays, scrubbed.
    // From-states set here: a scrub that re-reads values on refresh drops
    // staggered from() states.
    gsap.set(parts[0][0].concat(parts[1][0]), { opacity: 0, y: 40 });
    gsap.set(coda, { opacity: 0, y: 24 });
    gsap.set(scrim, { opacity: 0 });
    const words = { opacity: 1, y: 0, duration: 0.12, stagger: 0.05, ease: 'power2.out' };
    const tl = gsap.timeline({
      defaults: { ease: 'none' },
      scrollTrigger: { trigger: hero, start: () => `top ${header ? header.offsetHeight : 0}px`, end: 'bottom bottom', scrub: c.smooth ? true : 0.6, invalidateOnRefresh: true },
    });
    tl.to(copy, { y: -90, opacity: 0, duration: 0.26, ease: 'power1.in' }, 0.06)
      .to(foot, { opacity: 0, duration: 0.12 }, 0.06)
      .to(move, { x: centre, y: () => window.innerHeight * 0.06, scale: 0.82, opacity: 0.12, duration: 0.34, ease: 'power2.inOut' }, 0.08)
      .to(scrim, { opacity: 1, duration: 0.1 }, 0.24)
      .to(parts[0][0], words, 0.3)
      .to(parts[1][0], words, 0.42)
      .to(move, { opacity: 0, duration: 0.1 }, 0.6)
      .to(coda, { ...words, stagger: 0 }, 0.78)
      .to({}, { duration: 0.08 });
    start = () => tl.scrollTrigger.start;
    return run(undo);
  });

  // The step-4 pulse: "bank" pulses once on the map when step 4 comes up,
  // inviting a pick (if none yet). A pick moves the dot, so it stops the
  // pulse first. One-shot and time-based in every version.
  const pulseOnce = (card, step) => {
    let pulse = null;
    const stopPulse = () => {
      if (!pulse) return;
      const t = pulse.targets();
      pulse.kill();
      pulse = null;
      gsap.set(t, { clearProps: 'transform' });
    };
    const opens = $$('[data-tok-open]', card);
    opens.forEach((b) => { b.addEventListener('pointerdown', stopPulse); b.addEventListener('keydown', stopPulse); });
    ScrollTrigger.create({
      trigger: step, start: 'top 60%', once: true,
      onEnter: () => {
        const dot = $('[data-tok-map] > svg [data-role="bankdot-0"]', card);
        if (dot && !$('[data-tok-open][aria-checked="true"]', card)) {
          pulse = gsap.fromTo(dot, { scale: 1 }, { scale: 1.8, duration: 0.32, yoyo: true, repeat: 1, transformOrigin: '50% 50%', ease: 'sine.inOut', clearProps: 'transform', onComplete: () => { pulse = null; } });
        }
      },
    });
    return () => opens.forEach((b) => { b.removeEventListener('pointerdown', stopPulse); b.removeEventListener('keydown', stopPulse); });
  };
  // The rail's lines: the card's own step titles, "Step i of 4" over each.
  const railLines = (rail, steps) => {
    const ol = document.createElement('ol');
    ol.className = 'tok-rail-lines';
    const lis = steps.map((s, i) => {
      const li = ol.appendChild(document.createElement('li'));
      li.innerHTML = `<span class="tok-rail-n">Step ${i + 1} of 4</span>`;
      li.append(`${[...$('h4', s).childNodes].filter((n) => n.nodeType === 3).map((n) => n.nodeValue).join('').trim()}.`);
      return li;
    });
    rail.append(ol);
    rail.insertAdjacentHTML('beforeend', '<div class="tok-rail-ticks"><i><b></b></i><i><b></b></i><i><b></b></i><i><b></b></i></div>');
    rail.hidden = false;
    return lis;
  };
  // Step 1's sentence, word by word: the words are an aria-hidden copy;
  // screen readers get the sentence once, whole. Returns [typed, words, undo].
  const typedWords = (card) => {
    const typed = $('.tok-typed', card);
    if (!typed) return [null, [], () => {}];
    const saved = typed.innerHTML;
    const shown = document.createElement('span');
    shown.setAttribute('aria-hidden', 'true');
    [...typed.childNodes].forEach((n) => { if (!(n.nodeType === 1 && n.classList.contains('sr-only'))) shown.append(n); });
    const said = document.createElement('span');
    said.className = 'sr-only';
    said.textContent = shown.textContent.trim();
    typed.append(said, shown);
    const [w] = split([shown], 'tok-w');
    return [typed, w, () => { typed.innerHTML = saved; }];
  };

  // 01 · #demo at STORY sizes (v3; motion-diag-0 §C·1): the rail and the
  // staging inside the card follow scroll progress, so they reverse going
  // up. Descendants of the card only, never the card or its ancestors. The
  // intro uses the text grammar (the rest of the page, below).
  //   rail     one window across the card, from step 1's top at 80% (or the
  //            rail's own top at 95%, whichever is later: no line plays
  //            below the window) to step 4's top at 30%, a quarter per
  //            step: the line before rises out over its first 15%, line i
  //            rises in over the next 15%, then holds (two never share the
  //            frame), so each line comes in as its step's top passes the
  //            middle of the window; tick i fills across its quarter. Step 4's line holds
  //            while the phone surfaces (home.css runs the rail's column on
  //            under the section's bottom padding) and leaves just before
  //            #modes's head comes in
  //   step 1   the sentence's words rise in   (each step: top 80% → 50%)
  //   step 2   the tokens come apart, then their IDs
  //   step 3   the bars grow from zero
  //   step 4   the one-shot pulse
  // The steps you aren't on rest at 88% until step 4 is reached (and again
  // if you scroll back above it).
  const storyDemo = (card, steps) => {
    const undo = [() => { card.classList.remove('is-staged'); steps.forEach((s) => s.classList.remove('is-dim')); }];
    card.classList.add('is-staged');
    const posed = [];
    const rail = $('[data-tok-rail]');
    const lis = rail ? railLines(rail, steps) : [];
    const ticks = rail ? $$('.tok-rail-ticks b', rail) : [];
    if (rail) {
      $('.tok-rail-ticks', rail).classList.add('is-scrub');
      posed.push(rail, ...lis, ...ticks);
      undo.push(() => { rail.hidden = true; rail.textContent = ''; });
    }
    let q = 0;   // the rail's window, 0 → 4 (a unit per step)
    let gone = 0;
    let active = -1;
    const renderRail = () => {
      lis.forEach((li, i) => {
        const inn = i ? beat(q - i, 0.15, 0.15) : beat(q, 0, 0.15);
        const out = i < 3 ? beat(q - i - 1, 0, 0.15) : 0;
        pose(li, { y: 16 * (1 - inn) - 16 * out, o: inn * (1 - out) });
      });
      ticks.forEach((tk, i) => put(tk, 'transform', `scaleX(${r(clamp01(q - i), 1000)})`));
      if (rail) put(rail, 'opacity', String(r(1 - gone, 1000)));
      let at = 0;
      for (let i = 1; i < 4; i++) if (q - i >= 0.22) at = i;
      if (at === active) return;
      active = at;
      steps.forEach((s, j) => s.classList.toggle('is-dim', at < 3 && j !== at && j < 3));
    };
    // Layout tops (transforms ignored: the intro's grammar moves it).
    const docTop = (el) => { let y = 0; for (let n = el; n; n = n.offsetParent) y += n.offsetTop; return y; };
    const intro = $('#demo .tok-intro');
    scene({
      trigger: steps[0],
      start: () => {
        const vh = window.innerHeight;
        const byStep = docTop(steps[0]) - vh * 0.8;
        // The rail's place in flow: under the intro, before it sticks.
        const railTop = rail && intro ? docTop(intro) + intro.offsetHeight + (parseFloat(getComputedStyle(rail).marginTop) || 0) : 0;
        return Math.round(Math.max(byStep, railTop - vh * 0.95));
      },
      endTrigger: steps[3],
      end: 'top 30%',
      render: (p) => { q = 4 * p; renderRail(); },
    });
    // The rail leaves as #modes's title card comes up (its head enters at
    // the card's top at 74.5%).
    const modesCard = $('#modes .ch-title');
    if (modesCard) scene({ trigger: modesCard, start: 'top 83%', end: 'top 76%', render: (p) => { gone = p; renderRail(); } });

    // Inside the card: each step over its top 80% → 50%.
    const [typed, w, restore] = typedWords(card);
    undo.push(restore);
    const tokens = $$('.tok-token', card);
    const ids = $$('.tok-id', card);
    const bars = $$('.tok-bar', card);
    bars.forEach((bar) => { bar.style.transformOrigin = bar.classList.contains('tok-bar--down') ? '50% 0%' : '50% 100%'; });
    posed.push(...w, ...tokens, ...ids, ...bars);
    if (typed) posed.push(typed);
    undo.push(() => bars.forEach((bar) => { bar.style.transformOrigin = ''; }));
    // Item i of a list over [a, a + span], the starts spread across the
    // span's first 55%: fn(el, k, i), k running 0 → 1.
    const each = (list, p, a, span, fn) => list.forEach((el, i) => {
      const at = a + (list.length > 1 ? (span * 0.55 * i) / (list.length - 1) : 0);
      fn(el, beat(p, at, span * 0.45), i);
    });
    const inCard = [
      (p) => {
        if (typed) pose(typed, { y: 12 * (1 - beat(p, 0, 0.35)), o: beat(p, 0, 0.35) });
        each(w, p, 0.15, 0.85, (el, k) => pose(el, { y: 14 * (1 - k), o: k }));
      },
      (p) => {
        each(tokens, p, 0, 0.7, (el, k, i) => pose(el, { x: -i * 12 * (1 - k), o: k }));
        each(ids, p, 0.3, 0.7, (el, k) => pose(el, { y: 6 * (1 - k), o: k }));
      },
      (p) => each(bars, p, 0, 1, (el, k) => put(el, 'transform', `scaleY(${r(k, 1000)})`)),
    ];
    inCard.forEach((fn, i) => scene({ trigger: steps[i], start: 'top 80%', end: 'top 50%', render: fn }));
    undo.push(pulseOnce(card, steps[3]), () => unpose(posed));
    return run(undo);
  };

  // 01 · #demo below STORY (v2): staging inside the card (descendants only)
  // and the rail, toggled. Other steps rest at 88% until step 4 (never
  // dimmed) is reached. tokenizer.js keeps the openings, the map and "Try it".
  add({ motion: MOTION, rail: RAIL, story: STORY }, ({ conditions: c }) => {
    const card = c.motion && $('#demo [data-tok]');
    const steps = card ? $$('.tok-step', card) : [];
    if (steps.length !== 4) return;
    if (c.story) return storyDemo(card, steps);
    const undo = [() => { card.classList.remove('is-staged'); steps.forEach((s) => s.classList.remove('is-dim')); }];
    card.classList.add('is-staged');

    // The rail (desktop): the card's own step titles, one at a time. It
    // fades once the card is behind you.
    const lis = [];
    const ticks = [];
    const rail = $('[data-tok-rail]');
    const railOn = c.rail && rail;
    if (railOn) {
      lis.push(...railLines(rail, steps));
      ticks.push(...$$('.tok-rail-ticks i', rail));
      gsap.set(lis.slice(1), { opacity: 0, y: 16 });
      undo.push(() => { rail.hidden = true; rail.textContent = ''; });
    }
    const railTo = (v) => railOn && gsap.to(rail, { opacity: v, duration: 0.4, overwrite: 'auto' });
    let reached = false;
    let current = -1;
    const setActive = (i) => {
      if (i === 3) reached = true;
      steps.forEach((s, j) => s.classList.toggle('is-dim', !reached && j !== i && j < 3));
      if (i === current) return;
      const dir = i > current ? 1 : -1;
      lis.forEach((li, j) => {
        if (j === i) gsap.fromTo(li, { opacity: 0, y: 16 * dir }, { opacity: 1, y: 0, duration: 0.45, delay: 0.1, overwrite: true });
        else gsap.to(li, { opacity: 0, y: -16 * dir, duration: 0.3, overwrite: true });
      });
      ticks.forEach((tk, j) => tk.classList.toggle('is-on', j <= i));
      current = i;
    };
    setActive(0);
    steps.forEach((s, i) => ScrollTrigger.create({
      trigger: s, start: 'top 58%', end: 'bottom 58%',
      onEnter: () => setActive(i),
      onEnterBack: () => { setActive(i); if (i === 3) railTo(1); },
      onLeave: i === 3 ? () => railTo(0) : null,
    }));

    // Step 1: the sentence's words rise into place.
    const [typed, w, restore] = typedWords(card);
    undo.push(restore);
    if (typed) {
      gsap.timeline({ scrollTrigger: { trigger: steps[0], start: 'top 85%' } })
        .from(typed, { opacity: 0, y: 12, duration: 0.4 })
        .from(w, { opacity: 0, y: 14, duration: 0.5, stagger: 0.07, ease: 'power3.out' }, 0.15);
    }
    // Step 2: the tokens come apart, then their real IDs fade in.
    gsap.timeline({ scrollTrigger: { trigger: steps[1], start: 'top 75%' } })
      .from($$('.tok-token', card), { opacity: 0, x: (i) => -i * 12, duration: 0.6, stagger: 0.08, ease: 'power3.out' }, 0)
      .from($$('.tok-id', card), { opacity: 0, y: 6, duration: 0.4, stagger: 0.08 }, 0.25);
    // Step 3: the bars grow from zero.
    const three = gsap.timeline({ scrollTrigger: { trigger: steps[2], start: 'top 75%' } });
    $$('.tok-bar', card).forEach((bar, i) => three.from(bar, {
      scaleY: 0, transformOrigin: bar.classList.contains('tok-bar--down') ? '50% 0%' : '50% 100%', duration: 0.55, ease: 'power3.out',
    }, i * 0.05));
    // Step 4: "bank" pulses once on the map.
    undo.push(pulseOnce(card, steps[3]));
    return run(undo);
  });

  // 02 + 03 at STORY sizes (v3; motion-diag-0 §C·2–3): the stage phone's
  // chat and screenshot screens, every value a function of scroll progress.
  //   #modes  title card: its head comes up as #demo's rail leaves and
  //           holds (the story stage hands the lesson over to the chat
  //           mid-card)
  //   mode i  150vh, its copy sticks. Copy in at 0.5% · 4–13 the pill
  //           slides, the last reply leaves · 13–20 Merc types (his dots
  //           only; the bubble comes with the words) · 18–56 the reply's
  //           words light in order (from 0.15) · 56–62 "Explain more" ·
  //           HOLD · copy out at 98.5%, as the next block's comes in
  //   #app    title card: its head comes up right after Discussion's copy
  //           leaves; chat → Home, a felt cut (Home scales .96 → 1)
  //   shot k  120vh, its caption sticks. Caption in at 0.5% as shot k
  //           comes in over the last one (0–8%) · HOLD, the shot drifting
  //           up 2.5% · caption out at 98.5% (the last one: halfway into
  //           the phone's dip)
  // No per-frame layout reads: geometry is measured on refresh.
  const storyFilm = ({ chat, layer, blocks }) => {
    const replies = $$('[data-ph-reply]', chat);
    const pills = $$('.ph-pill', chat);
    const pillOn = $('[data-ph-pill-on]', chat);
    const modesCard = $('#modes .ch-title');
    const appCard = $('#app .ch-title');
    const items = $$('[data-shot]');
    if (!modesCard || !appCard || !pillOn || replies.length < blocks.length) return undefined;
    const grammar = [];
    const tg = (el) => { el.classList.add('tg'); grammar.push(el); return el; };
    const posed = [chat, pillOn];
    const undo = [
      () => grammar.forEach((el) => el.classList.remove('tg', 'is-in', 'is-out')),
      () => pills.forEach((pl, j) => pl.classList.toggle('is-on', !j)),
      () => unpose(posed),
      () => { layer.textContent = ''; },
    ];
    const o3 = (v) => String(r(v, 1000));
    // While Merc types, only his dots show (on their own small pill); the
    // reply's bubble comes in with its words (home.css: --bub).
    const bubbles = [];
    undo.push(() => bubbles.forEach((b) => { written.delete(b); b.style.removeProperty('--bub'); }));

    // 02 · the modes.
    const modes = blocks.map((block, i) => {
      const reply = replies[i];
      const [words, restore] = split($$('.ph-bubble p, .ph-bubble li', reply), 'ph-w');
      undo.unshift(restore);
      const m = { block, reply, words, copy: tg($('.mode-text', block)), typing: $('[data-ph-typing]', reply), chip: $('.ph-chip', reply), bubble: $('.ph-bubble--chat', reply), p: 0 };
      posed.push(reply, m.typing, m.chip);
      if (m.bubble) bubbles.push(m.bubble);
      // Word k lights over 6% of the window, the starts spread over 18–50.
      m.at = words.map((w, k) => 0.18 + 0.32 * (words.length > 1 ? k / (words.length - 1) : 0));
      return m;
    });
    const px = pills.map(() => 0);
    const measurePills = () => pills.forEach((pl, j) => { px[j] = pl.offsetLeft - pills[0].offsetLeft; });
    const renderModes = () => {
      let at = 0;   // the latest mode under way
      modes.forEach((m, i) => { if (m.p > 0) at = i; });
      const slide = at ? beat(modes[at].p, 0.04, 0.09) : 1;
      const from = px[Math.max(0, at - 1)];
      put(pillOn, 'transform', `translate3d(${r(from + (px[at] - from) * slide)}px, 0, 0)`);
      const on = at && modes[at].p < 0.1 ? at - 1 : at;
      pills.forEach((pl, j) => pl.classList.toggle('is-on', j === on));
      modes.forEach((m, i) => {
        text(m.copy, m.p, COPY_IN, COPY_OUT);
        const next = modes[i + 1];
        const shown = beat(m.p, 0.13, 0.02) * (next ? 1 - beat(next.p, 0.04, 0.09) : 1);
        put(m.reply, 'opacity', o3(shown));
        if (!shown) return;   // out of sight: its words keep their last values
        put(m.typing, 'opacity', o3(beat(m.p, 0.13, 0.02) * (1 - beat(m.p, 0.18, 0.02))));
        if (m.bubble) put(m.bubble, '--bub', o3(beat(m.p, 0.18, 0.02)));
        const ghost = 0.15 * beat(m.p, 0.18, 0.02);
        m.words.forEach((w, k) => put(w, 'opacity', String(r(Math.max(ghost, clamp01((m.p - m.at[k]) / 0.06)), 100))));
        put(m.chip, 'opacity', o3(beat(m.p, 0.56, 0.06)));
      });
    };
    // 02 comes up as the rail (#demo) leaves: the card's top at 74.5%.
    const modesHead = tg($('.ch-head', modesCard));
    const modesIn = headP(0.745);
    scene({ trigger: modesCard, ...HEAD, render: (p) => { text(modesHead, p, modesIn, HEAD_OUT); reach(1, p >= modesIn); } });
    modes.forEach((m) => scene({
      trigger: m.block,
      start: 'top 75%',
      end: 'top -75%',
      measure: measurePills,
      render: (p) => { m.p = p; renderModes(); },
    }));

    // 03 · the screens: the page's own screenshots, copied in once loaded
    // (no request of their own), each above the one before.
    const shots = [];
    const app = { cut: 0, h: 0, exit: 0, p: items.map(() => 0) };
    const caps = items.map((li) => tg($('.app-shot-text', li)));
    const last = items.length - 1;
    // A screen change: the incoming screen (stacked above) rises 12px and
    // fades in over 0–8% of its shot's window; the outgoing one goes only
    // once it's covered, so the phone never dims between them. The cut
    // from the chat is the same over the head's 38–55%, with Home scaling
    // .96 → 1; the chat goes once Home is nearly in.
    // The last caption stays through the phone's dip and leaves halfway
    // into it, as #inside's head comes up.
    const renderApp = () => {
      const home = beat(app.cut, 0, 0.6);
      put(chat, 'opacity', o3(shots[0] ? 1 - beat(app.cut, 0.35, 0.4) : 1));
      const inn = app.p.map((p, k) => (k ? beat(p, 0, 0.08) : home));
      const out = app.p.map((p) => beat(p, 0.08, 0.01));
      shots.forEach((img, k) => {
        if (!img) return;
        const leave = shots[k + 1] ? out[k + 1] : 0;
        const drift = -0.025 * app.h * clamp01((app.p[k] - 0.12) / 0.88);
        pose(img, {
          y: (k ? 12 * (1 - inn[k]) : 0) + drift,
          s: 1.025 * (k ? 1 : 0.96 + 0.04 * home),
          o: inn[k] * (1 - leave),
        });
      });
      caps.forEach((cap, k) => {
        if (k < last) text(cap, app.p[k], COPY_IN, COPY_OUT);
        else text(cap, app.exit >= 0.5 ? 2 : app.p[k], COPY_IN, 1.5);
      });
    };
    const onExit = (p) => { app.exit = p; renderApp(); };
    exitWatch.add(onExit);
    undo.push(() => exitWatch.delete(onExit));
    // 03 comes up about 30px after Discussion's copy leaves (its block's
    // bottom at 79.5%), past the gap between the chapters' boxes; the cut
    // to Home runs as the card's top goes from 20% to -5%.
    const appHead = tg($('.ch-head', appCard));
    const lastBlock = blocks[blocks.length - 1];
    let appIn = headP(0.8);
    const cutAt = headP(0.2);
    const cutW = headP(-0.05) - cutAt;
    scene({
      trigger: appCard,
      ...HEAD,
      measure: () => {
        app.h = layer.offsetHeight;
        const gap = appCard.getBoundingClientRect().top - lastBlock.getBoundingClientRect().bottom;
        appIn = headP(Math.min(0.9, 0.795 + gap / window.innerHeight - 0.04));
      },
      render: (p) => {
        text(appHead, p, appIn, HEAD_OUT);
        reach(2, p >= appIn);
        app.cut = beat(p, cutAt, cutW);
        renderApp();
      },
    });
    items.forEach((li, k) => scene({
      trigger: li,
      start: 'top 75%',
      end: 'top -45%',
      render: (p) => { app.p[k] = p; renderApp(); },
    }));
    items.forEach((li, k) => {
      const img = $('img', li);
      if (!img) return;
      const ready = () => {
        if (shots[k]) return;
        const copy = new Image();
        copy.className = 'ph-shot';
        copy.alt = '';
        copy.style.zIndex = String(k + 1);
        copy.style.opacity = '0';
        copy.src = img.currentSrc || img.src;
        shots[k] = layer.appendChild(copy);
        renderApp();
      };
      if (img.complete && img.naturalWidth) ready();
      else { img.addEventListener('load', ready); undo.push(() => img.removeEventListener('load', ready)); }
    });

    // (Each scene rendered once as it was created: ScrollTrigger refreshes it.)
    return run(undo);
  };

  // 02 + 03 · The film: one sticky phone across #modes and #app.
  add({ film: FILM, story: STORY, smooth: SMOOTH }, ({ conditions: c }) => {
    if (!c.film) return undefined;
    root.classList.add('motion');
    const film = $('[data-film]');
    // The chat and screenshot screens: in the film's phone, or (STORY) in
    // the story stage's phone, under its lesson.
    const chat = $('[data-ph-chat]');
    const layer = $('[data-ph-shots]');
    const blocks = $$('[data-mode-block]');
    if (!film || !chat || !layer || !blocks.length) return;
    if (c.story) return storyFilm({ chat, layer, blocks });
    const stick = $('[data-film-phone] .film-phone-stick');
    const frame = chat.parentNode;
    const replies = $$('[data-ph-reply]', chat);
    const pills = $$('.ph-pill', chat);
    const undo = [() => pills.forEach((p, j) => p.classList.toggle('is-on', !j)), () => { layer.textContent = ''; }];

    // The screen: -1 the chat, else screenshot k. Leaving the web-recreated
    // chat for the first real screenshot is a felt cut: a small scale-in.
    const shots = [];
    let screenNow = -1;
    const showScreen = (k) => {
      if (k === screenNow) return;
      if (screenNow === -1 && k >= 0) gsap.fromTo(frame, { scale: 0.96 }, { scale: 1, duration: 0.45, ease: 'power2.out', overwrite: 'auto' });
      screenNow = k;
      gsap.to(chat, { opacity: k < 0 ? 1 : 0, duration: k < 0 ? 0.45 : 0.15, overwrite: 'auto' });
      shots.forEach((img, j) => {
        if (j === k) gsap.fromTo(img, { opacity: 0, y: 12 }, { opacity: 1, y: 0, duration: 0.6, delay: 0.1, overwrite: 'auto' });
        else gsap.to(img, { opacity: 0, duration: 0.4, overwrite: 'auto' });
      });
    };

    // 02: the pill slides, the last reply fades, Merc "types", then the new
    // reply writes itself in word by word with the scroll (and back out going
    // up). It is whole before its block reaches the middle of the screen.
    let modeNow = 0;
    const setMode = (i) => {
      showScreen(-1);
      if (i === modeNow) return;
      modeNow = i;
      pills.forEach((p, j) => p.classList.toggle('is-on', j === i));
      gsap.to('[data-ph-pill-on]', { x: pills[i].offsetLeft - pills[0].offsetLeft, duration: 0.5, ease: 'power3.inOut', overwrite: 'auto' });
      replies.forEach((r, j) => gsap.to(r, { opacity: j === i ? 1 : 0, duration: 0.35, overwrite: 'auto' }));
    };
    gsap.set(replies.slice(1), { opacity: 0 });
    blocks.forEach((block, i) => {
      if (!replies[i]) return;
      const [w, restore] = split($$('.ph-bubble p, .ph-bubble li', replies[i]), 'ph-w');
      const chip = $('.ph-chip', replies[i]);
      const typing = $('[data-ph-typing]', replies[i]);
      undo.push(restore);
      gsap.set(w, { opacity: 0 });
      gsap.set(chip, { opacity: 0 });
      gsap.set(typing, { opacity: 1 });
      gsap.timeline({ scrollTrigger: { trigger: block, start: 'top 50%', end: 'center 60%', scrub: c.smooth ? true : 0.4 } })
        .to(typing, { opacity: 0, duration: 0.06 }, 0.04)
        .to(w, { opacity: 1, duration: 0.08, stagger: 0.02, ease: 'none' }, 0.08)
        .to(chip, { opacity: 1, duration: 0.12 });
      ScrollTrigger.create({ trigger: block, start: 'top 50%', end: 'bottom 50%', onEnter: () => setMode(i), onEnterBack: () => setMode(i) });
    });

    // 03: crossfades between the real screenshots, copied from the page's
    // own images once loaded (no request of their own). One trigger for the
    // chapter: the home screen arrives with the chapter's title, then each
    // screen follows its caption across the middle of the screen.
    const items = $$('[data-shot]');
    items.forEach((li, k) => {
      const img = $('img', li);
      if (!img) return;
      const ready = () => {
        if (shots[k]) return;
        const c = new Image();
        c.className = 'ph-shot';
        c.alt = '';
        c.src = img.currentSrc || img.src;
        gsap.set(c, { opacity: 0 });
        shots[k] = layer.appendChild(c);
        if (screenNow === k) { screenNow = -2; showScreen(k); }
      };
      if (img.complete && img.naturalWidth) ready();
      else { img.addEventListener('load', ready); undo.push(() => img.removeEventListener('load', ready)); }
    });
    const current = () => {
      const mid = window.innerHeight / 2;
      let k = 0;
      items.forEach((li, j) => { if (li.getBoundingClientRect().top <= mid) k = j; });
      return k;
    };
    ScrollTrigger.create({
      trigger: $('#app'), start: 'top 60%', end: 'bottom 50%',
      onToggle: (self) => self.isActive && showScreen(current()),
      onUpdate: (self) => self.isActive && showScreen(current()),
      onLeaveBack: () => showScreen(-1),
    });

    // The phone leaves with the chapter: it settles back and fades as the
    // film's track ends, instead of scrolling off mid-screen. (Under STORY
    // the stage phone dips out of frame instead; see the story stage.)
    if (stick) {
      gsap.timeline({ scrollTrigger: { trigger: film, start: 'bottom bottom', end: 'bottom 45%', scrub: 0.4 } })
        .to(stick, { scale: 0.9, opacity: 0, ease: 'power1.in' });
    }
    return run(undo);
  });

  // What you get, below STORY: the six facts rise in, once.
  add({ motion: MOTION, story: STORY }, ({ conditions: c }) => {
    const grid = !c.story && $('[data-get-grid]');
    if (grid) gsap.from(grid.children, { opacity: 0, y: 28, duration: 0.7, stagger: 0.08, ease: 'power3.out', scrollTrigger: { trigger: grid, start: 'top 82%' } });
  });

  // The rest of the page at STORY sizes, in the story's one text grammar
  // (home.css .tg): each block's lines rise in as its top crosses 88% of
  // the window and rise out as its bottom nears the header, reversed going
  // up. Tall heads (#demo's intro, #inside's, the proof's, the reels') go line by line
  // (.tgl), each line leaving as it nears the header, so none is ever cut
  // in half by it. #inside's head comes up with the phone's dip (its
  // lines from 98%). #inside's facts come in row by row, a beat apart by
  // column; the end card only enters. Keyboard focus inside a block shows
  // it whole. A chapter's head tells the indicator when it's in.
  add(STORY, () => {
    const grammar = [];
    const hh = () => (header ? header.offsetHeight : 0);
    const below = () => `bottom ${Math.round(hh() + window.innerHeight * 0.12)}px`;
    // A line leaves as its own top nears the header (a paragraph's first
    // line never slides under it).
    const under = () => `top ${Math.round(hh() + window.innerHeight * 0.04)}px`;
    const flow = (el, { exit = true, delay = 0, line = false, from = 'top 88%', chapter = -1 } = {}) => {
      if (!el) return;
      el.classList.add(line ? 'tgl' : 'tg');
      if (delay) el.style.setProperty('--tg-d', `${delay}s`);
      grammar.push(el);
      scene({
        trigger: el,
        start: from,
        end: !exit ? 'max' : line ? under : below,
        render: (p) => {
          text(el, p, 1e-4, exit ? 1 : 2);
          if (chapter >= 0) reach(chapter, p >= 1e-4);
        },
      });
    };
    // A tall block, line by line: the first line reports the chapter.
    const lines = (block, opts = {}) => block && [...block.children].forEach((el, i) => flow(el, { ...opts, line: true, chapter: i ? -1 : opts.chapter }));
    lines($('#demo .tok-intro'), { chapter: 0 });
    lines($('#inside .section-head'), { from: 'top 98%', chapter: 3 });
    $$('#inside .get-card').forEach((li, i) => flow(li, { delay: (i % 3) * 0.08 }));
    lines($('#cast .section-head'), { chapter: 4 });
    lines($('.proof-made'), { chapter: 5 });
    flow($('.proof-side'));
    flow($('#debate .db-copy'));
    flow($('#debate .db-side'));
    lines($('#reels .reels-head .section-head'));
    flow($('.more-strip > .container'));
    flow($('#cta .endcard-inner'), { exit: false });
    return () => grammar.forEach((el) => {
      el.classList.remove('tg', 'tgl', 'is-in', 'is-out');
      el.style.removeProperty('--tg-d');
    });
  });

  // Reels (900px up, motion or not): the strip runs past the window's edge,
  // so it gets previous/next buttons beside "All the reels".
  mm.add('(min-width: 900px)', () => {
    const row = $('#reels .reel-row');
    const all = $('#reels .reels-head > .btn');
    if (!row || !all) return;
    const nav = document.createElement('div');
    nav.className = 'reel-nav';
    const arrow = (d) => `<svg viewBox="0 0 24 24" aria-hidden="true" focusable="false"><path d="${d}"/></svg>`;
    nav.innerHTML = `<button type="button" data-dir="-1" aria-label="Previous reels">${arrow('M15 5 8 12l7 7')}</button><button type="button" data-dir="1" aria-label="More reels">${arrow('m9 5 7 7-7 7')}</button>`;
    const buttons = [...nav.children];
    const state = () => {
      const end = row.scrollWidth - row.clientWidth - 2;
      buttons[0].setAttribute('aria-disabled', String(row.scrollLeft <= 2));
      buttons[1].setAttribute('aria-disabled', String(row.scrollLeft >= end));
    };
    const go = (e) => {
      const b = e.currentTarget;
      if (b.getAttribute('aria-disabled') === 'true') return;
      const first = row.firstElementChild;
      const step = first ? first.getBoundingClientRect().width + (parseFloat(getComputedStyle(row).columnGap) || 0) : row.clientWidth * 0.8;
      row.scrollBy({ left: Number(b.dataset.dir) * step, behavior: window.matchMedia(CALM).matches ? 'smooth' : 'auto' });
    };
    buttons.forEach((b) => b.addEventListener('click', go));
    row.addEventListener('scroll', state, { passive: true });
    window.addEventListener('resize', state);
    const tools = document.createElement('div');
    tools.className = 'reel-tools';
    all.replaceWith(tools);
    tools.append(nav, all);
    state();
    return () => { row.removeEventListener('scroll', state); window.removeEventListener('resize', state); tools.replaceWith(all); };
  });

  // Deep links (/#cta from audience.html, /#demo, /#reels): the browser
  // scrolls to the fragment before this deferred script switches the tall
  // tracks on, which moves the target. Put it back under the header after
  // each refresh, until the visitor scrolls, taps or presses a key. (Not on
  // reload or back/forward, where the browser restores the position, unless
  // the reload was the story's own; see below.)
  const SPOT = 'mercurius-story-spot';
  const target = () => {
    try { return location.hash.length > 1 && document.getElementById(decodeURIComponent(location.hash.slice(1))); } catch (e) { return null; }
  };
  const headerBottom = () => (header ? header.getBoundingClientRect().bottom : 0);
  const visit = performance.getEntriesByType ? performance.getEntriesByType('navigation')[0] : null;
  const restored = visit && (visit.type === 'reload' || visit.type === 'back_forward');
  let spot = null;
  try { spot = restored && JSON.parse(sessionStorage.getItem(SPOT) || 'null'); sessionStorage.removeItem(SPOT); } catch (e) { spot = null; }
  let place = null;
  // The film's parts (its title cards, mode blocks and shots): the story
  // and the v2 film size them differently, so a place in the film is kept
  // as a part and a point in it, not a point in the whole film.
  const parts = () => $$('[data-film] .ch-title, [data-mode-block], [data-shot]');
  if (spot && Number.isInteger(spot.i)) {
    place = () => {
      const part = Number.isInteger(spot.u) && parts()[spot.u];
      const el = part || main.children[spot.i];
      const f = part ? spot.uf : spot.f;
      if (el) jumpTo(Math.max(0, Math.round(el.getBoundingClientRect().top + window.scrollY + f * el.offsetHeight - headerBottom())));
    };
  } else if (target() && (!restored || spot)) {
    place = () => { const el = target(); if (el) el.scrollIntoView({ behavior: 'instant', block: 'start' }); };
  }
  let holding = false;
  if (place) {
    const INPUT = ['wheel', 'touchstart', 'keydown', 'pointerdown'];
    const release = () => {
      holding = false;
      INPUT.forEach((t) => window.removeEventListener(t, release, true));
      ScrollTrigger.removeEventListener('refresh', place);
    };
    INPUT.forEach((t) => window.addEventListener(t, release, { capture: true, passive: true }));
    ScrollTrigger.addEventListener('refresh', place);
    holding = true;
    place();
  }
  // The story's reload turns the browser's own restore off; turn it back on
  // for whatever comes next (unless this page is reloading itself again).
  let reloading = false;
  if (spot) window.addEventListener('pagehide', () => { if (!reloading) history.scrollRestoration = 'auto'; });

  // A large width change under STORY (over 60px) reloads rather than re-solve
  // the story's layout live; smaller ones re-measure (ScrollTrigger refreshes
  // on resize). The reload waits for the resize to rest (700ms), so dragging
  // a window's edge reloads once, not at every pause. The place in the page comes back with it: a deep link not yet
  // scrolled away from lands again, else the same point of the same part of
  // the page sits under the header. No reload while the visitor has something
  // in hand: a pick on the card, a playing reel, an open transcript, focus
  // inside the page.
  const busy = () => Boolean(main.querySelector('[data-tok-open][aria-checked="true"], details[open]')
    || $$('video').some((v) => !v.paused)
    || (document.activeElement && document.activeElement !== main && main.contains(document.activeElement)));
  const here = () => {
    const y = headerBottom();
    const kids = [...main.children];
    const i = kids.findIndex((el) => { const b = el.getBoundingClientRect(); return !el.classList.contains('story-stage') && b.height > 0 && b.top <= y && b.bottom > y; });
    if (i < 0) return null;
    const at = (b) => Math.round(((y - b.top) / b.height) * 10000) / 10000;
    const spotNow = { i, f: at(kids[i].getBoundingClientRect()) };
    if (kids[i].matches('[data-film]')) {
      const u = parts().findIndex((el) => { const b = el.getBoundingClientRect(); return b.height > 0 && b.top <= y && b.bottom > y; });
      if (u >= 0) Object.assign(spotNow, { u, uf: at(parts()[u].getBoundingClientRect()) });
    }
    return spotNow;
  };
  if (!QUIET) {
    let baseW = window.innerWidth;
    let wasStory = window.matchMedia(STORY).matches;
    let timer = 0;
    // The place is noted as the visitor scrolls (a resize has already
    // reflowed the page by the time it's announced).
    let noted = null;
    let noting = 0;
    const note = () => { clearTimeout(noting); noting = setTimeout(() => { if (!timer) noted = here(); }, 120); };
    window.addEventListener('scroll', note, { passive: true });
    window.addEventListener('resize', () => {
      clearTimeout(timer);
      timer = setTimeout(() => {
        timer = 0;
        const w = window.innerWidth;
        const story = window.matchMedia(STORY).matches;
        if (Math.abs(w - baseW) <= 60) return;
        if ((wasStory || story) && !busy()) {
          const at = holding && target() ? { land: true } : noted || here();
          try {
            if (at) {
              sessionStorage.setItem(SPOT, JSON.stringify(at));
              reloading = true;
              history.scrollRestoration = 'manual';
            }
          } catch (e) { /* no storage: the browser restores what it can */ }
          location.reload();
          return;
        }
        baseW = w;
        wasStory = story;
      }, 700);
    });
  }

  // Fonts change line breaks, and so where every trigger starts.
  if (document.fonts) document.fonts.ready.then(() => ScrollTrigger.refresh());
})();
