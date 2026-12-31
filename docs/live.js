// Live streams. The picture goes straight from the streamer's browser to each viewer (WebRTC), so nothing is stored.
// Viewers whose network blocks that get smaller video and phone-quality sound through Supabase instead (relay.js).
import { api, h } from './lib.js';
import { ticker } from './call.js';
import { Voice } from './voice.js';
import { Steady, iceBatch, addIce, upTo } from './steady.js';
import { Sender, Player, canSend, canShow } from './relay.js';
const ICE = [{ urls: ['stun:stun.l.google.com:19302', 'stun:stun.cloudflare.com:3478'] }], CFG = { private: true, broadcast: { self: false } };
export const SEATS = 10;
export class Stream {
  constructor(app, cap, title) { Object.assign(this, { app, cap, title }); this.peers = new Map(); this.me = app.me.id; this.voice = new Voice((d) => { if (this.fast()) this.cast.sound.push(d); if (this.still()) this.line?.send('a', { d }); }); this.voice.pack = 1; this.cast = new Sender(cap, (m) => !!this.line?.send('m', m), () => this.count); this.voice.ctx = cap.ctx; }
  get count() { return this.peers.size; }
  slow() { for (const p of this.peers.values()) if (p.relay) return true; return false; }
  // fast: relayed viewers who can show video. still: those whose browser can only show pictures.
  fast() { if (canSend()) for (const p of this.peers.values()) if (p.relay && p.vc) return true; return false; }
  still() { for (const p of this.peers.values()) if (p.relay && !(p.vc && canSend())) return true; return false; }
  async start() {
    this.codec = await bestCodec(this.cap).catch(() => null);
    await api('live_start', { title: this.title }); this.on = true;
    this.line = new Steady('twax:live:' + this.me, CFG, (ch) => ch.on('broadcast', { event: 's' }, ({ payload }) => { for (const m of payload?.l || [payload]) if (m?.f && m.t === 'host') this.hear(m); }).on('broadcast', { event: 'end' }, () => this.stop('Staff stopped your stream.')), () => {});
    this.beat = ticker(12000, () => api('live_beat').then((r) => { if (this.on && !r.in) this.stop('Your stream was stopped.'); }).catch(() => {})); let n = 0; this.tick = ticker(700, () => { n++; const now = Date.now(); for (const [id, p] of this.peers) if (now - p.seen > 30000) this.drop(id); const slow = this.slow(); this.voice.send(slow ? this.cap.sound : null); this.fast() ? this.cast.start() : this.cast.stop(); if (this.still() && n % (this.count > 5 ? 3 : 2) === 0) { const f = this.cap.still(480, 0.42); if (f && f.length < 120000) this.line.send('f', { f }); } this.tune(); }); this.cap.onend = () => this.stop();
  }
  post(t, k, d) { this.line?.post({ f: 'host', t, k, d }, this.count + 1); }
  hear(m) {
    let p = this.peers.get(m.f); if (m.k === 'bye') return this.drop(m.f); if (!p) { if (m.k !== 'want') return; if (this.peers.size >= SEATS) return this.post(m.f, 'full'); this.peers.set(m.f, (p = { id: m.f, ice: [], at: 0 })); this.changed?.(); } p.seen = Date.now();
    if (m.k === 'want') { const was = p.relay; p.relay = !!m.d?.relay; p.vc = !!m.d?.vc; if (p.relay && !was) this.cast.fresh(); const st = p.pc?.connectionState; if (m.d?.ok && st === 'connected') return; if (Date.now() - p.at > (p.tries > 2 ? 45000 : 7000)) this.offer(p).catch((e) => console.warn(e)); return; }
    p.line = (p.line || Promise.resolve()).then(() => upTo((async () => { if (!p.pc) return; if (m.k === 'answer') { await p.pc.setRemoteDescription(m.d); for (const c of p.ice.splice(0)) await addIce(p.pc, c); } else if (m.k === 'ice') p.pc.remoteDescription ? await addIce(p.pc, m.d) : p.ice.push(m.d); })().catch((e) => console.warn(e))));
  }
  async offer(p) { p.at = Date.now(); p.tries = (p.tries || 0) + 1; p.pc?.close(); p.ice = []; p.tuned = 0; const pc = (p.pc = new RTCPeerConnection({ iceServers: ICE })), add = iceBatch((l) => { if (p.pc === pc) this.post(p.id, 'ice', l); }); pc.onicecandidate = (e) => { if (e.candidate) add(e.candidate); }; for (const t of this.cap.stream.getTracks()) { const x = pc.addTransceiver(t, { direction: 'sendonly', streams: [this.cap.stream] }); if (t.kind === 'video' && this.codec && p.tries < 3) try { x.setCodecPreferences(this.codec); } catch { /* the browser picks one */ } } await pc.setLocalDescription(await pc.createOffer()); this.post(p.id, 'offer', pc.localDescription.toJSON()); }
  // The more people watch, the smaller the picture, because it is sent to each of them.
  tune() { const n = Math.max(1, this.count); for (const p of this.peers.values()) { if (p.pc?.connectionState !== 'connected' || p.tuned === n) continue; p.tuned = n; for (const s of p.pc.getSenders()) try { const q = s.getParameters(); if (!q.encodings?.length) continue; Object.assign(q.encodings[0], s.track?.kind === 'audio' ? { maxBitrate: 64000, priority: 'high' } : { maxBitrate: Math.min(2500, 6000 / n) * 1000, scaleResolutionDownBy: n > 5 ? 2 : n > 2 ? 1.5 : 1, maxFramerate: 30 }); if (s.track?.kind === 'video') q.degradationPreference = 'maintain-framerate'; s.setParameters(q).catch(() => {}); } catch { /* this browser decides by itself */ } } }
  drop(id) { const p = this.peers.get(id); if (!p) return; p.pc?.close(); this.peers.delete(id); this.changed?.(); }
  async stop(why) { if (!this.on) return; this.on = false; this.beat(); this.tick(); this.cast.stop(); this.voice.send(null); this.line.send('end', {}); for (const id of [...this.peers.keys()]) this.drop(id); const l = this.line; setTimeout(() => l.close(), 400); this.cap.close(); this.ended?.(why); await api('live_stop').catch(() => {}); }
}
// Making video is heavy work, once for each viewer. If this computer has a chip for one of these, use that one.
async function bestCodec(cap) {
  const all = RTCRtpSender.getCapabilities?.('video')?.codecs, v = cap.stream.getVideoTracks()[0].getSettings(); if (!all || !navigator.mediaCapabilities?.encodingInfo) return null;
  for (const [mime, type] of [['video/H264', 'video/H264;profile-level-id=42e01f;packetization-mode=1'], ['video/VP9', 'video/VP9'], ['video/VP8', 'video/VP8']]) { const i = await navigator.mediaCapabilities.encodingInfo({ type: 'webrtc', video: { contentType: type, width: v.width || 1280, height: v.height || 720, bitrate: 2500000, framerate: 30 } }).catch(() => null); if (i?.supported && i.smooth && i.powerEfficient) return [...all.filter((c) => c.mimeType === mime), ...all.filter((c) => c.mimeType !== mime)]; }
  return null;
}
export class Watch {
  constructor(app, host, say) {
    Object.assign(this, { app, host, say }); this.me = app.me.id; this.t0 = Date.now(); this.voice = new Voice(() => {}); this.voice.wake(); this.video = h('video', { autoplay: true, playsinline: true, controls: true }); this.pic = h('img', { alt: '', hidden: true }); this.show = new Player(); this.tools = h('div', { class: 'ltools', hidden: true }, h('button', { class: 'btn small', onclick: (e) => { this.quiet = !this.quiet; e.currentTarget.textContent = this.quiet ? 'Sound on' : 'Mute'; } }, 'Mute'), h('button', { class: 'btn small', onclick: () => (document.fullscreenElement ? document.exitFullscreen() : this.el.requestFullscreen?.())?.catch(() => {}) }, 'Full screen')); this.el = h('div', { class: 'livebox' }, this.video, this.pic, this.show.el, this.tools, (this.note = h('p', { class: 'lnote', role: 'status' }, 'Connecting...')));
    this.line = new Steady('twax:live:' + host, CFG, (ch) => ch.on('broadcast', { event: 's' }, ({ payload }) => { for (const m of payload?.l || [payload]) if (m?.f === 'host' && m.t === this.me) this.q = (this.q || Promise.resolve()).then(() => upTo(this.hear(m).catch((e) => console.warn(e)))); }).on('broadcast', { event: 'f' }, ({ payload: m }) => { if (!this.ok && !this.fast && typeof m?.f === 'string' && m.f.startsWith('data:image/jpeg;base64,')) { this.pic.src = m.f; this.pic.hidden = this.tools.hidden = false; this.video.hidden = true; this.tell('Slow picture: this network blocks live video.'); } }).on('broadcast', { event: 'm' }, ({ payload: m }) => this.relayed(m)).on('broadcast', { event: 'a' }, ({ payload: m }) => { if (!this.ok && !this.shut && !this.fast && !this.quiet) this.voice.play('live', m?.d); }).on('broadcast', { event: 'end' }, () => this.over('The stream is over.')), (s) => { if (s === 'up') this.want(); });
    this.beat = ticker(8000, () => this.want()); setTimeout(() => { if (!this.shut && !this.ok) this.want(); }, 4600);
  }
  // Video through Supabase, for when a direct link doesn't work.
  relayed(m) {
    if (this.ok || this.shut || !canShow()) return; this.show.take(m); if (!this.quiet && Array.isArray(m?.a)) for (const d of m.a.slice(0, 12)) this.voice.play('live', d);
    if (!this.fast) { this.fast = true; this.show.el.hidden = this.tools.hidden = false; this.video.hidden = this.pic.hidden = true; this.tell('This network blocks the direct picture, so the quality is lower.'); setTimeout(() => { if (!this.shut) this.tell(''); }, 6000); }
  }
  tell(t) { this.note.textContent = t; this.note.hidden = !t; }
  get ok() { return this.pc?.connectionState === 'connected'; }
  want() { this.post('want', { ok: this.ok, relay: !this.ok && Date.now() - this.t0 > 4500, vc: canShow() }); }
  post(k, d) { this.line?.post({ f: this.me, t: 'host', k, d }, 2); }
  async hear(m) {
    if (this.shut) return; if (m.k === 'full') return this.over(`This stream is full. ${SEATS} people can watch at once.`);
    if (m.k === 'offer') { this.pc?.close(); this.ice = []; const pc = (this.pc = new RTCPeerConnection({ iceServers: ICE })), add = iceBatch((l) => { if (this.pc === pc) this.post('ice', l); }); pc.onicecandidate = (e) => { if (e.candidate) add(e.candidate); }; pc.ontrack = (e) => { this.video.srcObject = e.streams[0]; this.play(); };
      pc.onconnectionstatechange = () => { if (this.pc !== pc) return; if (this.ok) { this.fast = false; this.pic.hidden = this.show.el.hidden = this.tools.hidden = true; this.video.hidden = false; this.tell(''); this.play(); } if (pc.connectionState !== 'connecting') this.want(); }; await pc.setRemoteDescription(m.d); await pc.setLocalDescription(await pc.createAnswer()); this.post('answer', pc.localDescription.toJSON()); for (const c of this.ice.splice(0)) await addIce(pc, c); }
    else if (m.k === 'ice' && this.pc) { if (this.pc.remoteDescription) await addIce(this.pc, m.d); else this.ice.push(m.d); }
  }
  play() { this.video.play().catch(() => { this.video.muted = true; this.video.play().catch(() => {}); this.tell('Turn the sound on with the speaker button.'); }); }
  over(t) { this.tell(t); this.video.hidden = this.pic.hidden = this.show.el.hidden = this.tools.hidden = true; this.close(); this.say?.(t); }
  close() { if (this.shut) return; this.shut = true; this.beat(); this.line.send('s', { f: this.me, t: 'host', k: 'bye' }); const l = this.line; setTimeout(() => l.close(), 300); this.pc?.close(); this.voice.stop(); this.show.close(); }
}
