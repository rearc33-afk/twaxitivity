// Create tab: how to make a game, and a box for its link. The database checks the link before anyone is charged.
import { api, h, toast } from './lib.js';
import { pts } from './shop.js';
const wait = (ms) => new Promise((r) => setTimeout(r, ms));
let busy = null; // Survives redraws, so a live update can't wipe a running check.

export function createPage(app) {
  if (busy) return busy; const cost = app.gameCost, out = (t, u) => h('a', { href: u, target: '_blank', rel: 'noopener noreferrer' }, t);
  const box = h('input', { name: 'url', required: true, maxlength: 200, placeholder: 'https://my-game.onrender.com', 'aria-label': 'Link to your game', autocomplete: 'off', inputmode: 'url' }), go = h('button', { class: 'btn go' }, cost ? `Check and add for ${pts(cost)}` : 'Check and add'), list = h('div', { class: 'checks', role: 'status' });
  const line = (state, wait1, yes, no) => h('p', { class: 'check ' + state }, h('span', { 'aria-hidden': 'true' }, { yes: '✓', no: '✕', skip: '–' }[state] || '…'), state === 'yes' ? yes : state === 'no' ? no : state === 'skip' ? 'Multiplayer was not checked' : wait1);
  const draw = (r) => list.replaceChildren(line(r.works, r.waking ? 'Waking up your game. Render can take a minute' : 'Checking that the game opens', 'The game opens', 'The game does not work yet'), line(r.multi, 'Checking multiplayer', 'Two players can connect', 'Multiplayer does not work yet'), r.why ? h('p', { class: 'err' }, r.why, ' You were not charged.') : '');
  const page = h('div', { class: 'page create' }, h('h1', {}, 'Create a game'), h('p', { class: 'about' },
    'Go to ', out('ChatGPT', 'https://chatgpt.com/'), ' and ask: "Make a Node.js multiplayer browser game about (your idea). Use Express and Socket.IO. Give me package.json, server.js and public/index.html. Listen on process.env.PORT, and let other websites show it in an iframe." Make a public repository on ', out('GitHub', 'https://github.com/new'), ' and upload those files. To put it online for multiplayer, sign in to ', out('Render', 'https://dashboard.render.com/'), ' with GitHub, choose New, then Web Service, pick your repository, set the build command to npm install and the start command to node server.js, choose the free plan, and deploy. When Render says Live, copy the link that ends in .onrender.com and paste it here. We check that the game opens and that two players can connect.', cost ? ` If both work, it costs ${pts(cost)} and your game goes live. You pay nothing if a check fails.` : ' If both work, your game goes live.'),
  app.dms ? h('form', { class: 'linkbox', onsubmit: async (e) => {
    e.preventDefault(); if (busy) return; busy = page; go.disabled = true; list.replaceChildren(); try {
      const c = await api('game_check', { url: box.value }); draw({ works: 'wait', multi: 'wait' }); for (let i = 0; ; i++) { await wait(i ? 2000 : 1200); const r = await api('game_check_state', { check: c.check }); draw(r); if (r.game) { box.value = ''; list.replaceChildren(); toast(`${r.game.title} is live!${r.cost ? ` It cost ${pts(r.cost)}.` : ''}`); busy = null; await app.refresh(); if (page.isConnected) location.hash = '#/game/' + r.game.id; break; } if (r.why) break; if (i > 150) throw new Error('Your game took too long to answer. Open it yourself first, then try again.'); }
    } catch (x) { list.replaceChildren(h('p', { class: 'err' }, x.message)); } finally { busy = null; go.disabled = false; } } }, box, go) : h('p', { class: 'note' }, 'Adding games is not set up yet. The owner needs to run the newest setup.sql in Supabase.'), list); return page;
}
