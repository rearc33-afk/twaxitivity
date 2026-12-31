// Carries voices through Supabase for people whose networks don't allow a direct call. Telephone quality, and nothing is sent while nobody talks.
const RATE = 12000, BUF = 8192;
const enc = (x) => { const s = x < 0 ? 0x80 : 0, v = Math.min(1, Math.abs(x)); return s | Math.round(Math.log(1 + 255 * v) / Math.log(256) * 127); }, dec = (b) => { const v = ((256 ** ((b & 127) / 127)) - 1) / 255; return b & 128 ? -v : v; };
export class Voice {
  constructor(out) { this.out = out; this.next = new Map(); this.talk = new Map(); this.heard = 0; this.pack = 1; }
  // Has to run during a click, or browsers keep the sound off.
  wake() { try { this.ctx ??= new AudioContext(); this.ctx.resume(); } catch { /* no sound on this device */ } }
  send(track) {
    if (track === this.track) return; this.src?.disconnect(); this.node?.disconnect(); this.src = this.node = null; this.track = track; if (!track || !this.ctx) return;
    this.src = this.ctx.createMediaStreamSource(new MediaStream([track])); this.node = this.ctx.createScriptProcessor(BUF, 1, 1); let loud = 0, bag = [], held = 0; const flush = () => { if (!bag.length) return; let s = ''; for (const v of bag) s += String.fromCharCode(v); bag = []; held = 0; this.out(btoa(s)); }, step = this.ctx.sampleRate / RATE; let at = 0;
    this.node.onaudioprocess = (e) => {
      const a = e.inputBuffer.getChannelData(0); let sum = 0; for (let i = 0; i < a.length; i += 4) sum += a[i] * a[i]; if (Math.sqrt(sum / (a.length / 4)) > 0.006) loud = 4; else if (--loud <= 0) { at = 0; flush(); return; }
      for (; at + step <= a.length; at += step) { let v = 0, n = 0; for (let i = Math.floor(at); i < at + step && i < a.length; i++) { v += a[i]; n++; } bag.push(enc(v / n)); } at = 0; if (++held >= this.pack) flush();
    }; this.src.connect(this.node); this.node.connect(this.ctx.destination);
  }
  play(id, d) {
    if (!this.ctx || typeof d !== 'string' || d.length > 8000) return; let s; try { s = atob(d); } catch { return; } if (!s.length) return; const buf = this.ctx.createBuffer(1, s.length, RATE), a = buf.getChannelData(0); let peak = 0; for (let i = 0; i < s.length; i++) { a[i] = dec(s.charCodeAt(i)); peak = Math.max(peak, Math.abs(a[i])); }
    const now = this.ctx.currentTime; let t = this.next.get(id) || 0; if (t < now) t = now + 0.15; if (t > now + 1.2) return; // Too far behind: skip, so nobody hears old news.
    const q = this.ctx.createBufferSource(); q.buffer = buf; q.connect(this.ctx.destination); q.start(t); this.next.set(id, t + buf.duration); this.talk.set(id, Date.now() + (t - now + buf.duration) * 1000); this.heard = Math.max(this.heard, peak);
  }
  forget(id) { this.next.delete(id); this.talk.delete(id); }
  stop() { this.send(null); this.next.clear(); this.talk.clear(); }
}
