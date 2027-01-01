// Twaxitivity's newest games come with the site itself. Until the database lists them too, the site adds them to the list,
// so nobody has to set anything up to play. They are multiplayer, and progress is kept on the device. Points start once the database knows them.
const NEW = [ // file in play/, name, what it is about
  ['paint', 'Paint Panic', 'Run to paint the floor and cover more of it than anyone else before time runs out. Grab power-ups and splat people with paint bombs. Play with friends, and bots fill in.'],
  ['bomb', 'Bomb Tag', 'Someone has a bomb. Tag another player to get rid of it before it goes off. Last one standing wins. Play with friends, and bots fill in.'],
  ['disaster', 'Disaster Island', 'Floods, meteors, tornadoes, earthquakes and more. Work out where to go and survive 45 seconds together on three islands.'],
  ['golf', 'Drip Golf', 'Twelve holes of mini golf with windmills, portals, ice and bumpers.'],
  ['fish', 'Deep Catch', 'A fishing game with 25 kinds of fish in five places. Sell your catch, buy better gear and work your way down to The Deep.'],
  ['suspects', 'Space Suspects', 'Someone on this space station is an impostor. Make a lobby, share the code with 4 to 10 friends, do your tasks, call meetings and vote out whoever did it. Real players only.'],
  ['post', 'Snowfall Post', 'You are a cat with a mail van. Drive through a snowy little valley and carry packages to your neighbors before the northern lights come out. No rush, just warm windows, a soft radio and slippery roads.'],
  ['twaxillion', 'Twaxillion', 'Seven questions, 25 seconds each. Any right answer counts, but the rarer it is, the deeper you dive. A new dive every day, practice whenever you want, and lobbies with codes for up to 16 friends.'],
  ['legacy', 'Heros Legacy', 'A quiet island with big sunsets. Take quests, fight monsters in turns, clear six dungeons and work your way from a rusty sword to muskets. Or ride out, sit down and watch the sky. Around 4 hours, or 20 minutes if you are really good.']];
const SITE = 'https://rearc33-afk.github.io/twaxitivity/play/', has = (l, k) => l.some((g) => (g.url || '').endsWith(`/play/${k}.html`));
// Gamepasses of games the database doesn't know yet. Nobody can buy them until it does, but the owner already has them.
export const PASSES = { legacy: [['2x XP', 'Twice the XP from every fight and quest.', '⚡', 200], ['Weapon Skins', 'Lets you open skin crates for your swords and guns. Crates cost gold you find in the game.', '🎨', 200], ['1.2x Money', '1.2 times the gold you find in the game. Every extra one multiplies it again.', '💰', 100, true], ['Starter Pack', 'A better sword, a better coat, 5 tonics and 3 bombs to begin with.', '🎒', 200]].map(([name, about, icon, price, stack]) => ({ name, about, icon, price, stack: !!stack, owned: true, times: 1 })) };
export const missing = (app) => app.games.filter((g) => g.local);
// gone: links of site games the owner took down, so they don't come back.
export function withNew(games, gone = []) {
  const carry = games.filter((g) => !g.author && g.published && g.url).map((g) => g.id).sort()[0]; // Its channels carry the new games' online play. The lane keeps them apart.
  return [...games, ...NEW.filter(([k]) => !has(games, k) && !gone.includes(SITE + k + '.html')).map(([k, title, about]) => ({ id: 'twax-' + k, local: k, carry, title, about, icon: '🎮', color: '#2f6bff', url: SITE + k + '.html', image: `img/${k}.jpg`, keys: [], author: null, published: true, plays: 0, pays: false }))];
}
const key = (me, k) => `twax.local.${me.id}.${k}`;
export const loadLocal = (me, k) => { try { return JSON.parse(localStorage.getItem(key(me, k))); } catch { return null; } }, saveLocal = (me, k, d) => localStorage.setItem(key(me, k), JSON.stringify(d ?? null)), dropLocal = (me, k) => localStorage.removeItem(key(me, k));
