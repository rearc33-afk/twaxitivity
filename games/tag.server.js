// Example online game server, written the ordinary Node.js way.
const express = require('express');
const http = require('http');
const path = require('path');
const { Server } = require('socket.io');

const app = express();
const server = http.createServer(app);
const io = new Server(server, { cors: { origin: '*' } });
app.use(express.static(path.join(__dirname, 'public')));
app.get('/api/scores', (req, res) => res.json(Object.values(players).map((p) => ({ name: p.name, score: p.score }))));

const players = {};
let it = null;

io.on('connection', (socket) => {
  socket.on('join', (name, reply) => {
    players[socket.id] = { id: socket.id, name: String(name).slice(0, 18), x: 100 + Math.random() * 600, y: 100 + Math.random() * 400, dx: 0, dy: 0, score: 0, color: `hsl(${Math.floor(Math.random() * 360)} 80% 60%)` };
    if (!it) it = socket.id;
    reply({ id: socket.id, count: Object.keys(players).length });
    socket.broadcast.emit('news', `${players[socket.id].name} joined`);
  });
  socket.on('move', ({ dx, dy }) => {
    const p = players[socket.id];
    if (p) { p.dx = Math.max(-1, Math.min(1, dx)); p.dy = Math.max(-1, Math.min(1, dy)); }
  });
  socket.on('disconnect', () => {
    delete players[socket.id];
    if (it === socket.id) it = Object.keys(players)[0] || null;
  });
});

let safe = 0;
setInterval(() => {
  for (const p of Object.values(players)) {
    const speed = p.id === it ? 11 : 9;
    p.x = Math.max(20, Math.min(780, p.x + p.dx * speed));
    p.y = Math.max(20, Math.min(480, p.y + p.dy * speed));
    if (p.id !== it) p.score += 0.05;
  }
  const tagger = players[it];
  if (tagger && Date.now() > safe) {
    const hit = Object.values(players).find((p) => p !== tagger && Math.hypot(p.x - tagger.x, p.y - tagger.y) < 40);
    if (hit) { it = hit.id; safe = Date.now() + 1500; io.emit('news', `${hit.name} is it!`); }
  }
  io.emit('state', { players, it });
}, 50);

server.listen(process.env.PORT || 3000, () => console.log('Tag server is running'));
