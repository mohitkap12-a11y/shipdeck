// The hero: builds come down as cargo, turn green when they pass, and the full ship leaves.
(() => {
  const canvas = document.getElementById('harbor');
  const c = canvas.getContext('2d');
  const still = matchMedia('(prefers-reduced-motion: reduce)');
  const button = document.getElementById('pause');

  // Cargo, bottom deck first. x and w in the ship's own units.
  const LOAD = [
    { x: 0, w: 196, row: 0, name: 'wake-reconnect' }, { x: 206, w: 128, row: 0, name: 'av1-hero' }, { x: 344, w: 146, row: 0, name: 'log-stream' },
    { x: 0, w: 162, row: 1, name: 'pane-resize', fails: true }, { x: 172, w: 176, row: 1, name: 'berth-filter' },
    { x: 0, w: 188, row: 2, name: 'restore-tabs' },
  ];
  const H = 62, GAP = 8, DECK = -6, EVERY = 1.25, FALL = 1.7;
  const LOADED = LOAD.length * EVERY + FALL + 2.6, LEAVE = 4.2, ARRIVE = 2.6, LOOP = ARRIVE + LOADED + LEAVE;
  const COLORS = { run: ['#f2c14b', '#d9971e'], ok: ['#56d364', '#2ea043'], bad: ['#ff7b72', '#da3633'] };

  let W = 0, HH = 0, ratio = 1, time = 0, last = 0, playing = false, onScreen = true, paused = false;
  const clamp = (v, a = 0, b = 1) => Math.min(b, Math.max(a, v));
  const out = (t) => 1 - Math.pow(1 - clamp(t), 3);
  const inOut = (t) => { t = clamp(t); return t < .5 ? 4 * t * t * t : 1 - Math.pow(-2 * t + 2, 3) / 2; };

  function size() {
    const box = canvas.getBoundingClientRect();
    ratio = Math.min(devicePixelRatio || 1, 2);
    W = box.width; HH = box.height;
    canvas.width = Math.round(W * ratio); canvas.height = Math.round(HH * ratio);
    draw();
  }

  function rounded(x, y, w, h, r) { c.beginPath(); c.roundRect(x, y, w, h, r); }

  function wave(y, amp, length, shift, fill, crest) {
    c.beginPath(); c.moveTo(0, HH);
    for (let x = 0; x <= W + 12; x += 12) c.lineTo(x, y + Math.sin((x + shift) / length) * amp + Math.sin((x - shift * .6) / (length * 2.3)) * amp * .6);
    c.lineTo(W + 12, HH); c.closePath(); c.fillStyle = fill; c.fill();
    if (!crest) return;
    c.beginPath();
    for (let x = 0; x <= W + 12; x += 12) c.lineTo(x, y + Math.sin((x + shift) / length) * amp + Math.sin((x - shift * .6) / (length * 2.3)) * amp * .6);
    c.strokeStyle = crest; c.lineWidth = 2; c.stroke();
  }

  function box(b, t, i) {
    // t: seconds since this one was let down
    const land = out(t / FALL), rest = { x: b.x, y: DECK - (b.row + 1) * (H + GAP) + GAP };
    if (t < 0) return;
    const y = rest.y - (1 - land) * 760, settle = t > FALL ? Math.exp(-(t - FALL) * 7) * Math.sin((t - FALL) * 26) * 5 : 0;
    let state = 'run', fill = clamp(t / (FALL + .35)), nudge = 0;
    if (b.fails) {
      const s = t - FALL - .35;
      if (s > 0 && s < 1.5) { state = 'bad'; fill = 1; nudge = s < .45 ? Math.sin(s * 42) * 7 * (1 - s / .45) : 0; }
      else if (s >= 1.5) { fill = clamp((s - 1.5) / 1.5); state = fill < 1 ? 'run' : 'ok'; }
    } else if (t > FALL + .35) state = 'ok';

    c.save(); c.translate(rest.x + nudge, y + settle);
    if (land < .995) {
      c.strokeStyle = 'rgba(203,217,230,.55)'; c.lineWidth = 2;
      c.beginPath(); c.moveTo(18, 0); c.lineTo(b.w / 2, -46); c.lineTo(b.w - 18, 0); c.moveTo(b.w / 2, -46); c.lineTo(b.w / 2, W < 720 ? -120 : -1400); c.stroke();
    }
    rounded(0, 0, b.w, H, 13); c.save(); c.clip();
    c.fillStyle = '#1d3347'; c.fillRect(0, 0, b.w, H);
    const g = c.createLinearGradient(0, 0, 0, H); g.addColorStop(0, COLORS[state][0]); g.addColorStop(1, COLORS[state][1]);
    c.fillStyle = g; c.fillRect(0, 0, b.w * fill, H);
    if (state === 'run') { c.fillStyle = '#fff1c9'; c.fillRect(b.w * fill - 7, 0, 7, H); }
    c.restore();
    c.fillStyle = state === 'run' && fill < .75 ? '#f2f6fa' : '#08131d';
    if (state === 'run' && fill < .75) { c.shadowColor = '#000a'; c.shadowBlur = 5; }
    c.font = '640 18px Archivo, system-ui, sans-serif'; c.textBaseline = 'middle';
    c.fillText(b.name, 16, H / 2 + 1); c.restore();
  }

  function ship(at) {
    c.save();
    c.fillStyle = 'rgba(4,14,24,.35)'; c.beginPath(); c.ellipse(300, 236, 330, 16, 0, 0, 7); c.fill();
    LOAD.forEach((b, i) => box(b, at - ARRIVE - i * EVERY, i));
    const g = c.createLinearGradient(0, 0, 0, 230); g.addColorStop(0, '#ffffff'); g.addColorStop(1, '#c3d1de');
    c.beginPath(); c.moveTo(-72, 0); c.lineTo(664, 0); c.quadraticCurveTo(684, 0, 676, 20); c.bezierCurveTo(630, 130, 566, 262, 420, 262); c.lineTo(38, 262);
    c.bezierCurveTo(-34, 262, -72, 200, -92, 22); c.quadraticCurveTo(-94, 0, -72, 0); c.closePath(); c.fillStyle = g; c.fill();
    c.save(); c.clip(); c.fillStyle = '#da3633'; c.fillRect(-100, 56, 800, 46);
    c.fillStyle = '#16304c'; c.font = '700 40px Archivo, system-ui, sans-serif';
    if ('fontStretch' in c) c.fontStretch = 'expanded';
    c.textBaseline = 'alphabetic'; c.fillText('SHIPDECK', -26, 152); c.restore();
    c.restore();
  }

  function draw() {
    const t = time % LOOP;
    c.setTransform(ratio, 0, 0, ratio, 0, 0); c.clearRect(0, 0, W, HH);
    const narrow = W < 720, scale = narrow ? clamp(W / 860, .42, .62) : clamp(Math.min(W / 1700, HH / 900), .5, 1.1);
    const sea = HH - (narrow ? 92 : clamp(HH * .15, 96, 150)), home = narrow ? W * .5 - 296 * scale : W - Math.max(20, (W - 1440) / 2) - 760 * scale;

    wave(sea - 26, 8, 120, time * 26, '#143a63');
    const leaving = inOut((t - ARRIVE - LOADED) / LEAVE), coming = out(t / ARRIVE);
    const x = home + (W + 200 * scale - home) * Math.pow(leaving, 1.4) - (1 - coming) * (home + 760 * scale);
    c.save();
    c.translate(x, sea - 172 * scale + Math.sin(time * 1.3) * 4);
    c.scale(scale, scale); c.rotate(Math.sin(time * .9) * .007 - Math.sin(leaving * Math.PI) * .012);
    ship(t); c.restore();
    wave(sea, 9, 96, -time * 40, '#1f6feb', 'rgba(150,200,255,.75)');
    wave(sea + 40, 10, 150, time * 22, '#1a5fcc');
  }

  function frame(now) {
    if (!playing) return;
    time += Math.min(.05, (now - last) / 1000); last = now;
    draw(); requestAnimationFrame(frame);
  }
  function update() {
    const go = !still.matches && !paused && onScreen && !document.hidden;
    if (go && !playing) { playing = true; last = performance.now(); requestAnimationFrame(frame); }
    if (!go) playing = false;
    button.hidden = still.matches;
    if (still.matches) { time = ARRIVE + LOADED - .2; draw(); }
  }
  button.addEventListener('click', () => {
    paused = !paused; button.setAttribute('aria-pressed', paused); button.textContent = paused ? 'Play animation' : 'Pause animation'; update();
  });
  new IntersectionObserver(([e]) => { onScreen = e.isIntersecting; update(); }).observe(canvas);
  document.addEventListener('visibilitychange', update);
  still.addEventListener('change', update);
  addEventListener('resize', size);
  time = 0; size(); update();
  document.fonts?.ready.then(draw);
  window.harbor = { seek(s) { paused = true; update(); time = s; draw(); }, LOOP };
})();
