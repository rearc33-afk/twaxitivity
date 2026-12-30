// Opens Studio over the site. The editor (play/studio.html) runs in a sandbox and asks this page to save, play and publish.
import { api, h, toast, form, COLORS } from './lib.js';
import { STUDIO, wrap, sandbox, studioPage, file } from './player.js';
import { pts } from './shop.js';
const key = (app, id) => `twax.studio.${app.me.id}.${id || 'new'}`, get = (k) => { try { return JSON.parse(localStorage.getItem(k)); } catch { return null; } }, put = (k, v) => { try { localStorage.setItem(k, JSON.stringify(v)); } catch { /* storage is full or off */ } };
export const draftOf = (app, id) => get(key(app, id))?.data || null, dropDraft = (app, id) => localStorage.removeItem(key(app, id));
const pack = (d) => STUDIO + JSON.stringify(d).replace(/</g, '\\u003c');
let open = null;
export const studioOpen = () => !!open;
export function closeStudio() { if (!open) return; removeEventListener('message', open.on); open.el.remove(); open = null; document.body.classList.remove('playing'); }

// g: the game to change, or nothing for a new one.
export async function openStudio(app, g) {
  closeStudio(); const ready = !app.games.length || 'studio' in app.games[0]; let id = g?.id || null, data = draftOf(app, id), was = !!data; if (!data && g) data = JSON.parse((await api('game_html', { game: g.id })).slice(STUDIO.length)); const page = await file('studio.html'), [engine, run] = await Promise.all([file('engine.js'), file('studio.js')]), tag = (s) => '<script>' + s + '</' + 'script>';
  const frame = h('iframe', { class: 'game', title: 'Studio', sandbox: 'allow-scripts allow-popups allow-popups-to-escape-sandbox', allow: 'clipboard-write', srcdoc: wrap(page.replace('<!--ENGINE-->', () => tag(engine)).replace('<!--STUDIO-->', () => tag(run)), app.me.name, null) }), el = h('div', { id: 'studio' }, frame), say = (m) => frame.contentWindow?.postMessage(m, '*'); let test = null, trouble = '';
  const now = () => app.games.find((x) => x.id === id), stopTest = () => { if (!test) return; test.remove(); test = null; frame.hidden = false; frame.focus(); if (trouble) say({ studioError: trouble }); };
  const tryIt = async (d) => { stopTest(); trouble = ''; const note = h('span', { class: 'sync' }, 'Only you can see this'), f = sandbox(await studioPage({ ...d, auto: true }), app.me.name, null); test = h('div', { class: 'test' }, h('div', { class: 'pbar' }, h('button', { class: 'btn small', onclick: stopTest }, 'Stop and edit'), h('b', {}, d.title || 'My game'), note), f); test.frame = f; test.note = note; frame.hidden = true; el.append(test); f.addEventListener('load', () => f.focus()); };
  const send = async (d, info, publish) => { const old = id, r = await api('game_put', { ...(id ? { game: id } : {}), title: info.title, about: info.about || '', icon: info.icon || '🎮', color: info.color || app.me.color, news: info.news || '', html: pack({ ...d, title: info.title }), publish }); id = r.id; dropDraft(app, old); say({ studioClean: true }); await app.refresh(); return r; };
  const act2 = async (m) => {
    const d = m.data; if (d) put(key(app, id), { data: d, at: Date.now() }); const cur = now();
    if (m.studio === 'ready') { if (data) say({ studioLoad: data }); if (was) toast('Picked up where you left off.'); }
    if (m.studio === 'copy') navigator.clipboard?.writeText(String(m.text)).catch(() => {}); // Studio copies too. This covers browsers that only let the main page do it.
    if (m.studio === 'play') await tryIt(d);
    if (m.studio === 'exit') { closeStudio(); location.hash = '#/create'; app.redraw?.(); }
    if (m.studio === 'save') { if (!ready) toast('Saved on this device.'); else if (cur?.published) toast('Saved on this device. Press Publish to update your game for everyone.'); else { await send(d, { title: d.title || cur?.title || 'My game', about: cur?.about, icon: cur?.icon, color: cur?.color }, false); toast('Saved. Only you can see it until you publish.'); } }
    if (m.studio === 'publish') { if (!ready) throw new Error('Publishing from Studio is not set up yet. The owner needs to run the newest setup.sql in Supabase. Your game is saved on this device.'); if (!d.parts.length) throw new Error('Your game is empty. Add some parts first.');
      const cost = cur?.paid ? 0 : app.gameCost; form(cur?.published ? 'Update your game' : 'Publish your game', [['title', 'Name', { max: 40, req: true, value: cur?.title && cur.title !== 'My game' ? cur.title : d.title }], ['icon', 'Emoji', { max: 8, value: cur?.icon || '🎮' }], ['about', 'What is it about? (optional)', { max: 500, value: cur?.about }], ...(cur?.published ? [['news', "What's new? (optional)", { max: 200, ph: 'Added a boss level' }]] : [])], cur?.published ? 'Update' : cost ? `Publish for ${pts(cost)}` : 'Publish', async (f) => { const r = await send(d, { ...f, color: cur?.color || COLORS[Math.floor(Math.random() * COLORS.length)] }, true); closeStudio(); toast(cur?.published ? `${r.title} is updated.` : `${r.title} is live!`); location.hash = '#/game/' + r.id; }, cur?.paid ? 'Updates are free.' : cost ? 'You only pay once. Updates are free.' : ''); }
  };
  const on = (e) => { const m = e.data; if (!m || typeof m !== 'object') return; if (test && e.source === test.frame.contentWindow) { if (m.twax === 'error') { trouble = String(m.message).slice(0, 600); test.note.textContent = 'There is a problem in the script. Press Stop and edit to fix it.'; test.note.classList.add('warn'); } return; } if (e.source !== frame.contentWindow || !m.studio) return; act2(m).catch((x) => toast(x.message)); };
  addEventListener('message', on); open = { on, el }; document.body.append(el); document.body.classList.add('playing'); frame.addEventListener('load', () => frame.focus());
}
