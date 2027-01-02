import { KINDS, UNIT, unitsFor, cashFor } from './curve.js';
import { drawSkyline } from './skyline.js';
import { SUPABASE_URL, SUPABASE_KEY } from '../config.js'; // Same project as the rest of Twaxitivity.

const $ = (s, root = document) => root.querySelector(s);
const $$ = (s, root = document) => [...root.querySelectorAll(s)];

// Builds elements. Strings always become text, never HTML, so nothing a player types can run.
const SVG_TAGS = new Set(['svg', 'path', 'line', 'rect']);
function h(tag, props = {}, ...kids) {
  const el = SVG_TAGS.has(tag) ? document.createElementNS('http://www.w3.org/2000/svg', tag) : document.createElement(tag);
  for (const [k, v] of Object.entries(props)) {
    if (k.startsWith('on')) el.addEventListener(k.slice(2), v);
    else if (v !== false && v != null) el.setAttribute(k, v === true ? '' : v);
  }
  el.append(...kids.flat().filter((x) => x != null && x !== false));
  return el;
}

const usd = new Intl.NumberFormat('en-US', { style: 'currency', currency: 'USD' });
const whole = new Intl.NumberFormat('en-US', { style: 'currency', currency: 'USD', maximumFractionDigits: 0 });
const money = (c) => whole.format(Math.trunc(c / 100)); // Everyone has whole points
const priceOf = (c) => usd.format(c / 100); // Only share prices show cents
const shares = (u) => (u / UNIT).toLocaleString('en-US', { maximumFractionDigits: 4 });
const plural = (n, word) => `${n} ${word}${n === 1 ? '' : 's'}`;
const when = (t) => new Date(t).toLocaleString([], { month: 'short', day: 'numeric', hour: 'numeric', minute: '2-digit' });

/** "$1,234" -> 123400, or null if it isn't a whole amount. */
function toCents(s) {
  const m = /^(\d{1,9})(?:\.0{0,2})?$/.exec(s.replace(/[$,\s]/g, ''));
  return m ? Number(m[1]) * 100 : null;
}
function toUnits(s) {
  const m = /^(\d{0,10})(?:\.(\d{0,4}))?$/.exec(s.replace(/[,\s]/g, ''));
  return m && /\d/.test(s) ? Number(m[1] || 0) * UNIT + Number((m[2] ?? '').padEnd(4, '0')) : null;
}

let state = null;
let admin = null;
let skew = 0; // server clock minus this computer's clock
let openId = null; // company shown in the trade window
let thread = null; // player whose chat the owner is reading

const TOKEN = 'twax-market-pass'; // Twaxitivity puts this here before opening the page.
const token = () => localStorage.getItem(TOKEN);

/** Every request goes to the one database function that is open to the internet. */
async function call(action, body = {}) {
  let res;
  try {
    res = await fetch(`${SUPABASE_URL.replace(/\/+$/, '')}/rest/v1/rpc/pixel_market`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', apikey: SUPABASE_KEY },
      body: JSON.stringify({ action, body, token: token() }),
    });
  } catch {
    throw new Error("Can't reach the market. Check your connection. If it keeps happening, the owner may need to wake the database.");
  }
  const out = await res.json().catch(() => null);
  if (!res.ok || !out) throw new Error('The market is having trouble. Try again in a minute.');
  if (out.error) {
    if (out.status === 401) {
      localStorage.removeItem(TOKEN);
      if (state) showGate();
    }
    throw new Error(out.error);
  }
  if (out.token) localStorage.setItem(TOKEN, out.token);
  return out;
}

let toastTimer;
function toast(message, ms = 4000) {
  const t = $('#toast');
  t.textContent = message;
  // Hide then show, so it lands on top of any window that is open.
  t.hidePopover();
  t.showPopover();
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => t.hidePopover(), ms);
}

function ask(question, yes) {
  const d = $('#ask');
  $('#ask-text').textContent = question;
  $('.go', d).textContent = yes;
  d.returnValue = '';
  d.showModal();
  return new Promise((done) => d.addEventListener('close', () => done(d.returnValue === 'yes'), { once: true }));
}

/** Runs `work` when a form is sent, blocks double sends, and shows any problem inside the form. */
function onSubmit(form, work) {
  form.addEventListener('submit', async (e) => {
    e.preventDefault();
    const button = $('button.go', form) ?? $('button', form);
    const error = $('.error', form);
    const fail = (m) => (error ? (error.textContent = m) : toast(m));
    if (error) error.textContent = '';
    button.disabled = true;
    try {
      await work(Object.fromEntries(new FormData(form)));
    } catch (x) {
      fail(x.message);
    } finally {
      button.disabled = false;
    }
  });
}
async function act(name, body, done) {
  try {
    const out = await call(name, body);
    await refresh();
    if (done) toast(typeof done === 'function' ? done(out) : done);
    return out;
  } catch (x) {
    toast(x.message);
  }
}
function centsFrom(s) {
  const c = toCents(s);
  if (c === null) throw new Error('Type a whole amount like 25, without decimals.');
  return c;
}

/** Redraws a list only when its data changed, so buttons keep focus between refreshes. */
const drawn = new Map();
function draw(sel, data, make) {
  const key = JSON.stringify(data);
  if (drawn.get(sel) === key) return;
  drawn.set(sel, key);
  $(sel).replaceChildren(...[make()].flat());
}
const none = (message) => h('p', { class: 'panel empty' }, message);
/** `cols` is a list of [heading, isNumber]. */
const table = (cols, rows) => h('div', { class: 'scroll', tabindex: '0' }, h('table', {},
  h('thead', {}, h('tr', {}, cols.map(([t, num]) => h('th', { scope: 'col', class: num && 'num' }, t)))),
  h('tbody', {}, rows.map((r) => h('tr', {}, r.map((cell, i) => h('td', { class: cols[i][1] && 'num' }, cell)))))));

// ---- pictures ----

const ART = {
  stock: ['......##', '......##', '...##.##', '...##.##', '##.##.##', '##.##.##', '##.##.##', '########'],
  bond: ['...##...', '.######.', '########', '.#.##.#.', '.#.##.#.', '.#.##.#.', '########', '########'],
  index: ['###..###', '###..###', '###..###', '........', '........', '###..###', '###..###', '###..###'],
};
function icon(kind) {
  const d = ART[kind].flatMap((row, y) => [...row].map((c, x) => (c === '#' ? `M${x} ${y}h1v1h-1z` : ''))).join('');
  return h('svg', { class: `kind ${kind}`, viewBox: '0 0 8 8', 'shape-rendering': 'crispEdges', 'aria-hidden': 'true' }, h('path', { d, fill: 'currentColor' }));
}

/** Prices hold steady between trades, so the line moves in steps. */
function steps(points, end, w, hgt) {
  const t0 = points[0].at;
  const span = Math.max(1, end - t0);
  const lo = Math.min(...points.map((p) => p.price));
  const hi = Math.max(...points.map((p) => p.price));
  const pad = 4;
  const x = (t) => ((t - t0) / span) * w;
  const y = (p) => (hi === lo ? hgt / 2 : pad + (1 - (p - lo) / (hi - lo)) * (hgt - 2 * pad));
  const d = points.map((p, i) => (i ? `H${x(p.at).toFixed(1)}V${y(p.price).toFixed(1)}` : `M0 ${y(p.price).toFixed(1)}`)).join('') + `H${w}`;
  return { d, x, y, lo, hi, t0, span };
}
const spark = (c) => h('svg', { class: 'spark', viewBox: '0 0 130 40', preserveAspectRatio: 'none', 'aria-hidden': 'true' },
  h('path', { class: 'line', d: steps(c.history, serverNow(), 130, 40).d }));

function chart(c) {
  const W = 600, H = 170;
  const end = serverNow();
  const s = steps(c.history, end, W, H);
  const cross = h('line', { class: 'cross', y1: 0, y2: H, 'vector-effect': 'non-scaling-stroke', visibility: 'hidden' });
  const tip = h('div', { class: 'tip', hidden: true });
  const svg = h('svg', { viewBox: `0 0 ${W} ${H}`, preserveAspectRatio: 'none', role: 'img', 'aria-label': `${c.ticker} price, now ${priceOf(c.price)}` },
    [4, H / 2, H - 4].map((y) => h('line', { class: 'gridline', x1: 0, x2: W, y1: y, y2: y, 'vector-effect': 'non-scaling-stroke' })),
    h('path', { class: 'line', d: s.d }), cross);
  svg.addEventListener('pointermove', (e) => {
    const box = svg.getBoundingClientRect();
    const part = Math.min(1, Math.max(0, (e.clientX - box.left) / box.width));
    const t = s.t0 + part * s.span;
    const p = c.history.findLast((q) => q.at <= t) ?? c.history[0];
    cross.setAttribute('x1', part * W); cross.setAttribute('x2', part * W);
    cross.setAttribute('visibility', 'visible');
    tip.textContent = `${priceOf(p.price)}, ${when(t)}`;
    tip.hidden = false;
    tip.style.left = `${Math.min(box.width - tip.offsetWidth, Math.max(0, part * box.width + 10))}px`;
  });
  svg.addEventListener('pointerleave', () => { cross.setAttribute('visibility', 'hidden'); tip.hidden = true; });
  return h('div', { class: 'chart' },
    h('div', { class: 'ends' }, h('span', {}, s.hi === s.lo ? `Steady at ${priceOf(s.hi)}` : `High ${priceOf(s.hi)}, low ${priceOf(s.lo)}`)),
    svg, tip,
    h('div', { class: 'ends' }, h('span', {}, when(s.t0)), h('span', {}, 'Now')),
    h('details', {}, h('summary', {}, 'Show prices as a table'),
      table([['Time'], ['Price', true]], c.history.slice(-30).reverse().map((p) => [when(p.at), priceOf(p.price)]))));
}

// ---- drawing each page ----

const serverNow = () => Date.now() + skew;
const company = (id) => state.companies.find((c) => c.id === id);
const holdingOf = (id) => state.holdings.find((x) => x.company_id === id);

function countdown(c) {
  if (c.status === 'broke') return 'Out of cash';
  if (!KINDS[c.kind].every) return c.value != null ? 'Follows all the stocks' : 'No payouts';
  if (!c.next_payout) return 'Payouts start with the first investor';
  return h('span', { 'data-due': c.next_payout }, dueText(c.next_payout));
}
function dueText(at) {
  const s = Math.max(0, Math.ceil((at - serverNow()) / 1000));
  const two = (n) => String(n).padStart(2, '0');
  return `Next payout in ${Math.floor(s / 3600)}:${two(Math.floor(s / 60) % 60)}:${two(s % 60)}`;
}
function change(c) {
  if (c.status === 'broke') return h('small', { class: 'down' }, 'Broke');
  const pct = (c.price / c.start_price - 1) * 100;
  if (Math.abs(pct) < 0.05) return h('small', { class: 'dim' }, 'Starting price');
  return h('small', { class: pct > 0 ? 'up' : 'down' }, `${pct > 0 ? '▲' : '▼'} ${Math.abs(pct).toFixed(1)}%`);
}

const STATUS = { pending: 'Not reviewed yet', approved: 'Approved', disapproved: 'Disapproved, money returned' };
const statusOf = (t) => (t.owed ? `Disapproved, ${money(t.owed)} still to return` : STATUS[t.status]);

function render() {
  const { me } = state;
  $('#me').textContent = me.username;
  $('#cash').textContent = money(me.cash);
  $('#worth').textContent = money(state.holdings.reduce((a, x) => a + x.worth, 0));
  $('#admin-link').hidden = !me.isAdmin;

  draw('#companies', state.companies, () => state.companies.length
    ? state.companies.map((c) => h('article', { class: 'company' },
      icon(c.kind),
      h('div', {}, h('span', { class: 'name' }, `${c.ticker} · ${c.name}`), h('span', { class: 'dim' }, `${KINDS[c.kind].label}. `, countdown(c))),
      spark(c),
      h('div', { class: 'price' }, priceOf(c.price), change(c)),
      h('button', { onclick: () => openTrade(c.id), 'aria-label': `Open ${c.ticker}` }, 'Open')))
    : none(me.isAdmin ? 'Nothing on the market yet. Add the first company under "Run market".' : 'Nothing on the market yet. Got an idea for a company? Pitch it to the owner in Chat.'));

  $('#owed').hidden = !state.owed;
  $('#owed').textContent = `You owe ${money(state.owed)} from a transfer the owner disapproved. It will be taken from the next money you get.`;
  draw('#holdings', [state.holdings, state.companies.map((c) => [c.name, c.status])], () => state.holdings.length
    ? table([['Company'], ['Shares', true], ['Invested', true], ['If you sold now', true], ['']], state.holdings.map((x) => {
      const c = company(x.company_id);
      return [`${c.ticker} · ${c.name}`, shares(x.units), money(x.invested), c.status === 'broke' ? 'Broke' : money(x.worth),
        h('button', { onclick: () => openTrade(c.id), 'aria-label': `Open ${c.ticker}` }, 'Open')];
    }))
    : none("You don't own any shares yet."));
  draw('#ledger', state.ledger, () => table([['Time'], ['What'], ['Amount', true]],
    state.ledger.map((l) => [when(l.at), l.note, h('span', { class: l.amount > 0 ? 'up' : '' }, (l.amount > 0 ? '+' : '') + money(l.amount))])));

  draw('#players', state.players, () => state.players.map((p) => h('option', { value: p })));
  draw('#transfers', state.transfers, () => state.transfers.length
    ? table([['Time'], ['Who'], ['Reason'], ['Amount', true], ['Status']],
      state.transfers.map((t) => [when(t.created_at), t.sent ? `To ${t.to_name}` : `From ${t.from_name}`, t.reason, (t.sent ? '-' : '+') + money(t.amount), statusOf(t)]))
    : none('No transfers yet.'));

  const badge = (sel, n) => { $(sel).hidden = !n; $(sel).textContent = n; };
  badge('#chat-badge', me.isAdmin ? (admin?.users.reduce((a, u) => a + u.unread, 0) ?? 0) : state.unread);
  if (admin) {
    badge('#admin-badge', admin.transfers.filter((t) => t.status === 'pending').length);
    renderAdmin();
  }
  if ($('#trade').open) renderTrade();
  paintSkyline();
}

function renderAdmin() {
  draw('#admin-transfers', admin.transfers, () => admin.transfers.length
    ? table([['Time'], ['From'], ['To'], ['Amount', true], ['Reason'], ['']], admin.transfers.map((t) => [
      when(t.created_at), t.from_name, t.to_name, money(t.amount), t.reason,
      t.status === 'pending'
        ? h('div', { class: 'row' },
          h('button', { class: 'go', onclick: () => act('admin/decide', { id: t.id, approve: true }, 'Approved.') }, 'Approve'),
          h('button', { onclick: () => act('admin/decide', { id: t.id, approve: false }, (o) => (o.owed
            ? `Disapproved. ${t.to_name} already spent ${money(o.owed)}, so it goes back as they get cash.` : `Disapproved. ${money(t.amount)} went back to ${t.from_name}.`)) }, 'Disapprove'))
        : statusOf(t)]))
    : none('Nobody has sent money yet. Each transfer and its reason will show up here.'));

  draw('#admin-companies', state.companies.map(({ history, ...c }) => c), () => state.companies.length
    ? table([['Company'], ['Type'], ['Price', true], ['Cash in company', true], ['']], state.companies.map((c) => [
      `${c.ticker} · ${c.name}`, KINDS[c.kind].label, c.status === 'broke' ? 'Broke' : priceOf(c.price), money(c.value != null ? Math.floor(c.value / 100) * 100 : c.pot),
      h('div', { class: 'row' }, h('button', { onclick: () => openEdit(c) }, 'Edit'),
        h('button', { onclick: async () => {
          if (await ask(`Close ${c.name}? It leaves the market, and its ${money(c.value != null ? Math.floor(c.value / 100) * 100 : c.pot)} is split between its shareholders. You can't undo this.`, 'Close company')) act('admin/close', { id: c.id }, `${c.ticker} closed.`);
        } }, 'Close'))]))
    : none('No companies yet.'));

  const a = admin.audit;
  $('#audit').textContent = `${plural(admin.users.length, 'player')} joined, so there should be ${money(a.joined)}. Players have ${money(a.cash)} and companies have ${money(a.pots)}. ${a.ok ? 'It adds up.' : 'IT DOES NOT ADD UP. Something is wrong.'}`;
  draw('#admin-users', admin.users, () => table([['Player'], ['Joined'], ['Cash', true], ['']], admin.users.map((u) => [
    u.username + (u.frozen ? ' (frozen)' : ''), when(u.created_at), money(u.cash),
    u.is_admin ? 'You' : h('div', { class: 'row' },
      h('button', { onclick: () => { thread = u.id; location.hash = 'chat'; loadChat(); } }, 'Chat'),
      h('button', { onclick: async () => {
        if (u.frozen || (await ask(`Freeze ${u.username}? They won't be able to trade until you unfreeze them.`, 'Freeze'))) act('admin/freeze', { user: u.id, frozen: !u.frozen }, u.frozen ? 'Unfrozen.' : 'Frozen.');
      } }, u.frozen ? 'Unfreeze' : 'Freeze'))])));

  // Players who have written first, newest message on top.
  const people = admin.users.filter((u) => !u.is_admin && (u.last_message || u.id === thread)).sort((x, y) => y.last_message - x.last_message);
  draw('#inbox', [people, thread], () => people.length
    ? people.map((u) => h('button', { 'aria-pressed': String(u.id === thread), onclick: () => { thread = u.id; loadChat(); renderAdmin(); } },
      u.username, u.unread ? h('b', { class: 'badge' }, String(u.unread)) : null))
    : h('p', { class: 'dim' }, 'No messages yet.'));
}

// ---- trading ----

function openTrade(id) {
  openId = id;
  for (const f of ['#buy', '#sell']) { $(f).reset(); $('.error', $(f)).textContent = ''; }
  $('#trade').showModal();
  renderTrade();
}
function renderTrade() {
  const c = company(openId);
  if (!c) { $('#trade').close(); return toast('That company left the market.'); }
  const mine = holdingOf(c.id);
  $('#t-title').textContent = `${c.ticker} · ${c.name}`;
  $('#t-about').textContent = [c.about, c.founder && `Founded by ${c.founder}.`].filter(Boolean).join(' ');
  draw('#t-chart', [c.id, c.history], () => chart(c));
  draw('#t-facts', [c.id, c.price, c.pot, c.value, c.inside, c.next_payout, c.status, mine], () => [
    ['Price', priceOf(c.price)], ['Type', KINDS[c.kind].label], c.value != null ? ['All its stocks are worth', money(Math.floor(c.value / 100) * 100)] : ['Cash in company', money(c.pot)], ['Payouts', c.value != null ? 'Buy more stocks for the fund' : countdown(c)],
    c.inside?.length > 0 && ['Inside', c.inside.filter((x) => x.worth > 0).slice(0, 8).map((x) => `${x.ticker} ${Math.round((x.worth / c.value) * 100)}%`).join(', ') + (c.inside.length > 8 ? ' and more' : '')],
    ['You own', mine ? `${shares(mine.units)} shares` : 'Nothing yet'],
    mine && ['You invested', money(mine.invested)],
    mine && ['If you sold now', money(mine.worth)],
    mine?.fresh && KINDS[c.kind].every && ['Earning from next round', money(mine.fresh)],
  ].filter(Boolean).map(([k, v]) => h('div', {}, h('dt', {}, k), h('dd', {}, v))));
  $('#t-forms').hidden = c.status === 'broke';
  $('#sell').hidden = !mine;
  preview();
}
function preview() {
  const c = company(openId);
  if (!c) return;
  const spend = toCents($('#buy').amount.value);
  $('.preview', $('#buy')).textContent = spend ? `You get about ${shares(unitsFor(c, spend))} shares.` : '';
  const units = toUnits($('#sell').units.value);
  const mine = holdingOf(c.id);
  $('.preview', $('#sell')).textContent = units && mine ? (units > mine.units ? `You only have ${shares(mine.units)}.` : `You get about ${money(cashFor(c, units))}.`) : '';
}
$('#buy').addEventListener('input', preview);
$('#sell').addEventListener('input', preview);
for (const b of $$('[data-part]')) {
  b.addEventListener('click', () => {
    const units = Math.floor(holdingOf(openId).units * b.dataset.part);
    $('#sell').units.value = String(units / UNIT);
    preview();
  });
}
onSubmit($('#buy'), async ({ amount }) => {
  const { ticker } = company(openId);
  const { units } = await call('buy', { company: openId, amount: centsFrom(amount) });
  $('#buy').reset();
  await refresh();
  toast(`Bought ${shares(units)} shares of ${ticker}.`);
});
onSubmit($('#sell'), async (f) => {
  const { ticker } = company(openId);
  const { units, cash } = await call('sell', { company: openId, units: toUnits(f.units) });
  $('#sell').reset();
  await refresh();
  toast(`Sold ${shares(units)} shares of ${ticker} for ${money(cash)}.`);
});

// ---- other forms ----

onSubmit($('#send-form'), async (f) => {
  await call('send', { to: f.to, amount: centsFrom(f.amount), reason: f.reason });
  $('#send-form').reset();
  await refresh();
  toast(`Sent ${money(toCents(f.amount))} to ${f.to}.`);
});
onSubmit($('#add'), async (f) => {
  await call('admin/add', { ...f, startPrice: centsFrom(f.startPrice) });
  $('#add').reset();
  await refresh();
  toast(`${f.name} is on the market.`);
});
let editing;
function openEdit(c) {
  editing = c.id;
  const f = $('#edit form');
  $('.error', f).textContent = '';
  for (const k of ['name', 'founder', 'about']) f.elements[k].value = c[k];
  $('#edit').showModal();
}
onSubmit($('#edit form'), async (f) => {
  await call('admin/edit', { ...f, id: editing });
  $('#edit').close();
  await refresh();
  toast('Changes saved.');
});
for (const b of $$('[data-close]')) b.addEventListener('click', () => b.closest('dialog').close());

// ---- chat ----

async function loadChat() {
  const mine = state.me.isAdmin;
  const asked = thread;
  $('#inbox').hidden = !mine;
  $('#pitch').hidden = mine;
  $('#chat-form').hidden = mine && !thread;
  if (mine) $('#chat-title').textContent = thread ? `Chat with ${admin?.users.find((u) => u.id === thread)?.username ?? 'player'}` : 'Messages from players';
  let list = [];
  if (!mine || thread) {
    try { list = await call(mine ? 'admin/thread' : 'chat', { user: thread }); } catch { return; }
  }
  if (asked !== thread || !state) return; // moved to another chat while loading
  // Opening the chat marks it read.
  const reading = mine ? admin?.users.find((u) => u.id === thread) : state;
  if (reading?.unread) { reading.unread = 0; render(); }
  const box = $('#messages');
  draw('#messages', [thread, list], () => {
    queueMicrotask(() => { box.scrollTop = box.scrollHeight; });
    if (!list.length) return h('p', { class: 'dim' }, mine ? 'Pick a player to read their messages.' : 'Have an idea for a company? Press "Pitch a company", fill in the blanks and send it. The owner decides what goes on the market.');
    return list.map((m) => h('div', { class: `msg ${!!m.from_admin === mine ? 'mine' : ''}` }, m.body,
      h('small', {}, `${!!m.from_admin === mine ? 'You' : m.from_admin ? 'Owner' : 'Player'}, ${when(m.at)}`)));
  });
}
onSubmit($('#chat-form'), async ({ text }) => {
  await call(state.me.isAdmin ? 'admin/reply' : 'chat/send', { user: thread, text });
  $('#chat-form').reset();
  await loadChat();
});
$('#chat-text').addEventListener('keydown', (e) => {
  if (e.key === 'Enter' && !e.shiftKey && !e.isComposing) { e.preventDefault(); $('#chat-form').requestSubmit(); }
});
$('#pitch').addEventListener('click', () => {
  const t = $('#chat-text');
  if (!t.value.trim()) t.value = 'COMPANY PITCH\nName: \nTicker (1-5 letters): \nStock, bond or index fund: \nStarting price: \nWhat it does: ';
  t.rows = 7;
  t.focus();
});

// ---- signing in and moving around ----

// No pass, or it ran out: ask Twaxitivity, which is showing this page, for a new one.
function showGate() {
  state = admin = thread = openId = null;
  for (const d of $$('dialog[open]')) d.close();
  drawn.clear();
  $('#app').hidden = true;
  $('#gate').hidden = false;
  $('#gate-note').textContent = parent === window ? 'Open Pixel Market from Twaxitivity.' : 'Opening your account...';
  parent.postMessage('market-login', location.origin);
  paintSkyline();
}
async function enter() {
  await refresh();
  $('#gate').hidden = true;
  $('#app').hidden = false;
  route();
}
function route() {
  if (!state) return;
  const page = location.hash.slice(1);
  const ok = ['market', 'mine', 'send', 'chat'].includes(page) || (page === 'admin' && state.me.isAdmin);
  const current = ok ? page : 'market';
  for (const s of $$('#app main > section')) s.hidden = s.id !== current;
  for (const a of $$('nav a')) current === a.hash.slice(1) ? a.setAttribute('aria-current', 'page') : a.removeAttribute('aria-current');
  if (current === 'chat') loadChat();
  paintSkyline();
}
addEventListener('hashchange', () => { route(); scrollTo(0, 0); });

let latest = 0;
/** Fetches the newest state. Resolves to false when nothing had changed. */
async function refresh() {
  const n = ++latest;
  const next = await call('state', { seen: state?.version });
  skew = next.now - Date.now();
  if (next.same || n !== latest) return false; // unchanged, or a newer refresh is on its way
  for (const c of next.companies) c.history = c.history.map(([at, price]) => ({ at, price }));
  state = next;
  admin = next.admin ?? null;
  render();
  return true;
}

let beat = 0;
const still = matchMedia('(prefers-reduced-motion: reduce)');
function paintSkyline() {
  for (const c of $$('.skyline')) drawSkyline(c, state?.companies ?? [], beat);
}
addEventListener('resize', paintSkyline);
setInterval(() => {
  for (const el of $$('[data-due]')) el.textContent = dueText(Number(el.dataset.due));
}, 1000);
setInterval(() => { if (!still.matches && !document.hidden) { beat++; paintSkyline(); } }, 1500);
setInterval(async () => {
  if (!state || document.hidden) return;
  try {
    if ((await refresh()) && state && !$('#chat').hidden) await loadChat();
  } catch { /* the next round will try again */ }
}, 5000);

if (!token()) showGate();
else {
  try {
    await enter();
  } catch (x) {
    showGate();
    $('#gate-note').textContent = x.message;
  }
}
