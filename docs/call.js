// Group calls. Video and sound go straight between browsers (WebRTC); Supabase only introduces people.
// The database decides who is in a call, so a kicked person is dropped by everyone.
// If two people can't reach each other directly, their voices go through Supabase instead (no video).
import { api, sb, h, icon, act, toast, face, rank } from './lib.js';
import { Voice } from './voice.js';
import { Ears, chime, fit } from './callfx.js';
const ICE = [{ urls: ['stun:stun.l.google.com:19302', 'stun:stun.cloudflare.com:3478'] }], KIND = ['mic', 'cam', 'screen'], SLOW = 9000; // SLOW: how long a direct link may take before voices go the other way
// A timer that keeps its pace in a hidden tab.
function ticker(ms, fn) { let stop = () => {}; const plain = () => { const i = setInterval(fn, ms); stop = () => clearInterval(i); }; try { const u = URL.createObjectURL(new Blob([`setInterval(()=>postMessage(0),${ms})`])), w = new Worker(u); w.onmessage = fn; w.onerror = () => { w.terminate(); plain(); }; stop = () => { w.terminate(); URL.revokeObjectURL(u); }; } catch { plain(); } return () => stop(); }
export class Call {
  constructor(app) { this.app = app; this.peers = new Map(); this.tracks = { mic: null, cam: null, screen: null }; this.el = h('div', { class: 'tiles' }); this.bar = h('div', { class: 'cbar' }); this.ears = new Ears(); this.big = null; new ResizeObserver(() => fit(this.el)).observe(this.el); this.voice = new Voice((d) => { const to = [...this.peers.values()].filter((p) => p.relay || p.wants).map((p) => p.id); if (to.length) this.ch?.send({ type: 'broadcast', event: 'a', payload: { f: this.app.me.id, to, d } }); }); }
  get on() { return !!this.channel; }
  async join(channel) {
    if (this.channel === channel) return; await this.leave(); this.voice.wake(); const me = this.app.me.id; this.who = new Set(await api('call_join', { channel })); this.channel = channel; this.began = Date.now(); this.big = null; chime(this.voice.ctx, 'in'); this.meter = setInterval(() => this.listen(), 90); this.ch = sb.channel('twax:call:' + channel, { config: { private: true, broadcast: { self: false } } });
    this.ch.on('broadcast', { event: 's' }, ({ payload: m }) => { if (m && m.f !== me && (m.t === '*' || m.t === me)) this.signal(m).catch((e) => console.warn(e)); }).on('broadcast', { event: 'a' }, ({ payload: m }) => { const p = m && this.peers.get(m.f); if (p?.relay && Array.isArray(m.to) && m.to.includes(me)) this.voice.play(m.f, m.d); }).on('broadcast', { event: 'gone' }, ({ payload }) => { payload.who === me ? this.kicked() : this.drop(payload.who); });
    this.ch.subscribe((s) => { if (s === 'SUBSCRIBED') this.send('*', 'hi'); if (s === 'CHANNEL_ERROR') toast("Can't connect the call. Trying again."); }); this.stopBeat = ticker(12000, () => this.check().catch(() => {})); this.stopCare = ticker(3000, () => this.care()); this.greet(); this.draw(); this.app.refresh();
  }
  send(t, k, d) { this.ch?.send({ type: 'broadcast', event: 's', payload: { f: this.app.me.id, t, k, d } }); }
  async check() { const c = this.channel; if (!c) return; const r = await api('call_beat', { channel: c }); if (this.channel !== c) return; if (!r.in) { // Our place ran out, such as after losing the connection for a while. Take it back, unless we were kicked.
      try { r.who = await api('call_join', { channel: c }); } catch (e) { toast(e.message); return this.kicked(true); } if (this.channel !== c) return; } this.who = new Set(r.who); this.greet(); for (const id of [...this.peers.keys()]) if (!this.who.has(id)) this.drop(id); }
  // Everyone in the call gets a tile at once, even before they are connected.
  greet() { for (const id of this.who) if (id !== this.app.me.id && !this.peers.has(id)) { this.peers.set(id, this.blank(id)); if (Date.now() - this.began > 2500) chime(this.voice.ctx, 'in'); } this.draw(); }
  // Looks after links that are slow or broken: tries again, and lets voices go through Supabase meanwhile.
  care() { if (!this.on) return; const now = Date.now(), me = this.app.me.id; for (const p of [...this.peers.values()]) { const ok = p.pc?.connectionState === 'connected'; if (ok) { p.tries = 0; if (p.relay) { p.relay = false; this.send(p.id, 'relay', false); this.draw(); } continue; } if (!p.relay && now - p.since > SLOW) { p.relay = true; this.draw(); } if (p.relay) this.send(p.id, 'relay', true); if (now - p.tried > SLOW * Math.min(6, 1 + p.tries)) { p.tried = now; p.tries++; if (me > p.id) this.offer(p.id).catch((e) => console.warn(e)); else this.send(p.id, 'hi'); } } this.speak(); }
  // Lights up whoever is talking, and keeps the clock going.
  listen() {
    if (!this.on || document.hidden) return; const ctx = this.voice.ctx, now = Date.now(), set = (key, lv) => { const t = this.el.querySelector(`[data-k="${key}"]`); if (!t) return; if (lv > 0.09) t.until = now + 350; t.classList.toggle('talk', now < (t.until || 0)); t.style.setProperty('--lv', lv.toFixed(2)); };
    set('me', this.ears.level(ctx, 'me', this.tracks.mic)); for (const p of this.peers.values()) set(p.id, p.state.mic ? Math.max(p.pc?.connectionState === 'connected' ? this.ears.level(ctx, p.id, p.media[0].getAudioTracks()[0]) : 0, p.relay && now < (this.voice.talk.get(p.id) || 0) ? 0.5 : 0) : 0);
    const s = Math.floor((now - this.began) / 1000), two = (n) => String(n).padStart(2, '0'), c = this.bar.querySelector('.ctime'), txt = (s >= 3600 ? Math.floor(s / 3600) + ':' + two(Math.floor(s / 60) % 60) : Math.floor(s / 60)) + ':' + two(s % 60); if (c && c.textContent !== txt) c.textContent = txt;
  }
  speak() { this.voice.send([...this.peers.values()].some((p) => p.relay || p.wants) ? this.tracks.mic : null); }
  kicked(quiet) { if (!this.on) return; if (!quiet) toast('You were removed from the call.'); this.leave(true); }
  async signal(m) {
    if (!this.who.has(m.f)) { await this.check(); if (!this.on || !this.who.has(m.f)) return; } const me = this.app.me.id;
    if (m.k === 'hi') { if (me > m.f) await this.offer(m.f); else this.send(m.f, 'hi'); return; }
    if (m.k === 'relay') { const p = this.peers.get(m.f); if (p && p.wants !== !!m.d) { p.wants = !!m.d; this.speak(); this.tell(m.f); } return; } if (m.k === 'state') { const p = this.peers.get(m.f); if (p) { p.state = m.d; this.draw(); } return; }
    let p = this.peers.get(m.f); if (m.k === 'offer') { this.close(m.f); p = this.peer(m.f); await p.pc.setRemoteDescription(m.d); p.tx = p.pc.getTransceivers(); for (const [i, t] of p.tx.entries()) { t.direction = 'sendrecv'; await t.sender.replaceTrack(this.tracks[KIND[i]]); } await p.pc.setLocalDescription(await p.pc.createAnswer()); this.send(m.f, 'answer', p.pc.localDescription.toJSON()); await this.late(p); this.tell(m.f); return; }
    if (!p?.pc) return; if (m.k === 'answer') { await p.pc.setRemoteDescription(m.d); await this.late(p); this.tell(m.f); } if (m.k === 'ice') { p.pc.remoteDescription ? await p.pc.addIceCandidate(m.d) : p.ice.push(m.d); }
  }
  async late(p) { for (const c of p.ice.splice(0)) await p.pc.addIceCandidate(c).catch(() => {}); }
  blank(id) { const old = this.peers.get(id), now = Date.now(); return { id, pc: null, ice: [], state: old?.state || {}, media: KIND.map(() => new MediaStream()), since: old?.since || now, tried: old?.tried || now, tries: old?.tries || 0, relay: old?.relay || false, wants: old?.wants || false }; }
  peer(id) {
    const p = this.blank(id), pc = (p.pc = new RTCPeerConnection({ iceServers: ICE })); this.peers.set(id, p); p.audio = h('audio', { autoplay: true, hidden: true }); document.body.append(p.audio); // Outside the tiles: browsers pause sound when its element leaves the page.
    pc.onicecandidate = (e) => { if (e.candidate) this.send(id, 'ice', e.candidate.toJSON()); };
    pc.ontrack = (e) => { const i = pc.getTransceivers().indexOf(e.transceiver); if (i >= 0 && i < 3) { p.media[i].getTracks().forEach((t) => p.media[i].removeTrack(t)); p.media[i].addTrack(e.track); if (i === 0) p.audio.srcObject = p.media[0], p.audio.play().catch(() => {}); this.draw(); } };
    pc.onconnectionstatechange = () => { if (this.peers.get(id) !== p) return; if (pc.connectionState === 'connected') { p.since = Date.now(); this.care(); } if (pc.connectionState === 'failed') { p.relay = true; p.tried = 0; this.care(); } if (pc.connectionState === 'disconnected') p.since = Date.now(); this.draw(); }; return p;
  }
  async offer(id) { this.close(id); const p = this.peer(id); p.tx = [p.pc.addTransceiver('audio', { direction: 'sendrecv' }), p.pc.addTransceiver('video', { direction: 'sendrecv' }), p.pc.addTransceiver('video', { direction: 'sendrecv' })]; for (const [i, t] of p.tx.entries()) await t.sender.replaceTrack(this.tracks[KIND[i]]); await p.pc.setLocalDescription(await p.pc.createOffer()); this.send(id, 'offer', p.pc.localDescription.toJSON()); }
  state() { return Object.fromEntries(KIND.map((k) => [k, !!this.tracks[k]])); }
  tell(t = '*') { this.send(t, 'state', this.state()); }
  drop(id, quiet) { const p = this.peers.get(id); if (!p) return; this.close(id); this.peers.delete(id); this.voice.forget(id); this.ears.forget(id); this.speak(); if (!quiet) { chime(this.voice.ctx, 'out'); this.draw(); } }
  close(id) { const p = this.peers.get(id); if (p?.pc) { p.pc.onconnectionstatechange = null; p.pc.close(); } p?.audio?.remove(); }
  async toggle(k) {
    if (this.tracks[k]) { this.tracks[k].stop(); this.tracks[k] = null; } else {
      let s; try { s = k === 'screen' ? await navigator.mediaDevices.getDisplayMedia({ video: true }) : await navigator.mediaDevices.getUserMedia(k === 'mic' ? { audio: { echoCancellation: true, noiseSuppression: true } } : { video: { width: 640, height: 360 } }); } catch (e) { if (k === 'screen' && e.name === 'NotAllowedError') return; throw new Error(e.name === 'NotAllowedError' ? `Your browser is blocking the ${k === 'mic' ? 'microphone' : 'camera'}. Allow it in the address bar.` : e.name === 'NotFoundError' ? `No ${k === 'mic' ? 'microphone' : 'camera'} found.` : `Couldn't start the ${{ mic: 'microphone', cam: 'camera', screen: 'screen share' }[k]}.`); }
      const t = s.getTracks()[0]; if (!this.on) return t.stop(); this.tracks[k] = t; t.onended = () => { if (this.tracks[k] === t) { this.tracks[k] = null; this.push(k); } };
    } await this.push(k);
  }
  async push(k) { if (k === 'mic') chime(this.voice.ctx, this.tracks.mic ? 'on' : 'off'); const i = KIND.indexOf(k); for (const p of this.peers.values()) await p.tx?.[i]?.sender.replaceTrack(this.tracks[k]); this.tell(); this.speak(); this.draw(); }
  async leave(already) { if (!this.on) return; const ch = this.ch; this.channel = null; this.ch = null; this.gaveUp = null; this.stopBeat?.(); this.stopCare?.(); clearInterval(this.meter); this.ears.stop(); chime(this.voice.ctx, 'out'); this.voice.stop(); for (const id of [...this.peers.keys()]) this.drop(id, true); for (const k of KIND) { this.tracks[k]?.stop(); this.tracks[k] = null; } if (!already) await api('call_leave').catch(() => {}); if (ch) sb.removeChannel(ch); this.draw(); this.app.refresh(); }
  // Tiles are kept and updated in place so videos never restart.
  tile(key, who, label, stream, o) {
    let t = this.el.querySelector(`[data-k="${key}"]`); if (!t) { t = h('div', { class: 'tile', 'data-k': key, onclick: (e) => { if (e.target.closest('button')) return; this.big = this.big === key ? null : key; this.draw(); } }, h('video', { autoplay: true, playsinline: true, muted: true }), h('div', { class: 'blank' }), h('div', { class: 'cap' })); t.querySelector('video').muted = true; this.el.append(t); }
    const v = t.querySelector('video'); if (v.srcObject !== stream) v.srcObject = stream; if (v.paused && v.isConnected && o.live) v.play().catch(() => {}); t.classList.toggle('live', o.live); t.classList.toggle('wide', this.big ? this.big === key : !!o.wide); t.classList.toggle('scr', !!o.wide); t.classList.toggle('wait', !!o.note); t.style.setProperty('--pc', who.color || '#5c6675'); t.title = this.big === key ? 'Click to make it smaller' : 'Click to make it bigger'; t.querySelector('.blank').replaceChildren(face(who, 'big'), o.note ? h('small', {}, o.note) : ''); t.querySelector('.cap').replaceChildren(h('span', {}, label), o.quiet ? h('span', { class: 'mute', role: 'img', 'aria-label': 'Muted', title: 'Muted' }, icon('mic')) : '', o.kick ? h('button', { class: 'btn small bad', onclick: act(() => api('call_kick', { user: who.id })) }, 'Kick') : ''); return t;
  }
  draw() {
    const me = this.app.me, keep = new Set(), T = (...a) => { keep.add(a[0]); return this.tile(...a); }; if (this.on) {
      this.selfCam ??= new MediaStream(); this.selfScr ??= new MediaStream(); for (const [s, k] of [[this.selfCam, 'cam'], [this.selfScr, 'screen']]) { const t = this.tracks[k]; if (s.getTracks()[0] !== (t || undefined)) { s.getTracks().forEach((x) => s.removeTrack(x)); if (t) s.addTrack(t); } }
      T('me', me, me.name + ' (you)', this.selfCam, { live: !!this.tracks.cam, quiet: !this.tracks.mic }).classList.add('mirror'); if (this.tracks.screen) T('me-s', me, 'Your screen', this.selfScr, { live: true, wide: true });
      for (const p of this.peers.values()) { const w = this.app.person(p.id), c = p.pc?.connectionState, direct = c === 'connected'; T(p.id, w, w.name, p.media[1], { live: direct && !!p.state.cam, quiet: !p.state.mic, note: direct ? '' : p.relay ? 'Voice only' : 'Connecting...', kick: rank(me.role) >= 1 && rank(w.role) < rank(me.role) });  if (p.state.screen && direct) T(p.id + '-s', w, w.name + "'s screen", p.media[2], { live: true, wide: true }); }
    } for (const t of [...this.el.children]) if (t.dataset.k && !keep.has(t.dataset.k)) { if (this.big === t.dataset.k) { this.big = null; if (this.on) { t.remove(); return this.draw(); } } if (!this.on) t.remove(); else { delete t.dataset.k; t.classList.add('bye'); t.classList.remove('talk'); setTimeout(() => t.remove(), 220); } } fit(this.el);
    if (!this.on) this.bar.replaceChildren(); else if (!this.bar.childElementCount) { // Buttons stay in place, so they can animate and keep the focus.
      const b = (k) => h('button', { class: 'round k-' + k, 'data-b': k, onclick: act(() => this.toggle(k)) }, h('i', {}, icon(k)), h('span', {})); this.bar.append(h('time', { class: 'ctime', title: 'Time in this call' }, '0:00'), b('mic'), b('cam'), ...(navigator.mediaDevices?.getDisplayMedia ? [b('screen')] : []), h('button', { class: 'round', title: 'Invite people', onclick: () => this.app.inviteBox() }, h('i', {}, icon('invite')), h('span', {}, 'Invite')), h('button', { class: 'round bad', title: 'Leave', onclick: act(() => this.leave()) }, h('i', {}, icon('leave')), h('span', {}, 'Leave'))); }
    for (const e of this.bar.querySelectorAll('[data-b]')) { const k = e.dataset.b, on = !!this.tracks[k], t = { mic: ['Turn on mic', 'Mute'], cam: ['Turn on camera', 'Stop camera'], screen: ['Share screen', 'Stop sharing'] }[k][+on]; e.classList.toggle('on', on); e.setAttribute('aria-pressed', on + ''); e.title = t; e.querySelector('span').textContent = t; } this.app.callChanged?.();
  }
}
