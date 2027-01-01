// Small shared helpers: safe element building, the database call, dialogs and toasts.
import { SUPABASE_URL, SUPABASE_KEY } from './config.js';
// worker: keeps the connection alive while the tab is in the background, where normal timers fall asleep.
export const sb = window.supabase.createClient(SUPABASE_URL, SUPABASE_KEY, { auth: { storageKey: 'twaxitivity-login' }, realtime: { worker: true } });
export const $ = (s, r = document) => r.querySelector(s);
const SVG = new Set(['svg', 'path', 'circle', 'rect']);
// Strings always become text, never HTML, so nothing a person types can run.
export function h(tag, props = {}, ...kids) {
  const el = SVG.has(tag) ? document.createElementNS('http://www.w3.org/2000/svg', tag) : document.createElement(tag);
  for (const [k, v] of Object.entries(props || {})) { if (k.startsWith('on')) el.addEventListener(k.slice(2), v); else if (k === 'style') el.style.cssText = v; else if (v !== false && v != null) el.setAttribute(k, v === true ? '' : v); }
  el.append(...kids.flat(9).filter((x) => x != null && x !== false)); return el;
}
const P = { play: 'M7 4.5l12 7.5-12 7.5z', pause: 'M8 5v14M16 5v14', vid: 'M3 6h12v12H3zM15 10.5l6-3.5v10l-6-3.5z', image: 'M4 5h16v14H4zM4 16l5-5 4 4 2-2 5 5M15.5 8.5h.01', games: 'M7 7h10a5 5 0 0 1 5 5v2a4 4 0 0 1-7 2.6H9A4 4 0 0 1 2 14v-2a5 5 0 0 1 5-5zM8 10v4M6 12h4M16 11h.01M18 13h.01', chat: 'M4 5h16v11H9l-5 4z', make: 'M4 20l4-1L19 8l-3-3L5 16zM14 7l3 3', staff: 'M12 3l8 3v6c0 5-4 8-8 9-4-1-8-4-8-9V6z', mic: 'M12 3a3 3 0 0 1 3 3v5a3 3 0 0 1-6 0V6a3 3 0 0 1 3-3zM5 11a7 7 0 0 0 14 0M12 18v3', cam: 'M3 7h12v10H3zM15 11l6-3v8l-6-3', screen: 'M3 5h18v11H3zM9 20h6M12 16v4', leave: 'M3 14c5-5 13-5 18 0l-3 3-4-2v-3h-4v3l-4 2z', trash: 'M5 7h14M9 7V4h6v3M7 7l1 13h8l1-13', x: 'M6 6l12 12M18 6L6 18', full: 'M4 9V4h5M20 9V4h-5M4 15v5h5M20 15v5h-5', search: 'M11 4a7 7 0 1 1 0 14 7 7 0 0 1 0-14zM16 16l5 5', call: 'M5 4h4l2 5-3 2a12 12 0 0 0 5 5l2-3 5 2v4c0 1-1 2-2 2C10 21 3 14 3 6c0-1 1-2 2-2z', plus: 'M12 5v14M5 12h14', event: 'M4 6h16v14H4zM4 10h16M8 3v4M16 3v4', market: 'M3 20h18M4 15l5-5 4 3 7-8M15 5h5v5', person: 'M12 4a4 4 0 1 1 0 8 4 4 0 0 1 0-8zM4 21c0-5 4-7 8-7s8 2 8 7', shop: 'M5 8h14l1 12H4zM9 11V7a3 3 0 0 1 6 0v4', invite: 'M10 4a4 4 0 1 1 0 8 4 4 0 0 1 0-8zM3 20c0-4 3-6 7-6 2 0 3.5.5 4.7 1.4M18 14v7M14.5 17.5h7', send: 'M4 4l17 8-17 8 3-8zM7 12h7', cog: 'M12 9a3 3 0 1 1 0 6 3 3 0 0 1 0-6zM12 2.5v3M12 18.5v3M2.5 12h3M18.5 12h3M5.3 5.3l2.1 2.1M16.6 16.6l2.1 2.1M18.7 5.3l-2.1 2.1M7.4 16.6l-2.1 2.1', gear: 'M4 7h9M17 7h3M4 17h3M11 17h9M15 5v4M9 15v4', kick: 'M10 4H4v16h6M9 12h11M16 8l4 4-4 4' };
export const icon = (n) => h('svg', { viewBox: '0 0 24 24', class: 'ic', 'aria-hidden': 'true' }, h('path', { d: P[n] }));
// These only look things up, so they can safely be asked again after a hiccup, and don't wait forever for an answer.
const LOOKS = new Set(['state', 'page', 'shop', 'messages', 'dm_list', 'vids', 'vid_view', 'staff', 'email_of', 'market_pass', 'pics', 'game_pics', 'passes', 'chess', 'chess_get', 'chess_games']);
export async function api(action, body = {}) {
  const look = LOOKS.has(action) || (action === 'casino' && !Object.keys(body).length); let data, error, status, down;
  for (let i = 0; ; i++) {
    const ask = sb.rpc('twax', { action, body }); ({ data, error, status } = await (look && AbortSignal.timeout ? ask.abortSignal(AbortSignal.timeout(9000)) : ask));
    down = !!error && (!status || status === 408 || status === 429 || status >= 502); if (!down || !look || i === 2) break; await new Promise((ok) => setTimeout(ok, 500 + i * 1200 + Math.random() * 400));
  }
  if (error) throw new Error(down ? "Can't reach Twaxitivity. Check your connection." : error.code === 'PGRST202' ? "Twaxitivity's database isn't set up yet. The owner needs to run setup.sql in Supabase." : error.code === 'P0001' ? error.message : /fetch|network/i.test(error.message) ? "Can't reach Twaxitivity. Check your connection." : 'Something went wrong. Try again.');
  if (typeof data?.banned === 'string') { dispatchEvent(new CustomEvent('twax-banned', { detail: data.banned })); throw Object.assign(new Error('This account is banned.'), { banned: true }); }
  return data;
}
// A page that could not be loaded, with a way to try again.
export const failed = (e, again) => [h('p', { class: 'note' }, e.message), h('button', { class: 'btn', onclick: act(async () => { await again(); }) }, 'Try again')];
// A piece of a page that says where someone is. It is drawn again each time that changes.
export function whereabouts(tag, props, draw) { const el = h(tag, { ...props, 'data-where': '' }); el.where = () => { const k = draw(); el.replaceChildren(...[k].flat(9).filter((x) => x != null && x !== false)); el.hidden = !el.childNodes.length; }; el.where(); return el; }
export const drawWhere = () => { for (const e of document.querySelectorAll('[data-where]')) e.where?.(); };
let tt, toastAt = 0, toastFor = 0; const unToast = () => { clearTimeout(tt); try { $('#toast').hidePopover(); } catch { /* closed */ } };
export function toast(msg) { const t = $('#toast'); t.textContent = msg; try { t.hidePopover(); } catch { /* not open */ } t.showPopover?.(); clearTimeout(tt); toastAt = Date.now(); toastFor = msg.length < 12 ? 2000 : 4500; tt = setTimeout(unToast, toastFor); }
// A note doesn't follow you to another page, and doesn't hang around because the browser paused its timer in the background.
addEventListener('hashchange', () => { if (Date.now() - toastAt > 700) unToast(); }); document.addEventListener('visibilitychange', () => { if (Date.now() - toastAt > toastFor) unToast(); });
// A small "Saved" next to what was changed. Shows nothing when that page is already gone.
export function savedBy(el) { if (!el.isConnected) return; el.parentElement.querySelector('.savedby')?.remove(); const s = h('span', { class: 'savedby', role: 'status' }, 'Saved'); el.before(s); setTimeout(() => s.remove(), 1800); }
// Runs work, shows any problem as a toast, and blocks double clicks on the button.
export const act = (fn) => async (e) => { const b = e?.currentTarget; if (b?.disabled) return; if (b && 'disabled' in b) b.disabled = true; try { return await fn(e); } catch (x) { toast(x.message); } finally { if (b && 'disabled' in b) b.disabled = false; } };
export function box(...kids) { const d = $('#box'); d.className = ''; d.replaceChildren(h('button', { class: 'x', 'aria-label': 'Close', onclick: () => d.close() }, icon('x')), ...kids.flat().filter(Boolean)); if (!d.open) d.showModal(); return d; }
export const shut = () => $('#box').close();
export function form(title, fields, go, fn, note) {
  const err = h('p', { class: 'err', role: 'alert' }), f = h('form', { onsubmit: async (e) => { e.preventDefault(); const b = $('.go', f); b.disabled = true; err.textContent = ''; try { await fn(Object.fromEntries(new FormData(f))); shut(); } catch (x) { err.textContent = x.message; } finally { b.disabled = false; } } }, h('h2', {}, title), note && h('p', { class: 'dim' }, note), fields.map((x) => (x instanceof Node ? x : field(x))), err, h('button', { class: 'btn go' }, go)); box(f); $('input,textarea,select', f)?.focus();
}
export const field = ([name, label, o = {}]) => h('label', { class: 'field' }, h('span', {}, label), o.area ? h('textarea', { name, rows: o.area, maxlength: o.max, required: o.req }, o.value || '') : o.pick ? h('select', { name }, o.pick.map(([v, t]) => h('option', { value: v, selected: v === o.value }, t))) : h('input', { name, type: o.type || 'text', value: o.value, maxlength: o.max, minlength: o.min, required: o.req, placeholder: o.ph, autocomplete: o.auto || 'off' }), o.hint && h('small', { class: 'dim' }, o.hint));
export const confirmBox = (q, yes, fn) => box(h('h2', {}, q), h('div', { class: 'row' }, h('button', { class: 'btn bad', onclick: act(async () => { await fn(); shut(); }) }, yes), h('button', { class: 'btn', onclick: shut }, 'Cancel')));
// Someone's email with a copy button, for staff and OGs. It is asked for one person at a time. Empty when this person may not see it.
export function emailLine(me, p) {
  const el = h('p', { class: 'pmail', hidden: true }); if ((rank(me.role) < 1 && me.role !== 'og') || p.id === me.id || rank(p.role) > rank(me.role)) return el;
  api('email_of', { user: p.id }).then(({ email }) => { if (!email) return; el.replaceChildren(h('span', {}, email), h('button', { type: 'button', class: 'btn small', onclick: async () => { try { await navigator.clipboard.writeText(email); toast('Email copied.'); } catch { toast(email); } } }, 'Copy')); el.hidden = false; }).catch(() => {}); return el; // Older databases don't know this yet.
}
export const plural = (n, w) => `${Number(n).toLocaleString('en-US')} ${w}${n === 1 ? '' : 's'}`;
export const ROLES = { owner: 'Owner', head_admin: 'Head admin', admin: 'Admin', og: 'OG', member: 'Member' }, BONUS = { owner: 1.6, head_admin: 1.4, admin: 1.2, og: 1.2 }, canAsk = (r) => r === 'admin' || r === 'og', rank = (r) => ({ owner: 3, head_admin: 2, admin: 1 }[r] || 0);
export const ACCESS = ['Everyone', 'Admins and up', 'Head admins and up'];
export const COLORS = ['#2f6bff', '#ff5a36', '#12a071', '#b548e0', '#e0a100', '#e23d74', '#0e9fc4', '#5c6675'];
// How everyone looks now, by id. Uploaded pictures are fetched in small batches the first time they are needed.
export const looks = new Map(); const pics = new Map(), want = new Map(); let picT;
// Pictures of games work the same way.
const gpics = new Map(), gwant = new Map(); let gpicT;
export function gamePic(g, el) {
  const put = (e, d) => { const t = e.querySelector('.adtag'); e.replaceChildren(h('img', { src: d, alt: '' }), ...(t ? [t] : [])); }, key = g.id + ':' + g.pic; if (gpics.has(key)) return put(el, gpics.get(key)); const w = gwant.get(key) || { id: g.id, els: [] }; w.els.push(el); gwant.set(key, w); clearTimeout(gpicT);
  gpicT = setTimeout(async () => { const all = [...gwant]; gwant.clear(); for (let i = 0; i < all.length; i += 12) { const part = all.slice(i, i + 12); try { const r = await api('game_pics', { ids: part.map(([, x]) => x.id) }); for (const [k, x] of part) if (r[x.id]) { gpics.set(k, r[x.id]); for (const e of x.els) put(e, r[x.id]); } } catch { /* the emoji stays */ } } }, 30);
}
export function picture(q, el) {
  const put = (e, d) => e.replaceChildren(h('img', { src: d, alt: '' })), key = q.id + ':' + q.pic; if (pics.has(key)) return put(el, pics.get(key)); const w = want.get(key) || { id: q.id, els: [] }; w.els.push(el); want.set(key, w); clearTimeout(picT);
  picT = setTimeout(async () => { const all = [...want]; want.clear(); for (let i = 0; i < all.length; i += 40) { const part = all.slice(i, i + 40); try { const r = await api('pics', { ids: part.map(([, x]) => x.id) }); for (const [k, x] of part) if (r[x.id]) { pics.set(k, r[x.id]); for (const e of x.els) put(e, r[x.id]); } } catch { /* the letter stays */ } } }, 30);
}
export const face = (p, cls = '') => { const q = looks.get(p?.author || p?.id) || p, el = h('span', { class: 'face ' + cls, style: `background:${q?.color || '#5c6675'}`, 'aria-hidden': 'true' }, q?.emoji || (q?.name || '?')[0].toUpperCase()); if (q?.pic) picture(q, el); return el; };
