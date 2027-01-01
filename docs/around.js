// Who is typing, and which page people are on.
import { api, h } from './lib.js';
import { playing } from './player.js';
// ---------- Typing ----------
// In chats everyone can open, this goes straight to people who are online. Twexts and limited chats go through the database, which only tells people who may know.
const on = new Map(), GONE = 6000; let lastSent = 0, lastIn = null, el = null, shownIn = null, app = null, hall = null;
export function around(a, channel) { app = a; hall = channel; channel?.on('broadcast', { event: 'typing' }, ({ payload: p }) => { const c = p && app.channels.find((x) => x.id === p.c); if (c && !c.access && app.online.has(p.who)) heard(p.who, c.id, p.on); }); }
export const heardPrivately = (p) => heard(p.who, p.c || '@' + p.who, p.on);
function heard(who, where, yes) { if (!who || who === app.me.id || !app.people.has(who) || app.blocked?.includes(who)) return; const k = who + ' ' + where; yes ? on.set(k, { who, where, at: Date.now() }) : on.delete(k); draw(); }
function tell(c, yes) { if (!c.pal && !c.access) hall?.send({ type: 'broadcast', event: 'typing', payload: { who: app.me.id, c: c.id, on: yes } }); else if (app.dms) api('typing', { ...(c.pal ? { user: c.pal.id } : { channel: c.id }), on: yes }).catch(() => {}); } // Older databases don't know this yet.
// Call on every key. Says it at most every 3 seconds, and once more when the box is empty or sent.
export function typing(c, text) { const now = Date.now(), k = c.id; if (text.trim()) { if (lastIn === k && now - lastSent < 3000) return; lastIn = k; lastSent = now; tell(c, true); } else stopTyping(c); }
export function stopTyping(c) { if (lastIn !== c.id) return; lastIn = null; lastSent = 0; tell(c, false); }
export function typingLine(where) { shownIn = where; el = h('div', { class: 'typing', 'aria-live': 'off' }); draw(); return el; }
function draw() { if (!el) return; const now = Date.now(); for (const [k, t] of on) if (now - t.at > GONE) on.delete(k); const l = [...on.values()].filter((t) => t.where === shownIn).map((t) => app.person(t.who).name), s = !l.length ? '' : l.length > 3 ? 'Several people are typing' : (l.length > 1 ? l.slice(0, -1).join(', ') + ' and ' : '') + l.at(-1) + (l.length > 1 ? ' are typing' : ' is typing'); if (el.dataset.t === s) return; el.dataset.t = s; el.replaceChildren(...(s ? [h('span', { class: 'dots', 'aria-hidden': 'true' }, h('i'), h('i'), h('i')), s] : [])); }
setInterval(draw, 1000);

// ---------- Pages ----------
const KEY = (me) => 'twax.hidepage.' + me.id, PAGES = { games: 'the Games page', market: 'the Market', shop: 'the Shop', casino: 'the Casino', chess: 'Chess', vidz: 'Vidz', events: 'Events', create: 'making a game', staff: 'the Staff page' };
export const showsPage = (me) => localStorage.getItem(KEY(me)) !== '1', setShowsPage = (me, yes) => (yes ? localStorage.removeItem(KEY(me)) : localStorage.setItem(KEY(me), '1'));
// What others may know about where I am. Private conversations, drafts and settings are left out.
export function myPage(a, [v, id], chatId) { if (!showsPage(a.me)) return ''; if (playing()) return ''; if (v === 'chat') return typeof chatId === 'number' ? 'chat/' + chatId : ''; if (v === 'game') return a.games.some((g) => g.id === id && g.published) ? 'game/' + id : ''; if (v === 'profile') return 'profile/' + (id || a.me.id); return PAGES[v] ? v : ''; }
// Where someone is, as words and a link. Nothing if the viewer can't open it.
export function whereIs(a, who) { const s = spotOf(a, who); return a.online.get(who)?.afk ? { ...s, text: s ? `AFK, ${s.text[0].toLowerCase()}${s.text.slice(1)}` : 'AFK' } : s; }
function spotOf(a, who) {
  const o = a.online.get(who); if (!o) return null; const g = o.game && a.games.find((x) => x.id === o.game && x.published); if (g) return { text: 'Playing ' + g.title, href: '#/game/' + g.id, go: 'Go to the game' }; if (o.game || typeof o.page !== 'string' || !o.page) return null;
  const [v, id] = o.page.split('/'), at = (t, go) => ({ text: t, href: '#/' + o.page, go }); if (v === 'chat') { const c = a.channels.find((x) => x.id === +id); return c ? at(c.kind === 'call' ? `Looking at ${c.name}` : `In #${c.name}`, 'Go there') : null; } if (v === 'game') { const q = a.games.find((x) => x.id === id && x.published); return q ? at(`Looking at ${q.title}`, 'Go there') : null; } if (v === 'profile') return a.people.has(id) ? at(id === who ? 'On their profile' : `Looking at ${id === a.me.id ? 'your' : a.person(id).name + "'s"} profile`, 'Go there') : null; if (v === 'staff' && !['admin', 'head_admin', 'owner'].includes(a.me.role)) return null; return PAGES[v] && !id ? at(v === 'create' ? 'Making a game' : `On ${PAGES[v]}`, 'Go there') : null;
}
