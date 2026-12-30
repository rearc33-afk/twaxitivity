// The profile picture maker: import a photo, or use an emoji or a letter on any color.
import { api, h, act, toast, box, shut, COLORS, picture } from './lib.js';
const EMOJI = [...'😀😎🤩😴🤖👻👽💀🐸🐱🐶🦊🐼🐯🦁🐵🐧🦈🐙🦖🐲🦄🍕🍩🌮🍉⚽🏀🎮🎧🎸🚀⚡🔥🌈🌙⭐👑💎🥷'];
export function lookBox(app) {
  const me = app.me, pic = h('canvas', { width: 256, height: 256, class: 'lookpic', 'aria-label': 'Drag to move your picture' }), g = pic.getContext('2d'), show = h('span', { class: 'face huge' }), panel = h('div', { class: 'lookpanel' }), zoom = h('input', { type: 'range', min: 1, max: 4, step: 0.01, value: 1, 'aria-label': 'Zoom', oninput: () => draw() });
  let kind = me.pic || !me.emoji ? 'pic' : 'emoji', color = me.color, emoji = me.emoji || '😎', img = null, x = 0.5, y = 0.5;
  const clamp = (v, half) => Math.min(1 - half, Math.max(half, v));
  const draw = () => {
    show.style.background = color; if (kind === 'letter') return show.replaceChildren(me.name[0].toUpperCase()); if (kind === 'emoji') return show.replaceChildren(emoji); if (!img) return me.pic ? picture(me, show) : show.replaceChildren(me.name[0].toUpperCase());
    const side = Math.min(img.width, img.height) / zoom.value; x = clamp(x, side / 2 / img.width); y = clamp(y, side / 2 / img.height); g.fillStyle = color; g.fillRect(0, 0, 256, 256); g.imageSmoothingQuality = 'high'; g.drawImage(img, x * img.width - side / 2, y * img.height - side / 2, side, side, 0, 0, 256, 256); if (!show.contains(pic)) show.replaceChildren(pic);
  };
  let from = null; pic.addEventListener('pointerdown', (e) => { from = [e.clientX, e.clientY]; pic.setPointerCapture(e.pointerId); }); pic.addEventListener('pointerup', () => (from = null)); pic.addEventListener('pointercancel', () => (from = null));
  pic.addEventListener('pointermove', (e) => { if (!from || !img) return; const k = Math.min(img.width, img.height) / zoom.value / pic.clientWidth; x -= ((e.clientX - from[0]) * k) / img.width; y -= ((e.clientY - from[1]) * k) / img.height; from = [e.clientX, e.clientY]; draw(); });
  const file = h('input', { type: 'file', accept: 'image/*', hidden: true, onchange: act(async () => { const f = file.files[0]; file.value = ''; if (!f) return; try { img = await createImageBitmap(f); } catch { throw new Error("That photo can't be opened. Try a JPG or PNG."); } x = y = 0.5; zoom.value = 1; body(); draw(); }) });
  const body = () => {
    panel.replaceChildren(...(kind === 'emoji' ? [h('div', { class: 'emo' }, EMOJI.map((e) => h('button', { type: 'button', 'aria-label': e, 'aria-pressed': String(e === emoji), onclick: () => { emoji = e; body(); draw(); } }, e)))] : kind === 'pic' ? [h('div', { class: 'row' }, h('button', { class: 'btn' + (img || me.pic ? '' : ' go wide'), onclick: () => file.click() }, img || me.pic ? 'Import another photo' : 'Import a photo'), file), img && h('label', { class: 'field' }, h('span', {}, 'Zoom'), zoom), h('p', { class: 'dim small' }, img ? 'Drag the photo to move it. ' : '', "Everyone can see it. Don't use a photo of someone else without asking them.")] : []).filter(Boolean));
  };
  const tabs = h('div', { class: 'tabs' }, [['pic', 'Photo'], ['emoji', 'Emoji'], ['letter', 'Letter']].map(([k, t]) => h('button', { type: 'button', 'aria-pressed': String(k === kind), onclick: (e) => { kind = k; for (const b of tabs.children) b.setAttribute('aria-pressed', String(b === e.currentTarget)); body(); draw(); } }, t)));
  const own = h('input', { type: 'color', value: color, 'aria-label': 'Any color', oninput: () => paint(own.value) }), sws = h('div', { class: 'sws' }, COLORS.map((c) => h('button', { type: 'button', class: 'sw', style: `background:${c}`, 'data-c': c, 'aria-label': 'Color ' + c, onclick: () => paint(c) })), own), paint = (c) => { color = c.toLowerCase(); own.value = color; for (const s of sws.querySelectorAll('.sw')) s.classList.toggle('on', s.dataset.c === color); draw(); };
  const save = act(async () => {
    const b = { color, emoji: kind === 'emoji' ? emoji : '' }; if (kind === 'pic') { if (img) { const o = h('canvas', { width: 192, height: 192 }); o.getContext('2d').drawImage(pic, 0, 0, 192, 192); for (const q of [0.88, 0.7, 0.5]) { b.data = o.toDataURL('image/webp', q); if (!b.data.startsWith('data:image/webp')) b.data = o.toDataURL('image/jpeg', q); if (b.data.length < 40000) break; } } else if (me.pic) b.keep = true; else throw new Error('Import a photo first.'); }
    await api('look', b); shut(); toast('Your picture is updated.'); await app.refresh();
  });
  box(h('div', { class: 'look' }, h('h2', {}, 'Profile picture'), show, tabs, panel, h('div', { class: 'field' }, h('span', {}, 'Background'), sws), h('button', { class: 'btn go', onclick: save }, 'Save picture'))); body(); paint(color);
}
