// The ad banner inside the chats, on the right: a tall box where the ads slide from top to bottom, around and around.
import { h } from './lib.js';
export function adBanner(app) {
  const el = h('div', { class: 'adbox', hidden: true }); let was = '';
  el.redraw = () => {
    const l = (app.ads || []).map((a) => app.games.find((g) => g.id === a.game)).filter(Boolean), k = JSON.stringify([app.adPrice, l.map((g) => [g.id, g.title, g.image, g.pic, g.color])]); el.hidden = app.adPrice == null; if (k === was) return; was = k; if (el.hidden) return;
    const one = (g, copy) => h('a', { class: 'ad', href: '#/game/' + g.id, tabindex: copy ? -1 : null }, app.thumb(g), h('b', {}, g.title), h('span', {}, g.author ? 'By ' + app.person(g.author).name : 'By Twaxitivity'), h('i', {}, 'Play')), yours = (copy) => h('a', { class: 'ad yours', href: '#/shop', tabindex: copy ? -1 : null }, h('span', { class: 'thumb' }, '📣'), h('b', {}, 'Your game here'), h('span', {}, 'Buy an ad in the shop'));
    const set = (copy) => h('div', { class: 'adset', 'aria-hidden': copy ? 'true' : null }, l.map((g) => one(g, copy)), yours(copy)), n = l.length + 1, times = Math.max(1, Math.ceil(5 / n)); // Enough copies that there is never a gap.
    const half = (copy) => Array.from({ length: times }, (_, i) => set(copy || i > 0)); el.replaceChildren(h('small', {}, 'Ads'), h('div', { class: 'adwin' }, h('div', { class: 'adrun', style: `animation-duration:${n * times * 5}s` }, half(true), half(false))));
  }; el.redraw(); return el;
}
