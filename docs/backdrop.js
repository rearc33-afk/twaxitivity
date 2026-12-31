// Your own background for the whole site, chats and calls included. Only you see it, and it is kept on this device.
import { h, act, toast, box, icon } from './lib.js';
const SETS = { snow: ['Snowy village', 0.66], sunset: ['Sunset lake', 0.7], rain: ['Rainy night', 0.5] }; // Name, and how much it is darkened behind text.
const K = (me, k) => `twax.${k}.${me.id}`, read = (me) => localStorage.getItem(K(me, 'bg')) || '', root = document.documentElement; let on = null;
const src = (me, k) => (k === 'own' ? localStorage.getItem(K(me, 'bgpic')) : SETS[k] ? new URL(`img/bg-${k}.jpg`, import.meta.url).href : '') || '';
// Pixel Market is a page inside the page. Its background goes away so yours shows through.
export const seeThrough = (f) => { try { const d = f.contentDocument; d.body.style.background = root.classList.contains('bg') ? 'transparent' : ''; d.documentElement.style.background = d.body.style.background; } catch { /* not open yet */ } };
export function applyBackdrop(me) {
  const k = me ? read(me) : '', key = me ? me.id + k + (k === 'own' ? localStorage.getItem(K(me, 'bgat')) : '') : ''; if (key === on) return; on = key; const u = me ? src(me, k) : ''; root.classList.toggle('bg', !!u);
  for (const f of document.querySelectorAll('.market iframe')) seeThrough(f);
  root.style.setProperty('--bgpic', u ? `url("${u}")` : 'none'); root.style.setProperty('--bgdim', u ? (k === 'own' ? localStorage.getItem(K(me, 'bgdim')) || 0.8 : SETS[k][1]) : 0);
}
// Bright photos are darkened more, so light text on top always stays easy to read.
function darkness(g, w, hh) { const d = g.getImageData(0, 0, w, hh).data, l = []; for (let i = 0; i < d.length; i += 4) l.push(d[i] * 0.3 + d[i + 1] * 0.59 + d[i + 2] * 0.11); l.sort((a, b) => a - b); return Math.min(0.84, Math.max(0.4, 1 - 46 / Math.max(61, l[Math.floor(l.length * 0.97)] - 22))).toFixed(2); }
async function keep(me, file) {
  let img; try { img = await createImageBitmap(file); } catch { throw new Error("That picture can't be opened. Try a JPG or PNG."); }
  const s = Math.min(1, 1600 / img.width, 1100 / img.height), c = h('canvas', { width: Math.max(1, Math.round(img.width * s)), height: Math.max(1, Math.round(img.height * s)) }), g = c.getContext('2d'); g.fillStyle = '#29272c'; g.fillRect(0, 0, c.width, c.height); g.imageSmoothingQuality = 'high'; g.drawImage(img, 0, 0, c.width, c.height);
  const t = h('canvas', { width: 48, height: 32 }), tg = t.getContext('2d'); tg.drawImage(c, 0, 0, 48, 32); let u = ''; for (const q of [0.82, 0.7, 0.55, 0.4]) { u = c.toDataURL('image/jpeg', q); if (u.length < 700000) break; }
  try { localStorage.setItem(K(me, 'bgpic'), u); localStorage.setItem(K(me, 'bgdim'), darkness(tg, 48, 32)); localStorage.setItem(K(me, 'bgat'), String(Date.now())); localStorage.setItem(K(me, 'bg'), 'own'); } catch { throw new Error('There is no room left on this device for that picture. Try a smaller one.'); }
}
export function backdropBox(app) {
  const me = app.me, grid = h('div', { class: 'bgs', role: 'group', 'aria-label': 'Backgrounds' }), pick = (k) => { localStorage.setItem(K(me, 'bg'), k); applyBackdrop(me); draw(); }, file = h('input', { type: 'file', accept: 'image/*', hidden: true, onchange: act(async () => { const f = file.files[0]; file.value = ''; if (!f) return; await keep(me, f); applyBackdrop(me); draw(); toast('Your background is set.'); }) });
  const tile = (k, name, click) => { const u = src(me, k); return h('button', { type: 'button', 'aria-pressed': String(read(me) === k), onclick: click || (() => pick(k)) }, h('span', { class: 'bgt', style: u ? `background-image:url("${u}")` : '' }, !u && k === 'own' && icon('plus')), h('b', {}, name)); };
  const draw = () => { const own = !!src(me, 'own'); grid.replaceChildren(tile('', 'None'), ...Object.entries(SETS).map(([k, [n]]) => tile(k, n)), tile('own', own ? 'Your picture' : 'Import a picture', own ? null : () => file.click())); again.hidden = !own; }, again = h('button', { class: 'btn', onclick: () => file.click() }, 'Import another picture'); draw();
  box(h('div', { class: 'bgbox' }, h('h2', {}, 'Your background'), h('p', { class: 'dim' }, 'It shows behind everything on Twaxitivity. Only you see it, on this device.'), grid, again, file));
}
export const backdropBtn = (app) => h('button', { class: 'btn small bgb', title: 'Change your background', 'aria-label': 'Change your background', onclick: () => backdropBox(app) }, icon('image'), h('span', {}, 'Background'));
