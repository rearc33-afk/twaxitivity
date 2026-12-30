// The shop. The owner adds and deletes items; every purchase goes to the admins chat and to the owner's email.
import { api, h, act, toast, form, box, shut, confirmBox, icon, rank } from './lib.js';
export const pts = (n) => `${Number(n).toLocaleString('en-US')} point${+n === 1 ? '' : 's'}`;
const day = (t) => new Date(t).toLocaleDateString([], { month: 'short', day: 'numeric' }), have = (app) => Math.floor((app.wallet?.cash || 0) / 100), STATUS = { new: 'Waiting', done: 'Done', refunded: 'Refunded' };
const pic = (i) => h('span', { class: 'thumb' }, i.image ? h('img', { src: i.image, alt: '', loading: 'lazy', referrerpolicy: 'no-referrer', onerror: (e) => e.target.replaceWith(i.icon) }) : i.icon);

// Tells the buyer who was told, and only once it is true.
async function bought(app, item, r) {
  const mail = h('p', { role: 'status' }, r.emailed ? 'Emailing the owner...' : 'The owner will see your order in the shop.'); box(h('h2', {}, `You bought ${item.name}`), h('p', {}, `It cost ${pts(item.price)}. Your order number is ${r.order}.`), h('p', {}, 'The admins and head admins got a message about it.'), mail, h('div', { class: 'row' }, h('button', { class: 'btn go', onclick: shut }, 'OK')));
  if (r.emailed) for (let i = 0; i < 8; i++) { await new Promise((z) => setTimeout(z, 1500)); let o; try { o = (await api('shop')).mine.find((x) => x.id === r.order); } catch { continue; } if (o?.mail === 'sent') { mail.textContent = 'The owner was emailed about it too.'; return; } if (o?.mail === 'failed') break; } if (r.emailed) mail.textContent = "The email to the owner didn't go through, but your order is saved and they can see it in the shop.";
}
export function shopPage(app) {
  const el = h('div', { class: 'page' }, h('p', { class: 'dim' }, 'Loading...')), me = rank(app.me.role);
  const load = async () => {
    let s; try { s = await api('shop'); } catch (e) { el.replaceChildren(h('p', { class: 'note' }, /Unknown action/.test(e.message) ? 'The shop is not set up yet. The owner needs to run the newest setup.sql in Supabase.' : e.message)); return; }
    const buy = (i) => (have(app) < i.price ? box(h('h2', {}, 'Not enough points'), h('p', {}, `${i.name} costs ${pts(i.price)} and you have ${pts(have(app))}. Claim your 3rds, play games or join events to get more.`), h('div', { class: 'row' }, h('a', { class: 'btn go', href: '#/profile/' + app.me.id, onclick: shut }, '3rds reward'))) : form(`Buy ${i.name}?`, [['note', 'Note for the owner (optional)', { max: 200 }]], `Buy for ${pts(i.price)}`, async (d) => { const r = await api('buy', { item: i.id, price: i.price, note: d.note }); setTimeout(() => { bought(app, i, r); app.refresh().catch(() => {}); }); }, `You will have ${pts(have(app) - i.price)} left.`));
    const settle = (o, status) => act(async () => { await api('order', { order: o.id, status }); toast(status === 'done' ? 'Marked as done.' : 'Refunded.'); await load(); });
    el.replaceChildren(...[h('div', { class: 'row' }, h('div', { class: 'grow' }, h('h1', {}, 'Shop'), h('p', { class: 'dim' }, `You have ${pts(have(app))}. A point is $1 of your market cash.`)), me === 3 && h('button', { class: 'btn go', onclick: () => form('Add an item', [['name', 'Name', { max: 60, req: true }], ['price', 'Price in points', { type: 'number', min: 1, req: true }], ['about', 'Description (optional)', { area: 2, max: 300 }], ['stock', 'How many there are (optional)', { type: 'number', hint: 'Leave empty for no limit.' }], ['icon', 'Emoji', { max: 8, value: '🎁' }], ['image', 'Picture link (optional)', { max: 300, ph: 'https://' }]], 'Add item', async (d) => { await api('item_add', d); toast(`${d.name} is in the shop.`); await load(); }) }, 'Add item')),
      me === 3 && !app.emails && h('p', { class: 'note' }, 'Emails are off. ', h('a', { href: '#/staff' }, 'Turn them on in Staff'), '.'),
      s.items.length ? h('div', { class: 'grid shop' }, s.items.map((i) => h('article', { class: 'sitem' }, pic(i), h('b', {}, i.name), i.about && h('p', { class: 'dim' }, i.about), i.stock != null && h('p', { class: 'dim' }, i.stock ? `${i.stock} left` : 'Sold out'), h('div', { class: 'row' }, h('button', { class: 'btn go small', disabled: i.stock === 0, 'aria-label': `Buy ${i.name} for ${pts(i.price)}`, onclick: () => buy(i) }, pts(i.price)), me === 3 && h('button', { class: 'tiny', 'aria-label': 'Delete ' + i.name, onclick: () => confirmBox(`Delete ${i.name} from the shop?`, 'Delete it', async () => { await api('item_delete', { item: i.id }); await load(); }) }, icon('trash')))))) : h('p', { class: 'dim' }, me === 3 ? 'The shop is empty. Add your first item.' : 'Nothing for sale yet.'),
      s.orders && h('section', {}, h('h2', {}, 'Orders'), s.orders.length ? h('div', { class: 'list' }, s.orders.map((o) => h('div', { class: 'item' }, h('div', { class: 'grow' }, h('b', {}, `${o.id}. ${o.name}`), h('div', {}, h('a', { class: 'link', href: '#/profile/' + o.who }, app.person(o.who).name), `, ${pts(o.price)}, ${day(o.at)}`), o.note && h('div', {}, 'Note: ' + o.note), me === 3 && o.mail === 'failed' && h('div', { class: 'err' }, 'The email about this did not send.')), o.status === 'new' ? [h('button', { class: 'btn small go', onclick: settle(o, 'done') }, 'Done'), me === 3 && h('button', { class: 'btn small', onclick: () => confirmBox(`Refund ${pts(o.price)} to ${app.person(o.who).name}?`, 'Refund', async () => settle(o, 'refunded')({})) }, 'Refund')] : h('span', { class: 'dim' }, STATUS[o.status])))) : h('p', { class: 'dim' }, 'No orders yet.')),
      s.mine.length > 0 && h('section', {}, h('h2', {}, 'Things you bought'), h('div', { class: 'list' }, s.mine.map((o) => h('div', { class: 'item' }, h('div', { class: 'grow' }, h('b', {}, o.name), h('div', { class: 'dim' }, `${pts(o.price)}, ${day(o.at)}, order ${o.id}`)), h('span', { class: 'dim' }, STATUS[o.status])))))].filter(Boolean));
  }; el.reload = load; load(); return el;
}

// Email settings, shown to the owner on the Staff page. A small script in the owner's Google account sends the emails.
const said = h('div', { class: 'dim', role: 'status' }); // Kept outside, so a redraw of the page doesn't wipe the test's result.
const script = (secret) => `// Sends Twaxitivity's emails from this Gmail account. Keep it private: the secret lets it be used.
const SECRET = '${secret}';

function doPost(e) {
  try {
    const m = JSON.parse(e.postData.contents);
    if (m.secret !== SECRET) return say({ ok: false, error: 'The secret is wrong. Copy the script again from the Staff page.' });
    if (MailApp.getRemainingDailyQuota() < 1) return say({ ok: false, error: 'Gmail has no emails left for today.' });
    MailApp.sendEmail({ to: m.to, subject: m.subject, body: m.text, name: 'Twaxitivity' });
    return say({ ok: true });
  } catch (err) {
    return say({ ok: false, error: String(err) });
  }
}

function say(o) {
  return ContentService.createTextOutput(JSON.stringify(o)).setMimeType(ContentService.MimeType.JSON);
}
`;
function gmailSteps(s, again) {
  const code = h('textarea', { class: 'code', rows: 5, readonly: true, 'aria-label': 'Script' }, script(s.gmail_secret)), out = (t, u) => h('a', { href: u, target: '_blank', rel: 'noopener noreferrer' }, t), link = h('input', { type: 'url', 'aria-label': 'Web app URL', placeholder: 'https://script.google.com/macros/s/.../exec', autocomplete: 'off' }), err = h('p', { class: 'err', role: 'alert' });
  box(h('h2', {}, 'Set up Gmail'), h('ol', { class: 'steps2' },
    h('li', {}, 'Log in to the Gmail account that should send the emails. Make a new one for Twaxitivity, because members will see its address. School accounts usually block this.'),
    h('li', {}, 'Open ', out('script.google.com/create', 'https://script.google.com/create'), ', delete the code that is there, and paste this script.', code, h('button', { class: 'btn small', onclick: act(async () => { try { await navigator.clipboard.writeText(code.value); toast('Script copied.'); } catch { code.select(); toast('Press Cmd+C to copy it.'); } }) }, 'Copy script')),
    h('li', {}, 'Press Deploy, then New deployment. Click the gear, choose Web app, set Execute as to Me and Who has access to Anyone, and press Deploy.'),
    h('li', {}, 'Press Authorize access and pick the same account. Google warns that it has not checked the app, because you just made it. Press Advanced, then Go to Untitled project, then Allow.'),
    h('li', {}, 'Copy the Web app URL and paste it here.', link)), err, h('div', { class: 'row' }, h('button', { class: 'btn go', onclick: act(async () => { err.textContent = ''; const v = link.value.trim(); if (!/^https:\/\/script\.google\.com\/macros\/s\/[\w-]{20,200}\/exec$/.test(v)) { err.textContent = 'That is not the Web app URL. It starts with https://script.google.com/macros/s/ and ends with /exec.'; return; } await api('setting', { key: 'gmail_url', value: v }); shut(); toast('Gmail is connected. Send a test to check it.'); await again(); }) }, 'Connect Gmail'))).classList.add('wide');
}
export function mailSettings(app, s, again) {
  const gmail = !!s.gmail_url, resend = s.resend_key === 'set', on = gmail || resend, save = (key, el) => act(async () => { await api('setting', { key, value: el.value.trim() }); toast('Saved.'); await again(); }), out = (t, u) => h('a', { href: u, target: '_blank', rel: 'noopener noreferrer' }, t), item = (t, d, ...k) => h('div', { class: 'item' }, h('div', { class: 'grow' }, h('b', {}, t), d), k);
  const input = (key, label, o) => { const e = h('input', { class: 'short', 'aria-label': label, ...o }); e.addEventListener('change', save(key, e)); return e; }, off = (key) => h('button', { class: 'btn small', onclick: act(async () => { await api('setting', { key, value: '' }); await again(); }) }, 'Turn off');
  const test = act(async () => { said.textContent = 'Sending...'; try { const t = await api('email_test'); for (let i = 0; i < 25; i++) { await new Promise((z) => setTimeout(z, 1200)); const r = await api('email_state', { id: t.id }); if (r.state === 'sent') { said.textContent = 'Sent. Check your inbox, and spam too.'; return; } if (r.state === 'failed') { said.textContent = "It didn't send: " + (/<html/i.test(r.why) ? 'Google asked for a login. In the deployment, set Who has access to Anyone.' : r.why.match(/"error":"([^"]*)"/)?.[1] || r.why || 'no reason given'); return; } } said.textContent = 'No answer yet. Try again in a minute.'; } catch (e) { said.textContent = e.message; } });
  return [item('Send emails from Gmail', [h('div', { class: 'dim' }, 'Emails members about Twexts and 3rds, and you about purchases. Free, up to 100 a day.'), on && h('div', { class: app.emailsAll ? 'good' : 'dim' }, app.emailsAll ? 'On for everyone.' : 'On for you only.'), said], h('button', { class: 'btn small' + (gmail ? '' : ' go'), onclick: () => gmailSteps(s, again) }, gmail ? 'Set up again' : 'Set up'), on && h('button', { class: 'btn small', onclick: test }, 'Send a test'), gmail && off('gmail_url')),
    item('Your purchase emails go to', h('div', { class: 'dim' }, 'Leave empty to use the email you log in with.'), input('buy_email', 'Email for purchases', { type: 'email', value: s.buy_email, placeholder: 'Your login email' })),
    h('details', { open: resend || null }, h('summary', {}, 'Use Resend instead, if you own a website domain'), h('div', { class: 'list' }, item('Resend key', h('div', { class: 'dim' }, 'From ', out('resend.com', 'https://resend.com/'), '. Without your own domain it only reaches you. Gmail is used first if both are set.'), input('resend_key', 'Email API key', { type: 'password', placeholder: resend ? 'Saved' : 'Paste your key', autocomplete: 'off' }), resend && off('resend_key')), item('Send from', h('div', { class: 'dim' }, 'An address on your domain, like hello@your-site.com.'), input('mail_from', 'Send from', { type: 'email', value: s.mail_from, placeholder: 'Sender email' }))))];
}
