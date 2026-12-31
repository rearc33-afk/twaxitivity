// Chat and donations next to a live stream. Messages go through the database, which checks them, so nobody can fake a name or a donation.
import { api, h, icon, toast, act, box, shut, rank, face } from './lib.js';
import { Steady } from './steady.js';
import { pts } from './shop.js';
const n0 = (n) => Number(n).toLocaleString('en-US');
export class LiveChat {
  // told(message, isNew): every message, for alerts on the stream.
  constructor(app, host, told) {
    Object.assign(this, { app, host, told }); this.mine = host === app.me.id; this.ids = new Set(); this.sum = 0; this.list = h('div', { class: 'lcl', role: 'log', 'aria-label': 'Stream chat' }); this.total = h('span', { class: 'dim small grow' });
    this.input = h('input', { maxlength: 200, placeholder: 'Say something', 'aria-label': 'Message the stream', autocomplete: 'off' });
    const f = h('form', { class: 'lcf', onsubmit: async (e) => { e.preventDefault(); const t = this.input.value.trim(); if (!t) return; this.input.value = ''; try { this.add(await api('live_say', { host, text: t })); } catch (x) { if (!this.input.value) this.input.value = t; toast(x.message); } } }, this.input, h('button', { class: 'send', 'aria-label': 'Send', title: 'Send' }, icon('send')));
    this.head = h('div', { class: 'lch' }, h('b', {}, 'Chat'), this.total); this.el = h('aside', { class: 'lchat' }, this.head, this.list, !this.mine && h('button', { class: 'btn small go', type: 'button', onclick: () => this.give() }, 'Donate points'), f);
    this.line = new Steady('twax:livechat:' + host, { private: true, broadcast: { self: false } }, (ch) => ch.on('broadcast', { event: 'say' }, ({ payload }) => this.add(payload)).on('broadcast', { event: 'gone' }, ({ payload }) => this.gone(payload?.id)), (s) => { if (s === 'up') this.load(); }); this.load();
  }
  async load() { try { const r = await api('live_log', { host: this.host }); if (this.shut) return; for (const m of r) this.add(m, true); if (!r.length && !this.ids.size) this.list.replaceChildren(h('p', { class: 'dim small' }, this.mine ? 'Nobody has said anything yet.' : 'Be the first to say something!')); } catch { /* tried again when the line is back */ } }
  add(m, old) {
    if (this.shut || !m?.id || this.ids.has(m.id)) return; if (!this.ids.size) this.list.replaceChildren(); this.ids.add(m.id); const p = this.app.person(m.who); if (m.points) { this.sum += m.points; this.total.textContent = `${n0(this.sum)} points donated`; } if (this.app.blocked?.includes(m.who)) return;
    const low = this.list.scrollHeight - this.list.scrollTop - this.list.clientHeight < 60, can = this.mine || m.who === this.app.me.id || rank(this.app.me.role) > rank(p.role), el = h('div', { class: 'lcm' + (m.points ? ' gift' : ''), 'data-id': m.id }, face(p, 'sm'), h('div', { class: 'grow' }, h('button', { class: 'link n ' + p.role, type: 'button', onclick: () => this.app.card(m.who) }, m.name), m.points ? h('b', { class: 'amt' }, ` donated ${pts(m.points)}`) : '', m.text && h('div', { class: 'body' }, m.text)), can && !m.points && h('button', { class: 'tiny', type: 'button', 'aria-label': 'Delete message', onclick: act(async () => { await api('live_unsay', { id: m.id }); this.gone(m.id); }) }, icon('trash')));
    const next = [...this.list.children].find((e) => +e.dataset.id > m.id); next ? next.before(el) : this.list.append(el); while (this.list.childElementCount > 150) this.list.firstChild.remove(); if (low || m.who === this.app.me.id) this.list.scrollTop = 1e9; this.told?.(m, !old);
  }
  gone(id) { this.list.querySelector(`[data-id="${+id}"]`)?.remove(); }
  give() {
    const have = Math.floor((this.app.wallet?.cash || 0) / 100), who = this.app.person(this.host).name, amt = h('input', { type: 'number', min: 1, max: 10000, step: 1, value: 50, required: true, 'aria-label': 'Points' }), say = h('input', { maxlength: 200, autocomplete: 'off', placeholder: 'Great stream!' }), err = h('p', { class: 'err', role: 'alert' }), go = h('button', { class: 'btn go' }), draw = () => { go.textContent = `Donate ${pts(+amt.value || 0)}`; }; amt.addEventListener('input', draw); draw();
    box(h('form', { class: 'give', onsubmit: async (e) => { e.preventDefault(); go.disabled = true; err.textContent = ''; try { const m = await api('live_give', { host: this.host, points: +amt.value, text: say.value.trim() }); this.add(m); shut(); toast('Thanks for donating!'); this.app.refresh().catch(() => {}); } catch (x) { err.textContent = x.message; } finally { go.disabled = false; } } }, h('h2', {}, `Donate to ${who}`), h('p', { class: 'dim' }, `You have ${pts(have)}. The points go straight to ${who}, and you can't take them back.`), h('div', { class: 'row' }, [10, 50, 100, 500].map((n) => h('button', { type: 'button', class: 'btn small', onclick: () => { amt.value = n; draw(); } }, String(n)))), h('label', { class: 'field' }, h('span', {}, 'Points'), amt), h('label', { class: 'field' }, h('span', {}, 'Message (optional)'), say), err, go));
  }
  close() { this.shut = true; this.line.close(); }
}
