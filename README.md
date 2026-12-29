# Twaxitivity

Play games, make your own with AI, chat, and call. The site is the `docs` folder on GitHub Pages. Accounts, chat, roles and saves live in Supabase, and `supabase/setup.sql` enforces every rule.

## Set it up

Twaxitivity has its own Supabase project, set in `docs/config.js`. To use another project, change the address and publishable key there.

1. **Database.** In Supabase, open **SQL Editor**, paste in all of `supabase/setup.sql` and press **Run**. The result shows your **owner code**. Keep it private.
2. **Sign-ups.** Open **Authentication > Sign In / Providers > Email** and turn off **Confirm email**. Supabase's built-in email only reaches your own team, so nobody else could finish signing up with it on.
3. **Website.** In this repository, open **Settings > Pages > Deploy from a branch**, pick `main` and `/docs`, then **Save**. Name the repository `twaxitivity` and keep it on the same GitHub account as the games: that shared address is what lets their saves sync.
4. **Become the owner.** Create your account on the site with the owner code in the Code box. Do this before sharing the link. The code works once.

### AI game maker

The AI on the Create tab runs inside each player's own browser with [WebLLM](https://github.com/mlc-ai/web-llm). It is free and needs no key or setup from you.

- The first use downloads a model from huggingface.co: Smarter (Qwen2.5-Coder 3B, about 1.8 GB) or Quick (1.5B, about 0.9 GB). It then stays in the browser. The 3B model's license is for non-commercial use only, so don't charge money for it.
- It needs a fairly new computer and an up-to-date Chrome or Edge. Networks that block huggingface.co or raw.githubusercontent.com stop the download.
- It starts from the closest working game in `docs/bases.js` and rewrites it to fit the idea, using the small engine in `docs/kit.js`. The site test-runs the result and has the AI fix errors. If it stays broken, the player gets the working starter. Add more starters to give the AI more kinds of games.
- **Copy prompt for another AI** works everywhere: paste the code you get back under Code.

`docs/ai-worker.js` is built from `tools/ai-worker.src.js` with `npm install && npm run worker`.

## Who can do what

| | Member | Admin | Head admin | Owner |
| --- | --- | --- | --- | --- |
| Chat, play, make games, report people | yes | yes | yes | yes |
| Join admin-only calls, kick from calls, ask for a ban | | yes | yes | yes |
| Ban, mute, delete messages, remove player-made games | | | yes | yes |
| Make people admin or member | | | yes | yes |
| Make head admins, add channels, admin-only calls and games by link, settings | | | | yes |

Nobody can act on someone at their own level or above.

## Good to know

- **Safety.** Anyone with an account can join calls, except admin-only calls. Cameras and mics start off. On the Staff page you can set a join code, so only people you invite can make accounts, or make new members wait for approval before joining calls.
- **Saves.** Games on the same github.io address sync by the names they save under. Add those when you add a game by link. Games made on the site sync through `Twax.save()` and `Twax.load()`.
- **Updating games.** Open a game you made and press **Update game**. Players keep their progress, and you can undo the last update. For a game added by link, change its code where it is hosted; **Update game** changes its page here.
- **Player-made games** run in a sandbox with no network and no access to the site or anyone's login. For online play they call `Twax.join()` and `Twax.send()`, and the site carries the messages (`docs/gamenet.js`). Up to 20 people share a server; extra players go to the next one. As with calls, players' browsers can see each other's IP address.
- **Calls** hold 8 people and go straight between browsers, so people in a call can see each other's IP address. Some school and office networks block this. Fixing that needs a paid relay (TURN) server.
- **Your own GitHub Pages games** share the site's address, so they could read a player's login. Only host games there that you trust.
- Supabase pauses free projects nobody uses for about a week. Open the project to wake it.
- Lost the owner code? Run `select value from twax.settings where key = 'owner_code'` in the SQL Editor.

Fonts: Bricolage Grotesque and Figtree (SIL OFL). Libraries: supabase-js (MIT), WebLLM (Apache 2.0).
