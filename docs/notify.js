// Pop-ups at the top of the screen for call invites and Twexts. They show over games too, even in fullscreen.
import { h, face, icon, act, toast, api } from './lib.js';
import { playing } from './player.js';
const stack = h('div', { id: 'pops', 'aria-live': 'polite' }); let ac = null;
// In fullscreen only what is inside the fullscreen element can be seen.
const home = () => { const f = document.fullscreenElement, to = f && f.tagName !== 'IFRAME' ? f : document.body; if (stack.parentElement !== to) to.append(stack); }; document.addEventListener('fullscreenchange', home);
addEventListener('pointerdown', () => { try { ac ??= new AudioContext(); } catch { /* silent */ } }, { once: true });
function ding(notes) { if (!ac) return; try { ac.resume(); notes.forEach((f, i) => { const o = ac.createOscillator(), g = ac.createGain(), t = ac.currentTime + i * 0.16; o.type = 'triangle'; o.frequency.value = f; g.gain.setValueAtTime(0.13, t); g.gain.exponentialRampToValueAtTime(0.001, t + 0.3); o.connect(g).connect(ac.destination); o.start(t); o.stop(t + 0.32); }); } catch { /* silent */ } }
function pop(key, who, title, text, buttons, secs, extra) {
  home(); stack.querySelector(`[data-key="${CSS.escape(key)}"]`)?.remove(); while (stack.childElementCount > 2) stack.firstChild.remove(); let t; const el = h('div', { class: 'pop', role: 'alert', 'data-key': key }), close = () => { clearTimeout(t); el.remove(); }, wait = () => { clearTimeout(t); t = setTimeout(close, secs * 1000); };
  el.append(face(who), h('div', { class: 'grow' }, h('b', {}, title), h('div', { class: 'ptext' }, text), playing() && h('small', {}, 'Press Esc if your mouse is stuck in the game')), h('div', { class: 'row' }, buttons(close).map(([t2, c, fn]) => h('button', { class: 'btn small ' + c, onclick: act(async () => { await fn(); }) }, t2)), h('button', { class: 'x2', 'aria-label': 'Close', onclick: close }, icon('x')))); if (extra) el.append(extra(close, () => clearTimeout(t))); stack.append(el); wait();
  if (document.hidden && 'Notification' in window && Notification.permission === 'granted') try { new Notification(title, { body: text, icon: 'logo.svg', tag: 'twax-' + key }).onclick = () => focus(); } catch { /* some phones only allow this from a service worker */ }
  return close;
}
export function invited(app, who, channel, join) {
  const p = app.person(who), c = app.channels.find((x) => x.id === channel); if (!c || app.blocked?.includes(who)) return; const n = app.calls.filter((x) => x.channel === channel).length; ding([659, 880, 659, 880]);
  pop('call-' + who, p, `${p.name} invited you to a call`, `${c.name}${n ? `, ${n} ${n === 1 ? 'person' : 'people'} there` : ''}`, (close) => [['Join', 'go', async () => { await join(channel); close(); }], ['Not now', '', close]], 25);
}
const seen = new Map(); let first = true;
// Called after every refresh. Shows Twexts that arrived since the last look, unless that chat is open.
export function twexts(app, open) {
  for (const d of app.dms || []) { const old = seen.get(d.who) || 0; seen.set(d.who, Math.max(old, d.last)); if (first || !d.unread || d.last <= old || open === '@' + d.who || app.blocked?.includes(d.who)) continue; const p = app.person(d.who); ding([784, 1046]);
    pop('dm-' + d.who, p, `${p.name} Twexted you`, d.text || 'New Twext', (close) => (playing() ? [] : [['Open', 'go', () => { close(); app.message(d.who); }]]), 14, (close, hold) => { const i = h('input', { placeholder: `Reply to ${p.name}`, 'aria-label': `Reply to ${p.name}`, maxlength: 1000, autocomplete: 'off', onfocus: hold }); return h('form', { class: 'preply', onsubmit: async (e) => { e.preventDefault(); const text = i.value.trim(); if (!text) return; i.disabled = true; try { await api('dm_send', { user: d.who, text }); await api('dm_list', { user: d.who }); toast('Sent.'); close(); document.querySelector('#player:not([hidden]) iframe')?.focus(); app.refresh().catch(() => {}); } catch (x) { i.disabled = false; toast(x.message); } } }, i, h('button', { class: 'send', 'aria-label': 'Send reply' }, icon('send'))); }); }
  first = false;
}
// Opening the chat yourself answers the pop-up.
export const answered = (who) => { stack.querySelector(`[data-key="${CSS.escape('dm-' + who)}"]`)?.remove(); };
export const forgetPops = () => { seen.clear(); first = true; stack.replaceChildren(); };
