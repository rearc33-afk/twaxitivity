// Everyone's page: bio, money, stats and games. Also the 3rds reward and the Pixel Market tab.
import { seeThrough } from './backdrop.js';
import { whereIs } from './around.js';
import { api, h, act, toast, form, face, icon, ROLES, BONUS, rank, plural, emailLine, failed, whereabouts } from './lib.js';
export const money = (c) => new Intl.NumberFormat('en-US', { style: 'currency', currency: 'USD', maximumFractionDigits: 0 }).format(Math.trunc((c || 0) / 100)); // Whole points only
const gone = (t) => { const m = Math.max(1, Math.ceil((new Date(t) - Date.now()) / 6e4)); return m < 60 ? plural(m, 'minute') : plural(Math.round(m / 60), 'hour'); };
// 3rds: ready every 8 hours for 20 minutes. Claimed in time, the next one is double.
export const thirdsReady = (app) => { const d = app.wallet?.thirds; return !!d && (d.ready || new Date(d.next) <= new Date()); };
const mins = (t) => Math.max(1, Math.ceil((new Date(t) - Date.now()) / 6e4)), inTime = (d) => d.streak > 0 && new Date(d.ends) > new Date();
function thirds(app) {
  const d = app.wallet?.thirds; if (!d) return null; const ready = thirdsReady(app), live = ready && inTime(d), more = (app.ogs && BONUS[app.me.role]) || 1, base = 10000 * more, pay = ready && !live ? base : d.amount, top = app.thirdsMax * 100 * more, left = h('b', {}), draw = () => { if (ready && live && !inTime(d)) { app.refresh().catch(() => {}); return; } left.textContent = ready ? `Your ${money(pay)} 3rds reward is ready` + (live ? `, ${plural(mins(d.ends), 'minute')} left` : '') : `Next 3rds in ${gone(d.next)}`; }; draw(); const t = setInterval(() => (left.isConnected ? draw() : clearInterval(t)), 5000);
  return h('div', { class: 'daily' + (ready ? ' ready' : '') }, h('div', { class: 'grow' }, left, h('div', { class: 'dim' }, `${d.streak && (live || !ready) ? `${d.streak} in a row. ` : ''}Your 3rds are ready every 8 hours. Claim within 20 minutes and the next one doubles, up to ${money(top)}. Miss it and you start again at ${money(base)}.`)), h('button', { class: 'btn go', disabled: !ready, onclick: act(async () => { const r = await api('thirds'); toast(`You got ${money(r.got)}! Come back in 8 hours for ${money(r.thirds.amount)}.`); await app.refresh(); }) }, ready ? 'Claim' : 'Claimed'));
}
// Tells people on the site when their 3rds are ready.
export function nudge(app) { const d = app.wallet?.thirds; if (!d?.streak || !thirdsReady(app) || !inTime(d)) return; if (localStorage.getItem('twax.thirds') === d.next) return; localStorage.setItem('twax.thirds', d.next); const m = `Your ${money(d.amount)} 3rds reward is ready. ${plural(mins(d.ends), 'minute')} left!`; toast(m); if ('Notification' in window && Notification.permission === 'granted' && document.hidden) try { new Notification('3rds reward', { body: m, icon: 'logo.svg', tag: 'twax-thirds' }).onclick = () => { focus(); location.hash = '#/profile/' + app.me.id; }; } catch { /* some phones only allow this from a service worker */ } }
const stat = (n, t) => h('div', { class: 'stat' }, h('b', {}, n), h('span', {}, t));
export function profilePage(app, id) {
  const el = h('div', { class: 'page prof' }, h('p', { class: 'dim' }, 'Loading...')), self = id === app.me.id;
  const load = async () => {
    let p; try { p = await api('page', { user: id }); } catch (e) { if (!el.ready) el.replaceChildren(...failed(/Unknown action/.test(e.message) ? new Error('Profiles are not set up yet. The owner needs to run the newest setup.sql in Supabase.') : e, load)); return; } el.ready = true; const made = app.games.filter((x) => app.maker(x) === id && (x.published || self));
    el.replaceChildren(...[h('div', { class: 'phead' }, self ? h('button', { class: 'editface', 'aria-label': 'Change your picture', onclick: app.look }, face(p, 'huge'), h('span', {}, 'Change')) : app.dotted(p, 'huge'), h('div', { class: 'grow' }, h('h1', {}, p.name), h('p', { class: 'dim' }, p.role !== 'member' && h('span', { class: 'badge ' + p.role }, ROLES[p.role]), p.role !== 'member' && ' ', whereabouts('span', {}, () => { const spot = !self && whereIs(app, id); return app.online.has(id) || self ? (spot && !spot.href ? spot.text : spot ? h('a', { class: 'link', href: spot.href }, spot.text) : 'Online') : 'Offline'; }), `, joined ${new Date(p.joined).toLocaleDateString([], { month: 'long', year: 'numeric' })}`), emailLine(app.me, p), h('p', { class: 'bio' }, p.bio || (self ? 'You have no bio yet. Tell people about yourself.' : 'No bio yet.')), self && app.ogs && BONUS[p.role] && h('p', { class: 'dim' }, `You earn ${BONUS[p.role]}x points from games, 3rds and events.`), h('div', { class: 'row' }, self ? [h('button', { class: 'btn', onclick: app.look }, 'Change picture'), h('button', { class: 'btn', onclick: () => form('Your bio', [['text', 'About you', { area: 4, max: 300, value: p.bio, hint: "Everyone can read this. Don't share your full name, school, address or phone number." }]], 'Save bio', async (d) => { await api('bio', d); toast('Bio saved.'); await load(); }) }, p.bio ? 'Edit bio' : 'Write a bio'), h('a', { class: 'btn', href: '#/you' }, 'Settings')] : [app.dms && h('button', { class: 'btn go', onclick: () => app.message(id) }, 'Twext'), h('button', { class: 'btn', onclick: () => app.card(id) }, 'More')]))),
      self && thirds(app),
      h('section', {}, h('h2', {}, 'Money'), h('div', { class: 'stats' }, stat(money(p.cash), 'Cash'), stat(money(p.worth), 'Worth with shares'), stat('#' + p.rank, 'Richest player')), p.shares.length > 0 && h('p', {}, 'Owns ', p.shares.slice(0, 8).map((s, i) => [i ? ', ' : '', h('b', {}, s.ticker), ` ${money(s.worth)}`])), self && h('div', { class: 'row' }, h('a', { class: 'btn go', href: '#/market' }, 'Open Pixel Market'))),
      h('section', {}, h('h2', {}, 'Stats'), h('div', { class: 'stats' }, stat(p.games, p.games === 1 ? 'Game played' : 'Games played'), stat(p.plays, 'Times played'), stat(p.messages, p.messages === 1 ? 'Message' : 'Messages'), stat(p.events, p.events === 1 ? 'Event joined' : 'Events joined'), stat(p.streak, '3rds in a row'), stat(p.made, p.made === 1 ? 'Game made' : 'Games made'), p.made > 0 && stat(p.made_plays, 'Plays on their games')), p.favorite && h('p', {}, 'Plays most: ', h('b', {}, p.favorite))),
      made.length > 0 && h('section', {}, h('h2', {}, self ? 'Games you made' : `Games by ${p.name}`), h('div', { class: 'grid' }, made.map(app.gcard)))].filter(Boolean));
  }; el.reload = load; load(); return el;
}

// Pixel Market runs in a frame. A short-lived pass signs it in, so there is no second account.
const PASS = 'twax-market-pass';
export function marketTab(app) {
  const el = h('div', { class: 'market' }, h('p', { class: 'dim pad' }, 'Opening Pixel Market...')); let frame, tries = 0;
  const enter = async () => { try { const r = await api('market_pass'); localStorage.setItem(PASS, r.token); if (!frame) { frame = h('iframe', { src: 'market/index.html', title: 'Pixel Market', onload: () => seeThrough(frame) }); el.replaceChildren(frame); } else frame.contentWindow.location.reload(); } catch (e) { el.replaceChildren(h('div', { class: 'page' }, ...failed(/Unknown action/.test(e.message) ? new Error('Pixel Market is not set up here yet. The owner needs to run the newest setup.sql in Supabase.') : e, enter))); } };
  const on = (e) => { if (!el.isConnected && frame) return removeEventListener('message', on); if (frame && e.source === frame.contentWindow && e.origin === location.origin && e.data === 'market-login' && ++tries < 4) enter(); }; addEventListener('message', on); enter(); return el;
}
export const forget = () => localStorage.removeItem(PASS);

// ---------- Paid for turning up at an event ----------
const asked = new Map();
export async function attend(app, inCall, wrote) {
  for (const e of app.events || []) { const t = new Date(e.starts) - Date.now(); if (e.paid !== false || t > 0 || t + e.mins * 6e4 < 0 || (e.channel !== inCall && e.channel !== wrote) || Date.now() - (asked.get(e.id) || 0) < 20000) continue; asked.set(e.id, Date.now()); try { const r = await api('event_claim', { event: e.id }); e.paid = true; toast(r.got ? `You got ${money(r.got)} for joining ${e.title}!` : `Thanks for joining ${e.title}! You already got paid for 3 events today.`); await app.refresh(); } catch { /* tried again later */ } }
}
