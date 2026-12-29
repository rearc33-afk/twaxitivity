// The game-making AI. It runs on the player's own computer (WebGPU), so it is free and needs no key.
// The model downloads once from Hugging Face and stays in the browser.
import { MARK, pack, unpack } from './kit.js';
import { sandbox } from './player.js';
import { pickBase } from './bases.js';
import { hints } from './emoji.js';
export const SIZES = { smart: { name: 'Smarter', size: 'about 1.8 GB', note: 'Makes better games. Needs a stronger computer.' }, quick: { name: 'Quick', size: 'about 0.9 GB', note: 'Faster, but makes more mistakes. For older computers.' } };
const PREF = 'twax.ai'; export const chosen = () => { const v = localStorage.getItem(PREF); return SIZES[v] ? v : null; }, choose = (v) => (v ? localStorage.setItem(PREF, v) : localStorage.removeItem(PREF));
export async function support() { if (!navigator.gpu) return "This browser can't run the AI. Try the newest Chrome or Edge on a computer."; const a = await navigator.gpu.requestAdapter().catch(() => null); return a ? '' : "This computer's graphics can't run the AI."; }

const RULES = `You change small JavaScript games so they match what a player asks for. You get a working game and a wish. Reply with the whole changed game in one \`\`\`js code block and nothing else.

Change TITLE, HOWTO, the emoji, the colors, the speeds and the rules so the game clearly matches the wish. Change every emoji in draw() that does not fit the wish. Keep the variable and function names exactly as they are. Keep the parts that already work. Keep every variable set in setup().

The game has setup(), update() and draw(). update() runs 60 times a second. The screen is 800 wide and 600 high. You can use only these:
keys.left keys.right keys.up keys.down keys.space, mouse.x mouse.y mouse.down mouse.clicked
background(color) box(x, y, w, h, color) circle(x, y, r, color) emoji("🐸", thing) text(words, x, y, size, color)
touching(a, b) rand(min, max) pick(list) clamp(value, min, max) beep(pitch) addScore(n) gameOver() win()

The score is already shown. Do not use images, HTML or requestAnimationFrame. Keep it friendly for all ages.`;
const wish = (code, idea) => [{ role: 'system', content: RULES }, { role: 'user', content: `\`\`\`js\n${code}\n\`\`\`\n\nWish: ${idea}${hints(idea) ? `\nEmoji to use: ${hints(idea)}` : ''}` }];
const codeIn = (t) => { const m = /```(?:js|javascript|html)?[^\n]*\n([\s\S]*?)(?:```|$)/i.exec(t); return (m ? m[1] : /function\s+update/.test(t) ? t : '').trim(); };

let worker = null, ready = null, now = null, loadCb = null;
function boot(size, onLoad) {
  loadCb = onLoad; if (ready?.size === size) return ready.p; worker?.terminate(); worker = new Worker(new URL('ai-worker.js', import.meta.url)); let ok, no; const p = new Promise((a, b) => { ok = a; no = b; }); ready = { size, p }; const bad = (m) => { const e = new Error(m); no(e); now?.no(e); now = null; ready = null; worker?.terminate(); worker = null; }; p.catch(() => {});
  worker.onerror = () => bad('The AI crashed. Reload the page and try again.'); worker.onmessage = ({ data: d }) => { if (d.load) loadCb?.(d.load); if (d.ready) ok(); if (d.text !== undefined) now?.on(d.text); if (d.done) { now?.ok(d.done); now = null; } if (d.error) bad(/fetch|network|cache|load failed/i.test(d.error) ? "Couldn't download the AI. Your network may be blocking huggingface.co, or this computer may be out of space." : /memory|device|lost|buffer/i.test(d.error) ? 'This computer ran out of graphics memory. Close other tabs, or pick the Quick AI.' : 'The AI had a problem: ' + d.error.slice(0, 160)); }; worker.postMessage({ load: size }); return p;
}
const chat = (messages, on) => new Promise((ok, no) => { now = { ok, no, on }; worker.postMessage({ ask: messages }); });
// Runs a game out of sight for a moment with random keys pressed. Returns the error, or ''.
export function tryOut(html) { return new Promise((done) => { const f = sandbox(html, 'Tester', null); f.style.cssText = 'position:fixed;left:-2000px;top:0;width:400px;height:300px'; f.setAttribute('aria-hidden', 'true'); f.tabIndex = -1; const end = (r) => { clearTimeout(t); removeEventListener('message', on); f.remove(); done(r); }, on = (e) => { if (e.source !== f.contentWindow) return; if (e.data?.twax === 'error') end(e.data.message || 'It crashed'); if (e.data?.twax === 'ready') f.contentWindow.postMessage('twax-test', '*'); if (e.data?.twax === 'ok') end(''); }, t = setTimeout(() => end('The game froze or never started'), 9000); addEventListener('message', on); document.body.append(f); }); }

/** Makes or changes a game. say(status) reports progress. Returns the game's HTML; failed means it is the untouched starter or previous game. */
export async function build(idea, html, size, say, signal) {
  const old = html ? unpack(html) : null; if (html && old === null) throw new Error("This AI can only change games it made itself. Start a new game, or edit this one under Code."); if (old && old.length > 9000) throw new Error('This game is too long for the AI to change. Edit it under Code.');
  const why = await support(); if (why) throw new Error(why); const stop = () => { if (now) { now.no(new DOMException('', 'AbortError')); now = null; worker?.postMessage({ stop: true }); } else { worker?.terminate(); worker = null; ready = null; } }; signal.addEventListener('abort', stop, { once: true });
  try {
    const quit = new Promise((_, no) => signal.addEventListener('abort', () => no(new DOMException('', 'AbortError')), { once: true })); quit.catch(() => {}); await Promise.race([boot(size, (l) => say(l.fresh ? `Downloading the AI, ${l.pc}%. This only happens once.` : `Waking up the AI, ${l.pc}%`)), quit]);
    const base = old || pickBase(idea).code, lines = (w) => (t) => { const n = codeIn(t).split('\n').length; say(`${w}, ${n} line${n === 1 ? '' : 's'} so far...`); }; say('Thinking...');
    let code = codeIn(await chat(wish(base, idea), lines('Writing your game'))), err = '';
    for (let i = 0; ; i++) {
      if (!code) err = 'No code was written'; else { say('Testing it...'); err = await tryOut(pack(code)); } if (signal.aborted) throw new DOMException('', 'AbortError'); if (!err || i === 2) break;
      say('Found a bug. Fixing it...'); const fix = codeIn(await chat(i === 0 && code ? wish(code, `Fix this error: ${err}. Use the same names everywhere and keep the rest the same.`) : wish(base, idea), lines('Fixing'))); if (fix) code = fix;
    }
    return err ? { html: pack(base), failed: true, kept: !!old } : { html: pack(code) }; // Never hand over a broken game.
  } finally { signal.removeEventListener('abort', stop); }
}
export { MARK };
