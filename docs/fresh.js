// GitHub Pages lets browsers keep old files for 10 minutes. This checks for a newer version when the site opens, and loads it.
const KEY = 'twax.version', MARKET = ['market/index.html', 'market/app.js', 'market/style.css', 'market/curve.js', 'market/skyline.js'];
export async function fresh(busy) {
  try {
    const r = await fetch('app.js', { method: 'HEAD', cache: 'no-store' }), now = r.ok && (r.headers.get('last-modified') || r.headers.get('etag')), had = localStorage.getItem(KEY); if (!now || now === had) return;
    const base = new URL('.', location.href).href, files = new Set([location.pathname, ...MARKET, ...performance.getEntriesByType('resource').map((e) => e.name).filter((n) => n.startsWith(base) && /\.(js|css)$/.test(n))]);
    const got = await Promise.all([...files].map((f) => fetch(f, { cache: 'reload' }))); if (got.some((x) => !x.ok)) return; localStorage.setItem(KEY, now); if (!busy()) location.reload();
  } catch { /* offline: use what is saved */ }
}
