// The look and feel of calls: who is talking, soft sounds, string lights, and how big each tile is.
import { h } from './lib.js';
// Measures how loud each person is, from 0 to 1. It only listens, nothing is recorded or sent.
export class Ears {
  constructor() { this.on = new Map(); }
  level(ctx, id, track) {
    let e = this.on.get(id); if (e && e.track !== track) { this.forget(id); e = null; } if (!track || !ctx) return 0;
    if (!e) { try { const src = ctx.createMediaStreamSource(new MediaStream([track])), an = ctx.createAnalyser(); an.fftSize = 512; src.connect(an); e = { track, src, an, buf: new Float32Array(512) }; this.on.set(id, e); } catch { return 0; } }
    e.an.getFloatTimeDomainData(e.buf); let s = 0; for (const v of e.buf) s += v * v; return Math.min(1, Math.sqrt(s / 512) * 7);
  }
  forget(id) { const e = this.on.get(id); if (e) { e.src.disconnect(); this.on.delete(id); } }
  stop() { for (const id of [...this.on.keys()]) this.forget(id); }
}
const TUNES = { in: [[523, 0], [784, 0.09]], out: [[659, 0], [440, 0.1]], on: [[880, 0]], off: [[587, 0]] };
export function chime(ctx, k) { if (!ctx || ctx.state !== 'running') return; for (const [f, at] of TUNES[k]) { const t = ctx.currentTime + at, o = ctx.createOscillator(), g = ctx.createGain(); o.type = 'sine'; o.frequency.value = f; g.gain.setValueAtTime(0, t); g.gain.linearRampToValueAtTime(0.055, t + 0.015); g.gain.exponentialRampToValueAtTime(0.0005, t + 0.32); o.connect(g).connect(ctx.destination); o.start(t); o.stop(t + 0.35); } }
// Warm light and a string of bulbs. Only decoration.
export function cozy() {
  const N = 23, W = 1840, y = (x) => 12 + 26 * Math.abs(Math.sin(x / W * Math.PI * 5)), pts = Array.from({ length: 93 }, (_, i) => { const x = i * W / 92; return `${i ? 'L' : 'M'}${x.toFixed(1)} ${y(x).toFixed(1)}`; }).join('');
  return h('div', { class: 'cozy', 'aria-hidden': 'true' }, h('i', { class: 'warm a' }), h('i', { class: 'warm b' }), h('svg', { viewBox: `0 0 ${W} 70`, width: W, height: 70 }, h('path', { d: pts, class: 'wire' }), Array.from({ length: N }, (_, i) => { const x = (i + 0.5) * W / N; return h('circle', { cx: x.toFixed(1), cy: (y(x) + 8).toFixed(1), r: 5.5, class: 'bulb b' + (i % 4) }); })));
}
export const mug = () => h('svg', { viewBox: '0 0 140 130', class: 'mug', 'aria-hidden': 'true' }, [44, 62, 80].map((x, i) => h('path', { class: 'steam s' + i, d: `M${x} 44c-9-9 9-15 0-25` })), h('path', { class: 'ear', d: 'M94 68h9a14 14 0 0 1 0 28h-9' }), h('path', { class: 'cup', d: 'M28 54h68v40a20 20 0 0 1-20 20H48a20 20 0 0 1-20-20z' }), h('path', { class: 'band', d: 'M28 74h68v12H28z' }), h('path', { class: 'plate', d: 'M18 120h88' }));
// Picks the biggest 16:9 size that fits everyone.
export function fit(el) {
  const W = el.clientWidth - 28, H = el.clientHeight - 24, G = 12; if (W < 50 || H < 50) return; const all = [...el.children].filter((t) => t.dataset.k), big = all.filter((t) => t.classList.contains('wide')).length, n = all.length - big; let room = H;
  if (big) { const bh = n ? Math.max(150, H * 0.74) : H, w = Math.min(W, bh / big * 16 / 9); el.style.setProperty('--bw', Math.floor(w) + 'px'); room = Math.max(84, H - bh - G); }
  let best = 0; if (big) best = Math.min(230, room * 16 / 9); else for (let c = 1; c <= n; c++) { const r = Math.ceil(n / c); best = Math.max(best, Math.min((W - G * (c - 1)) / c, (room - G * (r - 1)) / r * 16 / 9)); }
  el.style.setProperty('--tw', Math.floor(Math.min(W, 780, Math.max(big ? 130 : 156, best))) + 'px');
}
