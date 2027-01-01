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
  ['legacy', 'Heros Legacy', 'A quiet island with big sunsets. Take quests, fight with combos, dodges and big moves, clear six dungeons and work your way from a rusty sword to muskets. Or ride out, sit down and watch the sky. Around 3 hours, or 20 minutes if you are really good.'],
  ['swarm', 'Swarm Night', 'You walk, your weapons fight by themselves. Pick up gems, choose upgrades, evolve ten weapons and survive 15 minutes until dawn against four bosses. Six heroes, three places and a camp shop that makes you stronger every night.'],
  ['drill', 'Deep Drill', 'Dig for ore, fly back up before the fuel runs out, sell it and build a better drill. Gas, lava and twelve lost treasures wait on the way down to the Core, 900 meters below.'],
  ['castle', 'Castle Line', 'Tower defense with five maps, three difficulties and 30 waves each. Eight towers with two ways to finish each one, a meteor, a freeze and a research tree. Play it upright or sideways.'],
  ['burger', 'Burger Rush', 'Stack burgers, watch the stoves and keep the guests happy. Five kitchens with ten days each, critics, rush hours and eight upgrades. Finish day 5 to open the next kitchen.'],
  ['beat', 'Beat Drop', 'A rhythm game with 15 songs and four difficulties. Hit the notes when they reach the line and hold the long ones. Plus a brand new Song of the Day, every day.'],
  ['ink', 'Ink & Steel', 'A card adventure inside a living book. Pick one of three heroes, build your deck from over 50 cards and 18 relics, and choose your path through three chapters to The Author.'],
  ['metro', 'Metro Mind', 'A city grows and everyone wants to go somewhere. Draw subway lines, add trains and tunnels, and keep the stations from getting too full. Four cities and a new City of the Day.'],
  ['acres', 'Sunny Acres', 'Your own little farm. Grow 14 crops through four seasons, raise animals, cook, fill orders, win the fair and save up to light the old lighthouse again.'],
  ['beam', 'Beam Lab', 'Turn mirrors until every crystal glows. 90 laser puzzles with splitters, colors, filters and portals, plus a new puzzle every day.'],
  ['goal', 'Goal Rush', '3D football with no rules. Three minutes, first to five, four arenas. Fill your fire shot and knock everyone over. Play with friends, and bots fill in.'],
  ['ski', 'Ski Resort Tycoon', 'Build your own ski resort by placing everything yourself: over 45 buildings, lifts and decorations, and ski runs you draw down the mountain. Balance power, tickets, food, beds and fun so more guests come. Then ride up and ski down with jumps and tricks. Other players build right next to you.'],
  ['afermitive', 'Afermitive', 'Work at a law firm. Defend clients in court, take liars to trial as a prosecutor, or check house sales as a real estate lawyer. Read the papers, find the two lines that can\'t both be true, shout objection, and rise from Intern to Name Partner. With a 15 day story, and an office to fill with nice things.']];
const SITE = 'https://rearc33-afk.github.io/twaxitivity/play/', has = (l, k) => l.some((g) => (g.url || '').endsWith(`/play/${k}.html`));
// Gamepasses of games the database doesn't know yet. Nobody can buy them until it does, but the owner already has them.
const all = (l) => l.map(([name, about, icon, price, stack]) => ({ name, about, icon, price, stack: !!stack, owned: true, times: 1 }));
export const PASSES = { legacy: all( [['2x XP', 'Twice the XP from every fight and quest.', '⚡', 200], ['Weapon Skins', 'Lets you open skin crates for your swords and guns. Crates cost gold you find in the game.', '🎨', 200], ['1.2x Money', '1.2 times the gold you find in the game. Every extra one multiplies it again.', '💰', 100, true], ['Starter Pack', 'A better sword, a better coat, 5 tonics and 3 bombs to begin with.', '🎒', 200]]), drill: all([['2x Ore Value', 'Every ore sells for twice as much.', '💎', 250], ['Bigger Cargo', 'Your drill carries 50% more.', '📦', 150]]), castle: all([['2x Stars', 'Every star counts twice in the research tree.', '⭐', 200], ['Dragon Tower', 'A ninth tower that breathes fire in a wide cone.', '🐲', 300]]), burger: all([['2x Tips', 'Guests tip twice as much.', '🪙', 200], ['Robot Helper', 'A robot puts the food on the stoves for you and throws out what burns.', '🤖', 300]]) };
export const missing = (app) => app.games.filter((g) => g.local);
// gone: links of site games the owner took down, so they don't come back.
export function withNew(games, gone = []) {
  const carry = games.filter((g) => !g.author && g.published && g.url).map((g) => g.id).sort()[0]; // Its channels carry the new games' online play. The lane keeps them apart.
  return [...games, ...NEW.filter(([k]) => !has(games, k) && !gone.includes(SITE + k + '.html')).map(([k, title, about]) => ({ id: 'twax-' + k, local: k, carry, title, about, icon: '🎮', color: '#2f6bff', url: SITE + k + '.html', image: `img/${k}.jpg`, keys: [], author: null, published: true, plays: 0, pays: false }))];
}
const key = (me, k) => `twax.local.${me.id}.${k}`;
export const loadLocal = (me, k) => { try { return JSON.parse(localStorage.getItem(key(me, k))); } catch { return null; } }, saveLocal = (me, k, d) => localStorage.setItem(key(me, k), JSON.stringify(d ?? null)), dropLocal = (me, k) => localStorage.removeItem(key(me, k));
