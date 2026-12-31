// Keeps a live channel open through short network drops, and counts messages so nobody gets cut off.
// Supabase's free plan carries about 100 messages a second for everybody together, and disconnects people above that.
import { sb } from './lib.js';
export const BUDGET = 45; // Messages a second one game or call may use. Each one counts once for everyone who gets it.
// How long to wait between updates when `talkers` people send to `n` people through Supabase.
export const pace = (talkers, n, min = 140, max = 900) => Math.min(max, Math.max(min, talkers * n * 1000 / BUDGET));
export class Steady {
  // wire(channel): add listeners. on(state): 'up' each time it is connected, 'down' when it is not.
  constructor(name, config, wire, on) { Object.assign(this, { name, config, wire, on }); this.up = false; this.wait = 1500; this.make(); }
  make() {
    const ch = (this.ch = sb.channel(this.name, { config: this.config })); this.wire(ch); ch.subscribe((st) => { if (this.ch !== ch || this.shut) return; if (st === 'SUBSCRIBED') { this.up = true; this.wait = 1500; clearTimeout(this.t); this.t = 0; this.on('up'); } else { const was = this.up; this.up = false; this.on(was ? 'down' : 'wait'); this.again(); } });
  }
  // The library tries to come back by itself. If it can't, start over with a new channel.
  again() { if (!this.t && !this.shut) this.t = setTimeout(async () => { this.t = 0; if (this.up || this.shut) return; this.wait = Math.min(15000, this.wait * 1.6); const old = this.ch; this.ch = null; await sb.removeChannel(old).catch(() => {}); await sb.realtime.setAuth().catch(() => {}); if (this.shut) return; this.make(); this.again(); }, this.wait + 3500); }
  // Only while connected: otherwise the library would send every message as a slow web request.
  send(event, payload) { if (this.up) this.ch.send({ type: 'broadcast', event, payload }); return this.up; }
  // Introductions between browsers: everything from one short moment goes out as a single message. n: how many people are here.
  post(item, n) { (this.box ??= []).push(item); if (this.mail) return; const gap = Math.min(1200, Math.max(40, n * n * 1000 / 45)), rest = gap - (Date.now() - (this.mailed || 0)); this.mail = setTimeout(() => { this.mail = 0; if (!this.box.length || this.shut) return; this.mailed = Date.now(); if (this.up) this.send('s', { l: this.box.splice(0, 40) }); else this.box.length = 0; }, Math.max(30, rest)); }
  close() { this.shut = true; this.up = false; clearTimeout(this.t); if (this.ch) sb.removeChannel(this.ch).catch(() => {}); this.ch = null; }
}
// Collects network addresses for a moment, so they go out as one message instead of ten.
export function iceBatch(send) { let l = [], t = 0; return (c) => { l.push(c.toJSON()); t ||= setTimeout(() => { t = 0; send(l.splice(0)); }, 250); }; }
// Waits for a step, but never longer than this, so one stuck step can't hold up the rest.
export const upTo = (p, ms = 4000) => Promise.race([p, new Promise((ok) => setTimeout(ok, ms))]);
export const addIce = async (pc, d) => { for (const c of Array.isArray(d) ? d : [d]) await pc.addIceCandidate(c).catch(() => {}); };
