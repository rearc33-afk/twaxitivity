// Group calls. Video and sound go straight between browsers (WebRTC); Supabase only introduces people.
// The database decides who is in a call, so a kicked person is dropped by everyone.
import { api, sb, h, icon, act, toast, face, rank } from './lib.js';
const ICE = [{ urls: ['stun:stun.l.google.com:19302', 'stun:stun.cloudflare.com:3478'] }], KIND = ['mic', 'cam', 'screen'];
export class Call {
  constructor(app) { this.app = app; this.peers = new Map(); this.tracks = { mic: null, cam: null, screen: null }; this.el = h('div', { class: 'tiles' }); this.bar = h('div', { class: 'cbar' }); }
  get on() { return !!this.channel; }
  async join(channel) {
    if (this.channel === channel) return; await this.leave(); const me = this.app.me.id; this.who = new Set(await api('call_join', { channel })); this.channel = channel; this.ch = sb.channel('twax:call:' + channel, { config: { private: true, broadcast: { self: false } } });
    this.ch.on('broadcast', { event: 's' }, ({ payload: m }) => { if (m && m.f !== me && (m.t === '*' || m.t === me)) this.signal(m).catch((e) => console.warn(e)); }).on('broadcast', { event: 'gone' }, ({ payload }) => { payload.who === me ? this.kicked() : this.drop(payload.who); });
    this.ch.subscribe((s) => { if (s === 'SUBSCRIBED') this.send('*', 'hi'); if (s === 'CHANNEL_ERROR') toast("Can't connect the call. Trying again."); }); this.beat = setInterval(() => this.check().catch(() => {}), 12000); this.draw(); this.app.refresh();
  }
  send(t, k, d) { this.ch?.send({ type: 'broadcast', event: 's', payload: { f: this.app.me.id, t, k, d } }); }
  async check() { const c = this.channel; if (!c) return; const r = await api('call_beat', { channel: c }); if (this.channel !== c) return; if (!r.in) return this.kicked(); this.who = new Set(r.who); for (const id of [...this.peers.keys()]) if (!this.who.has(id)) this.drop(id); }
  kicked() { if (!this.on) return; toast('You were removed from the call.'); this.leave(true); }
  async signal(m) {
    if (!this.who.has(m.f)) { await this.check(); if (!this.on || !this.who.has(m.f)) return; } const me = this.app.me.id;
    if (m.k === 'hi') { if (me > m.f) await this.offer(m.f); else this.send(m.f, 'hi'); return; }
    if (m.k === 'state') { const p = this.peers.get(m.f); if (p) { p.state = m.d; this.draw(); } return; }
    let p = this.peers.get(m.f); if (m.k === 'offer') { this.drop(m.f, true); p = this.peer(m.f); await p.pc.setRemoteDescription(m.d); p.tx = p.pc.getTransceivers(); for (const [i, t] of p.tx.entries()) { t.direction = 'sendrecv'; await t.sender.replaceTrack(this.tracks[KIND[i]]); } await p.pc.setLocalDescription(await p.pc.createAnswer()); this.send(m.f, 'answer', p.pc.localDescription.toJSON()); await this.late(p); this.tell(m.f); return; }
    if (!p) return; if (m.k === 'answer') { await p.pc.setRemoteDescription(m.d); await this.late(p); this.tell(m.f); } if (m.k === 'ice') { p.pc.remoteDescription ? await p.pc.addIceCandidate(m.d) : p.ice.push(m.d); }
  }
  async late(p) { for (const c of p.ice.splice(0)) await p.pc.addIceCandidate(c); }
  peer(id) {
    const pc = new RTCPeerConnection({ iceServers: ICE }), p = { id, pc, ice: [], state: {}, media: KIND.map(() => new MediaStream()) }; this.peers.set(id, p); p.audio = h('audio', { autoplay: true, hidden: true }); document.body.append(p.audio); // Outside the tiles: browsers pause sound when its element leaves the page.
    pc.onicecandidate = (e) => { if (e.candidate) this.send(id, 'ice', e.candidate.toJSON()); };
    pc.ontrack = (e) => { const i = pc.getTransceivers().indexOf(e.transceiver); if (i >= 0 && i < 3) { p.media[i].getTracks().forEach((t) => p.media[i].removeTrack(t)); p.media[i].addTrack(e.track); if (i === 0) p.audio.srcObject = p.media[0], p.audio.play().catch(() => {}); this.draw(); } };
    pc.onconnectionstatechange = () => { if (this.peers.get(id) !== p) return; this.draw(); if (pc.connectionState === 'failed') { p.tries = (p.tries || 0) + 1; if (this.app.me.id > id && !this.gaveUp?.has(id)) { (this.gaveUp ??= new Set()).add(id); this.offer(id); } } }; return p;
  }
  async offer(id) { this.drop(id, true); const p = this.peer(id); p.tx = [p.pc.addTransceiver('audio', { direction: 'sendrecv' }), p.pc.addTransceiver('video', { direction: 'sendrecv' }), p.pc.addTransceiver('video', { direction: 'sendrecv' })]; for (const [i, t] of p.tx.entries()) await t.sender.replaceTrack(this.tracks[KIND[i]]); await p.pc.setLocalDescription(await p.pc.createOffer()); this.send(id, 'offer', p.pc.localDescription.toJSON()); }
  state() { return Object.fromEntries(KIND.map((k) => [k, !!this.tracks[k]])); }
  tell(t = '*') { this.send(t, 'state', this.state()); }
  drop(id, quiet) { const p = this.peers.get(id); if (!p) return; this.peers.delete(id); p.pc.close(); p.audio.remove(); if (!quiet) this.draw(); }
  async toggle(k) {
    if (this.tracks[k]) { this.tracks[k].stop(); this.tracks[k] = null; } else {
      let s; try { s = k === 'screen' ? await navigator.mediaDevices.getDisplayMedia({ video: true }) : await navigator.mediaDevices.getUserMedia(k === 'mic' ? { audio: { echoCancellation: true, noiseSuppression: true } } : { video: { width: 640, height: 360 } }); } catch (e) { if (k === 'screen' && e.name === 'NotAllowedError') return; throw new Error(e.name === 'NotAllowedError' ? `Your browser is blocking the ${k === 'mic' ? 'microphone' : 'camera'}. Allow it in the address bar.` : e.name === 'NotFoundError' ? `No ${k === 'mic' ? 'microphone' : 'camera'} found.` : `Couldn't start the ${{ mic: 'microphone', cam: 'camera', screen: 'screen share' }[k]}.`); }
      const t = s.getTracks()[0]; if (!this.on) return t.stop(); this.tracks[k] = t; t.onended = () => { if (this.tracks[k] === t) { this.tracks[k] = null; this.push(k); } };
    } await this.push(k);
  }
  async push(k) { const i = KIND.indexOf(k); for (const p of this.peers.values()) await p.tx?.[i]?.sender.replaceTrack(this.tracks[k]); this.tell(); this.draw(); }
  async leave(already) { if (!this.on) return; const ch = this.ch; this.channel = null; this.ch = null; this.gaveUp = null; clearInterval(this.beat); for (const id of [...this.peers.keys()]) this.drop(id, true); for (const k of KIND) { this.tracks[k]?.stop(); this.tracks[k] = null; } if (!already) await api('call_leave').catch(() => {}); if (ch) sb.removeChannel(ch); this.draw(); this.app.refresh(); }
  // Tiles are kept and updated in place so videos never restart.
  tile(key, who, label, stream, o) {
    let t = this.el.querySelector(`[data-k="${key}"]`); if (!t) { t = h('div', { class: 'tile', 'data-k': key }, h('video', { autoplay: true, playsinline: true, muted: true }), h('div', { class: 'blank' }), h('div', { class: 'cap' })); t.querySelector('video').muted = true; this.el.append(t); }
    const v = t.querySelector('video'); if (v.srcObject !== stream) v.srcObject = stream; if (v.paused && v.isConnected && o.live) v.play().catch(() => {}); t.classList.toggle('live', o.live); t.classList.toggle('wide', !!o.wide); t.querySelector('.blank').replaceChildren(face(who, 'big'), o.note ? h('small', {}, o.note) : ''); t.querySelector('.cap').replaceChildren(h('span', {}, label), o.quiet ? h('span', { class: 'mute' }, 'Muted') : '', o.kick ? h('button', { class: 'btn small bad', onclick: act(() => api('call_kick', { user: who.id })) }, 'Kick') : ''); return t;
  }
  draw() {
    const me = this.app.me, keep = new Set(), T = (...a) => { keep.add(a[0]); return this.tile(...a); }; if (this.on) {
      this.selfCam ??= new MediaStream(); this.selfScr ??= new MediaStream(); for (const [s, k] of [[this.selfCam, 'cam'], [this.selfScr, 'screen']]) { const t = this.tracks[k]; if (s.getTracks()[0] !== (t || undefined)) { s.getTracks().forEach((x) => s.removeTrack(x)); if (t) s.addTrack(t); } }
      T('me', me, me.name + ' (you)', this.selfCam, { live: !!this.tracks.cam, quiet: !this.tracks.mic }).classList.add('mirror'); if (this.tracks.screen) T('me-s', me, 'Your screen', this.selfScr, { live: true, wide: true });
      for (const p of this.peers.values()) { const w = this.app.person(p.id), c = p.pc.connectionState; T(p.id, w, w.name, p.media[1], { live: !!p.state.cam, quiet: !p.state.mic, note: c === 'connected' ? '' : c === 'failed' ? "Can't connect. Their network may block calls." : 'Connecting...', kick: rank(me.role) >= 1 && rank(w.role) < rank(me.role) });  if (p.state.screen) T(p.id + '-s', w, w.name + "'s screen", p.media[2], { live: true, wide: true }); }
    } for (const t of [...this.el.children]) if (!keep.has(t.dataset.k)) t.remove();
    const b = (k, on, off) => h('button', { class: 'round' + (this.tracks[k] ? ' on' : ''), 'aria-pressed': !!this.tracks[k] + '', title: this.tracks[k] ? on : off, onclick: act(() => this.toggle(k)) }, icon(k), h('span', {}, this.tracks[k] ? on : off));
    this.bar.replaceChildren(...(this.on ? [b('mic', 'Mute', 'Turn on mic'), b('cam', 'Stop camera', 'Turn on camera'), navigator.mediaDevices?.getDisplayMedia ? b('screen', 'Stop sharing', 'Share screen') : '', h('button', { class: 'round', title: 'Invite people', onclick: () => this.app.inviteBox() }, icon('invite'), h('span', {}, 'Invite')), h('button', { class: 'round bad', onclick: act(() => this.leave()) }, icon('leave'), h('span', {}, 'Leave'))] : [])); this.app.callChanged?.();
  }
}
