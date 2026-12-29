// The pixel street: every company is a building, taller as its price rises.
const SCALE = 4;
const C = { sky: ['#241f2e', '#33273a', '#4b3040', '#6e3d3d', '#97503f'], far: '#2b2229', ground: '#14110f', road: '#3a332b', lit: '#f2c14e', dark: '#1d1a17', ink: '#f3ecdd' };
const WALL = { stock: ['#d97757', '#a9553a'], bond: ['#cdb98f', '#94835f'], index: ['#7fa6c4', '#567890'], broke: ['#4a443d', '#36312b'] };

const hash = (n) => {
  n = Math.imul(n ^ (n >>> 15), 0x2c1b3c6d);
  n = Math.imul(n ^ (n >>> 12), 0x297a2d39);
  return (n ^ (n >>> 15)) >>> 0;
};

function building(g, c, x, w, floor, maxH, beat) {
  const [wall, shade] = WALL[c.status === 'broke' ? 'broke' : c.kind];
  const ratio = c.status === 'broke' ? 0.3 : c.price / c.start_price;
  const h = Math.round(Math.min(maxH, Math.max(10, 20 + Math.log2(Math.max(ratio, 0.1)) * 11)));
  const box = (bx, bw, bh) => {
    const top = floor - bh;
    g.fillStyle = wall; g.fillRect(bx, top, bw, bh);
    g.fillStyle = shade; g.fillRect(bx + bw - 2, top, 2, bh);
    for (let wy = top + 3; wy < floor - 5; wy += 4) {
      for (let wx = bx + 2; wx < bx + bw - 3; wx += 3) {
        const k = hash(c.id * 7919 + wx * 131 + (floor - wy) * 17);
        const on = c.status !== 'broke' && (k + (k % 9 === 0 ? beat : 0)) % 3 > 0;
        g.fillStyle = on ? C.lit : C.dark;
        g.fillRect(wx, wy, 1, 2);
      }
    }
  };
  if (c.kind === 'bond') { // a bank: columns under a stepped roof
    g.fillStyle = shade; g.fillRect(x, floor - h, w, h);
    g.fillStyle = wall;
    for (let cx = x + 1; cx < x + w - 1; cx += 4) g.fillRect(cx, floor - h, 2, h);
    g.fillRect(x - 1, floor - h - 2, w + 2, 2);
    g.fillRect(x + 2, floor - h - 4, w - 4, 2);
    g.fillRect(x + 6, floor - h - 6, w - 12, 2);
    g.fillRect(x - 1, floor - 2, w + 2, 2);
  } else if (c.kind === 'index') { // three towers sharing one base
    const t = Math.floor(w / 3);
    box(x, t, Math.round(h * 0.7)); box(x + t, t, h); box(x + 2 * t, t, Math.round(h * 0.82));
  } else {
    box(x, w, h);
    g.fillStyle = shade; g.fillRect(x + 3, floor - h - 3, 5, 3);
    g.fillStyle = C.ink; g.fillRect(x + w - 6, floor - h - 7, 1, 7);
  }
  g.fillStyle = C.dark; g.fillRect(x + (w >> 1) - 1, floor - 4, 3, 4);
}

export function drawSkyline(canvas, companies, beat = 0) {
  const W = Math.ceil(canvas.clientWidth / SCALE);
  const H = Math.ceil(canvas.clientHeight / SCALE);
  if (!W || !H) return;
  if (canvas.width !== W) canvas.width = W;
  if (canvas.height !== H) canvas.height = H;
  const g = canvas.getContext('2d');
  const floor = H - 5;
  C.sky.forEach((s, i) => { g.fillStyle = s; g.fillRect(0, Math.floor((floor * i) / C.sky.length), W, H); });
  g.fillStyle = C.ink;
  for (let i = 0; i < W / 9; i++) {
    const k = hash(i + 1);
    if ((k + beat) % 7) g.fillRect(k % W, (k >> 8) % Math.floor(floor * 0.45), 1, 1);
  }
  const mx = Math.floor(W * 0.84);
  g.fillRect(mx + 1, 4, 5, 7); g.fillRect(mx, 5, 7, 5);
  g.fillStyle = C.far;
  for (let x = 0, i = 0; x < W; i++) {
    const k = hash(i + 500);
    const w = 7 + (k % 9);
    const h = 5 + ((k >> 6) % Math.max(4, Math.floor(floor * 0.32)));
    g.fillRect(x, floor - h, w, h);
    x += w;
  }
  g.fillStyle = C.ground; g.fillRect(0, floor, W, H - floor);
  g.fillStyle = C.road;
  for (let x = 2; x < W; x += 10) g.fillRect(x, floor + 3, 5, 1);

  const lot = 26;
  const fit = Math.max(1, Math.floor((W - 4) / lot));
  const shown = companies.slice(0, fit);
  const used = Math.max(shown.length, Math.min(fit, 3));
  let x = Math.floor((W - used * lot) / 2) + 2;
  for (let i = 0; i < used; i++, x += lot) {
    if (shown[i]) building(g, shown[i], x, 21, floor, floor - 9, beat);
    else { // an empty lot with a signpost
      g.fillStyle = C.road; g.fillRect(x, floor - 1, 21, 1);
      g.fillStyle = '#94835f'; g.fillRect(x + 10, floor - 8, 1, 8);
      g.fillStyle = C.ink; g.fillRect(x + 6, floor - 12, 9, 5);
      g.fillStyle = C.dark; g.fillRect(x + 8, floor - 10, 5, 1);
    }
  }
}
