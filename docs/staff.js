// The Staff page: requests, call approval, bans, the owner's settings and the history.
// It is built once. After that only the parts that changed are touched, so typing, clicks and scrolling are never interrupted.
import { api, h, act, toast, form, face, rank, confirmBox, savedBy } from './lib.js';
import { behind } from './behind.js';
import { mailSettings } from './shop.js';
const SWITCH = ['call_approval', 'confirm_email', 'casino', 'vidz'];
// Settings an older database doesn't have yet are left out.
const SETTINGS = [
  ['call_approval', 'New members need approval to join calls', 'Off means anyone with an account can join. Limited calls always stay limited.'], ['join_code', 'Join code', 'If set, people need it to make an account.'],
  ['confirm_email', 'New people confirm their email', (s) => (s.gmail_url || s.mail_from ? 'Any email works. They get a 6-digit code from your Gmail.' : 'Set up Gmail below first, or nobody new can sign up.')],
  ['game_cost', 'Points to add a game', 'Charged only when the game passes both checks.'], ['thirds_max', 'Most a 3rds reward can reach', 'It starts at 100 points and doubles until it gets here.'], ['play_cap', 'Points games can pay each person in 24 hours', 'For the games that come with Twaxitivity.'],
  ['casino', 'Casino is open', 'Turn it off and only you can get in. The free daily wheel closes too.'], ['casino_max', 'Most points in one Casino bet', 'Must end in 0.'], ['casino_loss', 'Most points someone can lose in the Casino in 24 hours', 'After that they have to stop and come back later.'],
  ['ad_price', 'Points for an ad in the shop', 'People buy these to show their own game to everyone.'], ['ad_hours', 'Hours an ad runs', '1 to 999.'], ['vidz', 'People can post and stream on Vidz', 'Turn it off to stop new videos and streams. Old videos stay.']];

// A list that keeps the rows it already has: only new ones are added and old ones taken out.
function rows(empty, key, make) {
  const have = new Map(), list = h('div', { class: 'list' }), none = h('p', { class: 'dim' }, empty), el = h('div', {}, none, list);
  el.fill = (items) => {
    const want = new Set(items.map(key)); for (const [k, n] of have) if (!want.has(k)) { n.remove(); have.delete(k); }
    let at = list.firstChild; for (const i of items) { const k = key(i); let n = have.get(k); if (n && n === at) { at = at.nextSibling; continue; } if (!n) have.set(k, (n = make(i))); list.insertBefore(n, at); }
    none.hidden = items.length > 0; list.hidden = !items.length;
  }; return el;
}

export function staffPage(app, { clock, addGame }) {
  const el = h('div', { class: 'page staff' }), me = () => rank(app.me.role), here = () => el.isConnected;
  let built = null, busy = null, more = false;
  // Asks once at a time. If something happens meanwhile, it looks once more afterwards.
  el.reload = () => {
    more = true; busy ||= (async () => {
      while (more) {
        more = false; if (!me()) { built = null; el.replaceChildren(h('h1', {}, 'Staff'), h('p', {}, 'This page is only for admins and up.'), h('a', { class: 'btn', href: '#/games' }, 'All games')); continue; }
        try { show(await api('staff')); } catch (e) { if (e.banned) return; if (!built) el.replaceChildren(h('h1', {}, 'Staff'), h('p', {}, e.message), h('button', { class: 'btn', onclick: act(() => el.reload()) }, 'Try again')); }
      }
    })().finally(() => (busy = null)); return busy;
  };
  // Does something, then shows how things are now, also when it failed because someone else was first.
  const run = (action, body) => async () => { try { await api(action, body); } finally { await Promise.all([app.refresh().catch(() => {}), el.reload()]); } };

  function build(settings) {
    const b = { role: app.me.role, owner: !!settings, note: h('div', { hidden: true }), wait: null, set: null };
    b.asks = rows('Nothing to look at.', (r) => r.id, (r) => h('div', { class: 'item' }, h('div', { class: 'grow' }, h('b', {}, `${r.kind === 'ban' ? 'Ban' : 'Report'}: ${r.target}`), h('div', {}, r.reason), h('div', { class: 'dim' }, `From ${r.by}, ${clock(r.at)}`)), me() >= 2 ? [h('button', { class: 'btn small bad', onclick: () => confirmBox(`Ban ${r.target}? They can't use Twaxitivity until someone unbans them.`, 'Ban', run('decide', { id: r.id, accept: true })) }, 'Ban'), h('button', { class: 'btn small', onclick: act(run('decide', { id: r.id, accept: false })) }, 'Dismiss')] : h('span', { class: 'dim' }, 'Waiting for a head admin')));
    b.wait = rows('Everyone is approved.', (p) => p.id + p.name, (p) => h('div', { class: 'item' }, face(p), h('b', { class: 'grow' }, p.name), h('button', { class: 'btn small go', onclick: act(run('approve', { user: p.id, on: true })) }, 'Approve')));
    b.banned = rows('Nobody is banned.', (p) => p.id + p.name + p.reason, (p) => h('div', { class: 'item' }, h('div', { class: 'grow' }, h('b', {}, p.name), h('div', { class: 'dim' }, p.reason)), me() >= 2 && h('button', { class: 'btn small', onclick: act(run('unban', { user: p.id })) }, 'Unban')));
    b.waitBox = h('section', { hidden: true }, h('h2', {}, 'Waiting for call approval'), b.wait); b.banBox = h('section', { hidden: true }, h('h2', {}, 'Banned'), b.banned); b.hist = h('ul', { class: 'hist' });
    if (b.owner) { b.sets = SETTINGS.filter(([k]) => settings[k] != null).map((s) => setting(...s)); b.mail = h('div', { class: 'list' }); }
    el.replaceChildren(h('h1', {}, 'Staff'), b.note, h('section', {}, h('h2', {}, 'Ban requests and reports'), b.asks), b.waitBox, b.banBox,
      ...(b.owner ? [h('section', {}, h('h2', {}, 'Owner settings'), h('div', { class: 'list' }, h('div', { class: 'item' }, h('div', { class: 'grow' }, h('b', {}, 'Add a game by link'), h('div', { class: 'dim' }, 'For games you host yourself, like your GitHub Pages games.')), h('button', { class: 'btn small go', onclick: addGame }, 'Add game')), b.sets), b.mail)] : []),
      h('section', {}, h('h2', {}, 'History'), b.hist)); return b;
  }
  // One setting. It saves when you leave the box or press Enter, and goes back to the saved value if that fails.
  function setting(key, title, about) {
    const flip = SWITCH.includes(key), info = h('div', { class: 'dim' }), box = flip ? h('input', { type: 'checkbox', 'aria-label': title }) : h('input', { class: 'short', 'aria-label': title, maxlength: 30 }); let saved = '', saving = false;
    const put = () => { if (flip) box.checked = saved === 'on'; else box.value = saved; }, now = () => (flip ? (box.checked ? 'on' : 'off') : box.value.trim());
    box.addEventListener('change', async () => {
      if (saving) return; saving = true; // Changed again while saving? Then the newest one is saved too.
      try { while (now() !== saved) { const v = now(); await api('setting', { key, value: v }); saved = v; savedBy(box); } } catch (e) { put(); toast(`${title}: not saved. ${e.message}`); } finally { saving = false; if (document.activeElement !== box || flip) put(); }
      app.refresh().catch(() => {}); el.reload();
    });
    const row = h('div', { class: 'item' }, h('div', { class: 'grow' }, h('b', {}, title), info), box); row.key = key;
    row.sync = (s) => { const t = typeof about === 'function' ? about(s) : about; if (info.textContent !== t) info.textContent = t; if (saving || (!flip && document.activeElement === box)) return; saved = s[key]; put(); }; return row;
  }
  // The email part is drawn again only when it changed, and never while you are typing in it.
  function mail(b, s) {
    const k = JSON.stringify([s.gmail_url, s.resend_key, s.buy_email, s.mail_from, app.emailsAll]); if (b.mail.k === k || s.game_cost == null) return;
    if (b.mail.contains(document.activeElement) && document.activeElement.matches('input')) { b.mail.addEventListener('focusout', () => setTimeout(() => el.reload(), 300), { once: true }); return; }
    if (b.mail.querySelector('.savedby')) { setTimeout(() => el.reload(), 1900); return; } // Let "Saved" be seen first.
    const open = b.mail.querySelector('details')?.open; b.mail.k = k; b.mail.replaceChildren(...mailSettings(app, s, async () => { await app.refresh(); await el.reload(); })); if (open) b.mail.querySelector('details').open = true;
  }
  function show(s) {
    if (!here()) return; if (!built || built.role !== app.me.role || built.owner !== !!s.settings || (built.sets && built.sets.map((r) => r.key).join() !== SETTINGS.map(([k]) => k).filter((k) => s.settings[k] != null).join())) built = build(s.settings); const b = built;
    const n = behind(app, s.settings), nk = n?.id || ''; if (b.noteK !== nk) { b.noteK = nk; const box = n || h('div', { hidden: true }); b.note.replaceWith(box); b.note = box; }
    b.asks.fill(s.requests); b.waitBox.hidden = !app.callApproval; b.wait.fill([...app.people.values()].filter((p) => p.approved === false && !rank(p.role)).slice(0, 50)); b.banBox.hidden = !s.banned.length; b.banned.fill(s.banned);
    if (b.owner) { for (const r of b.sets) r.sync(s.settings); mail(b, s.settings); }
    const hk = JSON.stringify(s.log); if (b.histK !== hk) { b.histK = hk; b.hist.replaceChildren(...(s.log.length ? s.log.map((l) => h('li', {}, h('b', {}, l.who), ' ', l.did, h('span', { class: 'dim' }, ', ' + clock(l.at)))) : [h('li', { class: 'dim' }, 'Nothing yet.')])); }
  }
  el.append(h('h1', {}, 'Staff'), h('p', { class: 'dim' }, 'Loading...')); setTimeout(() => el.reload()); return el;
}
