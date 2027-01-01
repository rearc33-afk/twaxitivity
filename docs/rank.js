// Which games to show, and in what order. It works like Roblox's home page: a game goes up when people stay after they open it,
// play it long, come back on other days, play it together and buy its gamepasses. Then it is made personal. How often it was clicked doesn't matter.
// rank: what the database counted in the last 7 days, by game id.
//   w seconds played, p players, d days people came back added up, pw seconds the week before, o people who ever opened it, q of those who stayed 5 minutes,
//   co player days with someone else there too, sp points spent on gamepasses, s how much people like you play it
const DAY = 86400000, part = (v, all) => (all > 0 ? v / all : 0);
// A game with two players is not better than one with fifty only because both liked it. Small numbers are pulled to the average.
const fair = (sum, n, avg, k = 3) => (sum + avg * k) / (n + k);
export function scores(games, rank = {}, now = Date.now()) {
  const R = games.map((g) => ({ g, r: { w: 0, p: 0, d: 0, pw: 0, o: 0, q: 0, co: 0, sp: 0, s: 0, ...rank[g.id] } })), sum = (k) => R.reduce((a, x) => a + x.r[k], 0), P = sum('p'), avg = { w: part(sum('w'), P), d: part(sum('d'), P), q: part(sum('q'), sum('o')), co: part(sum('co'), sum('d')), sp: part(sum('sp'), P) }, top = Math.max(1, ...R.map((x) => x.r.s));
  for (const x of R) { const r = x.r; x.time = fair(r.w, r.p, avg.w); x.days = fair(r.d, r.p, avg.d); x.stay = fair(r.q, r.o, avg.q); x.co = fair(r.co, r.d, avg.co); x.spend = fair(r.sp, r.p, avg.sp); x.like = r.s / top; x.age = (now - new Date(g0(x.g)).getTime()) / DAY; }
  const max = (k) => Math.max(1e-9, ...R.map((x) => x[k])), m = { time: max('time'), days: max('days'), stay: max('stay'), co: max('co'), spend: max('spend') }, big = Math.max(1, ...R.map((x) => x.r.p));
  for (const x of R) { x.good = .32 * x.time / m.time + .24 * x.days / m.days + .2 * x.stay / m.stay + .12 * x.co / m.co + .07 * x.spend / m.spend + .05 * Math.log1p(x.r.p) / Math.log1p(big); x.score = x.good * (1 + .7 * x.like); }
  return new Map(R.map((x) => [x.g.id, x]));
}
const g0 = (g) => g.at || 0;
// games: published ones. played: ids you played, latest first. now1: how many people are in a game right now
export function rows(games, rank, played, now1, now = Date.now()) {
  const X = scores(games, rank, now), of = (g) => X.get(g.id), by = (f) => (a, b) => f(b) - f(a) || new Date(g0(a)) - new Date(g0(b)), recent = played.slice(0, 6), all = [...games].sort(by((g) => of(g).score));
  // For you: the best for you first. What you just played is in "Continue", so it waits a bit. Every fifth place goes to a game that few people know yet, so new games get a chance.
  const rest = all.filter((g) => !recent.includes(g.id)), fresh = rest.filter((g) => of(g).r.p < 3 || of(g).age < 14).sort(by((g) => (of(g).age < 14 ? 1 : 0) + of(g).good)), you = []; for (const g of rest) { if (you.length % 5 === 4) { const n = fresh.find((q) => !you.includes(q)); if (n) you.push(n); } if (!you.includes(g)) you.push(g); }
  const hot = games.filter((g) => of(g).r.p > 0).sort(by((g) => { const r = of(g).r; return (r.w + 600) / (r.pw + 600) * Math.log1p(r.p); })).filter((g) => of(g).r.w > of(g).r.pw * 1.1), young = games.filter((g) => of(g).age < 30).sort(by((g) => of(g).good + Math.min(1, of(g).r.p / 5) * .2)), live = games.filter((g) => now1(g.id) > 0).sort(by((g) => now1(g.id)));
  return { continue: recent.map((id) => games.find((g) => g.id === id)).filter(Boolean), you, live, hot, young, all };
}
