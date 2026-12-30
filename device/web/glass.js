// Builds the lens shapes for the Glass design. Each one bends what is behind it near its edge,
// like the rounded rim of a thick piece of glass.
function makeLenses() {
  const NS = "http://www.w3.org/2000/svg", svg = document.createElementNS(NS, "svg");
  svg.setAttribute("style", "position:absolute;width:0;height:0");
  // name: width, height, corner radius, rim width, how far it bends
  const shapes = { key: [178, 214, 52, 30, 46], panel: [768, 140, 52, 28, 44] };
  for (const [name, [w, h, r, rim, bend]] of Object.entries(shapes)) {
    const c = document.createElement("canvas"), g = (c.width = w, c.height = h, c.getContext("2d")), d = g.createImageData(w, h);
    for (let y = 0; y < h; y++) for (let x = 0; x < w; x++) {
      const px = x + .5 - w / 2, py = y + .5 - h / 2, qx = Math.abs(px) - (w / 2 - r), qy = Math.abs(py) - (h / 2 - r);
      let nx, ny, inside;                       // direction to the nearest edge, and distance to it
      if (qx > 0 && qy > 0) { const l = Math.hypot(qx, qy); nx = qx / l * Math.sign(px); ny = qy / l * Math.sign(py); inside = r - l; }
      else if (qx > qy) { nx = Math.sign(px); ny = 0; inside = r - qx; }
      else { nx = 0; ny = Math.sign(py); inside = r - qy; }
      const k = Math.max(0, 1 - Math.max(0, inside) / rim), f = k * k, i = (y * w + x) * 4;
      d.data[i] = 128 - 127 * nx * f; d.data[i + 1] = 128 - 127 * ny * f; d.data[i + 2] = 128; d.data[i + 3] = 255;
    }
    g.putImageData(d, 0, 0);
    svg.insertAdjacentHTML("beforeend", `<filter id="lens-${name}" filterUnits="userSpaceOnUse" x="0" y="0" width="${w}" height="${h}" color-interpolation-filters="sRGB">
      <feImage href="${c.toDataURL()}" x="0" y="0" width="${w}" height="${h}" preserveAspectRatio="none" result="m"/>
      <feDisplacementMap in="SourceGraphic" in2="m" scale="${bend * 2}" xChannelSelector="R" yChannelSelector="G"/></filter>`);
  }
  document.body.append(svg);
}
