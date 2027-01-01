// On the Staff page: tells the owner what the database is missing (new features, points for new games), with a quick way to turn it on.
import { h, toast } from './lib.js';
import { SUPABASE_URL } from './config.js';
import { missing } from './games.js';
const KEY = 'twax.behind', NEED = 25; // The same number as setup_version in setup.sql.
const SQL = 'https://raw.githubusercontent.com/rearc33-afk/twaxitivity/main/supabase/setup.sql', project = /^https:\/\/([a-z0-9]+)\.supabase\.co/.exec(SUPABASE_URL)?.[1] || '_';
let got = null; // Fetched ahead, so the copy button works at the first click.
const fetchSql = () => (got ||= fetch(SQL, { cache: 'no-cache' }).then((r) => (r.ok ? r.text() : null)).catch(() => null).then((t) => { if (!t) got = null; return t; }));
// The two buttons that update the database.
export function steps() {
  fetchSql();
  return [h('button', { class: 'btn go', onclick: async (e) => { const b = e.currentTarget; try { const sql = await fetchSql(); if (!sql) throw 0; if (+(/'setup_version', '(\d+)'/.exec(sql)?.[1] || 0) < NEED) { got = null; toast('The newest setup is still on its way. Try again in 5 minutes.'); return; } await navigator.clipboard.writeText(sql); b.textContent = 'Copied'; toast('Copied. Now open Supabase and paste it.'); } catch { window.open('https://github.com/rearc33-afk/twaxitivity/blob/main/supabase/setup.sql', '_blank', 'noopener'); toast('Copy everything on the page that opened.'); } } }, '1. Copy the setup'), h('a', { class: 'btn', href: `https://supabase.com/dashboard/project/${project}/sql/new`, target: '_blank', rel: 'noopener noreferrer' }, '2. Open Supabase')];
}
export function behind(app, settings) {
  if (app.me.role !== 'owner') return null; const miss = missing(app), old = settings && +(settings.setup_version || 0) < NEED, id = [...miss.map((g) => g.local), old && 'v' + NEED].filter(Boolean).join(); if (!id || localStorage.getItem(KEY) === id) return null;
  const el = h('div', { class: 'behind', role: 'status' }, h('div', { class: 'grow' }, h('b', {}, [old && 'There is an update for your database. It adds chess with Elo and tournaments, Heros Legacy and its gamepasses, gamepasses for Lightfinger and Car Slingers, points for views on Vidz, points for people playing your games, the OG status and extra points for staff and OGs, uploaded pictures for games, chat and donations to live streams, lets you update games by pasting code, makes chats faster, shows who is online even when a network blocks the live connection, shows emails to staff, turns on changing shop items, ads for games, Vidz and everything new in the Casino, and emails new people a code to confirm their address.', miss.length > 0 && `These games don't pay points yet: ${miss.map((g) => g.title).join(', ')}`].filter(Boolean).join(' ')), h('p', {}, 'To turn this on, copy the setup, open Supabase, paste it over whatever is there and press Run.')), h('div', { class: 'row' }, steps(), h('button', { class: 'btn small', onclick: () => { localStorage.setItem(KEY, id); el.hidden = true; } }, 'Hide'))); el.id = 'behind-' + id; return el;
}
