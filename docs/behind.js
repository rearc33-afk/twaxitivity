// On the Staff page: tells the owner which games can't pay points yet, with a quick way to turn that on.
import { h, toast } from './lib.js';
import { SUPABASE_URL } from './config.js';
import { missing } from './games.js';
const KEY = 'twax.behind';
const SQL = 'https://raw.githubusercontent.com/rearc33-afk/twaxitivity/main/supabase/setup.sql', project = /^https:\/\/([a-z0-9]+)\.supabase\.co/.exec(SUPABASE_URL)?.[1] || '_';
let sql = null, asked = false; // Fetched once, so the copy button works at the first click.
export function behind(app) {
  if (app.me.role !== 'owner') return null; const miss = missing(app), id = miss.map((g) => g.local).join(); if (!miss.length || localStorage.getItem(KEY) === id) return null; if (!asked) { asked = true; fetch(SQL, { cache: 'no-cache' }).then((r) => (r.ok ? r.text() : null)).then((t) => (sql = t)).catch(() => (asked = false)); }
  const el = h('div', { class: 'behind', role: 'status' }, h('div', { class: 'grow' }, h('b', {}, `These games don't pay points yet: ${miss.map((g) => g.title).join(', ')}`), h('p', {}, 'Everyone can already play them. To turn on points and save progress to accounts, copy the setup, open Supabase, paste it over whatever is there and press Run.')), h('div', { class: 'row' }, h('button', { class: 'btn go', onclick: async (e) => { const b = e.currentTarget; try { if (!sql) throw 0; await navigator.clipboard.writeText(sql); b.textContent = 'Copied'; toast('Copied. Now open Supabase and paste it.'); } catch { window.open('https://github.com/rearc33-afk/twaxitivity/blob/main/supabase/setup.sql', '_blank', 'noopener'); toast('Copy everything on the page that opened.'); } } }, '1. Copy the setup'), h('a', { class: 'btn', href: `https://supabase.com/dashboard/project/${project}/sql/new`, target: '_blank', rel: 'noopener noreferrer' }, '2. Open Supabase'), h('button', { class: 'btn small', onclick: () => { localStorage.setItem(KEY, id); el.remove(); } }, 'Hide'))); return el;
}
