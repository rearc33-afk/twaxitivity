# Twaxitivity

Play games, make your own with AI, chat, and call. The site is the `docs` folder on GitHub Pages. Accounts, chat, roles and saves live in Supabase, and `supabase/setup.sql` enforces every rule.

## Set it up

Twaxitivity uses the same Supabase project as Pixel Market. It keeps its own separate tables and doesn't touch Pixel Market's. To use another project, change `docs/config.js`.

1. **Database.** In Supabase, open **SQL Editor**, paste in all of `supabase/setup.sql` and press **Run**. The result shows your **owner code**. Keep it private.
2. **Sign-ups.** Open **Authentication > Sign In / Providers > Email** and turn off **Confirm email**. Supabase's built-in email only reaches your own team, so nobody else could finish signing up with it on.
3. **Website.** In this repository, open **Settings > Pages > Deploy from a branch**, pick `main` and `/docs`, then **Save**. Name the repository `twaxitivity` and keep it on the same GitHub account as the games: that shared address is what lets their saves sync.
4. **Become the owner.** Create your account on the site with the owner code in the Code box. Do this before sharing the link. The code works once.

### AI game maker (optional)

Without this, the Create tab still works: people can copy a ready-made prompt into any AI chat and paste the code back.

1. Get an API key from the [Claude Console](https://platform.claude.com). It is paid, so an adult should set it up, with a monthly spend limit.
2. In Supabase, open **Edge Functions**, deploy a new function named exactly `twax-make` using the code in `supabase/functions/twax-make/index.ts`.
3. Under **Edge Functions > Secrets**, add `ANTHROPIC_API_KEY`. Never put this key in GitHub.

Each person gets 10 AI builds a day. The owner can change that on the Staff page. It uses Claude Opus 5.6, which keeps requests for 30 days, and falls back to another Claude model if a request is declined.

## Who can do what

| | Member | Admin | Head admin | Owner |
| --- | --- | --- | --- | --- |
| Chat, play, make games, report people | yes | yes | yes | yes |
| Kick from calls, approve people for calls, ask for a ban | | yes | yes | yes |
| Ban, mute, delete messages, remove player-made games | | | yes | yes |
| Make people admin or member | | | yes | yes |
| Make head admins, add channels and games by link, settings | | | | yes |

Nobody can act on someone at their own level or above.

## Good to know

- **Safety.** New members can't join calls until an admin approves them, and cameras and mics start off. You can also set a join code. Both are on the Staff page.
- **Saves.** Games on the same github.io address sync by the names they save under. Add those when you add a game by link. Games made on the site sync through `Twax.save()` and `Twax.load()`.
- **Player-made games** run in a sandbox with no network and no access to the site or anyone's login.
- **Calls** hold 8 people and go straight between browsers, so people in a call can see each other's IP address. Some school and office networks block this. Fixing that needs a paid relay (TURN) server.
- **Your own GitHub Pages games** share the site's address, so they could read a player's login. Only host games there that you trust.
- Supabase pauses free projects nobody uses for about a week. Open the project to wake it.
- Lost the owner code? Run `select value from twax.settings where key = 'owner_code'` in the SQL Editor.

Fonts: Bricolage Grotesque and Figtree (SIL OFL). Library: supabase-js (MIT).
