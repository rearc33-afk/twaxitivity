// Online play for sandboxed games. The game never touches the network: it hands messages to this page,
// which carries them between players. Supabase introduces players, then messages go straight between
// browsers (WebRTC). If a network blocks that, they go through Supabase, slower when more people play.
import { sb } from './lib.js';
import { Steady, pace, iceBatch, addIce, upTo } from './steady.js';
const ICE = [{ urls: ['stun:stun.l.google.com:19302', 'stun:stun.cloudflare.com:3478'] }], MAX = 20, GRACE = 9000; // GRACE: how long someone may be missing before they count as gone
const open = (p, k) => p[k]?.readyState === 'open' && p.pc?.connectionState === 'connected';
export class GameNet {
  constructor(gameId, me, post, lane = '') { this.gameId = gameId; this.lane = lane; this.post = post; this.name = me.name; this.id = me.id.slice(0, 8) + '-' + Math.random().toString(36).slice(2, 8); this.peers = new Map(); this.early = new Map(); this.wait = []; this.sentB = []; this.bn = 0; this.t0 = Date.now(); }
  async start() { this.timer = setInterval(() => this.tend(), 160); this.away = () => this.bye(); addEventListener('pagehide', this.away); await sb.realtime.setAuth(); for (let s = 1; s <= 5 && !this.shut; s++) if (await this.enter(s)) { this.server = s; return { id: this.id, server: s, t: this.t0 }; } throw new Error('Every server is full.'); }
  // Everyone shares server 1. Only when it is full do new players go to the next one.
  enter(s) {
    return new Promise((ok, no) => {
      let settled = false, line = null; const fail = (m) => { if (settled) return; settled = true; clearTimeout(t); line.close(); no(new Error(m)); }, t = setTimeout(() => fail("Can't connect."), 9000);
      const seen = (ch) => { const all = Object.entries(ch.presenceState()).map(([id, v]) => ({ id, ...v.at(-1) })).sort((a, b) => a.t - b.t || (a.id < b.id ? -1 : 1)), mine = all.findIndex((p) => p.id === this.id); if (mine < 0) return; if (!settled) { settled = true; clearTimeout(t); if (mine >= MAX) { line.close(); return ok(false); } this.line = line; ok(true); } if (this.line === line) this.roster(all.slice(0, MAX)); };
      line = new Steady(`twax:game:${this.gameId}:${this.lane}${s}`, { private: true, broadcast: { self: false }, presence: { key: this.id, enabled: true } }, (ch) => {
        ch.on('presence', { event: 'sync' }, () => seen(ch)).on('broadcast', { event: 's' }, ({ payload }) => { for (const m of payload?.l || [payload]) { if (m?.k === 'bye') this.drop(m.f); else if (m?.t === this.id) this.known(m.f, () => this.queue(m)); } }).on('broadcast', { event: 'r' }, ({ payload: m }) => { if (m && m.f !== this.id) this.known(m.f, () => this.relayed(m)); });
      }, (st) => { if (st === 'up') { line.ch.track({ name: this.name, t: this.t0 }); for (const p of this.peers.values()) p.miss &&= Date.now(); } else if (st === 'wait' && !settled) fail('Online play is not set up yet.'); });
    });
  }
  // d: positions, for everyone without a direct link. b: things that must arrive, each with who it is for.
  // Bundles are numbered (n). When one is missing it is asked for again, so nothing gets lost in a network drop.
  relayed(m) { const p = this.peers.get(m.f); if (!p) return; p.heard = Date.now(); const give = (d) => this.post({ ev: 'message', id: m.f, data: d }); if (m.b) { if (p.last !== undefined && m.n <= p.last) return; if (p.last !== undefined && m.n > p.last + 1) return this.ask(p); p.last = m.n; for (const [to, d] of m.b) if (to.includes(this.id)) give(d); } else if (m.t === this.id) for (const d of m.l || [m.d]) give(d); else if (m.t === '*') { if (p.last !== undefined && m.n > p.last) this.ask(p); if (!open(p, 'fast')) give(m.d); } }
  ask(p) { const now = Date.now(); if (now - (p.askT || 0) < 800) return; p.askT = now; this.sig(p.id, 'again', p.last + 1); }
  // Messages can get here before we hear that their sender joined. They wait until then.
  known(id, fn) { if (this.peers.has(id)) return fn(); if (this.early.size > 40 && !this.early.has(id)) return; const l = this.early.get(id) || []; if (l.length < 60) l.push(fn); this.early.set(id, l); }
  // Someone missing from the list may only have a short network drop, so they are not removed right away.
  roster(all) { const ids = new Set(all.map((p) => p.id)), now = Date.now(); for (const p of this.peers.values()) p.miss = ids.has(p.id) ? 0 : p.miss || now; for (const p of all) if (p.id !== this.id && !this.peers.has(p.id)) { this.peers.set(p.id, { id: p.id, ice: [], heard: now }); this.post({ ev: 'join', id: p.id, name: String(p.name || 'Player').slice(0, 18), t: p.t }); if (this.id > p.id) this.offer(p.id).catch((e) => console.warn(e)); const l = this.early.get(p.id); this.early.delete(p.id); for (const fn of l || []) fn(); } }
  drop(id) { const p = this.peers.get(id); if (!p) return; p.pc?.close(); this.peers.delete(id); this.post({ ev: 'leave', id }); }
  sig(t, k, d) { this.line?.post({ f: this.id, t, k, d }, this.peers.size + 1); }
  // One at a time for each player, so an address never overtakes the offer it belongs to.
  queue(m) { const p = this.peers.get(m.f); if (p) p.line = (p.line || Promise.resolve()).then(() => upTo(this.signal(m).catch((e) => console.warn(e)))); }
  link(p) {
    const pc = (p.pc = new RTCPeerConnection({ iceServers: ICE })), add = iceBatch((l) => { if (p.pc === pc) this.sig(p.id, 'ice', l); }); pc.onicecandidate = (e) => { if (e.candidate) add(e.candidate); };
    pc.onconnectionstatechange = () => { if (p.pc !== pc) return; if (pc.connectionState === 'connected') p.goes = 0; if (pc.connectionState === 'failed') p.asked = 0; }; return pc;
  }
  wire(p, dc) { p[dc.label] = dc; dc.onmessage = (e) => { p.heard = Date.now(); let d; try { d = JSON.parse(e.data); } catch { return; } if (d && d.twaxBye) return this.drop(p.id); this.post({ ev: 'message', id: p.id, data: d }); }; }
  async offer(id) { const p = this.peers.get(id); p.asked = Date.now(); p.pc?.close(); p.ice = []; const pc = this.link(p); this.wire(p, pc.createDataChannel('sure')); this.wire(p, pc.createDataChannel('fast', { ordered: false, maxRetransmits: 0 })); await pc.setLocalDescription(await pc.createOffer()); this.sig(id, 'sdp', pc.localDescription.toJSON()); }
  async signal(m) { const p = this.peers.get(m.f); if (!p) return; if (m.k === 'again') { for (const b of this.sentB) if (b.n >= m.d) this.line?.send('r', b); return; } if (m.k === 'sdp') { if (m.d.type === 'offer') { p.pc?.close(); p.ice = []; this.link(p).ondatachannel = (e) => this.wire(p, e.channel); } await p.pc.setRemoteDescription(m.d); if (m.d.type === 'offer') { await p.pc.setLocalDescription(await p.pc.createAnswer()); this.sig(m.f, 'sdp', p.pc.localDescription.toJSON()); } for (const c of p.ice.splice(0)) await addIce(p.pc, c); } else if (m.k === 'ice') { if (p.pc?.remoteDescription) await addIce(p.pc, m.d); else p.ice.push(m.d); } }
  gap() { let r = 0; for (const p of this.peers.values()) if (!open(p, 'sure')) r++; return pace(r + 1, this.peers.size + 1); }
  // fast: may get lost, for things sent all the time such as positions. Otherwise it always arrives.
  send(data, fast, to) {
    const now = Date.now(); if (now - (this.sec || 0) > 1000) { this.sec = now; this.counts = {}; } const k = to || '*'; if ((this.counts[k] = (this.counts[k] || 0) + 1) > 80) return; const s = JSON.stringify(data); if (!s || s.length > 16000) return; const later = [];
    for (const p of this.peers.values()) { if (to && p.id !== to) continue; if (open(p, fast ? 'fast' : 'sure')) { const dc = fast ? p.fast : p.sure; if (dc.bufferedAmount < (fast ? 30000 : 400000)) dc.send(s); } else later.push(p.id); }
    if (!later.length) return; if (!fast) { if (this.wait.length < 200) this.wait.push([later, data]); } else if (now - (this.slow || 0) > this.gap()) { this.slow = now; this.line?.send('r', { f: this.id, t: '*', d: data, n: this.bn }); }
  }
  // Runs all the time: sends what must arrive, tries failed links again, and removes people who are really gone.
  tend() {
    const now = Date.now(); if (this.wait.length && this.line?.up && now - (this.sent || 0) > this.gap() * 0.7) { this.sent = now; let size = 0, n = 0; while (n < this.wait.length && n < 60 && (size += JSON.stringify(this.wait[n]).length) < 60000) n++; const b = { f: this.id, n: ++this.bn, b: this.wait.splice(0, Math.max(1, n)) }; this.sentB.push(b); if (this.sentB.length > 100) this.sentB.shift(); this.line.send('r', b); }
    for (const p of [...this.peers.values()]) { if (this.line?.up && p.miss && now - p.miss > GRACE && now - p.heard > 5000) { this.drop(p.id); continue; } if (!open(p, 'sure') && this.id > p.id && now - (p.asked || 0) > ((p.goes || 0) < 3 ? 9000 : 60000)) { p.goes = (p.goes || 0) + 1; this.offer(p.id).catch((e) => console.warn(e)); } }
  }
  bye() { this.line?.send('s', { f: this.id, t: '*', k: 'bye' }); for (const p of this.peers.values()) if (open(p, 'sure')) try { p.sure.send('{"twaxBye":1}'); } catch { /* already closing */ } }
  stop() { if (!this.shut) this.bye(); this.shut = true; removeEventListener('pagehide', this.away); clearInterval(this.timer); const l = [...this.peers.values()], line = this.line; this.line = null; this.peers.clear(); setTimeout(() => { for (const p of l) p.pc?.close(); line?.close(); }, 200); }
}
