// Working starter games. The AI picks the closest one and changes it to fit the idea.
// words: what people say when they want this kind of game.
export const BASES = [
{ id: 'cross', words: /\b(?:cross|road|traffic|frog|street|river|highway|rac(e|ing)|driv)/i, code: `const TITLE = "Road Hop";
const HOWTO = "Arrow keys to move. Get to the top without being hit.";
let player, cars, level;
function makeCars() {
  cars = [];
  for (let row = 0; row < 7; row++) {
    const dir = row % 2 ? 1 : -1;
    for (let i = 0; i < 3; i++) cars.push({x: i * 280 + rand(0, 80), y: 90 + row * 62, w: 60, h: 46, speed: dir * (2 + row * 0.3 + level * 0.6)});
  }
}
function setup() {
  level = 0;
  player = {x: 380, y: 545, w: 42, h: 42};
  makeCars();
}
function update() {
  if (keys.left) player.x -= 4;
  if (keys.right) player.x += 4;
  if (keys.up) player.y -= 4;
  if (keys.down) player.y += 4;
  player.x = clamp(player.x, 0, 758);
  player.y = clamp(player.y, 0, 555);
  for (const c of cars) {
    c.x += c.speed;
    if (c.x > 800) c.x = -60;
    if (c.x < -60) c.x = 800;
    if (touching(player, c)) gameOver();
  }
  if (player.y < 40) { addScore(1); beep(700); level++; player.y = 545; makeCars(); }
}
function draw() {
  background("#3b3f4a");
  box(0, 0, 800, 80, "#3f9b57");
  box(0, 530, 800, 70, "#3f9b57");
  for (const c of cars) emoji("🚗", c);
  emoji("🐸", player);
}` },
{ id: 'shoot', words: /\b(?:shoot|space ?ship|shooter|alien|blast|laser|gun|invader|zombie|galaxy|space)/i, code: `const TITLE = "Space Blaster";
const HOWTO = "Left and right to move. Hold space to shoot.";
let player, enemies, shots, timer, wait;
function setup() {
  player = {x: 375, y: 530, w: 50, h: 50};
  enemies = [];
  shots = [];
  timer = 0;
  wait = 0;
}
function update() {
  timer++;
  wait--;
  if (keys.left) player.x -= 7;
  if (keys.right) player.x += 7;
  player.x = clamp(player.x, 0, 750);
  if ((keys.space || mouse.down) && wait <= 0) {
    shots.push({x: player.x + 21, y: player.y - 20, w: 8, h: 22});
    wait = 12;
    beep(900, 0.04);
  }
  const every = Math.max(18, 55 - Math.floor(timer / 200) * 4);
  if (timer % every === 0) enemies.push({x: rand(0, 750), y: -50, w: 48, h: 48, speed: rand(2, 3 + timer / 1500)});
  for (const s of shots) s.y -= 11;
  for (const e of enemies) {
    e.y += e.speed;
    for (const s of shots) {
      if (!s.gone && !e.gone && touching(s, e)) { s.gone = true; e.gone = true; addScore(1); beep(300); }
    }
    if (touching(e, player) || e.y > 600) gameOver("They got through");
  }
  shots = shots.filter(s => !s.gone && s.y > -30);
  enemies = enemies.filter(e => !e.gone);
}
function draw() {
  background("#0b1026");
  for (let i = 0; i < 40; i++) box((i * 97) % 800, (i * 61 + timer * 2) % 600, 3, 3, "#ffffff80");
  for (const s of shots) box(s, "#ffe04a");
  for (const e of enemies) emoji("👾", e);
  emoji("🚀", player);
}` },
{ id: 'snake', words: /\b(?:snake|worm|longer|centipede)/i, code: `const TITLE = "Snake";
const HOWTO = "Arrow keys to turn. Eat to grow. Don't hit the walls or yourself.";
const SIZE = 40;
let body, dir, next, food, timer, delay;
function newFood() {
  food = {x: Math.floor(rand(0, 20)) * SIZE, y: Math.floor(rand(1, 15)) * SIZE, w: SIZE, h: SIZE};
}
function setup() {
  body = [{x: 400, y: 320, w: SIZE, h: SIZE}, {x: 360, y: 320, w: SIZE, h: SIZE}, {x: 320, y: 320, w: SIZE, h: SIZE}];
  dir = {x: 1, y: 0};
  next = dir;
  timer = 0;
  delay = 10;
  newFood();
}
function update() {
  if (keys.left && dir.x === 0) next = {x: -1, y: 0};
  if (keys.right && dir.x === 0) next = {x: 1, y: 0};
  if (keys.up && dir.y === 0) next = {x: 0, y: -1};
  if (keys.down && dir.y === 0) next = {x: 0, y: 1};
  timer++;
  if (timer < delay) return;
  timer = 0;
  dir = next;
  const head = {x: body[0].x + dir.x * SIZE, y: body[0].y + dir.y * SIZE, w: SIZE, h: SIZE};
  if (head.x < 0 || head.x >= 800 || head.y < 0 || head.y >= 600) return gameOver("You hit the wall");
  if (body.some(b => b.x === head.x && b.y === head.y)) return gameOver("You bit yourself");
  body.unshift(head);
  if (head.x === food.x && head.y === food.y) { addScore(1); beep(700); delay = Math.max(4, delay - 0.3); newFood(); }
  else body.pop();
}
function draw() {
  background("#16351f");
  emoji("🍎", food);
  for (const b of body) box(b.x + 2, b.y + 2, SIZE - 4, SIZE - 4, "#7cdb5a");
  emoji("😀", body[0]);
}` },
{ id: 'click', words: /\b(?:click|tap|whack|pop|disappear|bubble|balloon|target)/i, code: `const TITLE = "Tap Tap";
const HOWTO = "Click them before they vanish. Miss three and it's over.";
let things, timer, lives;
function setup() {
  things = [];
  timer = 0;
  lives = 3;
}
function update() {
  timer++;
  const every = Math.max(20, 55 - Math.floor(timer / 250) * 4);
  if (timer % every === 0) things.push({x: rand(20, 710), y: rand(60, 510), w: 70, h: 70, time: 110});
  for (const t of things) {
    t.time--;
    if (mouse.clicked && touching(t, {x: mouse.x, y: mouse.y, w: 1, h: 1})) { t.gone = true; addScore(1); beep(800); }
    else if (t.time <= 0) { t.gone = true; lives--; beep(150); }
  }
  things = things.filter(t => !t.gone);
  if (lives <= 0) gameOver();
}
function draw() {
  background("#2a1f45");
  for (const t of things) {
    const s = 30 + t.time * 0.4;
    emoji("👻", t.x + 35 - s / 2, t.y + 35 - s / 2, s);
  }
  text("❤️".repeat(Math.max(0, lives)), 400, 28, 24);
}` },
{ id: 'run', words: /\b(?:runner|dino|cactus|jump(?:s|ing)? over|over|endless|run|skate|hurdle)/i, code: `const TITLE = "Dash";
const HOWTO = "Space, up or click to jump. It keeps getting faster.";
const GROUND = 480;
let player, blocks, speed, gap;
function setup() {
  player = {x: 100, y: GROUND - 60, w: 60, h: 60, vy: 0};
  blocks = [];
  speed = 6;
  gap = 60;
}
function update() {
  const onGround = player.y >= GROUND - player.h;
  if ((keys.space || keys.up || mouse.down) && onGround) { player.vy = -16; beep(400); }
  player.vy += 0.8;
  player.y += player.vy;
  if (player.y > GROUND - player.h) { player.y = GROUND - player.h; player.vy = 0; }
  speed += 0.002;
  gap--;
  if (gap <= 0) { blocks.push({x: 800, y: GROUND - 55, w: 45, h: 55}); gap = rand(55, 110); }
  for (const b of blocks) {
    b.x -= speed;
    if (!b.passed && b.x < player.x) { b.passed = true; addScore(1); }
    if (touching({x: player.x + 10, y: player.y + 5, w: 40, h: 50}, b)) gameOver();
  }
  blocks = blocks.filter(b => b.x > -60);
}
function draw() {
  background("#f3d9a0");
  box(0, GROUND, 800, 120, "#c98f4e");
  for (const b of blocks) emoji("🌵", b);
  emoji("🦖", player);
}` },
{ id: 'pong', words: /\b(?:pong|tennis|paddle|against the computer|hockey|soccer|football)/i, code: `const TITLE = "Pong";
const HOWTO = "Up and down to move. Beat the computer to 5.";
let me, cpu, ball, cpuScore;
function serve(dir) {
  ball = {x: 390, y: 290, w: 22, h: 22, vx: 6 * dir, vy: rand(-4, 4)};
}
function setup() {
  me = {x: 30, y: 250, w: 18, h: 110};
  cpu = {x: 752, y: 250, w: 18, h: 110};
  cpuScore = 0;
  serve(1);
}
function update() {
  if (keys.up) me.y -= 8;
  if (keys.down) me.y += 8;
  if (mouse.down) me.y += clamp(mouse.y - 55 - me.y, -8, 8);
  me.y = clamp(me.y, 0, 490);
  cpu.y = clamp(cpu.y + clamp(ball.y - 45 - cpu.y, -4.6, 4.6), 0, 490);
  ball.x += ball.vx;
  ball.y += ball.vy;
  if (ball.y < 0 || ball.y > 578) { ball.vy *= -1; ball.y = clamp(ball.y, 0, 578); }
  for (const p of [me, cpu]) {
    if (touching(ball, p)) {
      ball.vx = (p === me ? 1 : -1) * Math.min(14, Math.abs(ball.vx) + 0.5);
      ball.vy = (ball.y + 11 - p.y - 55) / 9;
      beep(500);
    }
  }
  if (ball.x > 800) { addScore(1); if (getScore() >= 5) win(); serve(-1); }
  if (ball.x < -22) { cpuScore++; if (cpuScore >= 5) gameOver("The computer wins"); serve(1); }
}
function draw() {
  background("#10202e");
  for (let y = 0; y < 600; y += 40) box(397, y, 6, 22, "#ffffff40");
  box(me, "#7cf2b0");
  box(cpu, "#ff8a6b");
  circle(ball.x + 11, ball.y + 11, 11, "#fff");
  text("Computer " + cpuScore, 780, 60, 22, "#ff8a6b", "right");
}` },
{ id: 'catch', words: /\b(?:catch|fall|basket|collect|drop|rain)/i, code: `const TITLE = "Catch It";
const HOWTO = "Left and right to move. Catch the good ones, dodge the bad ones.";
let player, items, timer, speed;
function setup() {
  player = {x: 360, y: 520, w: 80, h: 60};
  items = [];
  timer = 0;
  speed = 3;
}
function update() {
  if (keys.left) player.x -= 8;
  if (keys.right) player.x += 8;
  player.x = clamp(player.x, 0, 720);
  timer++;
  if (timer % 36 === 0) {
    items.push({x: rand(0, 755), y: -45, w: 45, h: 45, bad: rand(0, 1) < 0.28});
    speed += 0.06;
  }
  for (const it of items) {
    it.y += speed;
    if (!it.gone && touching(it, player)) {
      it.gone = true;
      if (it.bad) gameOver();
      else { addScore(1); beep(650); }
    }
  }
  items = items.filter(it => !it.gone && it.y < 600);
}
function draw() {
  background("#87ceeb");
  box(0, 575, 800, 25, "#4c9a4c");
  emoji("🧺", player);
  for (const it of items) emoji(it.bad ? "💣" : "🍎", it);
}` },
{ id: 'platform', words: /\b(?:platform|mario|jump|climb|flag|coin|adventure|parkour)/i, code: `const TITLE = "Coin Climb";
const HOWTO = "Left and right to move, up or space to jump. Get every coin, then the flag.";
const MAPS = [
  [[0, 560, 800], [180, 450, 140], [400, 360, 140], [620, 270, 160], [380, 180, 140], [100, 260, 160]],
  [[0, 560, 260], [360, 560, 440], [120, 440, 120], [330, 350, 120], [560, 420, 120], [640, 260, 140], [400, 170, 140], [140, 200, 140]],
  [[0, 560, 160], [240, 480, 90], [420, 400, 90], [600, 320, 90], [420, 230, 90], [220, 160, 90], [20, 240, 110], [660, 160, 120]]
];
let player, platforms, coins, flag, level;
function load() {
  platforms = MAPS[level % MAPS.length].map(p => ({x: p[0], y: p[1], w: p[2], h: 20}));
  coins = platforms.slice(1, -1).map(p => ({x: p.x + p.w / 2 - 16, y: p.y - 40, w: 32, h: 32}));
  const last = platforms[platforms.length - 1];
  flag = {x: last.x + last.w / 2 - 22, y: last.y - 48, w: 44, h: 48};
  player = {x: 30, y: 500, w: 38, h: 42, vy: 0, ground: false};
}
function setup() {
  level = 0;
  load();
}
function update() {
  if (keys.left) player.x -= 5;
  if (keys.right) player.x += 5;
  player.x = clamp(player.x, 0, 762);
  if ((keys.up || keys.space) && player.ground) { player.vy = -14; beep(350); }
  const feet = player.y + player.h;
  player.vy = Math.min(14, player.vy + 0.6);
  player.y += player.vy;
  player.ground = false;
  for (const p of platforms) {
    if (player.vy >= 0 && feet <= p.y + 1 && touching(player, p)) { player.y = p.y - player.h; player.vy = 0; player.ground = true; }
  }
  for (const c of coins) if (touching(player, c)) { c.gone = true; addScore(1); beep(900); }
  coins = coins.filter(c => !c.gone);
  if (coins.length === 0 && touching(player, flag)) { level++; addScore(5); if (level === MAPS.length) win(); else load(); }
  if (player.y > 620) gameOver("You fell");
}
function draw() {
  background("#25345a");
  for (const p of platforms) { box(p, "#8a5a3c"); box(p.x, p.y, p.w, 6, "#5fc46a"); }
  for (const c of coins) emoji("🪙", c);
  emoji(coins.length ? "🔒" : "🚩", flag);
  emoji("🐱", player);
}` },
{ id: 'chase', words: /\b(?:maze|chase|escape|ghost|pac|cats? |mouse|shark|fish|avoid|survive|dodge|eat)/i, code: `const TITLE = "Chase";
const HOWTO = "Arrow keys to move. Grab the food and stay away from the hunters.";
let player, food, hunters, timer;
function spot(size) {
  return {x: rand(20, 780 - size), y: rand(50, 580 - size), w: size, h: size};
}
function addHunter() {
  hunters.push({x: player.x > 400 ? 10 : 740, y: rand(50, 540), w: 46, h: 46, speed: rand(1.3, 2.4)});
}
function setup() {
  player = {x: 380, y: 280, w: 44, h: 44};
  hunters = [];
  food = [spot(34), spot(34), spot(34)];
  timer = 0;
  addHunter();
}
function update() {
  if (keys.left) player.x -= 5;
  if (keys.right) player.x += 5;
  if (keys.up) player.y -= 5;
  if (keys.down) player.y += 5;
  player.x = clamp(player.x, 0, 756);
  player.y = clamp(player.y, 40, 556);
  timer++;
  if (timer % 420 === 0) addHunter();
  for (const f of food) if (touching(player, f)) { Object.assign(f, spot(34)); addScore(1); beep(750); }
  for (const h of hunters) {
    const dx = player.x - h.x, dy = player.y - h.y, far = Math.hypot(dx, dy) || 1;
    h.x += dx / far * h.speed + Math.sin(timer / 30 + h.speed * 9);
    h.y += dy / far * h.speed;
    if (touching({x: h.x + 8, y: h.y + 8, w: 30, h: 30}, player)) gameOver("Caught!");
  }
}
function draw() {
  background("#1f4a3a");
  for (const f of food) emoji("🧀", f);
  for (const h of hunters) emoji("🐈", h);
  emoji("🐭", player);
}` },
{ id: 'break', words: /\b(?:brick|break ?out|bounce|wall|smash)/i, code: `const TITLE = "Brick Smash";
const HOWTO = "Left and right to move. Don't drop the ball.";
const COLORS = ["#ff5a5a", "#ffb03a", "#ffe04a", "#5fc46a", "#5aa9ff"];
let paddle, ball, bricks, lives;
function newBall() {
  ball = {x: 390, y: 400, w: 20, h: 20, vx: rand(-3, 3), vy: -6};
}
function newBricks() {
  bricks = [];
  for (let r = 0; r < 5; r++) for (let c = 0; c < 10; c++) bricks.push({x: 10 + c * 78, y: 60 + r * 32, w: 72, h: 26, color: COLORS[r]});
}
function setup() {
  paddle = {x: 340, y: 555, w: 120, h: 18};
  lives = 3;
  newBall();
  newBricks();
}
function update() {
  if (keys.left) paddle.x -= 9;
  if (keys.right) paddle.x += 9;
  if (mouse.down) paddle.x = mouse.x - 60;
  paddle.x = clamp(paddle.x, 0, 680);
  ball.x += ball.vx;
  ball.y += ball.vy;
  if (ball.x < 0 || ball.x > 780) { ball.vx *= -1; ball.x = clamp(ball.x, 0, 780); }
  if (ball.y < 0) ball.vy = Math.abs(ball.vy);
  if (ball.vy > 0 && touching(ball, paddle)) { ball.vy = -Math.abs(ball.vy); ball.vx = (ball.x + 10 - paddle.x - 60) / 9; beep(400); }
  const hit = bricks.find(b => touching(b, ball));
  if (hit) { hit.gone = true; ball.vy *= -1; addScore(1); beep(700); }
  bricks = bricks.filter(b => !b.gone);
  if (bricks.length === 0) { newBricks(); newBall(); }
  if (ball.y > 600) { lives--; if (lives <= 0) gameOver(); else newBall(); }
}
function draw() {
  background("#1b1b33");
  for (const b of bricks) box(b, b.color);
  box(paddle, "#fff");
  circle(ball.x + 10, ball.y + 10, 10, "#ffe04a");
  text("❤️".repeat(Math.max(0, lives)), 400, 28, 22);
}` },
{ id: 'fly', words: /\b(?:fl(y|ap|ies|ying)|bird|plane|helicopter|dragon|bee|swim)/i, code: `const TITLE = "Flappy";
const HOWTO = "Space, up or click to fly up. Go through the gaps.";
let player, pipes, timer, pressed;
function setup() {
  player = {x: 160, y: 260, w: 46, h: 46, vy: -4};
  pipes = [];
  timer = 0;
  pressed = true;
}
function update() {
  const press = keys.space || keys.up || mouse.down;
  if (press && !pressed) { player.vy = -8; beep(500, 0.05); }
  pressed = press;
  player.vy += 0.45;
  player.y += player.vy;
  if (timer % 95 === 0) {
    const gap = Math.max(150, 210 - getScore() * 2), top = rand(60, 380);
    pipes.push({x: 800, y: 0, w: 80, h: top, first: true}, {x: 800, y: top + gap, w: 80, h: 600 - top - gap});
  }
  timer++;
  for (const p of pipes) {
    p.x -= 4;
    if (p.first && !p.passed && p.x + 80 < player.x) { p.passed = true; addScore(1); beep(800); }
    if (touching({x: player.x + 7, y: player.y + 7, w: 32, h: 32}, p)) gameOver();
  }
  pipes = pipes.filter(p => p.x > -90);
  if (player.y > 570 || player.y < -60) gameOver();
}
function draw() {
  background("#7ec8f0");
  for (const p of pipes) box(p, "#3f9b57");
  box(0, 585, 800, 15, "#c9a35a");
  emoji("🐤", player);
}` },
];
export const pickBase = (idea) => { let best = BASES[8], top = 0; for (const b of BASES) { const n = (idea.match(new RegExp(b.words.source, 'gi')) || []).length; if (n > top) { top = n; best = b; } } return best; };
