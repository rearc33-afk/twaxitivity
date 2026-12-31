// Plays games and syncs their progress to the Twax account.
import { api, h, $, icon, toast } from './lib.js';
import { KIT, MARK } from './kit.js';
import { GameNet } from './gamenet.js';
import { NODE, SERVER_TAG } from './node.js';
import { loadLocal, saveLocal, dropLocal } from './games.js';

// Games other people made run in a sandbox: no network, no access to this site or its login.
const LOCK = `<meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'unsafe-inline' 'unsafe-eval' blob:; style-src 'unsafe-inline'; img-src data: blob:; media-src data: blob:; font-src data:; worker-src blob:; form-action 'none'">`;
const js = (v) => JSON.stringify(v ?? null).replace(/</g, '\\u003c').replace(/\u2028|\u2029/g, '');
// Twax.join({ join(id, name), leave(id), message(id, data) }) gives { id, server }, or null when offline (such as in the preview).
const ONLINE = `join(h){return new Promise(ok=>{this._h=h;this._ok=ok;parent.postMessage({twax:'join'},'*')})},send(d,o){parent.postMessage({twax:'send',data:d,fast:!!(o&&o.fast),to:o&&o.to},'*')}`, LISTEN = `addEventListener('error',e=>parent.postMessage({twax:'error',message:String(e.message||'').slice(0,300)+(e.lineno?' (line '+e.lineno+')':'')},'*'));addEventListener('unhandledrejection',e=>parent.postMessage({twax:'error',message:String(e.reason&&e.reason.message||e.reason).slice(0,300)},'*'));addEventListener('message',e=>{if(e.source!==parent||!e.data||!e.data.twaxNet)return;const m=e.data.twaxNet,h=Twax._h;if(m.ev==='ready'){Twax._ok&&Twax._ok(m.me);return}if(!h)return;if(m.ev==='join')h.join&&h.join(m.id,m.name,m.t);if(m.ev==='leave')h.leave&&h.leave(m.id);if(m.ev==='message')h.message&&h.message(m.id,m.data)});`;
export const wrap = (html, name, save) => `<!doctype html>${LOCK}<script>window.Twax={player:${js(name)},_d:${js(save)},load(){return Promise.resolve(this._d)},save(d){this._d=d;parent.postMessage({twax:'save',data:JSON.parse(JSON.stringify(d===undefined?null:d))},'*')},earn(n){parent.postMessage({twax:'earn',n:+n||0},'*')},${ONLINE}};${LISTEN}</script>${html.startsWith(MARK) ? KIT : html.startsWith(SERVER_TAG) ? NODE : ''}${html}`;
export const sandbox = (html, name, save) => { const f = h('iframe', { class: 'game', sandbox: 'allow-scripts allow-pointer-lock', allow: 'autoplay; fullscreen; gamepad', srcdoc: wrap(html, name, save), title: 'Game' }); const on = (e) => { if (!f.isConnected) return removeEventListener('message', on); if (e.source === f.contentWindow && e.data?.twax === 'join' && !f.dataset.net) f.contentWindow.postMessage({ twaxNet: { ev: 'ready', me: null } }, '*'); }; setTimeout(() => addEventListener('message', on)); return f; };

// Games made on the Create tab are saved as a map and a script, or as one page. This puts them together with the engine that runs them.
export const STUDIO = '<!--TWAX STUDIO-->', file = async (f) => { const r = await fetch('play/' + f, { cache: 'no-cache' }); if (!r.ok) throw new Error("That can't be loaded right now."); return r.text(); };
export const studioPage = async (data) => { const [a, b] = await Promise.all([file('engine.js'), file('studio.js')]); return `<!doctype html><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1,user-scalable=no"><body><script>${a}</script><script>${b}</script><script>runGame(${js(data)})</script>`; };
// Twaxitivity's own games are files in play/. They run in the same sandbox, and can pay points.
const own = async (game) => { const m = !game.author && (game.pays || game.local) && /\/twaxitivity\/play\/(\w+)\.html$/.exec(game.url); if (!m) return null; const page = await file(m[1] + '.html'); if (page.includes('<!--THREE-->')) { const three = await file('three.js'); return page.replace('<!--THREE-->', () => '<script>' + three + '</' + 'script>'); } if (!page.includes('<!--ENGINE-->')) return page; const party = page.includes('<!--PARTY-->') ? await file('party.js') : '', tag = (t) => '<script>' + t + '</' + 'script>', engine = await file('engine.js'); return page.replace('<!--ENGINE-->', () => tag(engine)).replace('<!--PARTY-->', () => tag(party)); };
// Points a game says you earned. The database decides how many count, so the rest waits for the next time.
async function pay(n) { const want = Math.floor(n.owe); if (want < 1 || n.paying) return; n.paying = true; try { const r = await api('earn', { game: n.game.id, points: Math.min(want, 1000) }); n.owe = r.full ? 0 : Math.max(0, n.owe - r.got); n.got += r.got; if (n.got) n.note.textContent = `+${n.got} points`; if (r.full && !n.full) { n.full = true; toast("You've earned all the points games can give for now. You can keep playing."); } } catch { /* tried again soon */ } finally { n.paying = false; } }

let now = null;
export const playing = () => now?.game.id || null;
export async function play(game, me, onchange) {
  if (now) await stop(); const r = game.local ? { save: { data: loadLocal(me, game.local) } } : await api('play', { game: game.id }), mine = await own(game), kept = !game.author && !game.local && /\/play\/(\w+)\.html$/.exec(game.url || '')?.[1], early = kept && !r.save ? loadLocal(me, kept) : null,  box = $('#player'), note = h('span', { class: 'sync' }, ''); let frame; now = { game, me, note, onchange, timer: 0, owe: 0, got: 0 }; if (mine) r.html = mine; else if (r.html?.startsWith(STUDIO)) { const d = JSON.parse(r.html.slice(STUDIO.length)); r.html = d.html || (await studioPage({ ...d, title: game.title })); } if (game.pays) now.payT = setInterval(() => pay(n0), 8000); const n0 = now;
  if (early) { r.save = { data: early }; now.pending = early; now.has = true; now.kept = kept; } // Progress from before the database knew this game.
  if (r.html) { let t; frame = sandbox(r.html, me.name, r.save?.data); frame.dataset.net = '1'; const n = now, tell = (m) => frame.contentWindow?.postMessage({ twaxNet: m }, '*'); now.listen = (e) => { if (e.source !== frame.contentWindow) return; const d = e.data; if (d?.twax === 'join' && !n.net && now === n) { n.net = new GameNet(game.local ? game.carry : game.id, me, tell, game.local ? game.local + '-' : ''); n.net.start().then((x) => tell({ ev: 'ready', me: x })).catch((x) => { toast(x.message + ' Playing offline.'); tell({ ev: 'ready', me: null }); }); } if (d?.twax === 'earn' && game.pays && d.n > 0) n.owe = Math.min(1000, n.owe + Math.min(d.n, 200)); if (d?.twax === 'send') n.net?.send(d.data, d.fast, d.to); if (d?.twax !== 'save') return; now.pending = e.data.data; now.has = true; note.textContent = 'Saving...'; clearTimeout(t); t = setTimeout(flush, 1500); }; addEventListener('message', now.listen); }
  else {
    // Games hosted next to Twaxitivity share its browser storage, so their save can be synced without changing them.
    now.sync = game.keys.length > 0 && new URL(game.url).origin === location.origin; if (now.sync) restore(r.save); frame = h('iframe', { class: 'game', src: game.url, allow: 'autoplay; fullscreen; gamepad; clipboard-write; pointer-lock; keyboard-map', allowfullscreen: true, title: game.title, sandbox: game.author ? 'allow-scripts allow-same-origin allow-pointer-lock allow-forms' : null }); if (now.sync) now.timer = setInterval(flush, 8000);
  }
  box.replaceChildren(h('div', { class: 'pbar' }, h('button', { class: 'btn small', onclick: stop }, 'Exit game'), h('b', {}, game.title), note, h('button', { class: 'btn small', 'aria-label': 'Fullscreen', onclick: () => (document.fullscreenElement ? document.exitFullscreen() : box.requestFullscreen?.() ?? Promise.reject()).catch(() => toast('Fullscreen is blocked here.')) }, icon('full'))), frame);
  box.hidden = false; document.body.classList.add('playing'); note.textContent = game.local ? 'Progress is kept on this device' : now.sync || r.html ? 'Progress syncs to your Twax account' : ''; frame.focus(); frame.addEventListener('load', () => frame.focus()); onchange();
}
const tag = (g) => 'twax.sync.' + g.id, snap = (g) => Object.fromEntries(g.keys.map((k) => [k, localStorage.getItem(k)])), read = (g) => { try { return JSON.parse(localStorage.getItem(tag(g))) || {}; } catch { return {}; } }, any = (d) => Object.values(d).some((v) => v != null);
const put = (g, d) => { for (const k of g.keys) d?.[k] == null ? localStorage.removeItem(k) : localStorage.setItem(k, d[k]); };
// Which copy wins: this browser's, or the one in the account?
function restore(cloud) {
  const { game, me } = now, mark = read(game), mine = mark.who === me.id, local = snap(game);
  if (mark.who && !mine) put(game, cloud?.data); // Someone else used this browser: never mix two people's progress.
  else if (cloud && !(mine && mark.at === cloud.at)) { if (any(local) && !mine) localStorage.setItem('twax.backup.' + game.id, JSON.stringify(local)); put(game, cloud.data); }
  now.last = cloud ? JSON.stringify(cloud.data) : null; localStorage.setItem(tag(game), JSON.stringify({ who: me.id, at: cloud?.at }));
}
let busy = null;
async function flush() {
  if (busy) await busy; if (!now) return; const n = now; let data; if (n.has) { data = n.pending; n.has = false; } else if (n.sync) { data = snap(n.game); if ((!any(data) && !n.last) || JSON.stringify(data) === n.last) return; } else return;
  busy = (async () => { try { if (n.game.local) { saveLocal(n.me, n.game.local, data); n.note.textContent = 'Progress saved on this device'; return; } const r = await api('save', { game: n.game.id, data }); if (n.kept) dropLocal(n.me, n.kept); n.last = JSON.stringify(data); if (n.sync) localStorage.setItem(tag(n.game), JSON.stringify({ who: n.me.id, at: r.at })); n.note.textContent = 'Progress saved'; } catch (e) { n.note.textContent = "Couldn't sync: " + e.message; } })(); await busy; busy = null;
}
export async function stop() { if (!now) return; const n = now; clearInterval(n.timer); clearInterval(n.payT); await flush(); await pay(n); if (now !== n) return; n.net?.stop(); if (n.listen) removeEventListener('message', n.listen); if (document.fullscreenElement) document.exitFullscreen().catch(() => {}); $('#player').hidden = true; $('#player').replaceChildren(); document.body.classList.remove('playing'); now = null; n.onchange(); }
addEventListener('visibilitychange', () => { if (document.hidden) flush(); });
