// A sign that fills the screen: Be right back, your own words, or a picture.
// The first touch only takes it down. The Car Thing remembers it, so it stays while your Mac sleeps.
const Sign = (() => {
  const ICONS = { cup: "M4 8h12v7a5 5 0 0 1-5 5H9a5 5 0 0 1-5-5zM16 10h2a2.500 2.500 0 0 1 0 5h-2M8 2v3M12 2v3", bag: "M3 8h18v12H3zM8.500 8V5h7v3M3 13h18",
    moon: "M19.500 14.500A8.500 8.500 0 1 1 9.500 4.500a7 7 0 0 0 10 10z", door: "M6 21V3h12v18M3.500 21h17M14.500 12v.5", lock: "M5 11h14v10H5zM8 11V7.500a4 4 0 0 1 8 0V11" };
  // Letters drawn as one bent tube: [path, width], 100 high.
  const TUBES = {J:["M46 0V70A23 28 0 0 1 0 72",46],M:["M0 100V0L41 66L82 0V100",82],Q:["M0 50A45 50 0 1 1 90 50A45 50 0 1 1 0 50ZM58 70L88 104",90],V:["M0 0L36 100L72 0",72],W:["M0 0L27 100L54 14L81 100L108 0",108],X:["M0 0L64 100M64 0L0 100",64],Y:["M0 0L34 50L68 0M34 50V100",68],Z:["M0 0H62L0 100H64",64],
    0:["M0 50A32 50 0 1 1 64 50A32 50 0 1 1 0 50Z",64],1:["M0 20L24 0V100",24],2:["M2 26C4 -10 60 -8 60 28C60 52 20 70 0 100H62",62],3:["M2 14C16 -8 58 -4 58 24C58 40 44 47 26 47C46 47 62 56 62 74C62 106 12 108 0 84",62],4:["M50 100V0L0 70H66",66],5:["M56 0H10L5 44C24 32 62 38 62 68C62 104 14 108 0 86",62],6:["M52 0C20 18 0 44 0 68A31 32 0 1 0 62 68A31 31 0 0 0 2 58",62],7:["M0 0H60L20 100",60],8:["M31 46A24 23 0 1 1 31.100 46A31 27 0 1 1 31 46Z",62],9:["M10 100C42 82 62 56 62 32A31 32 0 1 0 0 32A31 31 0 0 0 60 42",62],
    A:["M0 100L36 0L72 100M13 64H59",72],B:["M0 0V100H35A27 27 0 0 0 35 46H0M0 0H31A23 23 0 0 1 31 46",62],C:["M79.600 18A45 50 0 1 0 79.600 82",80],D:["M0 0V100H26A50 50 0 0 0 26 0Z",76],E:["M58 0H0V100H58M0 48H50",58],F:["M56 0H0V100M0 48H48",56],G:["M79.600 18A45 50 0 1 0 90 55H56",90],H:["M0 0V100M66 0V100M0 48H66",66],I:["M0 0V100",0],K:["M0 0V100M58 0L0 60M21 40L60 100",60],L:["M0 0V100H52",52],N:["M0 100V0L66 100V0",66],O:["M0 50A45 50 0 1 1 90 50A45 50 0 1 1 0 50Z",90],P:["M0 100V0H34A27 27 0 0 1 34 54H0",61],R:["M0 100V0H34A27 27 0 0 1 34 54H0M32 54L62 100",62],S:["M60 18C54 -6 4 -6 4 26C4 56 62 42 62 74C62 108 6 106 0 82",62],T:["M0 0H68M34 0V100",68],U:["M0 0V66A33 34 0 0 0 66 66V0",66],".":["M0 97V100",0],",":["M6 94L0 112",6],"!":["M0 0V66M0 97V100",0],"?":["M0 22C4 -8 56 -8 56 26C56 50 27 46 27 68M27 97V100",56],"'":["M0 0V22",0],"-":["M0 54H34",34],":":["M0 34V37M0 90V93",0],"/":["M0 104L44 -4",44],"&":["M74 100L16 34C4 16 16 0 30 0C48 0 54 24 34 38C-8 60 -4 100 28 100C52 100 66 78 70 56",74],"+":["M0 54H52M26 28V80",52]};
  const GAP = 30, SPACE = 46, LEAD = 1.34;
  const plain = t => t.normalize("NFD").replace(/[\u0300-\u036f]/g, "").replace(/[\u2018\u2019]/g, "'").replace(/[\u2010-\u2015]/g, "-").toUpperCase();
  const canBend = t => [...t].every(c => c === " " || TUBES[c]);
  const long = l => [...l].reduce((w, c) => w + (c === " " ? SPACE : TUBES[c][1] + GAP), -GAP);
  const el = id => document.getElementById(id), pen = document.createElement("canvas").getContext("2d");
  let now = null, gone = +localStorage.getItem("sign.gone") || 0, quiet = 0, drawn = "";

  // Every way to break the words into up to three lines; the one with the largest letters wins,
  // and between equals the one that breaks later: "Be right / back".
  function fit(text, width, height, max, tubes) {
    const cjk = !/\s/.test(text) && /[\u3000-\u9fff\uac00-\ud7af]/.test(text), parts = cjk ? [...text] : text.split(/\s+/), glue = cjk ? "" : " ";
    pen.font = `800 100px ${getComputedStyle(document.body).fontFamily}`;
    let best = { size: 0, lines: [text] };
    const take = lines => {
      const wide = Math.max(...lines.map(l => tubes ? long(l) : pen.measureText(l).width - 3 * l.length)),
        size = Math.min(max, 100 * width / wide, height / (tubes ? lines.length * LEAD - LEAD + 1 : lines.length * .98));
      if (size > best.size + 1 || size > best.size - 1 && lines.length === best.lines.length) best = { size, lines };
    };
    const n = parts.length, line = (a, b) => parts.slice(a, b).join(glue);
    take([text]);
    for (let i = 1; i < n; i++) { take([line(0, i), line(i, n)]); for (let j = i + 1; j < n; j++) take([line(0, i), line(i, j), line(j, n)]); }
    return best;
  }
  // The glow is a picture of its own that only fades, so it is blurred once and not at every step.
  function bend(f) {
    const k = f.size / 100, thin = f.size < 80 ? .72 : 1, w = Math.max(...f.lines.map(long)), h = 100 * (f.lines.length * LEAD - LEAD + 1);
    let d = "";
    f.lines.forEach((l, i) => { let x = 0; for (const c of l) { if (c === " ") { x += SPACE; continue; } d += `<path transform="translate(${x} ${i * 100 * LEAD})" d="${TUBES[c][0]}"/>`; x += TUBES[c][1] + GAP; } });
    const svg = (name, lines) => `<svg class="${name}" width="${w * k}" height="${h * k}" viewBox="0 0 ${w} ${h}">${lines.map(([color, wide]) => `<g stroke="${color}" stroke-width="${wide * thin / k}">${d}</g>`).join("")}</svg>`;
    return svg("glow", [["var(--s)", 20]]) + svg("tube", [["var(--s)", 12], ["#fff", 5]]);
  }
  function draw() {
    const key = JSON.stringify(now && { ...now, ends: 0 });
    if (key === drawn) return;
    drawn = key;
    document.body.classList.toggle("signed", !!now);
    el("sign").hidden = !now;
    landing();
    if (!now) return;
    const s = now, pic = s.pic && !s.wait, words = s.pic && s.wait ? "Picture on its way" : s.words || "";
    const lit = !pic && s.style !== "glass", caps = plain(words), tubes = lit && !!words && canBend(caps);
    el("sign").className = pic ? "pic" : lit ? tubes ? "lit bent" : "lit" : "";
    el("sign").style.setProperty("--s", /^#[0-9a-f]{6}$/i.test(s.color || "") ? s.color : "#3a3f4b");
    if (pic) el("signpic").src = "/pic/" + s.pic; else el("signpic").removeAttribute("src");
    Sky.hold(!!pic);
    const f = tubes ? fit(caps, 630, 240, 170, true) : words ? fit(words, pic ? 712 : 650, pic ? 150 : 270, pic ? 74 : words.length > 7 ? 146 : 200) : { size: 0, lines: [] };
    el("signwords").style.fontSize = f.size.toFixed(1) + "px";
    if (tubes) { el("signwords").innerHTML = bend(f); el("signwords").setAttribute("aria-label", words); }
    else el("signwords").replaceChildren(...f.lines.map(l => { const d = document.createElement("div"); d.textContent = l; return d; }));
    el("signicon").firstElementChild.setAttribute("d", ICONS[s.icon] || "");
    el("signicon").style.display = ICONS[s.icon] ? "" : "none";
    el("signsub").textContent = s.pic ? "" : s.sub || "";
    el("signfoot").style.display = !s.pic && (s.sub || ICONS[s.icon]) ? "" : "none";
  }
  function tell(n) { fetch("/do/unsign?n=" + n, { method: "POST" }).catch(e => console.error(e)); }
  function keep() { now ? localStorage.setItem("sign", JSON.stringify(now)) : localStorage.removeItem("sign"); }
  function down() {
    localStorage.setItem("sign.gone", gone = now.n);
    tell(now.n);
    now = null; keep(); Sky.hold(false); draw();
    quiet = Date.now() + 700;
  }
  // A new state from the Mac. Without a link there is no news, so the sign stays.
  function state(m) {
    if (!m.link) { el("signdot").hidden = true; return; }
    const s = m.sign && m.sign.n ? { ...m.sign } : null;
    if (s && s.left >= 0) { s.ends = Date.now() + s.left; delete s.left; }
    if (s && s.n === gone) { tell(s.n); return; }        // taken down here while the Mac was away
    if (!s) Sky.hold(false);
    now = s; keep(); draw();
    el("signdot").hidden = !s || s.id === "dnd" || !(m.busy === "needs" || (m.asks || []).length);
  }
  // Ends by itself, also while the Mac sleeps. A long timer would overflow, so look every second.
  function tick() { if (now && now.ends && Date.now() >= now.ends) down(); }
  setInterval(tick, 1000);
  // While a sign shows, and for a moment after, nothing you touch reaches the buttons.
  for (const t of ["pointerdown", "pointermove", "pointerup", "click", "wheel", "keydown", "keyup"]) addEventListener(t, e => {
    if (!now && Date.now() > quiet) return;
    e.stopImmediatePropagation();
    if (e.cancelable) e.preventDefault();
    if (now) { if (t === "pointerdown" || t === "keydown" || t === "wheel" && (e.deltaX || e.deltaY)) down(); }
    else if (t === "wheel") quiet = Math.max(quiet, Date.now() + 300);
  }, { capture: true, passive: false });
  return { state, get on() { return !!now; }, start() { try { now = JSON.parse(localStorage.getItem("sign")); } catch (e) { console.error(e); } if (now) { draw(); tick(); } } };
})();
