// Draws moving weather over the still sky picture. Works for any scene name from the Mac.
const Sky = (() => {
  const W = 800, H = 480, FRAME = 1000 / 30, rnd = (a, b) => a + Math.random() * (b - a);
  let x, kind = "", day = true, clouds = [], drops = [], flakes = [], stars = [], splashes = [], sprite, glow;
  let floor = 314, before = 0, flash = 0, nextFlash = 0, bolt = [], shooting = null, nextShoot = 0, running = false, frames = 0, still = 0, held = false;

  function soft(w, h, draw) { const c = document.createElement("canvas"); c.width = w; c.height = h; draw(c.getContext("2d")); return c; }
  function makeCloud(color) {
    return soft(420, 200, g => {
      for (let i = 0; i < 16; i++) {
        const cx = rnd(110, 310), cy = 100 + rnd(-18, 26), r = rnd(40, 78), q = g.createRadialGradient(cx, cy, 0, cx, cy, r);
        q.addColorStop(0, `rgba(${color},.34)`); q.addColorStop(1, `rgba(${color},0)`);
        g.fillStyle = q; g.fillRect(0, 0, 420, 200);
      }
    });
  }
  // Fog: three seamless layers of mist sliding at different speeds, thickening and thinning.
  let mist = [], hills = null, halo = null;
  let sunny = null, sun = [400, 26], motes = [], birds = null, nextBirds = 0;
  function makeMist(color, n, seedY) {
    return soft(1200, 320, g => {
      for (let i = 0; i < n; i++) {
        const bank = [120, 420, 640, 1010][i % 4], cx = bank + rnd(-150, 150), cy = 160 + rnd(-1, 1) * seedY, rx = rnd(80, 190), ry = rnd(26, 64), a = rnd(.12, .3);
        for (const off of [-1200, 0, 1200]) {           // wrap round so the edges join
          g.save(); g.translate(cx + off, cy); g.scale(rx / 100, ry / 100);
          const q = g.createRadialGradient(0, 0, 0, 0, 0, 100);
          q.addColorStop(0, `rgba(${color},${a})`); q.addColorStop(1, `rgba(${color},0)`);
          g.fillStyle = q; g.fillRect(-100, -100, 200, 200); g.restore();
        }
      }
    });
  }
  function makeHills() {
    const ridge = (g, base, wave, tree, color) => {
      g.fillStyle = color; g.beginPath(); g.moveTo(0, H);
      for (let px = 0; px <= W; px += 4) g.lineTo(px, base + Math.sin(px / 130 + base) * wave + Math.sin(px / 47) * wave * .3);
      g.lineTo(W, H); g.fill();
      for (let px = -10; px < W + 10; px += rnd(9, 24)) {
        const y = base + Math.sin(px / 130 + base) * wave + Math.sin(px / 47) * wave * .3 + 6, h = rnd(.6, 1.25) * tree, w = h * .36;
        for (let k = 0; k < 3; k++) { const t = y - h + k * h * .24; g.beginPath(); g.moveTo(px, t); g.lineTo(px - w * (.45 + k * .28), t + h * .46); g.lineTo(px + w * (.45 + k * .28), t + h * .46); g.fill(); }
      }
    };
    const c = day ? kind === "fog" ? ["rgba(92,110,120,.42)", "rgba(66,84,94,.62)"] : ["rgba(74,140,140,.7)", "rgba(20,88,72,.9)"] : kind === "fog" ? ["rgba(44,54,68,.6)", "rgba(20,27,37,.72)"] : ["rgba(16,24,58,.75)", "rgba(6,10,28,.92)"];
    // On sunny days the trees are lower, leaving room for the sun.
    const low = day && kind !== "fog";
    return low ? [soft(W, H, g => ridge(g, 306, 8, 24, c[0])), soft(W, H, g => ridge(g, 338, 7, 40, c[1]))]
      : [soft(W, H, g => ridge(g, 262, 16, 44, c[0])), soft(W, H, g => ridge(g, 322, 13, 78, c[1]))];
  }
  function drawFog(dt, t) {
    const lay = (m, k) => {
      m.x = (m.x + m.v * dt) % 1200; if (m.x < 0) m.x += 1200;
      x.globalAlpha = m.a * (.72 + .28 * Math.sin(t * m.f + k * 2));
      const y = m.y + 14 * Math.sin(t * .35 + k);
      x.drawImage(m.pic, m.x - 1200, y, 1200, m.h); x.drawImage(m.pic, m.x, y, 1200, m.h);
    };
    if (hills) { x.globalAlpha = 1; x.drawImage(hills[0], 0, 0); }
    lay(mist[0], 0); lay(mist[1], 1);
    if (hills) { x.globalAlpha = 1; x.drawImage(hills[1], 0, 0); }
    lay(mist[2], 2); lay(mist[3], 3);
    x.globalAlpha = 1;
  }
  function set(scene) {
    const [k, t] = scene.split("-");
    kind = k; day = t !== "night";
    clouds = []; drops = []; flakes = []; stars = []; splashes = []; flash = 0; shooting = null;
    const n = { partly: 4, cloudy: 8, fog: 7, rain: 6, snow: 5, storm: 8 }[k] || 0;
    const dayColor = { partly: "255,255,255", cloudy: "232,238,243", fog: "240,243,245", rain: "176,193,206", snow: "240,245,250", storm: "122,124,150" };
    const nightColor = { partly: "120,132,176", cloudy: "104,114,134", fog: "138,147,157", rain: "78,96,116", snow: "128,142,174", storm: "76,74,108" };
    if (n) sprite = makeCloud((day ? dayColor : nightColor)[k]);
    for (let i = 0; i < n; i++) clouds.push({ x: rnd(-300, W), y: k === "fog" ? rnd(-60, 380) : rnd(-90, 210), s: rnd(.9, 1.7), v: rnd(7, 20) * (k === "storm" ? 2 : 1), wide: k === "fog" ? 2.2 : 1 });
    if (k === "rain" || k === "storm") for (let i = 0; i < (k === "storm" ? 150 : 110); i++) { const z = Math.random(); drops.push({ x: rnd(0, W + 120), y: rnd(-H, H), z, v: 520 + 520 * z, l: 14 + 22 * z }); }
    if (k === "snow") for (let i = 0; i < 100; i++) { const z = Math.random(); flakes.push({ x: rnd(0, W), y: rnd(-H, H), z, r: 1.4 + 3.4 * z, v: 26 + 52 * z, a: rnd(0, 6.3) }); }
    if (!day && (k === "clear" || k === "partly")) for (let i = 0; i < 46; i++) stars.push({ x: rnd(0, W), y: rnd(0, H), r: rnd(.8, 2.2), a: rnd(0, 6.3), v: rnd(.8, 2.4) });
    if (day && (k === "clear" || k === "partly")) glow = soft(700, 700, g => {
      g.translate(350, 350);
      for (let i = 0; i < 12; i++) { g.rotate(Math.PI / 6); const q = g.createLinearGradient(0, 0, 0, 340); q.addColorStop(0, "rgba(255,246,205,.5)"); q.addColorStop(1, "rgba(255,246,205,0)"); g.fillStyle = q; g.beginPath(); g.moveTo(-5, 0); g.lineTo(-44, 340); g.lineTo(44, 340); g.lineTo(5, 0); g.fill(); }
    });
    mist = []; hills = null; halo = null; sunny = null; sun = [400, 26]; motes = []; birds = null;
    if (day && (k === "clear" || k === "partly")) {
      hills = makeHills();
      {                    // the sun sits in the open space above the trees
        sun = [594, 254];
        sunny = soft(W, H, g => {
          const q = g.createLinearGradient(0, 0, 0, 340); q.addColorStop(0, "#1f74d6"); q.addColorStop(.55, "#5aa9ee"); q.addColorStop(1, "#cfe9fb"); g.fillStyle = q; g.fillRect(0, 0, W, H);
          const z = g.createRadialGradient(594, 254, 0, 594, 254, 300); z.addColorStop(0, "rgba(255,250,225,1)"); z.addColorStop(.09, "rgba(255,243,196,.95)"); z.addColorStop(.2, "rgba(255,232,160,.5)"); z.addColorStop(1, "rgba(255,232,160,0)"); g.fillStyle = z; g.fillRect(0, 0, W, H);
          g.fillStyle = "#fffdf0"; g.shadowColor = "#ffe48a"; g.shadowBlur = 26; g.beginPath(); g.arc(594, 254, 21, 0, 7); g.fill();
        });
      }
      if (k === "clear") { sprite = makeCloud("255,255,255"); for (let i = 0; i < 2; i++) clouds.push({ x: rnd(-200, W), y: rnd(20, 170), s: rnd(.7, 1.1), v: rnd(12, 20), wide: 1.3 }); }
      else for (const c of clouds) c.v *= 1.8;
      for (let i = 0; i < 34; i++) motes.push({ x: rnd(0, W), y: rnd(200, H), r: rnd(1, 2.6), a: rnd(0, 6.3), v: rnd(6, 16) });
      nextBirds = performance.now() + 1200;
    }
    if (k === "fog") {
      clouds = [];
      const c = day ? "244,247,249" : "150,160,172", a = makeMist(c, 60, 105), b = makeMist(c, 46, 90);
      mist = [{ pic: a, x: 0, v: 16, y: -70, h: 330, a: .9, f: .3 }, { pic: b, x: 500, v: -26, y: 110, h: 250, a: .9, f: .42 },
              { pic: a, x: 800, v: 46, y: 180, h: 230, a: .95, f: .5 }, { pic: b, x: 200, v: 74, y: 300, h: 230, a: .8, f: .37 }];
      hills = makeHills();
    }
    if (!day && (k === "clear" || k === "partly" || k === "cloudy")) {
      hills = makeHills();
      const b = makeMist("150,170,225", 40, 60);      // low moonlit mist
      mist = [{ pic: b, x: 0, v: 14, y: 90, h: 200, a: .3, f: .3 }, { pic: b, x: 600, v: -20, y: 130, h: 200, a: .3, f: .4 },
              { pic: b, x: 300, v: 32, y: 200, h: 170, a: .5, f: .5 }, { pic: b, x: 900, v: 52, y: 320, h: 180, a: .45, f: .37 }];
      for (const c of clouds) c.v *= 2.6;
      if (k !== "cloudy") { stars = []; for (let i = 0; i < 120; i++) stars.push({ x: rnd(0, W), y: rnd(0, 330), r: rnd(.7, 2.1), a: rnd(0, 6.3), v: rnd(1.4, 4), big: i < 12 }); }
      halo = k === "cloudy" ? null : soft(400, 400, g => { const q = g.createRadialGradient(200, 200, 16, 200, 200, 200); q.addColorStop(0, "rgba(214,224,255,.6)"); q.addColorStop(1, "rgba(180,196,255,0)"); g.fillStyle = q; g.fillRect(0, 0, 400, 400); });
    }
    nextFlash = performance.now() + 2500; nextShoot = performance.now() + (halo ? 1500 : 4000);
    if (kind && !running) { running = true; before = performance.now(); requestAnimationFrame(tick); }
    if (!kind && x) x.clearRect(0, 0, W, H);
  }
  function tick(now) {
    if (!kind) { running = false; return; }
    requestAnimationFrame(tick);
    if (now - before < FRAME - 4) return;
    if (held || now < still) { before = now; return; }
    const dt = Math.min(.1, (now - before) / 1000), t = now / 1000;
    before = now;
    frames++;
    x.clearRect(0, 0, W, H);
    if (sunny) { x.globalAlpha = 1; x.drawImage(sunny, 0, 0); }
    if (glow && day && (kind === "clear" || kind === "partly")) {
      x.save(); x.globalAlpha = .55 + .25 * Math.sin(t * .7); x.translate(...sun); x.rotate(t * .05); x.drawImage(glow, -350, -350); x.restore();
    }
    if (halo) { const z = 1 + .16 * Math.sin(t * .8); x.globalAlpha = .75 + .25 * Math.sin(t * .8); x.drawImage(halo, 400 - 200 * z, 50 - 200 * z, 400 * z, 400 * z); }
    x.fillStyle = "#fff";
    for (const s of stars) {
      if (halo) { s.x -= 5 * dt; if (s.x < 0) s.x += W; }          // the sky turns slowly
      if (s.big) { const l = 7 * (.5 + .5 * Math.sin(s.a + t * s.v)); x.globalAlpha = .8; x.fillRect(s.x - l, s.y - .5, 2 * l, 1); x.fillRect(s.x - .5, s.y - l, 1, 2 * l); } x.globalAlpha = .5 + .5 * Math.sin(s.a + t * s.v); x.beginPath(); x.arc(s.x, s.y, s.r, 0, 7); x.fill(); }
    if (stars.length) {
      if (!shooting && now > nextShoot) shooting = { x: rnd(120, 600), y: rnd(0, 60), life: 0 };
      if (shooting) {
        const p = shooting; p.life += dt; p.x += 520 * dt; p.y += 230 * dt;
        x.globalAlpha = Math.max(0, 1 - p.life / .9); x.strokeStyle = "#fff"; x.lineWidth = 2;
        x.beginPath(); x.moveTo(p.x, p.y); x.lineTo(p.x - 78, p.y - 34); x.stroke();
        if (p.life > .9) { shooting = null; nextShoot = now + (halo ? rnd(2500, 6000) : rnd(9000, 20000)); }
      }
    }
    x.globalAlpha = 1;
    for (const c of clouds) {
      c.x += c.v * dt; const w = 420 * c.s * c.wide;
      if (c.x > W + 20) c.x = -w;
      x.drawImage(sprite, c.x, c.y, w, 200 * c.s);
    }
    if (mist.length) drawFog(dt, t);
    if (motes.length) {
      if (!birds && now > nextBirds) birds = { x: -90, y: rnd(236, 252), n: 5 };
      if (birds) {                                      // a small flock crosses now and then
        birds.x += 62 * dt; x.globalAlpha = .75; x.strokeStyle = "#1d3b52"; x.lineWidth = 2; x.lineCap = "round"; x.beginPath();
        for (let i = 0; i < birds.n; i++) { const bx = birds.x - Math.abs(i - 2) * 17, by = birds.y + (i - 2) * 8, f = 5 * Math.sin(t * 9 + i); x.moveTo(bx - 8, by - f); x.quadraticCurveTo(bx - 3, by - 3, bx, by); x.quadraticCurveTo(bx + 3, by - 3, bx + 8, by - f); }
        x.stroke(); if (birds.x > W + 90) { birds = null; nextBirds = now + rnd(6000, 14000); }
      }
      x.globalAlpha = 1; x.drawImage(hills[0], 0, 0); x.drawImage(hills[1], 0, 0);
      x.fillStyle = "#fff6cf";
      for (const m of motes) { m.y -= m.v * dt; if (m.y < 190) m.y = H + 4; x.globalAlpha = .35 + .35 * Math.sin(m.a + t * 1.6); x.beginPath(); x.arc(m.x + 14 * Math.sin(m.a + t * .5), m.y, m.r, 0, 7); x.fill(); }
      x.globalAlpha = 1;
    }
    if (drops.length) {
      x.strokeStyle = "#fff"; x.lineCap = "round";
      for (let band = 0; band < 3; band++) {   // far, middle, near: one path each keeps it cheap
        x.globalAlpha = [.3, .5, .75][band]; x.lineWidth = [1, 1.6, 2.3][band]; x.beginPath();
        for (const d of drops) if (Math.min(2, d.z * 3 | 0) === band) {
          d.y += d.v * dt; d.x -= d.v * .16 * dt;
          if (band === 2 && !d.hit && d.y > floor && d.x > 34 && d.x < W - 34) { d.hit = true; if (splashes.length < 40) splashes.push({ x: d.x, t: 0 }); }
          if (d.y > H + 40 || d.hit) { d.y = rnd(-90, -20); d.x = rnd(0, W + 120); d.hit = false; continue; }
          x.moveTo(d.x, d.y); x.lineTo(d.x + d.l * .16, d.y - d.l);
        }
        x.stroke();
      }
      x.fillStyle = "#fff";
      splashes = splashes.filter(s => (s.t += dt) < .28);
      for (const s of splashes) { const p = s.t / .28; x.globalAlpha = .9 * (1 - p); for (const k of [-1, -.35, .45, 1]) x.fillRect(s.x + k * 15 * p, floor - 3 - 15 * p * (1 - p) * (4 - Math.abs(k)), 2.4, 2.4); }
    }
    if (flakes.length) {
      x.fillStyle = "#fff";
      for (const f of flakes) {
        f.y += f.v * dt; if (f.y > H + 8) { f.y = -8; f.x = rnd(0, W); }
        x.globalAlpha = .45 + .5 * f.z; x.beginPath(); x.arc(f.x + 16 * Math.sin(f.a + t * .8), f.y, f.r, 0, 7); x.fill();
      }
    }
    if (kind === "storm") {
      if (now > nextFlash) {
        flash = 1; nextFlash = now + rnd(7000, 16000); bolt = [[rnd(150, 650), -5]];
        while (bolt[bolt.length - 1][1] < floor - 10) { const [a, b] = bolt[bolt.length - 1]; bolt.push([a + rnd(-34, 34), b + rnd(24, 52)]); }
      }
      if (flash > 0) {   // one soft flash that fades, never a strobe
        x.globalAlpha = .3 * flash; x.fillStyle = "#e4dcff"; x.fillRect(0, 0, W, H);
        x.globalAlpha = flash; x.strokeStyle = "#fff"; x.lineWidth = 4; x.lineJoin = "round"; x.beginPath(); bolt.forEach(p => x.lineTo(...p)); x.stroke();
        flash -= dt * 1.5;
      }
    }
    x.globalAlpha = 1;
  }
  // Bending a moving sky takes all the graphics chip has, so the weather waits while you touch something.
  function rest(ms = 700) { still = Math.max(still, performance.now() + ms); }
  return { rest, hold(on) { held = on; }, attach(c) { c.width = W; c.height = H; x = c.getContext("2d"); }, set, land(y) { floor = y; }, get frames() { return frames; } };
})();
