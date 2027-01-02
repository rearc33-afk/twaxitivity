// Price maths for the previews. The database does the real sums, with the same formulas.
//
// Every company has a cash pot. The price rises in a straight line as more
// shares are sold, then is scaled by how full the pot is. That way everyone
// selling at once is owed exactly what is in the pot, never more.
//
// Money is counted in cents, and people only get whole points (100 cents). Shares are whole ten-thousandths ("units").

export const UNIT = 10000;

export const KINDS = {
  stock: { label: 'Stock', every: 4 * 3600e3, doublesAt: 500000 },
  bond: { label: 'Bond', every: 3 * 3600e3, doublesAt: 2000000 },
  index: { label: 'Index fund', every: null, doublesAt: 1500000 },
};
export const PAYOUT_PERCENT = 5;

// `doublesAt` is how many cents must be invested for the price to double.
const slope = (c) => (1.5 * c.start_price * c.start_price) / KINDS[c.kind].doublesAt;
const curve = (c, s) => c.start_price * s + (slope(c) * s * s) / 2;

const fullness = (c) => (c.supply === 0 ? 1 : c.pot / curve(c, c.supply / UNIT));

// An index fund owns shares of every stock, and is worth what those are worth (value). Selling lowers prices, so all of it together brings a bit less (bend). Databases from before that don't send a value.
const fund = (c) => c.kind === 'index' && c.value != null;

/** Current price of one share, in cents (may be fractional). */
export function spot(c) {
  if (c.status !== 'open') return 0;
  if (fund(c)) return c.price;
  return fullness(c) * (c.start_price + slope(c) * (c.supply / UNIT));
}

/** Units you get for spending `cents`. */
export function unitsFor(c, cents) {
  if (fund(c)) return !(c.price > 0) ? 0 : c.supply === 0 ? Math.floor((cents / c.price) * UNIT) : Math.floor((c.supply * 2 * cents) / (c.value + Math.sqrt(c.value ** 2 + 4 * c.bend * cents)));
  const f = fullness(c);
  if (!(f > 0)) return 0;
  const s = c.supply / UNIT;
  const m = slope(c);
  const target = curve(c, s) + cents / f;
  const next = (-c.start_price + Math.sqrt(c.start_price ** 2 + 2 * m * target)) / m;
  return Math.max(0, Math.floor((next - s) * UNIT));
}

/** Cents you get for selling `units`. */
export function cashFor(c, units) {
  if (c.status !== 'open' || units <= 0 || c.supply <= 0) return 0;
  if (fund(c)) { const part = Math.min(1, units / c.supply); return Math.floor((c.value * part - c.bend * part * part + 1) / 100) * 100; }
  if (units >= c.supply) return Math.floor(c.pot / 100) * 100;
  const all = curve(c, c.supply / UNIT);
  const rest = curve(c, (c.supply - units) / UNIT);
  return Math.floor((c.pot * (all - rest)) / all / 100) * 100;
}
