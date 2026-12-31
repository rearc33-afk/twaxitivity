// Online play for sandboxed games. The game never touches the network: it hands messages to this page,
// which carries them between players. Supabase introduces players, then messages go straight between
// browsers (WebRTC). If a network blocks that, they go through Supabase at a slower rate.
import { sb } from './lib.js';
const ICE = [{ urls: ['stun:stun.l.google.com:19302', 'stun:stun.cloudflare.com:3478'] }], MAX = 20;
export class GameNet {
  constructor(gameId, me, post, lane = '') { this.gameId = gameId; this.lane = lane; this.post = post; this.name = me.name; this.id = me.id.slice(0, 8) + '-' + Math.random().toString(36).slice(2, 8); this.peers = new Map(); this.early = new Map(); this.t0 = Date.now(); }
  async start() { this.timer = setInterval(() => this.relay(), 160); await sb.realtime.setAuth(); for (let s = 1; s <= 5 && !this.shut; s++) if (await this.enter(s)) { this.server = s; return { id: this.id, server: s, t: this.t0 }; } throw new Error('Every server is full.'); }
  // Everyone shares server 1. Only when it is full do new players go to the next one.
  enter(s) {
    return new Promise((ok, no) => {
      const ch = sb.channel(`twax:game:${this.gameId}:${this.lane}${s}`, { config: { private: true, broadcast: { self: false }, presence: { key: this.id, enabled: true } } }); let settled = false; const t = setTimeout(() => { if (!settled) { settled = true; sb.removeChannel(ch); no(new Error("Can't connect.")); } }, 9000);
      ch.on('presence', { event: 'sync' }, () => { const all = Object.entries(ch.presenceState()).map(([id, v]) => ({ id, ...v.at(-1) })).sort((a, b) => a.t - b.t || (a.id < b.id ? -1 : 1)), mine = all.findIndex((p) => p.id === this.id); if (mine < 0) return; if (!settled) { settled = true; clearTimeout(t); if (mine >= MAX) { sb.removeChannel(ch); return ok(false); } this.ch = ch; ok(true); } this.roster(all.slice(0, MAX)); });
      ch.on('broadcast', { event: 's' }, ({ payload: m }) => { if (m?.t === this.id) this.known(m.f, () => this.signal(m).catch((e) => console.warn(e))); }).on('broadcast', { event: 'r' }, ({ payload: m }) => { if (m && m.f !== this.id && (m.t === '*' || m.t === this.id)) this.known(m.f, () => { const p = this.peers.get(m.f); if (p && !(m.t === '*' && p.fast?.readyState === 'open')) for (const d of m.l || [m.d]) this.post({ ev: 'message', id: m.f, data: d }); }); });
      ch.subscribe((st) => { if (st === 'SUBSCRIBED') ch.track({ name: this.name, t: this.t0 }); if ((st === 'CHANNEL_ERROR' || st === 'TIMED_OUT') && !settled) { settled = true; clearTimeout(t); sb.removeChannel(ch); no(new Error('Online play is not set up yet.')); } });
    });
  }
  // Messages can get here before we hear that their sender joined. They wait until then.
  known(id, fn) { if (this.peers.has(id)) return fn(); if (this.early.size > 40 && !this.early.has(id)) return; const l = this.early.get(id) || []; if (l.length < 60) l.push(fn); this.early.set(id, l); }
  roster(all) { const ids = new Set(all.map((p) => p.id)); for (const id of [...this.peers.keys()]) if (!ids.has(id)) this.drop(id); for (const p of all) if (p.id !== this.id && !this.peers.has(p.id)) { this.peers.set(p.id, { id: p.id, ice: [] }); this.post({ ev: 'join', id: p.id, name: String(p.name || 'Player').slice(0, 18), t: p.t }); if (this.id > p.id) this.offer(p.id).catch((e) => console.warn(e)); const l = this.early.get(p.id); this.early.delete(p.id); for (const fn of l || []) fn(); } }
  drop(id) { const p = this.peers.get(id); if (!p) return; p.pc?.close(); this.peers.delete(id); this.post({ ev: 'leave', id }); }
  sig(t, k, d) { this.ch?.send({ type: 'broadcast', event: 's', payload: { f: this.id, t, k, d } }); }
  link(p) { const pc = (p.pc = new RTCPeerConnection({ iceServers: ICE })); pc.onicecandidate = (e) => { if (e.candidate) this.sig(p.id, 'ice', e.candidate.toJSON()); }; return pc; }
  wire(p, dc) { p[dc.label] = dc; dc.onmessage = (e) => { try { this.post({ ev: 'message', id: p.id, data: JSON.parse(e.data) }); } catch { /* ignore junk */ } }; }
  async offer(id) { const p = this.peers.get(id); p.asked = Date.now(); p.pc?.close(); p.ice = []; const pc = this.link(p); this.wire(p, pc.createDataChannel('sure')); this.wire(p, pc.createDataChannel('fast', { ordered: false, maxRetransmits: 0 })); await pc.setLocalDescription(await pc.createOffer()); this.sig(id, 'sdp', pc.localDescription.toJSON()); }
  async signal(m) { const p = this.peers.get(m.f); if (!p) return; if (m.k === 'sdp') { if (m.d.type === 'offer') { p.pc?.close(); p.ice = []; this.link(p).ondatachannel = (e) => this.wire(p, e.channel); } await p.pc.setRemoteDescription(m.d); if (m.d.type === 'offer') { await p.pc.setLocalDescription(await p.pc.createAnswer()); this.sig(m.f, 'sdp', p.pc.localDescription.toJSON()); } for (const c of p.ice.splice(0)) await p.pc.addIceCandidate(c).catch(() => {}); } else if (m.k === 'ice') { if (p.pc?.remoteDescription) await p.pc.addIceCandidate(m.d); else p.ice.push(m.d); } }
  // fast: may get lost, for things sent all the time such as positions. Otherwise it always arrives.
  send(data, fast, to) {
    const now = Date.now(); if (now - (this.sec || 0) > 1000) { this.sec = now; this.counts = {}; } const k = to || '*'; if ((this.counts[k] = (this.counts[k] || 0) + 1) > 80) return; const s = JSON.stringify(data); if (!s || s.length > 16000) return; let relay = false;
    for (const p of this.peers.values()) { if (to && p.id !== to) continue; const dc = fast ? p.fast : p.sure; if (dc?.readyState === 'open') { if (dc.bufferedAmount < 100000) dc.send(s); } else if (fast) relay = true; else (p.wait ??= []).push(data); }
    if (relay && now - (this.slow || 0) > 220) { this.slow = now; this.ch?.send({ type: 'broadcast', event: 'r', payload: { f: this.id, t: '*', d: data } }); }
  }
  // Without a direct link, what must arrive is sent through Supabase in batches.
  relay() { for (const p of this.peers.values()) { if (p.sure?.readyState === 'open') p.goes = 0; else if (this.id > p.id && Date.now() - p.asked > 8000 && (p.goes = (p.goes || 0) + 1) <= 4) this.offer(p.id).catch((e) => console.warn(e)); } for (const p of this.peers.values()) if (p.wait?.length) this.ch?.send({ type: 'broadcast', event: 'r', payload: { f: this.id, t: p.id, l: p.wait.splice(0, 60) } }); }
  stop() { this.shut = true; clearInterval(this.timer); for (const p of this.peers.values()) p.pc?.close(); this.peers.clear(); if (this.ch) sb.removeChannel(this.ch); this.ch = null; }
}
