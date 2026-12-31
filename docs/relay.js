// Live video for people whose network blocks a direct link. Real video (VP8) in small bundles through Supabase, a few messages a second.
import { ticker } from './call.js';
import { h } from './lib.js';
const b64 = (u) => { let s = ''; for (let i = 0; i < u.length; i += 8192) s += String.fromCharCode(...u.subarray(i, i + 8192)); return btoa(s); }, un64 = (s) => Uint8Array.from(atob(s), (c) => c.charCodeAt(0));
export const canSend = () => !!window.VideoEncoder && !!window.VideoFrame, canShow = () => !!window.VideoDecoder;
const WIDE = 640, FPS = 15, RATE = 320000, KEY = 3000; // KEY: a full picture at least this often, so people who join or miss a bundle can go on
export class Sender {
  // out(bundle) sends it and says if that worked. count(): how many people get each bundle.
  constructor(cap, out, count) { Object.assign(this, { cap, out, count }); this.bag = []; this.sound = []; this.n = 0; }
  start() { if (this.tick) return; this.c = h('canvas'); this.g = this.c.getContext('2d', { alpha: false }); this.sent = performance.now(); this.key = true; this.tick = ticker(1000 / FPS, () => this.frame()); }
  fresh() { this.key = true; }
  setup(w, hh) {
    try { this.enc?.close(); } catch { /* closed already */ } this.c.width = w; this.c.height = hh; this.key = true;
    const e = (this.enc = new VideoEncoder({ output: (k) => { if (this.enc !== e) return; const u = new Uint8Array(k.byteLength); k.copyTo(u); this.bag.push([k.type === 'key' ? 1 : 0, Math.round(k.timestamp / 1000), b64(u)]); }, error: () => { if (this.enc === e) this.enc = null; } })); e.configure({ codec: 'vp8', width: w, height: hh, bitrate: RATE, framerate: FPS, latencyMode: 'realtime' });
  }
  frame() {
    const v = this.cap.canvas || this.cap.sv, a = v.videoWidth || v.width, b = v.videoHeight || v.height, now = performance.now(); if (!a) return; const w = Math.min(WIDE, a) & ~1, hh = Math.round(w * b / a) & ~1; if (!this.enc || this.c.width !== w || this.c.height !== hh) this.setup(w, hh);
    if (this.enc.encodeQueueSize < 3) { this.g.drawImage(v, 0, 0, w, hh); const f = new VideoFrame(this.c, { timestamp: Math.round(now * 1000) }), key = this.key || now - (this.keyed || 0) > KEY; if (key) { this.key = false; this.keyed = now; } try { this.enc.encode(f, { keyFrame: key }); } catch { this.enc = null; } f.close(); }
    if (now - this.sent >= Math.max(250, (this.count() + 1) * 28) && (this.bag.length || this.sound.length)) { this.sent = now; if (!this.out({ n: ++this.n, w, h: hh, v: this.bag, a: this.sound })) this.key = true; this.bag = []; this.sound = []; }
  }
  stop() { this.tick?.(); this.tick = null; try { this.enc?.close(); } catch { /* closed already */ } this.enc = null; this.bag = []; this.sound = []; }
}
export class Player {
  constructor() { this.el = h('canvas', { hidden: true }); this.g = this.el.getContext('2d'); this.q = []; this.wait = true; this.shown = 0; this.lead = 320; const loop = () => { if (this.shut) return; requestAnimationFrame(loop); this.draw(); }; loop(); }
  setup() { try { this.dec?.close(); } catch { /* closed already */ } this.wait = true; const d = (this.dec = new VideoDecoder({ output: (f) => { if (this.dec !== d || this.q.length > 60) return f.close(); this.q.push(f); }, error: () => { if (this.dec === d) this.dec = null; } })); d.configure({ codec: 'vp8', optimizeForLatency: true }); }
  take(m) {
    if (this.shut || !Array.isArray(m?.v)) return; if (!this.dec) this.setup(); if (m.n !== this.last + 1) this.wait = true; this.last = m.n;
    for (const [k, t, d] of m.v.slice(0, 60)) { if (this.wait && !k) continue; this.wait = false; try { this.dec.decode(new EncodedVideoChunk({ type: k ? 'key' : 'delta', timestamp: Number(t) * 1000, data: un64(d) })); } catch { this.dec = null; this.wait = true; return; } }
  }
  // Pictures are shown at the speed they were filmed, a moment late, so bundles arriving in bursts don't make it stutter.
  draw() {
    const now = performance.now(); if (!this.q.length) return; const at = (f) => f.timestamp / 1000 + this.off; if (this.off === undefined || at(this.q[0]) < now - 700 || at(this.q[0]) > now + 1500) this.off = now + this.lead - this.q[0].timestamp / 1000;
    let f = null; while (this.q.length && at(this.q[0]) <= now) { f?.close(); f = this.q.shift(); } if (!f) return; if (this.el.width !== f.displayWidth || this.el.height !== f.displayHeight) { this.el.width = f.displayWidth; this.el.height = f.displayHeight; } this.g.drawImage(f, 0, 0); f.close(); this.el.dataset.live = ++this.shown;
  }
  close() { this.shut = true; for (const f of this.q.splice(0)) f.close(); try { this.dec?.close(); } catch { /* closed already */ } }
}
