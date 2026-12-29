-- Twaxitivity database. Paste all of this into Supabase > SQL Editor and press Run.
-- Safe to run again after an update: accounts, chat and games are kept.
-- Nothing here is open to the internet except one function, public.twax(action, body),
-- and only for signed-in people. Every rule is checked in this file, never in the browser.

create schema if not exists twax;
revoke all on schema twax from public, anon;

create table if not exists twax.settings (key text primary key, value text not null);
insert into twax.settings values ('owner_code', upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 12))), ('join_code', ''), ('call_approval', 'off'), ('ai_daily', '10') on conflict do nothing;

create table if not exists twax.users (
  id uuid primary key references auth.users on delete cascade,
  name text not null check (name ~ '^\w{3,18}$'),
  color text not null default '#2f6bff' check (color ~ '^#[0-9a-f]{6}$'),
  role text not null default 'member' check (role in ('member', 'admin', 'head_admin', 'owner')),
  approved boolean not null default false,
  muted_until timestamptz,
  banned boolean not null default false,
  ban_reason text,
  created_at timestamptz not null default now()
);
create unique index if not exists users_name on twax.users (lower(name));
create unique index if not exists one_owner on twax.users (role) where role = 'owner';

create table if not exists twax.channels (id bigint generated always as identity primary key, name text not null unique check (length(name) between 1 and 24), kind text not null check (kind in ('text', 'call')), about text not null default '', pos int not null default 100);
-- Update from the first version: adds admin-only calls and opens the other calls to everyone. Runs once.
do $$ begin if not exists (select 1 from information_schema.columns where table_schema = 'twax' and table_name = 'channels' and column_name = 'staff_only') then
  alter table twax.channels add column staff_only boolean not null default false; update twax.settings set value = 'off' where key = 'call_approval'; end if; end $$;
insert into twax.channels (name, kind, about, pos)
  select v.* from (values ('everyone', 'text', 'The big chat. Say hi!', 1), ('games', 'text', 'Find people to play with', 2), ('creations', 'text', 'Show off games you made', 3), ('help', 'text', 'Ask anything about the site', 4), ('Hangout', 'call', '', 10), ('Game night', 'call', '', 11)) v
  where not exists (select 1 from twax.channels);

create table if not exists twax.messages (id bigint generated always as identity primary key, channel bigint not null references twax.channels on delete cascade, author uuid not null references twax.users on delete cascade, body text not null check (length(body) <= 1000), at timestamptz not null default now(), deleted boolean not null default false);
create index if not exists messages_by_channel on twax.messages (channel, id desc);
create index if not exists messages_by_author on twax.messages (author, at desc);

create table if not exists twax.games (
  id uuid primary key default gen_random_uuid(),
  title text not null check (length(title) between 1 and 40),
  about text not null default '' check (length(about) <= 500),
  icon text not null default '🎮' check (length(icon) <= 8),
  color text not null default '#2f6bff' check (color ~ '^#[0-9a-f]{6}$'),
  url text check (url ~ '^https://[^\s"''<>]+$'),
  image text check (image ~ '^(https://|img/)[^\s"''<>]+$'),
  save_keys text[] not null default '{}',
  html text check (length(html) <= 600000),
  author uuid references twax.users on delete cascade,
  published boolean not null default false,
  removed boolean not null default false,
  plays bigint not null default 0,
  at timestamptz not null default now(),
  check ((url is null) <> (html is null))
);
alter table twax.games add column if not exists updated timestamptz, add column if not exists news text, add column if not exists old_html text; -- old_html is the version before the last update
create unique index if not exists games_url on twax.games (url);
insert into twax.games (title, about, url, image, save_keys, published) values
  ('Lightfinger', 'First-person stealth heists. Case the store, mask up, crack the safe and get to the van, alone or with a crew.', 'https://rearc33-afk.github.io/light-finger/', 'img/lightfinger.jpg', '{lightfinger.save.v1}', true),
  ('Pixel Market', 'A pretend stock market where every player moves the price. Buy in early, collect payouts, sell before everyone else.', 'https://rearc33-afk.github.io/pixel-market/', 'img/pixel-market.jpg', '{pixel-market-token}', true)
  on conflict do nothing;

create table if not exists twax.saves (who uuid references twax.users on delete cascade, game uuid references twax.games on delete cascade, data jsonb not null, at timestamptz not null default now(), primary key (who, game));
create table if not exists twax.plays (who uuid references twax.users on delete cascade, game uuid references twax.games on delete cascade, times int not null default 1, last timestamptz not null default now(), primary key (who, game));
create table if not exists twax.requests (id bigint generated always as identity primary key, target uuid not null references twax.users on delete cascade, by_who uuid not null references twax.users on delete cascade, kind text not null check (kind in ('ban', 'report')), reason text not null check (length(reason) between 3 and 300), at timestamptz not null default now(), status text not null default 'open' check (status in ('open', 'accepted', 'declined')), decided_by uuid references twax.users on delete set null);
create table if not exists twax.calls (who uuid primary key references twax.users on delete cascade, channel bigint not null references twax.channels on delete cascade, seen timestamptz not null default now());
create table if not exists twax.kicks (who uuid references twax.users on delete cascade, channel bigint references twax.channels on delete cascade, until timestamptz not null, primary key (who, channel));
create table if not exists twax.ai_use (who uuid references twax.users on delete cascade, day date not null default current_date, n int not null default 1, primary key (who, day));
create table if not exists twax.log (id bigint generated always as identity primary key, at timestamptz not null default now(), who text not null, did text not null);
create table if not exists twax.events (id bigint generated always as identity primary key, title text not null check (length(title) between 1 and 60), about text not null default '' check (length(about) <= 300), channel bigint not null references twax.channels on delete cascade, starts timestamptz not null, mins int not null check (mins between 5 and 720), by_who uuid not null references twax.users on delete cascade, told int not null default 0);
create table if not exists twax.answers (event bigint references twax.events on delete cascade, who uuid references twax.users on delete cascade, going boolean not null, primary key (event, who));
revoke all on all tables in schema twax from public, anon, authenticated;

create or replace function twax.need(ok boolean, message text) returns void language plpgsql immutable set search_path = '' as $$ begin if ok is not true then raise exception '%', message using errcode = 'P0001'; end if; end $$;
create or replace function twax.rank(role text) returns int language sql immutable set search_path = '' as $$ select case role when 'owner' then 3 when 'head_admin' then 2 when 'admin' then 1 else 0 end $$;
create or replace function twax.setting(k text) returns text language sql stable set search_path = '' as $$ select value from twax.settings where key = k $$;
create or replace function twax.words(body jsonb, field text, low int, high int, label text) returns text language plpgsql immutable set search_path = '' as $$
declare v text := btrim(coalesce(body ->> field, '')); begin
  perform twax.need(length(v) >= low, label || case when low <= 1 then ' can''t be empty.' else ' needs at least ' || low || ' characters.' end); perform twax.need(length(v) <= high, label || ' can be at most ' || high || ' characters.'); return v; end $$;
create or replace function twax.note(who text, did text) returns void language sql set search_path = '' as $$ insert into twax.log (who, did) values (who, did) $$;

-- Tells open pages that something changed. Carries ids only, never anything people wrote.
create or replace function twax.poke(topic text, event text, body jsonb default '{}') returns void language plpgsql set search_path = '' as $$
begin perform realtime.send(body, event, topic, true); exception when others then null; -- pages also refresh on a timer
end $$;

-- Who may listen or talk on each live topic. Supabase asks this when a page connects.
create or replace function twax.may_hear(topic text) returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from twax.users u where u.id = auth.uid() and not u.banned and (topic in ('twax:all', 'twax:online') or (topic like 'twax:game:%' and exists (select 1 from twax.games g where g.id::text = split_part(topic, ':', 3) and g.published and not g.removed)) or (topic = 'twax:staff' and twax.rank(u.role) >= 1)
    or exists (select 1 from twax.calls c where c.who = u.id and topic = 'twax:call:' || c.channel))) $$;
create or replace function twax.may_talk(topic text) returns boolean language sql stable security definer set search_path = '' as $$ select twax.may_hear(topic) and topic not in ('twax:all', 'twax:staff') $$;
grant usage on schema twax to authenticated;
revoke all on all functions in schema twax from public, anon, authenticated;
grant execute on function twax.may_hear(text), twax.may_talk(text) to authenticated;
drop policy if exists "twax listen" on realtime.messages;
create policy "twax listen" on realtime.messages for select to authenticated using ((select realtime.topic()) like 'twax:%' and (select twax.may_hear((select realtime.topic()))));
drop policy if exists "twax talk" on realtime.messages;
create policy "twax talk" on realtime.messages for insert to authenticated with check ((select realtime.topic()) like 'twax:%' and (select twax.may_talk((select realtime.topic()))));

create or replace function twax.join_site(uid uuid, body jsonb) returns void language plpgsql set search_path = '' as $$
declare n text := twax.words(body, 'name', 3, 18, 'Your username'); code text := upper(btrim(coalesce(body ->> 'code', ''))); boss boolean := false; begin
  perform twax.need(n ~ '^\w+$', 'Usernames can use letters, numbers and _ only.'); perform twax.need(not exists (select 1 from twax.users where lower(name) = lower(n)), 'That username is taken.');
  if code <> '' and code = twax.setting('owner_code') then perform twax.need(not exists (select 1 from twax.users where role = 'owner'), 'The owner code was already used.'); boss := true;
  elsif twax.setting('join_code') <> '' then perform twax.need(code = upper(twax.setting('join_code')), 'You need the join code to make an account. Ask someone who is already in.'); end if;
  insert into twax.users (id, name, color, role, approved) values (uid, n, coalesce(body ->> 'color', '#2f6bff'), case when boss then 'owner' else 'member' end, boss);
  perform twax.poke('twax:all', 'people'); end $$;

create or replace function twax.game_json(g twax.games) returns jsonb language sql stable set search_path = '' as $$
  select jsonb_build_object('id', g.id, 'title', g.title, 'about', g.about, 'icon', g.icon, 'color', g.color, 'url', g.url, 'image', g.image, 'keys', g.save_keys, 'author', g.author, 'published', g.published, 'plays', g.plays, 'at', g.at, 'updated', g.updated, 'news', g.news, 'undo', g.old_html is not null) $$;

create or replace function twax.state(me twax.users) returns jsonb language sql stable set search_path = '' as $$
  select jsonb_build_object('me', jsonb_build_object('id', me.id, 'name', me.name, 'color', me.color, 'role', me.role, 'approved', me.approved, 'muted', me.muted_until),
    'channels', (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'name', name, 'kind', kind, 'about', about, 'staff', staff_only, 'last', (select max(m.id) from twax.messages m where m.channel = c.id)) order by pos, id), '[]') from twax.channels c where not staff_only or twax.rank(me.role) >= 1),
    'people', (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'name', name, 'color', color, 'role', role) || case when twax.rank(me.role) >= 1 then jsonb_build_object('approved', approved, 'muted', muted_until > now()) else '{}' end), '[]') from (select * from twax.users where not banned order by twax.rank(role) desc, lower(name) limit 2000) u),
    'games', (select coalesce(jsonb_agg(twax.game_json(g) order by g.plays desc, g.at), '[]') from twax.games g where not g.removed and (g.published or g.author = me.id)),
    'played', (select coalesce(jsonb_agg(p.game order by p.last desc), '[]') from twax.plays p where p.who = me.id),
    'calls', (select coalesce(jsonb_agg(jsonb_build_object('who', who, 'channel', channel)), '[]') from twax.calls k where seen > now() - interval '45 seconds' and (twax.rank(me.role) >= 1 or not (select h.staff_only from twax.channels h where h.id = k.channel))),
    'staffCalls', true,
    'events', (select coalesce(jsonb_agg(jsonb_build_object('id', e.id, 'title', e.title, 'about', e.about, 'channel', e.channel, 'starts', e.starts, 'mins', e.mins, 'by', e.by_who, 'staff', h.staff_only, 'going', (select coalesce(jsonb_agg(a.who), '[]') from twax.answers a join twax.users u on u.id = a.who and not u.banned where a.event = e.id and a.going), 'mine', (select a.going from twax.answers a where a.event = e.id and a.who = me.id)) order by e.starts), '[]') from twax.events e join twax.channels h on h.id = e.channel where e.starts + e.mins * interval '1 minute' > now() and (not h.staff_only or twax.rank(me.role) >= 1)),
    'callApproval', twax.setting('call_approval') = 'on',
    'open', case when twax.rank(me.role) >= 1 then (select count(*) from twax.requests where status = 'open') end) $$;

-- Posts each event's reminders in chat once: 10 minutes before, and when it starts. Any open page sets this off.
create or replace function twax.remind() returns void language plpgsql set search_path = '' as $$
declare e record; big bigint; i bigint; n int; begin
  select id into big from twax.channels where kind = 'text' order by pos, id limit 1;
  for e in select v.*, h.name as place, h.kind, h.staff_only from twax.events v join twax.channels h on h.id = v.channel where v.told < 2 and v.starts < now() + interval '10 minutes' and v.starts + v.mins * interval '1 minute' > now() for update of v skip locked loop
    n := case when e.starts <= now() then 2 else 1 end; if n <= e.told then continue; end if; update twax.events set told = n where id = e.id; if e.staff_only then continue; end if;
    insert into twax.messages (channel, author, body) values (case when e.kind = 'text' then e.channel else big end, e.by_who, '📅 ' || e.title || case when n = 2 then ' is starting now in ' else ' starts in ' || greatest(1, ceil(extract(epoch from e.starts - now()) / 60)) || ' min in ' end || case when e.kind = 'text' then '#' else '' end || e.place || '!') returning id into i;
    perform twax.poke('twax:all', 'chat', jsonb_build_object('channel', case when e.kind = 'text' then e.channel else big end, 'id', i)); end loop; end $$;

create or replace function twax.staff(me twax.users) returns jsonb language sql stable set search_path = '' as $$
  select jsonb_build_object(
    'requests', (select coalesce(jsonb_agg(jsonb_build_object('id', r.id, 'kind', r.kind, 'target', t.name, 'targetId', t.id, 'by', b.name, 'reason', r.reason, 'at', r.at) order by r.id desc), '[]') from twax.requests r join twax.users t on t.id = r.target join twax.users b on b.id = r.by_who where r.status = 'open'),
    'banned', (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'name', name, 'reason', ban_reason)), '[]') from twax.users where banned),
    'log', (select coalesce(jsonb_agg(jsonb_build_object('at', at, 'who', who, 'did', did) order by id desc), '[]') from (select * from twax.log order by id desc limit 40) l),
    'settings', case when me.role = 'owner' then (select jsonb_object_agg(key, value) from twax.settings where key <> 'owner_code') end) $$;

create or replace function twax.drop_from_call(target uuid) returns void language plpgsql set search_path = '' as $$
declare c bigint; begin delete from twax.calls where who = target returning channel into c; if c is not null then perform twax.poke('twax:all', 'calls'); perform twax.poke('twax:call:' || c, 'gone', jsonb_build_object('who', target)); end if; end $$;

create or replace function twax.ban(me twax.users, t twax.users, why text) returns void language plpgsql set search_path = '' as $$
begin perform twax.need(twax.rank(me.role) >= 2, 'Only head admins and the owner can ban.'); perform twax.need(twax.rank(t.role) < twax.rank(me.role), 'You can''t ban someone at your level or above.');
  update twax.users set banned = true, ban_reason = left(why, 300), role = 'member' where id = t.id; update twax.requests set status = 'accepted', decided_by = me.id where target = t.id and status = 'open';
  perform twax.drop_from_call(t.id); perform twax.note(me.name, 'banned ' || t.name || ': ' || why); perform twax.poke('twax:all', 'people'); perform twax.poke('twax:all', 'banned', jsonb_build_object('who', t.id)); end $$;

drop function if exists twax.handle(twax.users, text, jsonb);
create or replace function twax.handle(me twax.users, action text, b jsonb) returns jsonb language plpgsql set search_path = '' as $$
declare lvl int := twax.rank(me.role); t twax.users; g twax.games; c twax.channels; m twax.messages; v text; w text; i bigint; ok boolean; ev twax.events; at_time timestamptz; begin
  if b ? 'user' then select * into t from twax.users where id = (b ->> 'user')::uuid; perform twax.need(t.id is not null, 'That person is no longer here.'); end if;
  if b ? 'game' then select * into g from twax.games where id = (b ->> 'game')::uuid and not removed; perform twax.need(g.id is not null and (g.published or g.author = me.id), 'That game is no longer here.'); end if;
  if b ? 'channel' then select * into c from twax.channels where id = (b ->> 'channel')::bigint; perform twax.need(c.id is not null, 'That channel is gone.'); end if;
  case action
  when 'state' then perform twax.remind(); return twax.state(me);
  when 'profile' then
    v := twax.words(b, 'name', 3, 18, 'Your username'); perform twax.need(v ~ '^\w+$', 'Usernames can use letters, numbers and _ only.'); perform twax.need(not exists (select 1 from twax.users where lower(name) = lower(v) and id <> me.id), 'That username is taken.');
    perform twax.need(coalesce(b ->> 'color', '') ~ '^#[0-9a-f]{6}$', 'Pick a color.'); update twax.users set name = v, color = b ->> 'color' where id = me.id; perform twax.poke('twax:all', 'people');
  when 'delete_me' then perform twax.need(me.role <> 'owner', 'The owner account can''t be deleted here.'); perform twax.drop_from_call(me.id); delete from auth.users where id = me.id; perform twax.poke('twax:all', 'people');

  -- Chat
  when 'messages' then
    return (select coalesce(jsonb_agg(jsonb_build_object('id', q.id, 'author', q.author, 'name', u.name, 'color', u.color, 'role', u.role, 'body', case when q.deleted then null else q.body end, 'at', q.at) order by q.id), '[]')
      from (select * from twax.messages where channel = c.id and (b ->> 'before' is null or id < (b ->> 'before')::bigint) order by id desc limit 50) q join twax.users u on u.id = q.author);
  when 'send' then
    perform twax.need(c.kind = 'text', 'You can''t type in a call channel.'); perform twax.need(me.muted_until is null or me.muted_until < now(), 'You are muted until ' || to_char(me.muted_until at time zone 'UTC', 'HH24:MI') || ' UTC.');
    perform twax.need((select count(*) from twax.messages where author = me.id and at > now() - interval '10 seconds') < 8, 'Slow down a little.');
    insert into twax.messages (channel, author, body) values (c.id, me.id, twax.words(b, 'text', 1, 1000, 'Your message')) returning id into i; perform twax.poke('twax:all', 'chat', jsonb_build_object('channel', c.id, 'id', i));
  when 'delete' then
    select * into m from twax.messages where id = (b ->> 'id')::bigint; perform twax.need(m.id is not null, 'That message is gone.'); select * into t from twax.users where id = m.author;
    perform twax.need(m.author = me.id or (lvl >= 2 and twax.rank(t.role) < lvl), 'You can''t delete that message.'); update twax.messages set deleted = true, body = '' where id = m.id;
    if m.author <> me.id then perform twax.note(me.name, 'deleted a message by ' || t.name); end if; perform twax.poke('twax:all', 'chat', jsonb_build_object('channel', m.channel, 'id', m.id, 'edit', true));
  when 'channel_add' then
    perform twax.need(lvl = 3, 'Only the owner can add channels.'); v := twax.words(b, 'name', 1, 24, 'The name'); perform twax.need(not exists (select 1 from twax.channels where lower(name) = lower(v)), 'There is already a channel with that name.');
    insert into twax.channels (name, kind, about, staff_only) values (v, b ->> 'kind', left(coalesce(b ->> 'about', ''), 80), b ->> 'kind' = 'call' and coalesce((b ->> 'staff')::boolean, false)); perform twax.poke('twax:all', 'people');
  when 'channel_remove' then perform twax.need(lvl = 3, 'Only the owner can remove channels.'); perform twax.need(c.pos <> 1, 'The big chat has to stay.'); delete from twax.channels where id = c.id; perform twax.note(me.name, 'removed the channel ' || c.name); perform twax.poke('twax:all', 'people');

  -- Events
  when 'event_put' then
    perform twax.need(lvl >= 1, 'Only admins can make events.'); perform twax.need(c.id is not null, 'Pick a chat or call.'); begin at_time := (b ->> 'starts')::timestamptz; exception when others then at_time := null; end; perform twax.need(at_time is not null, 'Pick a date and time.'); perform twax.need(at_time > now() - interval '2 minutes', 'That time has already passed.'); perform twax.need(at_time < now() + interval '1 year', 'Pick a time within the next year.'); i := coalesce((b ->> 'mins')::int, 60); perform twax.need(i between 5 and 720, 'Events can last 5 minutes to 12 hours.');
    if b ? 'event' then
      select * into ev from twax.events where id = (b ->> 'event')::bigint; perform twax.need(ev.id is not null, 'That event is gone.'); select * into t from twax.users where id = ev.by_who; perform twax.need(ev.by_who = me.id or twax.rank(t.role) < lvl, 'You can''t change that event.');
      update twax.events set title = twax.words(b, 'title', 1, 60, 'The name'), about = twax.words(b, 'about', 0, 300, 'The description'), channel = c.id, told = case when starts = at_time then told else 0 end, starts = at_time, mins = i where id = ev.id;
    else perform twax.need((select count(*) from twax.events where starts + mins * interval '1 minute' > now()) < 50, 'There are already 50 events coming up.');
      insert into twax.events (title, about, channel, starts, mins, by_who) values (twax.words(b, 'title', 1, 60, 'The name'), twax.words(b, 'about', 0, 300, 'The description'), c.id, at_time, i, me.id) returning * into ev; insert into twax.answers values (ev.id, me.id, true); perform twax.note(me.name, 'made the event ' || ev.title); end if; perform twax.poke('twax:all', 'events');
  when 'event_cancel' then
    select * into ev from twax.events where id = (b ->> 'event')::bigint; perform twax.need(ev.id is not null, 'That event is gone.'); select * into t from twax.users where id = ev.by_who; perform twax.need(lvl >= 1 and (ev.by_who = me.id or twax.rank(t.role) < lvl), 'You can''t cancel that event.'); delete from twax.events where id = ev.id; perform twax.note(me.name, 'cancelled the event ' || ev.title); perform twax.poke('twax:all', 'events');
  when 'event_answer' then
    select e.* into ev from twax.events e join twax.channels h on h.id = e.channel where e.id = (b ->> 'event')::bigint and e.starts + e.mins * interval '1 minute' > now() and (not h.staff_only or lvl >= 1); perform twax.need(ev.id is not null, 'That event is over or was cancelled.');
    insert into twax.answers (event, who, going) values (ev.id, me.id, (b ->> 'going')::boolean) on conflict (event, who) do update set going = excluded.going; perform twax.poke('twax:all', 'events');

  -- Moderation
  when 'role' then
    v := b ->> 'role'; perform twax.need(v in ('member', 'admin', 'head_admin'), 'Pick a status.'); perform twax.need(lvl >= 2, 'Only head admins and the owner can change someone''s status.'); perform twax.need(twax.rank(t.role) < lvl, 'You can''t change the status of head admins or the owner.');
    perform twax.need(twax.rank(v) < lvl, 'Only the owner can make head admins.'); update twax.users set role = v, approved = approved or twax.rank(v) > 0 where id = t.id;
    if v = 'member' and exists (select 1 from twax.calls k join twax.channels h on h.id = k.channel where k.who = t.id and h.staff_only) then perform twax.drop_from_call(t.id); end if; perform twax.note(me.name, 'made ' || t.name || ' ' || case v when 'member' then 'a member' when 'admin' then 'an admin' else 'a head admin' end); perform twax.poke('twax:all', 'people');
  when 'mute' then
    perform twax.need(lvl >= 2 and twax.rank(t.role) < lvl, 'You can''t mute that person.'); i := least(greatest(coalesce((b ->> 'minutes')::int, 10), 0), 10080); update twax.users set muted_until = case when i = 0 then null else now() + i * interval '1 minute' end where id = t.id; perform twax.note(me.name, case when i = 0 then 'unmuted ' || t.name else 'muted ' || t.name || ' for ' || i || ' minutes' end); perform twax.poke('twax:all', 'people');
  when 'ban' then perform twax.ban(me, t, twax.words(b, 'reason', 3, 300, 'The reason'));
  when 'unban' then perform twax.need(lvl >= 2, 'Only head admins and the owner can unban.'); update twax.users set banned = false, ban_reason = null where id = t.id; perform twax.note(me.name, 'unbanned ' || t.name); perform twax.poke('twax:all', 'people');
  when 'request' then
    v := case when lvl >= 1 then 'ban' else 'report' end; perform twax.need(t.id <> me.id and t.role <> 'owner', 'You can''t report that person.'); perform twax.need((select count(*) from twax.requests where by_who = me.id and at > now() - interval '1 hour') < 10, 'You have sent a lot of these. Try again in an hour.');
    insert into twax.requests (target, by_who, kind, reason) values (t.id, me.id, v, twax.words(b, 'reason', 3, 300, 'The reason')); perform twax.poke('twax:staff', 'requests');
  when 'decide' then
    perform twax.need(lvl >= 2, 'Only head admins and the owner can decide.'); select u.* into t from twax.requests r join twax.users u on u.id = r.target where r.id = (b ->> 'id')::bigint and r.status = 'open'; perform twax.need(t.id is not null, 'Someone already handled that.'); select reason into w from twax.requests where id = (b ->> 'id')::bigint;
    if (b ->> 'accept')::boolean then perform twax.ban(me, t, w); else update twax.requests set status = 'declined', decided_by = me.id where id = (b ->> 'id')::bigint; perform twax.note(me.name, 'declined a request about ' || t.name); end if; perform twax.poke('twax:staff', 'requests');
  when 'approve' then perform twax.need(lvl >= 1 and twax.rank(t.role) < lvl, 'You can''t do that.'); update twax.users set approved = (b ->> 'on')::boolean where id = t.id; if not (b ->> 'on')::boolean then perform twax.drop_from_call(t.id); end if; perform twax.note(me.name, case when (b ->> 'on')::boolean then 'approved ' else 'removed approval from ' end || t.name || ' for calls'); perform twax.poke('twax:all', 'people');
  when 'staff' then perform twax.need(lvl >= 1, 'Staff only.'); return twax.staff(me);
  when 'setting' then
    perform twax.need(lvl = 3, 'Only the owner can change settings.'); v := b ->> 'key'; w := btrim(coalesce(b ->> 'value', '')); perform twax.need((v = 'join_code' and length(w) <= 30) or (v = 'call_approval' and w in ('on', 'off')) or (v = 'ai_daily' and w ~ '^\d{1,3}$'), 'That setting doesn''t look right.'); update twax.settings set value = w where key = v; perform twax.poke('twax:all', 'people');

  -- Calls
  when 'call_join' then
    perform twax.need(c.kind = 'call', 'That isn''t a call channel.'); perform twax.need(not c.staff_only or lvl >= 1, 'This call is for admins only.'); perform twax.need(me.approved or twax.setting('call_approval') = 'off', 'An admin needs to approve you before you can join calls.'); perform twax.need(not exists (select 1 from twax.kicks where who = me.id and channel = c.id and until > now()), 'You were kicked from this call. Try again in a few minutes.');
    delete from twax.calls where seen < now() - interval '45 seconds'; perform pg_advisory_xact_lock(770, c.id::int); perform twax.need((select count(*) from twax.calls where channel = c.id and who <> me.id) < 8, 'This call is full. It holds 8 people.');
    delete from twax.calls where who = me.id; insert into twax.calls (who, channel) values (me.id, c.id); perform twax.poke('twax:all', 'calls'); return (select jsonb_agg(who) from twax.calls where channel = c.id);
  when 'call_beat' then
    update twax.calls set seen = now() where who = me.id and channel = c.id; ok := found; return jsonb_build_object('in', ok, 'who', case when ok then (select jsonb_agg(who) from twax.calls where channel = c.id and seen > now() - interval '45 seconds') end);
  when 'call_leave' then perform twax.drop_from_call(me.id);
  when 'call_kick' then
    perform twax.need(lvl >= 1, 'Only admins can kick.'); perform twax.need(twax.rank(t.role) < lvl, 'You can''t kick someone at your level or above.'); select channel into i from twax.calls where who = t.id; perform twax.need(i is not null, 'They already left.');
    insert into twax.kicks values (t.id, i, now() + interval '10 minutes') on conflict (who, channel) do update set until = excluded.until; perform twax.drop_from_call(t.id); perform twax.note(me.name, 'kicked ' || t.name || ' from a call');

  -- Games
  when 'play' then
    insert into twax.plays (who, game) values (me.id, g.id) on conflict (who, game) do update set times = twax.plays.times + 1, last = now(); update twax.games set plays = plays + 1 where id = g.id;
    return jsonb_build_object('html', g.html, 'save', (select jsonb_build_object('data', data, 'at', at) from twax.saves where who = me.id and game = g.id));
  when 'save' then
    perform twax.need(octet_length((b -> 'data')::text) <= 262144, 'That save is too big to sync.'); perform twax.need(jsonb_typeof(b -> 'data') is not null, 'Nothing to save.'); insert into twax.saves (who, game, data) values (me.id, g.id, b -> 'data') on conflict (who, game) do update set data = excluded.data, at = now(); return (select jsonb_build_object('ok', true, 'at', at) from twax.saves where who = me.id and game = g.id);
  when 'game_put' then -- Create or update a game you made.
    if g.id is null then perform twax.need((select count(*) from twax.games where author = me.id and not removed) < 30, 'You can have 30 games. Delete one first.'); else perform twax.need(g.author = me.id and g.html is not null, 'That isn''t your game.'); end if; v := b ->> 'html'; perform twax.need(length(coalesce(v, '')) between 20 and 600000, 'The game is empty or too big.');
    if g.id is null then insert into twax.games (title, about, icon, color, html, author, published) values (twax.words(b, 'title', 1, 40, 'The name'), twax.words(b, 'about', 0, 500, 'The description'), coalesce(nullif(left(b ->> 'icon', 8), ''), '🎮'), coalesce(b ->> 'color', '#2f6bff'), v, me.id, coalesce((b ->> 'publish')::boolean, false)) returning * into g;
    else update twax.games set title = twax.words(b, 'title', 1, 40, 'The name'), about = twax.words(b, 'about', 0, 500, 'The description'), icon = coalesce(nullif(left(b ->> 'icon', 8), ''), '🎮'), color = coalesce(b ->> 'color', color), old_html = case when html <> v then html else old_html end, html = v, updated = case when published then now() else updated end, news = case when published then nullif(twax.words(b, 'news', 0, 200, 'What''s new'), '') else news end, published = coalesce((b ->> 'publish')::boolean, published) where id = g.id returning * into g; end if;
    perform twax.poke('twax:all', 'games'); return twax.game_json(g);
  when 'game_undo' then perform twax.need(g.author = me.id and g.old_html is not null, 'There is nothing to undo.'); update twax.games set html = old_html, old_html = html, updated = now(), news = null where id = g.id returning * into g; perform twax.poke('twax:all', 'games'); return twax.game_json(g);
  when 'game_edit' then -- The owner updates a game that was added by link.
    perform twax.need(lvl = 3 and g.url is not null, 'Only the owner can edit games added by link.'); v := twax.words(b, 'url', 9, 300, 'The link'); perform twax.need(v ~ '^https://[^\s"''<>]+$', 'The link has to start with https://'); perform twax.need(not exists (select 1 from twax.games where url = v and id <> g.id), 'Another game already uses that link.'); w := nullif(btrim(b ->> 'image'), ''); perform twax.need(w is null or w ~ '^(https://|img/)[^\s"''<>]+$', 'The picture link has to start with https://');
    update twax.games set title = twax.words(b, 'title', 1, 40, 'The name'), about = twax.words(b, 'about', 0, 500, 'The description'), icon = coalesce(nullif(left(b ->> 'icon', 8), ''), '🎮'), url = v, image = w, save_keys = coalesce((select array_agg(btrim(k)) from unnest(string_to_array(b ->> 'keys', ',')) k where btrim(k) <> ''), '{}'), updated = now(), news = nullif(twax.words(b, 'news', 0, 200, 'What''s new'), '') where id = g.id; perform twax.poke('twax:all', 'games');
  when 'game_html' then perform twax.need(g.author = me.id, 'That isn''t your game.'); return to_jsonb(g.html);
  when 'game_link' then -- The owner adds a game that lives at its own address.
    perform twax.need(lvl = 3, 'Only the owner can add games by link.'); v := twax.words(b, 'url', 9, 300, 'The link'); perform twax.need(v ~ '^https://[^\s"''<>]+$', 'The link has to start with https://'); perform twax.need(not exists (select 1 from twax.games where url = v and not removed), 'That game is already here.'); delete from twax.games where url = v;
    insert into twax.games (title, about, icon, color, url, image, save_keys, published) values (twax.words(b, 'title', 1, 40, 'The name'), twax.words(b, 'about', 0, 500, 'The description'), coalesce(nullif(left(b ->> 'icon', 8), ''), '🎮'), coalesce(b ->> 'color', '#2f6bff'), v, nullif(btrim(b ->> 'image'), ''), coalesce((select array_agg(btrim(k)) from unnest(string_to_array(b ->> 'keys', ',')) k where btrim(k) <> ''), '{}'), true); perform twax.poke('twax:all', 'games');
  when 'game_remove' then
    select * into t from twax.users where id = g.author; perform twax.need(g.author is not distinct from me.id or lvl = 3 or (lvl = 2 and g.author is not null and twax.rank(t.role) < 2), 'You can''t remove that game.'); update twax.games set removed = true, published = false where id = g.id; if g.author is distinct from me.id then perform twax.note(me.name, 'removed the game ' || g.title); end if; perform twax.poke('twax:all', 'games');
  when 'ai_start' then -- Called by the AI function before it spends anything.
    insert into twax.ai_use as a (who) values (me.id) on conflict (who, day) do update set n = a.n + 1 returning n into i; perform twax.need(i <= twax.setting('ai_daily')::int, 'You have used all your AI tries for today. More tomorrow.');
  else perform twax.need(false, 'Unknown action.');
  end case; return '{"ok":true}'; end $$;

create or replace function public.twax(action text, body jsonb default '{}') returns jsonb language plpgsql security definer set search_path = '' as $$
declare me twax.users; begin
  perform twax.need(auth.uid() is not null, 'Log in first.'); select * into me from twax.users where id = auth.uid();
  if me.id is null then if action <> 'join' then return '{"join":true}'; end if; perform twax.join_site(auth.uid(), body); select * into me from twax.users where id = auth.uid(); return twax.state(me); end if;
  if me.banned then return jsonb_build_object('banned', coalesce(me.ban_reason, '')); end if; return twax.handle(me, action, body); end $$;
revoke all on all functions in schema twax from public, anon, authenticated;
grant execute on function twax.may_hear(text), twax.may_talk(text) to authenticated;
revoke all on function public.twax(text, jsonb) from public, anon;
grant execute on function public.twax(text, jsonb) to authenticated;

select value as "Your owner code (keep it private)" from twax.settings where key = 'owner_code';
