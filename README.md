# Twaxitivity

Play games, make your own, chat, call, and plan events. The site is the `docs` folder on GitHub Pages. Accounts, chat, roles and saves live in Supabase, and `supabase/setup.sql` enforces every rule.

## Set it up

Twaxitivity has its own Supabase project, set in `docs/config.js`. To use another project, change the address and publishable key there.

1. **Database.** In Supabase, open **SQL Editor**, paste in all of `supabase/setup.sql` and press **Run**. The result shows your **owner code**. Keep it private.
2. **Sign-ups.** Open **Authentication > Sign In / Providers > Email** and turn off **Confirm email**. Supabase's built-in email only reaches your own team. Twaxitivity emails its own 6-digit codes instead, through your Gmail (see Emails). Any email address can sign up.
3. **Website.** In this repository, open **Settings > Pages > Deploy from a branch**, pick `main` and `/docs`, then **Save**. Name the repository `twaxitivity` and keep it on the same GitHub account as the games: that shared address is what lets their saves sync.
4. **Become the owner.** Open the site with `#/owner` at the end of its address and create your account there, with the owner code in the Code box. Do this before sharing the link. The code works once.

## Games that come with it

`docs/play` has Car Slingers, Skyline Obby, Block Duel, Sky Strike, Corner Store, Drip Kart, Drip Defense, Paint Panic, Bomb Tag, Disaster Island, Drip Golf, Deep Catch, Space Suspects, Snowfall Post, Twaxillion, Heros Legacy, Swarm Night, Deep Drill, Castle Line, Burger Rush, Beat Drop, Ink & Steel, Metro Mind, Sunny Acres, Beam Lab, Goal Rush, Ski Resort Tycoon, Afermitive, Farmers Market, Stickman Battlegrounds and Cloud Machine. The flat ones share `flat.js`, the 3D ones `engine.js`; `own()` in `docs/player.js` puts them into the page.

**Vidz** (`docs/vidz.js`, `record.js`, `edit.js`, `live.js`) lets people record their screen, post it and stream. Recordings are kept in a private Supabase Storage bucket that `setup.sql` makes, for members only: up to 5 minutes and 45 MB each, 8 per person, 900 MB in all. Streams go straight between browsers and are never stored. Staff can delete videos and stop streams, and the owner can turn Vidz off. Streams have a chat, and viewers can donate points to the streamer (accounts older than one day). Viewers on networks that block direct video get smaller video through Supabase (`docs/relay.js`).

**AFK** (`docs/afk.js`): after 3 minutes without touching anything the page goes dark and others see AFK next to your name. Calls and playing videos don't count as away.

**Ads** (`docs/ads.js`): in the shop, people can buy an ad for a game they made. It goes in the first row of Games and in the sliding banner inside the chats, and keeps its normal place too. **Which games come first** (`docs/rank.js`, `twax.ranks`): like on Roblox, a game goes up when people stay after opening it, play long, come back on other days, play together and buy gamepasses, all in the last 7 days. Then it is made personal with what people who like the same games play. The creator's own time doesn't count. The Games page has two parts: the ads, and below them every game in this order, the advertised ones too. The owner sets the price and the number of hours in the shop, and staff can stop an ad in the shop.

**Gamepasses** (`docs/passes.js`): creators sell them inside their games. `pass_buy` in `setup.sql` gives 80% to the creator, shares 10% between the admins and up, and the last 10% is gone. Deep Drill, Castle Line and Burger Rush have no creator, so there 90% is gone. `play_beat` counts how long people play and pays the creator 20 points for every 5 minutes.

**Chess** (`docs/chess.js`) is part of the site too. `docs/chessrules.js` has the rules and the computer, `docs/chessbot.js` runs it in the background. `twax.chess` in `setup.sql` checks every move itself, runs the clocks, the Elo and the weekly tournaments.

The **Casino** (`docs/casino.js`) is part of the site itself. `twax.casino` in `setup.sql` makes every result, so nobody can cheat from the page. The house keeps between 5% and 20% in every game. In the coin flip people agree to 5 flips for 20% of all their points each, win 45% of them, and can be up at most 2,000 points a day. On the **Staff** page the owner can close it and set the biggest bet and the most anyone can lose in 24 hours. Car Slingers and Cloud Machine stand alone, Snowfall Post uses `three.js` (parts of three.js, MIT license), and the rest share `engine.js`, a small 3D engine. They run in the same sandbox as player-made games. `party.js` is the shared multiplayer for Paint Panic, Bomb Tag, Disaster Island and Space Suspects (which has lobbies and no bots): one player's browser is the host, and another takes over if they leave or hide the tab.

New games are also listed in `docs/games.js`, so they work as soon as the site is updated, multiplayer included. Points and progress saved to accounts start after `supabase/setup.sql` is run.

## Making games

**With an AI** (Create tab). Type an idea, copy the message the page writes, paste it into ChatGPT or another AI, and paste the answer back. The game plays right on the page. To change it, say what you want and do the same again: the message then includes the game so far.

- `docs/make.js` writes the messages, reads the answers and publishes. There are two kinds of games: a 3D world (a map and a script, run by `docs/play/studio.js` with multiplayer built in) and one web page for anything else.
- Both are saved with the game and run in the same sandbox as other player-made games.
- **Import a game** (`docs/bring.js`) brings in a downloaded browser game: one page, a zip, files or a folder, up to about half a megabyte. Scripts and styles go into the page. Pictures and sounds are kept beside it, and the AI only sees their names. `localStorage` in such a game saves to the account.
- Gamepasses that the code of a game doesn't know do nothing. The Create tab and the page of the game say so, and the message for the AI asks it to build them.
- Drafts and updates are free. Publishing costs 500 points once. Change the price on the Staff page.

**By link.** The Create tab also explains how to make a Node.js game with ChatGPT, put it on GitHub and run it on Render. Paste the Render link and the database checks it:

1. The page opens, is a game, and can be shown inside another site.
2. Two players can connect to its Socket.IO server at the same time.

If both pass, 500 points are charged and the game goes live. A failed check is free. The checks only visit `*.onrender.com`. They can't tell whether a game is fun or suitable, so look at new ones. Change the price on the Staff page.

Games made on the site before this still work, and their makers can still update them. Their server runs in a player's browser (`docs/node.js`).

## Shop

A point is $1 of market cash. The owner adds and deletes items. Each purchase is saved as an order, posted in the staff-only **admins** chat, and emailed to the owner. Staff mark orders done; the owner can refund them.

## Emails

Twaxitivity can email you about purchases, and members about new Twexts and 3rds that are about to run out. Press **Set up** on the **Staff** page and follow the steps.

They put a small script in a Gmail account, using Google Apps Script. The database asks the script to send each email, with a secret that only the owner and the script know. The secret is in the script you copy, so don't share it or put it in this repository. Gmail allows 100 emails a day; members get at most 80 of them, so purchase emails have room. Members can see the Gmail address, so use one made for Twaxitivity. After changing the script, deploy it as a new version.

If you own a domain, [Resend](https://resend.com) works too: paste a key and a **Send from** address.

Members are only emailed while they are off the site, at most once every 30 minutes about the same person. The email never includes the message. They can turn it off in their settings or with the link in every email. `pg_cron` in Supabase sends the 3rds emails on time; `setup.sql` turns it on.

## Chats, calls and Twexts

Anyone can make 3 chats or calls of their own, and admins 10. Whoever made one chooses who can open it: everyone, admins and up, or head admins and up. The site owner can change or open any of them.

Twexts are private messages between two people, and either can block the other. Staff can't read them on the site, but they are not encrypted: whoever runs the Supabase project could look in the database.

`docs/around.js` shows who is typing and which page people are on. Twexts, drafts and settings are never shown, pages only appear to people who may open them, and anyone can hide theirs in their settings.

Calls connect people directly. If a network doesn't allow that, voices go through Supabase instead (`docs/voice.js`), without video.

## Money and profiles

Pixel Market is built in as its own tab (`docs/market`), and everyone's Twax account is their market account. Joining gives $1,000. After that, new money only comes from:

- **3rds:** a reward every 8 hours, a third of a day. It starts at $100 and doubles each time you claim within 20 minutes of it being ready, up to $6,400. Miss it and it starts over.
- **Games:** the ones in `docs/play` pay for playing, up to 1,000 points in 24 hours. The database limits how fast. The games run in the player's browser, so a determined cheater can still reach the limit.
- **Events:** $150 for being in the call, or writing in the chat, while the event is on. Up to 3 a day.

The owner adds companies and settles transfers under **Run market**, which also checks that all the money adds up. It is all pretend money.

Profile pictures are a letter, an emoji or an uploaded picture. Uploads are cropped and shrunk to 192 pixels in the browser, which also removes details such as where a photo was taken. Head admins and the owner can remove one from a person's card.

Everyone has a page with their bio, money, shares, stats and the games they made. Anyone logged in can see it. It never shows emails.

The separate Pixel Market site keeps its own database. Nothing was moved from it.

## Events

Admins, head admins and the owner can schedule an event in any chat or call. People join or decline it. Those who join get reminders an hour before, 10 minutes before and at the start while the site is open, and can add it to their own calendar for when it isn't. Chat also gets a message 10 minutes before and at the start.

## Who can do what

| | Member | Admin | Head admin | Owner |
| --- | --- | --- | --- | --- |
| Chat, play, make games, report people | yes | yes | yes | yes |
| Make their own chats and calls, buy things, send Twexts | yes | yes | yes | yes |
| Create events, open admin chats and calls, see orders, kick from calls, ask for a ban | | yes | yes | yes |
| Ban, mute, delete messages, remove player-made games | | | yes | yes |
| Make people admin or member | | | yes | yes |
| Make head admins, run the shop, change any chat or call, add games by link, settings | | | | yes |

Nobody can act on someone at their own level or above.

## Good to know

- **Statuses.** Member, OG, admin, head admin and owner. Head admins and the owner choose them. Admins and OGs earn 1.2x points from games, 3rds and events, head admins 1.4x and the owner 1.6x. OGs can also see members' emails and ask for a ban, but they are not staff.
- **Safety.** Anyone with an account can join calls, except limited ones. Cameras and mics start off. On the Staff page you can set a join code, so only people you invite can make accounts, or make new members wait for approval before joining calls.
- **Saves.** Games on the same github.io address sync by the names they save under. Add those when you add a game by link. Games made on the site sync through `Twax.save()` and `Twax.load()`.
- **Updating games.** Open a game you made and press **Update game**. Players keep their progress, and you can undo the last update. For a game added by link, **Update game** asks for the new code. Twaxitivity then plays that code instead of the link, and **Undo last update** goes back.
- **Games made on the site** run in a sandbox with no network and no access to the site or anyone's login. For online play they call `Twax.join()` and `Twax.send()`, and the site carries the messages (`docs/gamenet.js`). Up to 20 people share a server; extra players go to the next one. As with calls, players' browsers can see each other's IP address.
- **Calls** hold 8 people and go straight between browsers, so people in a call can see each other's IP address. Some school and office networks block this. Fixing that needs a paid relay (TURN) server.
- **Your own GitHub Pages games** share the site's address, so they could read a player's login. Only host games there that you trust.
- Supabase pauses free projects nobody uses for about a week. Open the project to wake it.
- Lost the owner code? Run `select value from twax.settings where key = 'owner_code'` in the SQL Editor.

Fonts: Bricolage Grotesque and Figtree (SIL OFL). Cloud Machine uses Fredoka (SIL OFL). The market uses Press Start 2P and VT323 (SIL OFL). Library: supabase-js (MIT).
