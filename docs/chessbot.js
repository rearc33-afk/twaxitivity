// Runs in the background, so the page never freezes: picks the computer's moves and reviews games.
import { fresh, play, unUci, uci, keyOf, botMove, think, over } from './chessrules.js';
let job = 0; const rest = () => new Promise((r) => setTimeout(r));
onmessage = async ({ data: d }) => {
  const me = (job = d.id); if (d.kind === 'stop') return; let p = fresh(); const keys = [keyOf(p)];
  if (d.kind === 'move') { for (const s of d.moves) { p = play(p, unUci(s)); keys.push(keyOf(p)); } postMessage({ id: me, m: uci(botMove(p, d.elo, keys)) }); return; }
  for (let i = 0; i <= d.moves.length; i++) { await rest(); if (job !== me) return; const o = over(p, keys), t = o ? { s: o[1] === 'mate' ? -30000 : 0, m: null, d: 0 } : think(p, { ms: d.ms || 170, keys }); postMessage({ id: me, i, s: Math.round(t.s), m: t.m && uci(t.m), d: t.d }); if (i < d.moves.length) { p = play(p, unUci(d.moves[i])); keys.push(keyOf(p)); } }
};
