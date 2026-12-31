// Recording the screen, with a face cam in the corner if you want one. Also gives live streams their picture and sound.
import { ticker } from './call.js';
import { h } from './lib.js';
export const MAX = 600, W = 1280, H = 720; // Seconds in one recording, and its size
export const KINDS = ['video/mp4;codecs=avc1.42E01F,mp4a.40.2', 'video/webm;codecs=vp9,opus', 'video/webm;codecs=vp8,opus', 'video/webm'];
export const canRecord = () => !!navigator.mediaDevices?.getDisplayMedia && !!window.MediaRecorder;
const playing = async (stream) => { const v = h('video', { playsinline: true }); v.muted = true; v.srcObject = stream; await v.play().catch(() => {}); return v; };
// Picks the screen first (the browser asks), then adds the camera and microphone.
export class Capture {
  async open({ cam, mic, corner = 'br' }) {
    this.corner = corner; this.notes = []; const ask = { video: { displaySurface: 'monitor', width: { max: W }, height: { max: H }, frameRate: { max: 30 } }, audio: true, systemAudio: 'include', selfBrowserSurface: 'include', surfaceSwitching: 'include' };
    try { this.screen = await navigator.mediaDevices.getDisplayMedia(ask); } catch (e) { if (e.name === 'TypeError') this.screen = await navigator.mediaDevices.getDisplayMedia({ video: true, audio: true }); else throw new Error(e.name === 'NotAllowedError' ? 'You have to pick a screen to share. If nothing popped up, screen sharing is blocked on this computer.' : "Your screen can't be recorded here."); }
    const extra = async (o, what) => { try { return await navigator.mediaDevices.getUserMedia(o); } catch { this.notes.push(`Your ${what} could not be used, so it was left out.`); return null; } };
    if (cam) this.cam = await extra({ video: { width: 640, height: 360, frameRate: { max: 24 } } }, 'camera'); if (mic) this.mic = await extra({ audio: { echoCancellation: true, noiseSuppression: true } }, 'microphone');
    const v = this.screen.getVideoTracks()[0]; if (v.readyState === 'ended') { this.close(); throw new Error('You stopped sharing your screen.'); } v.addEventListener('ended', () => this.onend?.());
    this.ctx = new AudioContext(); this.ctx.resume(); const mix = this.ctx.createMediaStreamDestination(); for (const s of [this.screen, this.mic]) if (s?.getAudioTracks().length) this.ctx.createMediaStreamSource(new MediaStream(s.getAudioTracks())).connect(mix); this.sound = mix.stream.getAudioTracks()[0];
    this.sv = await playing(new MediaStream([v])); let pic = v; if (this.cam) { this.cv = await playing(this.cam); pic = this.compose(); } for (const x of [v, pic]) try { x.contentHint = 'motion'; } catch { /* older browser */ } // A shared screen is normally kept sharp and drops pictures instead. Games need it smooth.
    this.stream = new MediaStream([pic, this.sound]); return this;
  }
  // Draws the screen with your face in a corner. The timer keeps going when this tab is hidden.
  compose() {
    const c = (this.canvas = h('canvas', { width: this.sv.videoWidth || W, height: this.sv.videoHeight || H })), g = c.getContext('2d', { alpha: false }), s = c.captureStream(0), t = s.getVideoTracks()[0], auto = !t.requestFrame, out = auto ? c.captureStream(30).getVideoTracks()[0] : t;
    this.stopDraw = ticker(33, () => { const v = this.sv; if (!v.videoWidth) return; if (c.width !== v.videoWidth || c.height !== v.videoHeight) { c.width = v.videoWidth; c.height = v.videoHeight; } g.drawImage(v, 0, 0); this.face(g, c.width, c.height); if (!auto) t.requestFrame(); }); return out;
  }
  // A 16:9 picture with an orange edge, about a quarter of the screen wide. Mirrored, like looking in a mirror.
  face(g, w, hh) { const v = this.cv; if (!v?.videoWidth || this.hideCam) return; const fw = Math.round(w * 0.24), fh = Math.round(fw * 9 / 16), m = Math.round(hh * 0.03), e = Math.max(2, Math.round(hh * 0.006)), x = this.corner[1] === 'l' ? m : w - m - fw, y = this.corner[0] === 't' ? m : hh - m - fh, k = Math.min(v.videoWidth / 16, v.videoHeight / 9), sw = k * 16, sh = k * 9; g.fillStyle = '#ff7d55'; g.fillRect(x - e, y - e, fw + e * 2, fh + e * 2); g.save(); g.translate(x + fw, y); g.scale(-1, 1); g.drawImage(v, (v.videoWidth - sw) / 2, (v.videoHeight - sh) / 2, sw, sh, 0, 0, fw, fh); g.restore(); }
  // One small picture of what is on screen now.
  still(w, q) { const v = this.canvas || this.sv, a = v.videoWidth || v.width, b = v.videoHeight || v.height; if (!a) return ''; const c = (this.small ??= h('canvas')); c.width = w; c.height = Math.round(w * b / a); c.getContext('2d').drawImage(v, 0, 0, c.width, c.height); return c.toDataURL('image/jpeg', q); }
  close() { this.stopDraw?.(); this.stopDraw = null; for (const s of [this.screen, this.cam, this.mic, this.stream]) s?.getTracks().forEach((t) => t.stop()); this.ctx?.close().catch(() => {}); for (const v of [this.sv, this.cv]) if (v) v.srcObject = null; }
}
// Turns a capture into a file. Resolves with { blob, secs, thumb } when it ends.
export function record(cap) {
  const type = KINDS.find((k) => MediaRecorder.isTypeSupported(k)), r = new MediaRecorder(cap.stream, { mimeType: type, videoBitsPerSecond: 1100000, // 5 minutes fit in the biggest file that can be posted
     audioBitsPerSecond: 64000 }), bits = [], pics = []; let next = 2, t0 = performance.now(), ended = null;
  const job = { secs: () => (performance.now() - t0) / 1000, stop() { if (r.state !== 'inactive') { ended = job.secs(); r.stop(); } } }, watch = ticker(200, () => { const s = job.secs(); if (s > next && pics.length < 40) { next += 15; pics.push(cap.still(320, 0.6)); } if (s >= MAX + 0.4) job.stop(); });
  job.done = new Promise((ok, no) => { r.ondataavailable = (e) => { if (e.data.size) { bits.push(e.data); } }; r.onerror = () => { watch(); no(new Error('The recording stopped by itself.')); }; r.onstop = () => { watch(); const last = pics.length ? '' : cap.still(320, 0.6); cap.close(); if (!bits.length) return no(new Error('Nothing was recorded.')); ok({ blob: new Blob(bits, { type: type.split(';')[0] }), secs: Math.min(MAX, Math.max(1, Math.round(ended ?? job.secs()))), thumb: pics[Math.floor(pics.length / 2)] || last }); }; });
  cap.onend = () => job.stop(); r.onstart = () => (t0 = performance.now()); r.start(1000); return job; // The clock starts when the browser really starts recording.
}
// Recordings from some browsers don't say how long they are. This makes them seekable.
export function fixLength(v) { v.addEventListener('loadedmetadata', () => { if (v.duration !== Infinity) return; const back = () => { v.removeEventListener('timeupdate', back); v.currentTime = 0; }; v.addEventListener('timeupdate', back); v.currentTime = 1e101; }, { once: true }); return v; }
