(() => {
  const $ = (s, el = document) => el.querySelector(s), $$ = (s, el = document) => [...el.querySelectorAll(s)];
  const still = matchMedia('(prefers-reduced-motion: reduce)');

  // Download buttons, once there is something to download.
  const { download, version } = window.SHIPDECK || {};
  if (download) {
    $$('[data-download]').forEach((a) => { a.href = download; a.hidden = false; if (!a.matches('.get')) a.textContent = 'Download for Mac'; });
    $('[data-get]').textContent = `Get Shipdeck ${version}`;
    $('[data-get-text]').innerHTML = 'Open the disk image and drag Shipdeck to Applications. After that it keeps itself up to date. <a href="changelog.html">What’s new</a>';
    $$('[data-soon]').forEach((s) => { s.textContent = `Version ${version}, for macOS 14 or later on Apple silicon`; });
  }

  const nav = $('.nav');
  const onScroll = () => { nav.classList.toggle('solid', scrollY > 40); tour(); };

  // Tour: scrolling turns the page inside the window.
  const section = $('.tour'), chapters = $$('.chapters li'), shots = $$('.window img');
  const wide = matchMedia('(min-width: 1001px) and (min-height: 620px)');
  let shown = 0;
  function layout() {
    const pin = wide.matches && !still.matches;
    section.classList.toggle('pinned', pin);
    // Without the pin, each picture sits under its own words.
    chapters.forEach((li, i) => {
      if (pin) $('.window').append(shots[i]); else li.append(shots[i]);
      shots[i].style.margin = pin ? '' : '28px 0 72px';
    });
    tour(true);
  }
  function tour(force) {
    if (!section.classList.contains('pinned')) return;
    const box = section.getBoundingClientRect(), done = Math.min(.999, Math.max(0, -box.top / (box.height - innerHeight)));
    const next = Math.floor(done * chapters.length);
    if (next === shown && force !== true) return;
    shown = next;
    [chapters, shots].forEach((list) => list.forEach((el, i) => { el.classList.toggle('on', i === next); el.classList.toggle('past', i < next); }));
    chapters.forEach((el, i) => el.toggleAttribute('inert', i !== next));
  }
  wide.addEventListener('change', layout); still.addEventListener('change', layout);
  layout(); addEventListener('scroll', onScroll, { passive: true }); onScroll();

  // Live view: one real minute stands for twelve.
  const strip = $('#strip'), lanes = $('.lanes'), capsule = $('.capsule'), toast = $('.toast');
  const BACK = 42, AHEAD = 8, ROWS = 6, STEP = 50, NOW = BACK / (BACK + AHEAD);
  $('.now').style.left = NOW * 100 + '%';
  $('.ticks').innerHTML = [10, 8, 6, 4, 2, 0].map((m) => `<span data-t="${m ? m + ' min' : 'Now'}" style="left:${(BACK - m * 3.5) / (BACK + AHEAD) * 100}%"></span>`).join('');
  const WORK = [['tidewater', 218, 'Build and test', 13], ['kiln-cli', 94, 'Test on three platforms', 11], ['press-kit', 63, 'Lighthouse', 7], ['pier-site', 40, 'Deploy preview', 6], ['fieldnotes', 31, 'Validate', 5], ['atlas-maps', 12, 'Build', 9], ['lamplight', 58, 'Release', 10], ['tidewater', 215, 'Build and test', 12]];
  let clock = 0, runs = [], turn = 0, before = 0, active = false, news = null, frozen = still.matches;

  function add(start, opts = {}) {
    const [repo, n, wf, need] = WORK[turn++ % WORK.length];
    const busy = (row) => runs.some((r) => r.row === row && (r.end ?? r.start + r.need + 2) + 1 > start);
    const row = [...Array(ROWS).keys()].find((k) => !busy(k));
    if (row === undefined) return null;
    const el = document.createElement('div'), rest = document.createElement('div');
    el.className = 'run'; rest.className = 'rest';
    el.innerHTML = `<em>${repo}</em>#${n}<span>${wf}</span>`; el.style.top = rest.style.top = row * STEP + 'px';
    lanes.append(rest, el);
    const run = { repo, n: opts.n ?? n, wf, need: opts.need ?? need * (.8 + Math.random() * .4), row, start, el, rest, fails: opts.fails, state: 'run' };
    runs.push(run); return run;
  }
  function finish(run) {
    run.end = run.start + run.need; run.state = run.fails ? 'bad' : 'ok'; run.el.classList.add(run.state); run.rest.remove();
    if (clock - run.end > .5) return;
    say(run.state, `${run.wf} ${run.fails ? 'failed' : 'passed'}`, `${run.repo} #${run.n}`, 'now'); news = clock;
    if (run.fails) {
      $('strong', toast).textContent = `${run.wf} failed`; $('span', toast).textContent = `${run.repo} #${run.n}`;
      toast.hidden = false; toast.run = run;
    }
  }
  function say(kind, title, what, left) {
    capsule.className = 'capsule swap ' + (kind === 'run' ? '' : kind); void capsule.offsetWidth;
    $('strong', capsule).textContent = title; $('.what', capsule).textContent = what; $('.left', capsule).textContent = left;
  }
  let speaking = null;
  function paint() {
    const width = lanes.clientWidth, x = (s) => (s - clock + BACK) / (BACK + AHEAD) * width;
    runs = runs.filter((r) => {
      if (r.state === 'run' && clock >= r.start + r.need) finish(r);
      const a = Math.max(0, x(r.start)), b = x(r.end ?? clock);
      if (b < 4) { r.el.remove(); r.rest.remove(); return false; }
      r.el.style.transform = `translateX(${a}px)`; r.el.style.width = Math.max(8, b - a) + 'px'; r.el.style.paddingInline = b - a < 30 ? '0' : '';
      if (r.state === 'run') { r.rest.style.transform = `translateX(${b}px)`; r.rest.style.width = Math.max(0, Math.min(width, x(r.start + r.need)) - b) + 'px'; }
      return true;
    });
    if (news !== null && clock - news < 2.4) return;
    news = null;
    const lead = runs.find((r) => r.state === 'run');
    if (!lead) { if (speaking !== 'quiet') { speaking = 'quiet'; say('ok', 'Nothing running', '', ''); } return; }
    if (speaking !== lead || capsule.classList.contains('ok') || capsule.classList.contains('bad')) { speaking = lead; say('run', lead.wf, `${lead.repo} #${lead.n}`, ''); }
    const left = Math.max(1, Math.round((lead.start + lead.need - clock) * 17)), m = Math.floor(left / 60);
    $('.left', capsule).textContent = `about ${m ? m + 'm ' : ''}${left % 60}s left`;
    $('i', capsule).style.transform = `scaleX(${Math.min(1, (clock - lead.start) / lead.need)})`;
  }
  let nextOne = 3;
  function tick(now) {
    if (!active) return;
    clock += Math.min(.1, (now - before) / 1000); before = now;
    if (clock > nextOne) { nextOne = clock + 3.4 + Math.random() * 2.5; if (runs.filter((r) => r.state === 'run').length < 4) add(clock); }
    paint(); requestAnimationFrame(tick);
  }
  // A few finished ones, so the strip is never empty.
  [[-39, 0], [-34, 0], [-27, 1], [-22, 0], [-15, 0], [-9, 0], [-4, 0]].forEach(([s, bad]) => add(s, { fails: !!bad }));
  paint(); toast.hidden = true; news = null; speaking = null; paint();

  new IntersectionObserver(([e]) => {
    const go = e.isIntersecting && !frozen;
    if (go && !active) { active = true; before = performance.now(); requestAnimationFrame(tick); }
    if (!go) active = false;
  }).observe(strip);

  // With Reduce Motion on, a press moves time forward in one step instead.
  const step = (s) => { if (frozen) { clock += s; paint(); } };
  $('#start').addEventListener('click', () => { add(clock); step(3); });
  $('#break').addEventListener('click', () => {
    toast.hidden = true;
    const live = runs.filter((r) => r.state === 'run' && !r.fails).pop() ?? add(clock);
    if (live) { live.fails = true; live.need = Math.max(1.2, clock - live.start + 1); }
    step(1.4);
  });
  $('button', toast).addEventListener('click', () => {
    const old = toast.run; toast.hidden = true;
    turn = WORK.findIndex((w) => w[0] === old.repo && w[1] === old.n); if (turn < 0) turn = 0;
    add(clock, { need: 5 }); step(3);
  });
  addEventListener('resize', paint);

  // Insights: each setting flips once, top to bottom, when the list comes into view.
  const checks = $$('.checks li');
  checks.forEach((li) => { const b = $('b', li); b.innerHTML = `<i>${b.textContent}</i>`; });
  if (!still.matches) {
    checks.forEach((li) => li.classList.add('before'));
    const watch = new IntersectionObserver(([e]) => {
      if (!e.isIntersecting) return;
      checks.forEach((li, i) => setTimeout(() => li.classList.remove('before'), 500 + i * 260)); watch.disconnect();
    }, { threshold: .45 });
    watch.observe($('.checks'));
  }
})();
