-- Twaxitivity database. Paste all of this into Supabase > SQL Editor and press Run.
-- Safe to run again after an update: accounts, chat and games are kept.
-- Two functions are open to the internet: public.twax(), for signed-in people, and
-- public.pixel_market(), for people Twaxitivity gave a market pass. Every rule is checked in this file, never in the browser.


-- ====================================================================
-- Pixel Market: prices, companies and everyone's money. It has no accounts
-- of its own; the Twaxitivity part below links each person to a wallet.
-- Money is whole cents. Shares are whole ten-thousandths. Times are milliseconds.
-- ====================================================================

create schema if not exists extensions;
create extension if not exists pgcrypto with schema extensions;
create schema if not exists market;
revoke all on schema market from public;

-- ---------- tables ----------

create table if not exists market.settings (key text primary key, value text not null);
create table if not exists market.version (n bigint not null);
insert into market.version select 1 where not exists (select 1 from market.version);

create table if not exists market.users (
  id bigint generated always as identity primary key,
  email text not null unique check (email = lower(email)),
  username text not null,
  pass text not null,
  cash bigint not null default 0 check (cash >= 0),
  is_admin boolean not null default false,
  frozen boolean not null default false,
  seen_message bigint not null default 0,
  admin_seen_message bigint not null default 0,
  created_at bigint not null
);
create unique index if not exists users_name on market.users (lower(username));
create unique index if not exists one_owner on market.users (is_admin) where is_admin;

create table if not exists market.sessions (
  token_hash text primary key,
  user_id bigint not null references market.users(id),
  expires bigint not null
);
create index if not exists sessions_user on market.sessions (user_id);

create table if not exists market.companies (
  id bigint generated always as identity primary key,
  ticker text not null,
  name text not null,
  kind text not null check (kind in ('stock', 'bond', 'index')),
  about text not null,
  founder text not null,
  start_price bigint not null,
  supply bigint not null default 0 check (supply >= 0),
  pot bigint not null default 0 check (pot >= 0),
  status text not null default 'open' check (status in ('open', 'broke', 'closed')),
  next_payout bigint,
  created_at bigint not null
);
create unique index if not exists live_ticker on market.companies (ticker) where status <> 'closed';

create table if not exists market.holdings (
  user_id bigint not null references market.users(id),
  company_id bigint not null references market.companies(id),
  units bigint not null check (units >= 0),
  invested bigint not null check (invested >= 0),
  fresh bigint not null default 0 check (fresh >= 0), -- invested since the last payout
  primary key (user_id, company_id)
);
create index if not exists holdings_company on market.holdings (company_id);

create table if not exists market.prices (
  id bigint generated always as identity primary key,
  company_id bigint not null references market.companies(id),
  at bigint not null,
  price double precision not null
);
create index if not exists prices_company on market.prices (company_id, id);

create table if not exists market.transfers (
  id bigint generated always as identity primary key,
  from_id bigint not null references market.users(id),
  to_id bigint not null references market.users(id),
  amount bigint not null check (amount > 0),
  reason text not null,
  status text not null default 'pending' check (status in ('pending', 'approved', 'disapproved')),
  owed bigint not null default 0 check (owed >= 0), -- still to be returned after a disapproval
  created_at bigint not null
);
create index if not exists transfers_from on market.transfers (from_id, id);
create index if not exists transfers_to on market.transfers (to_id, id);

create table if not exists market.messages (
  id bigint generated always as identity primary key,
  thread bigint not null references market.users(id),
  from_admin boolean not null,
  body text not null,
  at bigint not null
);
create index if not exists messages_thread on market.messages (thread, id);

create table if not exists market.ledger (
  id bigint generated always as identity primary key,
  user_id bigint not null references market.users(id),
  at bigint not null,
  amount bigint not null,
  note text not null
);
create index if not exists ledger_user on market.ledger (user_id, id);

create table if not exists market.hits (key text primary key, n int not null, until bigint not null);

-- Money handed out as rewards or spent in the shop, so the books can still be checked.
create table if not exists market.grants (id bigint generated always as identity primary key, user_id bigint not null references market.users(id), amount bigint not null, at bigint not null);
alter table market.grants drop constraint if exists grants_amount_check; -- Below zero is money spent on Twaxitivity.
-- Money is stored in cents, but everyone only ever has whole points (100 cents). What is left over waits here and is paid once it makes a whole point.
alter table market.users add column if not exists change bigint not null default 0;
alter table market.holdings add column if not exists carry bigint not null default 0;
-- What an index fund owns: shares of every stock on the market. Its own pot is only cash that is waiting to be invested.
create table if not exists market.parts (
  fund_id bigint not null references market.companies(id),
  company_id bigint not null references market.companies(id),
  units bigint not null check (units >= 0),
  invested bigint not null default 0 check (invested >= 0),
  fresh bigint not null default 0 check (fresh >= 0),
  carry bigint not null default 0,
  primary key (fund_id, company_id)
);
create index if not exists parts_company on market.parts (company_id);


-- ---------- small helpers ----------

create or replace function market.now_ms() returns bigint language sql volatile set search_path = '' as
$$ select floor(extract(epoch from clock_timestamp()) * 1000)::bigint $$;

/* Stops with a message the player will see. `status` works like a web status code. */
create or replace function market.need(ok boolean, message text, status text default '400')
returns void language plpgsql set search_path = '' as $$
begin
  if ok is not true then raise exception '%', message using errcode = 'PM' || status; end if;
end $$;

create or replace function market.clean(value text, label text, low int, high int)
returns text language plpgsql set search_path = '' as $$
declare s text := btrim(coalesce(value, ''), E' \t\r\n');
begin
  perform market.need(length(s) >= low, case when low = 1 then label || ' can''t be empty.'
    else label || ' needs at least ' || low || ' characters.' end);
  perform market.need(length(s) <= high, label || ' can be at most ' || high || ' characters.');
  return s;
end $$;

/* Reads a whole number, or null if it is anything else. */
create or replace function market.whole(body jsonb, field text)
returns bigint language sql immutable set search_path = '' as $$
  select case when jsonb_typeof(body -> field) = 'number' and (body ->> field) ~ '^-?[0-9]{1,15}$'
    then (body ->> field)::bigint end
$$;

create or replace function market.cents(body jsonb, field text, label text)
returns bigint language plpgsql set search_path = '' as $$
declare n bigint := market.whole(body, field);
begin
  perform market.need(n >= 100, label || ' must be at least $1.');
  perform market.need(n % 100 = 0, label || ' must be a whole number, without decimals.');
  return n;
end $$;

create or replace function market.sha(value text) returns text language sql immutable set search_path = '' as
$$ select encode(sha256(convert_to(value, 'UTF8')), 'hex') $$;

/* bcrypt ignores everything past 72 bytes, so long passwords are shortened by a hash first. */
create or replace function market.start_session(who bigint) returns jsonb language plpgsql set search_path = '' as $$
declare token text := encode(extensions.gen_random_bytes(32), 'hex');
begin
  delete from market.sessions where expires < market.now_ms();
  insert into market.sessions values (market.sha(token), who, market.now_ms() + 30 * 86400000::bigint);
  return jsonb_build_object('token', token);
end $$;

/* Counts one try, and says whether it is still within the limit. */
create or replace function market.within_limit(what text, most int, window_ms bigint)
returns boolean language plpgsql set search_path = '' as $$
declare t bigint := market.now_ms(); count int;
begin
  delete from market.hits h where h.until < t;
  insert into market.hits as h values (what, 1, t + window_ms)
    on conflict (key) do update set n = h.n + 1 returning h.n into count;
  return count <= most;
end $$;

/* One change to the market at a time, so two trades can't trip over each other. */
create or replace function market.lock() returns void language sql set search_path = '' as
$$ select pg_advisory_xact_lock(7245501) $$;
-- Index funds move whenever a stock does, so their price is written down after every change.
create or replace function market.fund_prices() returns void language plpgsql set search_path = '' as $$
begin
  insert into market.prices (company_id, at, price) select x.id, market.now_ms(), x.now from (select c.id, market.spot(c) as now,
    (select p.price from market.prices p where p.company_id = c.id order by p.id desc limit 1) as last from market.companies c where c.kind = 'index' and c.status = 'open') x
    where x.last is null or abs(x.now - x.last) > 0.005;
end $$;
create or replace function market.changed() returns void language sql set search_path = '' as
$$ select market.fund_prices(); update market.version set n = n + 1 where n is not null $$;

-- ---------- price maths (docs/curve.js must match) ----------

create or replace function market.every_ms(kind text) returns bigint language sql immutable set search_path = '' as
$$ select case kind when 'stock' then 4 * 3600000 when 'bond' then 3 * 3600000 end::bigint $$;

create or replace function market.slope(c market.companies) returns double precision language sql immutable set search_path = '' as $$
  select 1.5::double precision * c.start_price * c.start_price
    / case c.kind when 'stock' then 500000 when 'bond' then 2000000 else 1500000 end
$$;

create or replace function market.curve(c market.companies, s double precision) returns double precision
language sql immutable set search_path = '' as
$$ select c.start_price * s + (market.slope(c) * s * s) / 2 $$;

create or replace function market.fullness(c market.companies) returns double precision language sql immutable set search_path = '' as $$
  select case when c.supply = 0 then 1 else c.pot / market.curve(c, c.supply / 10000::double precision) end
$$;

-- What some shares of a stock would sell for right now, to the cent. Only used inside index funds.
create or replace function market.part_worth(c market.companies, units bigint) returns double precision language sql immutable set search_path = '' as $$
  select case when c.status <> 'open' or units <= 0 or c.supply <= 0 then 0 when units >= c.supply then c.pot
    else c.pot * (1 - market.curve(c, (c.supply - units) / 10000::double precision) / market.curve(c, c.supply / 10000::double precision)) end
$$;

-- A share of an index fund is a bundle with a bit of every stock. flat: what all its stocks are worth at today's prices, plus cash that waits.
-- bend: how much less it is when everything is sold at once, because selling lowers prices. So trading the fund is the same as trading the stocks.
create or replace function market.fund_sum(f market.companies, out flat double precision, out bend double precision) language sql stable set search_path = '' as $$
  select f.pot + coalesce(sum(x.full_ * (c.start_price + market.slope(c) * (c.supply / 10000::double precision)) * (p.units / 10000::double precision)), 0),
    coalesce(sum(x.full_ * market.slope(c) * (p.units / 10000::double precision) ^ 2 / 2), 0)
    from market.parts p join market.companies c on c.id = p.company_id cross join lateral (select case when c.status = 'open' and c.supply > 0 then market.fullness(c) else 0 end as full_) x where p.fund_id = f.id
$$;

-- How the whole stock market is doing: 1 is where it started, 2 is twice as much. Bigger stocks count for more.
create or replace function market.level() returns double precision language sql stable set search_path = '' as $$
  select coalesce(sum(market.fullness(c) * (c.start_price + market.slope(c) * (c.supply / 10000::double precision)) * c.supply) / nullif(sum(c.start_price::double precision * c.supply), 0), 1) from market.companies c where c.kind = 'stock' and c.status = 'open'
$$;

create or replace function market.spot(c market.companies) returns double precision language sql stable set search_path = '' as $$
  select case when c.status <> 'open' then 0
    when c.kind = 'index' then case when c.supply > 0 then (market.fund_sum(c)).flat / c.supply * 10000 else c.start_price * market.level() end
    else market.fullness(c) * (c.start_price + market.slope(c) * (c.supply / 10000::double precision)) end
$$;

create or replace function market.units_for(c market.companies, amount bigint) returns bigint language plpgsql stable set search_path = '' as $$
declare
  f double precision := case when c.kind = 'index' then 1 else market.fullness(c) end;
  s double precision := c.supply / 10000::double precision;
  m double precision := market.slope(c);
  target double precision;
  p double precision := c.start_price;
begin
  if c.kind = 'index' then
    if c.supply = 0 then p := market.spot(c); return case when p > 0 then floor(amount / p * 10000) else 0 end; end if;
    select flat, bend into p, m from market.fund_sum(c); if not p > 0 then return 0; end if;
    return floor(c.supply * 2 * amount / (p + sqrt(p * p + 4 * m * amount)));
  end if;
  if not f > 0 then return 0; end if;
  target := market.curve(c, s) + amount / f;
  return greatest(0, floor(((-p + sqrt(p * p + 2 * m * target)) / m - s) * 10000));
end $$;

create or replace function market.cash_for(c market.companies, units bigint) returns bigint language plpgsql stable set search_path = '' as $$
declare whole double precision; rest double precision; part double precision;
begin
  if c.status <> 'open' or units <= 0 or c.supply <= 0 then return 0; end if;
  if c.kind = 'index' then
    select flat, bend into whole, rest from market.fund_sum(c); part := least(units, c.supply) / c.supply::double precision;
    return floor((whole * part - rest * part * part + 1) / 100) * 100; -- a cent of rounding is forgiven
  end if;
  if units >= c.supply then return c.pot / 100 * 100; end if;
  whole := market.curve(c, c.supply / 10000::double precision);
  rest := market.curve(c, (c.supply - units) / 10000::double precision);
  return floor((c.pot * (whole - rest)) / whole / 100) * 100; -- whole points; the rest stays in the company
end $$;

-- ---------- moving money ----------

create or replace function market.username_of(who bigint) returns text language sql stable set search_path = '' as
$$ select username from market.users where id = who $$;

create or replace function market.move(who bigint, amount bigint, note text) returns void language plpgsql set search_path = '' as $$
begin
  if amount = 0 then return; end if;
  update market.users set cash = cash + amount where id = who;
  insert into market.ledger (user_id, at, amount, note) values (who, market.now_ms(), amount, note);
  if amount > 0 then perform market.settle_debts(who); end if;
end $$;

/* A disapproved transfer whose money was already spent is repaid from whatever comes in next. */
create or replace function market.settle_debts(who bigint) returns void language plpgsql set search_path = '' as $$
declare debt bigint; t market.transfers; pay bigint;
begin
  for debt in select id from market.transfers where to_id = who and owed > 0 order by id loop
    -- Read again each time: paying one person can come back round to this account.
    select * into t from market.transfers where id = debt;
    select least(cash, t.owed) / 100 * 100 into pay from market.users where id = who;
    continue when pay <= 0;
    update market.transfers set owed = owed - pay where id = debt;
    perform market.move(who, -pay, 'Returned to ' || market.username_of(t.from_id) || ' (transfer disapproved)');
    perform market.move(t.from_id, pay, 'Back from ' || market.username_of(who) || ' (transfer disapproved)');
  end loop;
end $$;

create or replace function market.record_price(company bigint) returns void language sql set search_path = '' as $$
  insert into market.prices (company_id, at, price)
    select c.id, market.now_ms(), market.spot(c) from market.companies c where c.id = company and c.kind <> 'index'
$$;

-- ---------- index funds ----------

/* Someone bought `got` shares of a fund for `amount`: buys the same bundle of stocks for them as everyone else has. */
create or replace function market.fund_add(f market.companies, got bigint, amount bigint) returns void language plpgsql set search_path = '' as $$
declare x record; part double precision := got / f.supply::double precision;
begin
  for x in
    with n as (select p.company_id as id, floor(p.units * part)::bigint as more, c as co from market.parts p join market.companies c on c.id = p.company_id where p.fund_id = f.id and c.status = 'open' and c.supply > 0 and c.pot > 0),
    cost as (select id, more, market.fullness(co) * (market.curve(co, ((co).supply + more) / 10000::double precision) - market.curve(co, (co).supply / 10000::double precision)) / 100 as points from n union all select null, 0, f.pot * part / 100),
    fair as (select id, more, points * (amount / 100) / nullif(sum(points) over (), 0) as points from cost),
    cut as (select id, more, floor(points) as whole, row_number() over (order by points - floor(points) desc, id) as place, amount / 100 - sum(floor(points)) over () as spare from fair)
    select id, more, (whole + case when place <= spare then 1 else 0 end)::bigint * 100 as pay from cut where id is not null order by id
  loop
    update market.companies set supply = supply + x.more, pot = pot + x.pay where id = x.id; update market.companies set pot = pot - x.pay where id = f.id;
    update market.parts set units = units + x.more, invested = invested + x.pay, fresh = fresh + x.pay where fund_id = f.id and company_id = x.id; perform market.record_price(x.id);
  end loop;
end $$;

/* Puts a fund's waiting cash into the stocks: its first money, and payouts. Every stock gets a share by how much money is in it, so the fund looks like the whole market. */
create or replace function market.fund_invest(fund bigint) returns void language plpgsql set search_path = '' as $$
declare f market.companies; s record; c market.companies; got bigint; total double precision; cash bigint;
begin
  select * into f from market.companies where id = fund and kind = 'index' and status = 'open'; if f.id is null or f.pot < 100 then return; end if;
  cash := f.pot / 100 * 100; total := f.pot + (select coalesce(sum(market.part_worth(k, x.units)), 0) from market.parts x join market.companies k on k.id = x.company_id where x.fund_id = fund);
  for s in
    with w as (select k.id, k.pot + 10 * k.start_price as weight, market.part_worth(k, coalesce(p.units, 0)) as has from market.companies k left join market.parts p on p.fund_id = fund and p.company_id = k.id where k.kind = 'stock' and k.status = 'open' and (k.supply = 0 or k.pot > 0)),
    need as (select id, weight, greatest(0, weight / sum(weight) over () * total - has) as gap from w),
    part as (select id, weight, cash / 100 * gap / nullif(sum(gap) over (), 0) as points from need),
    cut as (select id, floor(points) as whole, row_number() over (order by points - floor(points) desc, weight desc, id) as place, cash / 100 - sum(floor(points)) over () as spare from part where points is not null)
    select id, (whole + case when place <= spare then 1 else 0 end)::bigint * 100 as amount from cut order by id
  loop
    continue when s.amount <= 0; select * into c from market.companies where id = s.id; got := market.units_for(c, s.amount); continue when got <= 0 or c.supply + got >= 100000000000000;
    update market.companies set supply = supply + got, pot = pot + s.amount, next_payout = case when c.supply = 0 then market.now_ms() + market.every_ms(kind) else next_payout end where id = c.id;
    update market.companies set pot = pot - s.amount where id = fund;
    insert into market.parts as h values (fund, c.id, got, s.amount, case when c.supply = 0 then 0 else s.amount end, 0) on conflict (fund_id, company_id) do update
      set units = h.units + excluded.units, invested = h.invested + excluded.invested, fresh = h.fresh + excluded.fresh;
    perform market.record_price(c.id);
  end loop;
end $$;

/* Sells the stocks behind some shares of a fund. Gives how much of `want` there is; the cash is in the fund's pot afterwards. */
create or replace function market.fund_raise(f market.companies, n bigint, want bigint) returns bigint language plpgsql set search_path = '' as $$
declare p market.parts; c market.companies; u bigint; r double precision; take bigint; kept bigint; x record; rest jsonb := '{}'; got bigint := 0; cash bigint;
begin
  cash := case when n >= f.supply then f.pot else div(f.pot::numeric * n, f.supply * 100::numeric) * 100 end;
  for p in select * from market.parts where fund_id = f.id order by company_id loop
    select * into c from market.companies where id = p.company_id; u := case when n >= f.supply then p.units else div(p.units::numeric * n, f.supply) end; continue when u <= 0;
    r := market.part_worth(c, u); take := floor(r / 100) * 100; kept := div(p.invested::numeric * (p.units - u), p.units * 100::numeric) * 100;
    if c.status = 'open' then
      update market.companies set supply = supply - u, pot = pot - take, next_payout = case when c.supply = u then null else next_payout end where id = c.id; perform market.record_price(c.id);
      if c.supply > u then rest := rest || jsonb_build_object(c.id::text, r - take); end if;
    end if;
    got := got + take;
    if u = p.units then delete from market.parts where fund_id = f.id and company_id = c.id;
    else update market.parts set units = units - u, invested = kept, fresh = greatest(0, p.fresh - (p.invested - kept)) where fund_id = f.id and company_id = c.id; end if;
  end loop;
  -- Every stock pays whole points. Together the missing cents make a few more points.
  for x in select key::bigint as id from jsonb_each_text(rest) order by value::double precision desc loop
    exit when cash + got >= want; update market.companies set pot = pot - 100 where id = x.id and pot >= 200; if found then got := got + 100; end if;
  end loop;
  update market.companies set pot = f.pot + got where id = f.id; return least(want, cash + got);
end $$;

create or replace function market.live_company(company bigint) returns market.companies language plpgsql stable set search_path = '' as $$
declare c market.companies;
begin
  select * into c from market.companies where id = company and status <> 'closed';
  perform market.need(c.id is not null, 'That company is not on the market.', '404');
  return c;
end $$;

-- ---------- payouts ----------

create or replace function market.pay_once(c market.companies) returns void language plpgsql set search_path = '' as $$
declare total bigint; broke boolean; paid bigint; spare bigint := 0; h record; got bigint; funds bigint[]; -- carry: the part of a payout that didn't make a whole point yet
begin
  select coalesce(sum(((invested - fresh) * 5 / 100 + carry) / 100 * 100), 0) into total from (select invested, fresh, carry from market.holdings where company_id = c.id union all select invested, fresh, carry from market.parts where company_id = c.id) o;
  broke := total > 0 and total >= c.pot;
  paid := least(total, c.pot / 100 * 100);
  if broke then
    -- The last of the cash is shared out fairly, then the company is finished.
    select paid / 100 - sum(div(paid / 100 * (((invested - fresh) * 5 / 100 + carry) / 100 * 100)::numeric, total)) into spare
      from (select invested, fresh, carry from market.holdings where company_id = c.id union all select invested, fresh, carry from market.parts where company_id = c.id) o;
  end if;
  update market.companies set pot = pot - paid,
    status = case when broke then 'broke' else 'open' end,
    next_payout = case when broke then null else c.next_payout + market.every_ms(c.kind) end
    where id = c.id;
  for h in select user_id, ((invested - fresh) * 5 / 100 + carry) / 100 * 100 as due, fund_id from (select user_id, invested, fresh, carry, null::bigint as fund_id from market.holdings where company_id = c.id
      union all select null, invested, fresh, carry, fund_id from market.parts where company_id = c.id) o where (invested - fresh) * 5 / 100 + carry >= 100 order by invested desc, user_id, fund_id loop
    got := h.due; if broke then got := (div(paid / 100 * h.due::numeric, total)::bigint + case when spare > 0 then 1 else 0 end) * 100; spare := spare - 1; end if;
    if h.fund_id is null then perform market.move(h.user_id, got, c.ticker || ' payout');
    else update market.companies set pot = pot + got where id = h.fund_id; funds := funds || h.fund_id; end if;
  end loop;
  update market.holdings set carry = ((invested - fresh) * 5 / 100 + carry) % 100, fresh = 0 where company_id = c.id;
  update market.parts set carry = ((invested - fresh) * 5 / 100 + carry) % 100, fresh = 0 where company_id = c.id;
  if paid > 0 then perform market.record_price(c.id); end if;
  perform market.fund_invest(x) from unnest(funds) x; -- an index fund buys more stocks with its payouts
end $$;

/* Pays anything due, including rounds from while nobody was visiting. Every request runs this first. */
create or replace function market.tick() returns void language plpgsql set search_path = '' as $$
declare c market.companies;
begin
  if not exists (select 1 from market.companies where status = 'open' and next_payout <= market.now_ms()) then return; end if;
  perform market.lock();
  loop
    select * into c from market.companies where status = 'open' and next_payout <= market.now_ms() order by next_payout, id limit 1;
    exit when not found;
    perform market.pay_once(c);
  end loop;
  perform market.changed();
end $$;

-- ---------- trading ----------

create or replace function market.buy(who bigint, body jsonb) returns jsonb language plpgsql set search_path = '' as $$
declare amount bigint := market.cents(body, 'amount', 'Amount'); c market.companies; got bigint; first boolean;
begin
  c := market.live_company(market.whole(body, 'company'));
  perform market.need(c.status = 'open', c.ticker || ' is broke, so nobody can buy it.');
  perform market.need((select cash from market.users where id = who) >= amount, 'You don''t have enough cash.');
  perform market.need(c.kind <> 'index' or market.spot(c) > 0, 'All the stocks in ' || c.ticker || ' are broke, so nobody can buy it right now.');
  got := market.units_for(c, amount);
  perform market.need(got >= 100, 'That is too little to buy 0.01 of a share.');
  perform market.need(c.supply + got < 100000000000000, 'This company has too many shares out already.');
  first := c.supply = 0;
  update market.companies set supply = supply + got, pot = pot + amount,
    next_payout = case when first then market.now_ms() + market.every_ms(kind) else next_payout end
    where id = c.id;
  insert into market.holdings as h values (who, c.id, got, amount, case when first then 0 else amount end)
    on conflict (user_id, company_id) do update
    set units = h.units + excluded.units, invested = h.invested + excluded.invested, fresh = h.fresh + excluded.fresh;
  perform market.move(who, -amount, 'Bought ' || c.ticker);
  if c.kind = 'index' then if c.supply = 0 then perform market.fund_invest(c.id); else perform market.fund_add(c, got, amount); end if; end if;
  perform market.record_price(c.id);
  return jsonb_build_object('units', got);
end $$;

create or replace function market.sell(who bigint, body jsonb) returns jsonb language plpgsql set search_path = '' as $$
declare n bigint := market.whole(body, 'units'); c market.companies; h market.holdings; got bigint; keep bigint;
begin
  perform market.need(n > 0, 'Enter how many shares to sell.');
  c := market.live_company(market.whole(body, 'company'));
  perform market.need(c.status = 'open', c.ticker || ' is broke, so its shares can''t be sold.');
  select * into h from market.holdings where user_id = who and company_id = c.id;
  perform market.need(h.units >= n, 'You don''t have that many shares.');
  if h.units - n < 100 then n := h.units; end if; -- never leave less than 0.01 of a share behind
  got := market.cash_for(c, n);
  perform market.need(got > 0, 'Those shares are worth less than $1.');
  if c.kind = 'index' then got := market.fund_raise(c, n, got); perform market.need(got > 0, 'Those shares are worth less than $1.'); end if;
  update market.companies set supply = supply - n, pot = pot - got,
    next_payout = case when c.supply = n then null else next_payout end where id = c.id;
  if n = h.units then
    delete from market.holdings where user_id = who and company_id = c.id;
  else
    keep := div(h.invested::numeric * (h.units - n), h.units * 100::numeric) * 100;
    update market.holdings set units = units - n, invested = keep, fresh = greatest(0, h.fresh - (h.invested - keep))
      where user_id = who and company_id = c.id;
  end if;
  perform market.move(who, got, 'Sold ' || c.ticker);
  perform market.record_price(c.id);
  return jsonb_build_object('units', n, 'cash', got);
end $$;

-- ---------- sending money ----------

create or replace function market.send(who bigint, body jsonb) returns void language plpgsql set search_path = '' as $$
declare amount bigint := market.cents(body, 'amount', 'Amount');
  why text := market.clean(body ->> 'reason', 'The reason', 3, 300); target market.users; me market.users;
begin
  select * into target from market.users where lower(username) = lower(btrim(body ->> 'to'));
  perform market.need(target.id is not null and not target.frozen, 'No player has that name.', '404');
  perform market.need(target.id <> who, 'You can''t send money to yourself.');
  select * into me from market.users where id = who;
  perform market.need(me.cash >= amount, 'You don''t have enough cash.');
  insert into market.transfers (from_id, to_id, amount, reason, created_at) values (who, target.id, amount, why, market.now_ms());
  perform market.move(who, -amount, 'Sent to ' || target.username);
  perform market.move(target.id, amount, 'From ' || me.username);
end $$;

create or replace function market.decide(body jsonb) returns jsonb language plpgsql set search_path = '' as $$
declare t market.transfers;
begin
  select * into t from market.transfers where id = market.whole(body, 'id');
  perform market.need(t.id is not null, 'That transfer does not exist.', '404');
  perform market.need(t.status = 'pending', 'You already decided on that transfer.');
  if body -> 'approve' = 'true' then
    update market.transfers set status = 'approved' where id = t.id;
  elsif body -> 'approve' = 'false' then
    update market.transfers set status = 'disapproved', owed = amount / 100 * 100 where id = t.id;
    perform market.settle_debts(t.to_id);
  else
    perform market.need(false, 'Approve or disapprove?');
  end if;
  return (select jsonb_build_object('owed', owed) from market.transfers where id = t.id);
end $$;

-- ---------- running the market (owner only; checked in market.handle) ----------

create or replace function market.add_company(body jsonb) returns jsonb language plpgsql set search_path = '' as $$
declare new_id bigint; price bigint := market.cents(body, 'startPrice', 'The starting price');
  sign text := upper(btrim(coalesce(body ->> 'ticker', '')));
begin
  perform market.need(sign ~ '^[A-Z]{1,5}$', 'The ticker must be 1 to 5 letters.');
  perform market.need(body ->> 'kind' in ('stock', 'bond', 'index'), 'Pick stock, bond or index fund.');
  perform market.need(price <= 100000, 'The starting price can be at most $1,000.');
  perform market.need(not exists (select 1 from market.companies where ticker = sign and status <> 'closed'), 'That ticker is already used.');
  insert into market.companies (ticker, name, kind, about, founder, start_price, created_at) values (sign,
    market.clean(body ->> 'name', 'The name', 2, 40), body ->> 'kind',
    market.clean(body ->> 'about', 'The description', 0, 300),
    market.clean(body ->> 'founder', 'The founder', 0, 40), price, market.now_ms()) returning id into new_id;
  perform market.record_price(new_id);
  return jsonb_build_object('id', new_id);
end $$;

create or replace function market.edit_company(body jsonb) returns void language plpgsql set search_path = '' as $$
declare c market.companies := market.live_company(market.whole(body, 'id'));
begin
  update market.companies set name = market.clean(body ->> 'name', 'The name', 2, 40),
    about = market.clean(body ->> 'about', 'The description', 0, 300),
    founder = market.clean(body ->> 'founder', 'The founder', 0, 40) where id = c.id;
end $$;

/* Takes a company off the market and shares its cash out by shares owned. */
create or replace function market.close_company(body jsonb) returns void language plpgsql set search_path = '' as $$
declare c market.companies := market.live_company(market.whole(body, 'id')); h record; spare bigint; got bigint;
begin
  if c.kind = 'index' and c.supply > 0 then perform market.fund_raise(c, c.supply, market.cash_for(c, c.supply)); select * into c from market.companies where id = c.id; end if;
  select c.pot / 100 - coalesce(sum(div((c.pot / 100)::numeric * units, c.supply)), 0) into spare from (select units from market.holdings where company_id = c.id union all select units from market.parts where company_id = c.id) o;
  update market.companies set pot = case when c.supply > 0 then pot % 100 else pot end, supply = 0, status = 'closed', next_payout = null where id = c.id;
  for h in with a as (delete from market.holdings where company_id = c.id returning user_id, null::bigint as fund_id, units), b as (delete from market.parts where company_id = c.id returning null::bigint as user_id, fund_id, units) select * from a union all select * from b loop
    got := (div((c.pot / 100)::numeric * h.units, c.supply)::bigint + case when spare > 0 then 1 else 0 end) * 100; spare := spare - 1;
    if h.fund_id is null then perform market.move(h.user_id, got, c.ticker || ' closed'); else update market.companies set pot = pot + got where id = h.fund_id; perform market.fund_invest(h.fund_id); end if;
  end loop;
end $$;

create or replace function market.set_frozen(body jsonb) returns void language plpgsql set search_path = '' as $$
declare u market.users; stop boolean := coalesce(body -> 'frozen' = 'true', false);
begin
  select * into u from market.users where id = market.whole(body, 'user');
  perform market.need(u.id is not null, 'No such player.', '404');
  perform market.need(not u.is_admin, 'You can''t freeze your own account.');
  update market.users set frozen = stop where id = u.id;
  if stop then delete from market.sessions where user_id = u.id; end if;
end $$;

-- ---------- chat ----------

create or replace function market.post(chat bigint, by_owner boolean, words text) returns void language plpgsql set search_path = '' as $$
begin
  perform market.need(exists (select 1 from market.users where id = chat), 'No such player.', '404');
  insert into market.messages (thread, from_admin, body, at) values (chat, by_owner, market.clean(words, 'Your message', 1, 1000), market.now_ms());
end $$;

create or replace function market.read_thread(chat bigint, by_owner boolean) returns jsonb language plpgsql set search_path = '' as $$
declare newest bigint;
begin
  select max(id) into newest from market.messages where thread = chat;
  if by_owner then
    update market.users set admin_seen_message = newest where id = chat and admin_seen_message < newest;
  else
    update market.users set seen_message = newest where id = chat and seen_message < newest;
  end if;
  return (select coalesce(jsonb_agg(to_jsonb(m) order by m.id), '[]') from
    (select id, from_admin, body, at from market.messages where thread = chat order by id desc limit 200) m);
end $$;

-- ---------- what each person may see ----------

create or replace function market.audit() returns jsonb language sql stable set search_path = '' as $$
  select jsonb_build_object('cash', cash, 'pots', pots, 'joined', joined, 'ok', cash + pots = joined) from (select
    (select coalesce(sum(cash), 0) from market.users) as cash,
    (select coalesce(sum(pot), 0) from market.companies) as pots,
    (select count(*) * 100000 from market.users) + (select coalesce(sum(amount), 0) from market.grants) as joined) a
$$;

create or replace function market.admin_state() returns jsonb language sql stable set search_path = '' as $$
  select jsonb_build_object(
    'audit', market.audit(),
    'users', (select jsonb_agg(to_jsonb(x) order by x.id) from (
      select u.id, u.username, u.cash, u.is_admin, u.frozen, u.created_at,
        (select count(*) from market.messages m where m.thread = u.id and not m.from_admin and m.id > u.admin_seen_message) as unread,
        (select coalesce(max(m.id), 0) from market.messages m where m.thread = u.id) as last_message
      from market.users u) x),
    'transfers', (select coalesce(jsonb_agg(to_jsonb(x) order by (x.status = 'pending') desc, x.id desc), '[]') from (
      select t.id, t.amount, t.reason, t.status, t.owed, t.created_at,
        market.username_of(t.from_id) as from_name, market.username_of(t.to_id) as to_name
      from market.transfers t order by (t.status = 'pending') desc, t.id desc limit 200) x))
$$;

create or replace function market.state_for(me market.users, seen bigint) returns jsonb language plpgsql set search_path = '' as $$
declare v bigint; out jsonb;
begin
  -- Read the version first: if something changes meanwhile, the next look picks it up.
  select n into v from market.version;
  if seen = v then return jsonb_build_object('now', market.now_ms(), 'same', true); end if;
  select jsonb_build_object(
    'now', market.now_ms(),
    'version', v,
    'me', jsonb_build_object('id', me.id, 'username', me.username, 'isAdmin', me.is_admin,
      'cash', (select cash from market.users where id = me.id)),
    'companies', (select coalesce(jsonb_agg(to_jsonb(c) || jsonb_build_object(
        'price', market.spot(c), 'value', case when c.kind = 'index' then (market.fund_sum(c)).flat end, 'bend', case when c.kind = 'index' then (market.fund_sum(c)).bend end,
        'inside', case when c.kind = 'index' then (select coalesce(jsonb_agg(jsonb_build_object('ticker', k.ticker, 'name', k.name, 'units', p.units, 'worth', round(market.spot(k) * p.units / 10000)) order by market.spot(k) * p.units desc, k.id), '[]') from market.parts p join market.companies k on k.id = p.company_id where p.fund_id = c.id) end,
        'history', (select coalesce(jsonb_agg(jsonb_build_array(p.at, round(p.price::numeric, 2)) order by p.id), '[]')
          from (select * from market.prices where company_id = c.id order by id desc limit 80) p)
      ) order by c.id), '[]') from market.companies c where c.status <> 'closed'),
    'holdings', (select coalesce(jsonb_agg(jsonb_build_object('company_id', h.company_id, 'units', h.units,
        'invested', h.invested, 'fresh', h.fresh, 'worth', market.cash_for(c, h.units)) order by h.company_id), '[]')
      from market.holdings h join market.companies c on c.id = h.company_id where h.user_id = me.id),
    'owed', (select coalesce(sum(owed), 0) from market.transfers where to_id = me.id),
    'transfers', (select coalesce(jsonb_agg(to_jsonb(x) order by x.id desc), '[]') from (
      select t.id, t.amount, t.reason, t.status, t.owed, t.created_at, t.from_id = me.id as sent,
        market.username_of(t.from_id) as from_name, market.username_of(t.to_id) as to_name
      from market.transfers t where t.from_id = me.id or t.to_id = me.id order by t.id desc limit 50) x),
    'ledger', (select coalesce(jsonb_agg(to_jsonb(x) order by x.id desc), '[]') from (
      select id, at, amount, note from market.ledger where user_id = me.id order by id desc limit 50) x),
    'players', (select coalesce(jsonb_agg(username order by lower(username)), '[]') from market.users where not frozen and id <> me.id),
    'unread', (select count(*) from market.messages where thread = me.id and from_admin and id > me.seen_message)
  ) into out;
  if me.is_admin then out := out || jsonb_build_object('admin', market.admin_state()); end if;
  return out;
end $$;

-- ---------- the way in ----------

create or replace function market.handle(action text, body jsonb, token text) returns jsonb language plpgsql set search_path = '' as $$
declare me market.users; out jsonb := '{}';
begin
  select u.* into me from market.sessions s join market.users u on u.id = s.user_id
    where s.token_hash = market.sha(coalesce(token, '')) and s.expires > market.now_ms() and not u.frozen;
  perform market.need(me.id is not null, 'Open Pixel Market from Twaxitivity.', '401');
  perform market.need(action not like 'admin/%' or me.is_admin, 'Only the owner can do that.', '403');
  perform market.tick();

  -- These change nothing that other people can see.
  case action
    when 'state' then return market.state_for(me, market.whole(body, 'seen'));
    when 'chat' then return market.read_thread(me.id, false);
    when 'admin/thread' then return market.read_thread(market.whole(body, 'user'), true);
    else null;
  end case;

  perform market.lock();
  case action
    when 'buy' then out := market.buy(me.id, body);
    when 'sell' then out := market.sell(me.id, body);
    when 'send' then perform market.send(me.id, body);
    when 'chat/send' then perform market.post(me.id, false, body ->> 'text');
    when 'admin/reply' then perform market.post(market.whole(body, 'user'), true, body ->> 'text');
    when 'admin/decide' then out := market.decide(body);
    when 'admin/add' then out := market.add_company(body);
    when 'admin/edit' then perform market.edit_company(body);
    when 'admin/close' then perform market.close_company(body);
    when 'admin/freeze' then perform market.set_frozen(body);
    else perform market.need(false, 'Not found.', '404');
  end case;
  perform market.changed();
  return out;
end $$;

create or replace function public.pixel_market(action text, body jsonb default '{}', token text default null)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
  ok boolean := true;
begin
  if jsonb_typeof(body) is distinct from 'object' or length(body::text) > 20000 then
    return jsonb_build_object('error', 'Bad request.', 'status', 400);
  end if;
  -- Counted out here so a failed try still counts.
  if action = 'chat/send' then
    ok := market.within_limit(action || ':' || market.sha(coalesce(token, '')), 20, 60000);
  end if;
  if not ok then
    return jsonb_build_object('error', 'Too many tries. Wait a few minutes and try again.', 'status', 429);
  end if;
  begin
    return market.handle(action, body, token);
  exception when others then
    if sqlstate like 'PM%' then return jsonb_build_object('error', sqlerrm, 'status', substr(sqlstate, 3)::int); end if;
    raise warning 'pixel_market % failed: % %', action, sqlstate, sqlerrm;
    return jsonb_build_object('error', 'Something broke on the server. Try again.', 'status', 500);
  end;
end $$;

revoke all on all tables in schema market from public, anon, authenticated;
revoke all on all functions in schema market from public, anon, authenticated;
revoke all on function public.pixel_market(text, jsonb, text) from public;
grant usage on schema public to anon;
grant execute on function public.pixel_market(text, jsonb, text) to anon;
notify pgrst, 'reload schema';


-- ====================================================================
-- Twaxitivity
-- ====================================================================

create schema if not exists twax;
revoke all on schema twax from public, anon;

create table if not exists twax.settings (key text primary key, value text not null);
update twax.settings set value = '700' where key = 'ad_price' and value = '300' and not exists (select 1 from twax.settings where key = 'ad_hours'); delete from twax.settings where key = 'ad_days'; -- Ads used to be 300 points for 3 days.
insert into twax.settings values ('owner_code', upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 12))), ('join_code', ''), ('call_approval', 'off'), ('game_cost', '500'), ('buy_email', ''), ('resend_key', ''), ('mail_from', ''), ('gmail_url', ''), ('gmail_secret', replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '')), ('thirds_max', '6400'), ('play_cap', '1000'), ('email_domain', ''), ('confirm_email', 'on'), ('casino', 'on'), ('casino_max', '200'), ('casino_loss', '1000'), ('vidz', 'on'), ('ad_price', '700'), ('ad_hours', '10') on conflict do nothing;
update twax.settings set value = '' where key = 'email_domain'; -- Any email can sign up. People confirm it with a code.
update twax.settings set value = '' where key = 'resend_key' and value like 'xkeysib-%'; -- Only Resend keys are used.
delete from twax.settings where key = 'ai_daily';
insert into twax.settings values ('setup_version', '29') on conflict (key) do update set value = excluded.value; -- Raise it with NEED in docs/behind.js when this file changes, so the owner is told.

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
-- A profile picture is a letter, an emoji or an uploaded picture. pic changes with every upload, so browsers know when to fetch it again.
alter table twax.users add column if not exists emoji text check (length(emoji) between 1 and 8), add column if not exists pic int not null default 0;
create table if not exists twax.pics (who uuid primary key references twax.users on delete cascade, data text not null check (length(data) <= 60000));
alter table twax.users add column if not exists bio text not null default '' check (length(bio) <= 300);
alter table market.users add column if not exists twax uuid unique references twax.users on delete set null;
-- OG: a member who earns more, can see emails and can ask for a ban. Not staff.
alter table twax.users drop constraint if exists users_role_check;
alter table twax.users add constraint users_role_check check (role in ('member', 'og', 'admin', 'head_admin', 'owner'));
-- What each person wants emails about. mail_code lets the link in an email turn them all off.
alter table twax.users add column if not exists far timestamptz; -- Last seen without a live connection, such as behind a filter.
alter table twax.users add column if not exists seen timestamptz, add column if not exists mail_dm boolean not null default true, add column if not exists mail_thirds boolean not null default true, add column if not exists mail_code uuid not null default gen_random_uuid();
create table if not exists twax.mails (id bigint generated always as identity primary key, who uuid references twax.users on delete cascade, kind text not null, about uuid, at timestamptz not null default now(), req bigint);
create index if not exists mails_at on twax.mails (at);
create index if not exists mails_who on twax.mails (who, kind, at desc);
-- Points earned by playing, in the 24 hours that began at start.
create table if not exists twax.earned (who uuid primary key references twax.users on delete cascade, start timestamptz not null default now(), total int not null default 0, last timestamptz not null default now());
create table if not exists twax.confirms (who uuid primary key references auth.users on delete cascade, email text not null, hash text not null, sent timestamptz not null default now(), tries int not null default 0, ok boolean not null default false, req bigint);
create table if not exists twax.code_sends (who uuid not null, at timestamptz not null default now());
create table if not exists twax.daily (who uuid primary key references twax.users on delete cascade, last timestamptz not null, streak int not null, claims int not null default 1);
alter table twax.daily add column if not exists told timestamptz; -- The claim this person was last emailed about.
create table if not exists twax.attended (who uuid references twax.users on delete cascade, event bigint, at timestamptz not null default now(), primary key (who, event));
create unique index if not exists users_name on twax.users (lower(name));
create unique index if not exists one_owner on twax.users (role) where role = 'owner';

create table if not exists twax.channels (id bigint generated always as identity primary key, name text not null unique check (length(name) between 1 and 24), kind text not null check (kind in ('text', 'call')), about text not null default '', pos int not null default 100);
-- access: 0 everyone, 1 admins and up, 2 head admins and up. Whoever made a channel, and the site owner, can always open it.
do $$ begin if not exists (select 1 from information_schema.columns where table_schema = 'twax' and table_name = 'channels' and column_name = 'access') then
  alter table twax.channels add column access int not null default 0 check (access between 0 and 2), add column owner uuid references twax.users on delete set null;
  if exists (select 1 from information_schema.columns where table_schema = 'twax' and table_name = 'channels' and column_name = 'staff_only') then update twax.channels set access = 1 where staff_only; alter table twax.channels drop column staff_only; else update twax.settings set value = 'off' where key = 'call_approval'; end if; end if; end $$;
insert into twax.channels (name, kind, about, pos)
  select v.* from (values ('everyone', 'text', 'The big chat. Say hi!', 1), ('games', 'text', 'Find people to play with', 2), ('creations', 'text', 'Show off games you made', 3), ('help', 'text', 'Ask anything about the site', 4), ('Hangout', 'call', '', 10), ('Game night', 'call', '', 11)) v
  where not exists (select 1 from twax.channels);

-- Purchases are posted here. Only admins and up can see it.
insert into twax.channels (name, kind, about, pos, access) select 'admins', 'text', 'Staff only. Shop purchases show up here.', 5, 1 where not exists (select 1 from twax.settings where key = 'admin_chat') on conflict (name) do nothing;
update twax.channels set access = 1 where name = 'admins' and access = 0 and not exists (select 1 from twax.settings where key = 'admin_chat'); -- Never post purchases in an open chat.
insert into twax.settings select 'admin_chat', id::text from twax.channels where name = 'admins' on conflict do nothing;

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
-- Private messages. lo is always the smaller id, so each pair of people has one conversation.
create table if not exists twax.dms (id bigint generated always as identity primary key, lo uuid not null references twax.users on delete cascade, hi uuid not null references twax.users on delete cascade, author uuid not null references twax.users on delete cascade, body text not null check (length(body) <= 1000), at timestamptz not null default now(), deleted boolean not null default false, check (lo < hi));
create index if not exists dms_pair on twax.dms (lo, hi, id desc);
create index if not exists dms_hi on twax.dms (hi, id desc);
create index if not exists dms_author on twax.dms (author, at desc);
create table if not exists twax.dm_read (who uuid references twax.users on delete cascade, other uuid references twax.users on delete cascade, last bigint not null, primary key (who, other));
create table if not exists twax.invites (who uuid references twax.users on delete cascade, other uuid references twax.users on delete cascade, channel bigint not null references twax.channels on delete cascade, at timestamptz not null default now(), primary key (who, other));
create table if not exists twax.blocks (who uuid references twax.users on delete cascade, blocked uuid references twax.users on delete cascade, primary key (who, blocked));

-- The shop. Orders keep the name and price, so deleting an item never changes what someone bought.
create table if not exists twax.items (id bigint generated always as identity primary key, name text not null check (length(name) between 1 and 60), about text not null default '' check (length(about) <= 300), icon text not null default '🎁' check (length(icon) <= 8), image text check (image ~ '^https://[^\s"''<>]+$'), price int not null check (price between 1 and 1000000), stock int check (stock >= 0), deleted boolean not null default false, at timestamptz not null default now());
create table if not exists twax.orders (id bigint generated always as identity primary key, who uuid not null references twax.users on delete cascade, item bigint references twax.items on delete set null, name text not null, price int not null, note text not null default '', at timestamptz not null default now(), status text not null default 'new' check (status in ('new', 'done', 'refunded')), mail bigint);

-- One check of a game's link. page and io are web requests the database makes.
create table if not exists twax.checks (id bigint generated always as identity primary key, who uuid not null references twax.users on delete cascade, url text not null, at timestamptz not null default now(), page bigint, io1 bigint, io2 bigint, tries int not null default 1, used boolean not null default false);

alter table twax.games add column if not exists updated timestamptz, add column if not exists news text, add column if not exists old_html text; -- old_html is the version before the last update
alter table twax.games add column if not exists code text check (length(code) <= 600000); -- Pasted code for a game added by link. It is played instead of the link.
alter table twax.games add column if not exists pic int not null default 0; -- Goes up with every new uploaded picture. 0 means none.
create table if not exists twax.game_pics (game uuid primary key references twax.games on delete cascade, data text not null check (length(data) <= 60000));
revoke all on twax.game_pics from public, anon, authenticated;
create unique index if not exists games_url on twax.games (url);
update twax.games set removed = true, published = false where url = 'https://rearc33-afk.github.io/pixel-market/' and author is null; -- Pixel Market has its own tab now.
insert into twax.games (title, about, url, image, save_keys, published) values
  ('Lightfinger', 'First-person stealth heists. Case the store, mask up, crack the safe and get to the van, alone or with a crew.', 'https://rearc33-afk.github.io/light-finger/', 'img/lightfinger.jpg', '{lightfinger.save.v1}', true)
  on conflict do nothing;

-- Games that come with Twaxitivity. They live in docs/play and pay points.
alter table twax.games add column if not exists pays boolean not null default false;
-- Whether the maker already paid to publish. Games that were out before this count as paid.
do $$ begin if not exists (select 1 from information_schema.columns where table_schema = 'twax' and table_name = 'games' and column_name = 'paid') then alter table twax.games add column paid boolean not null default false; update twax.games set paid = true where published; end if; end $$;
insert into twax.games (title, about, url, image, published, pays) values
  ('Car Slingers', 'Pick a car in the lobby, walk through the gate and throw it at people. 41 cars, each with its own power: 19 unlock with car points and 20 with achievements. Watch out for car rain. Pays 2 points a hit.', 'https://rearc33-afk.github.io/twaxitivity/play/cars.html', 'img/cars.jpg', true, true),
  ('Skyline Obby', '75 stages across five worlds: 25 easy, 25 medium and 25 hard, with 25 kinds of obstacles. Your stage is saved. Pays 5, 10 or 20 points a stage and 100 for finishing.', 'https://rearc33-afk.github.io/twaxitivity/play/obby.html', 'img/obby.jpg', true, true),
  ('Block Duel', 'One against one with a sword, a bow, warp pearls and a stack of blocks, in three arenas. First to 5 wins. Pays 5 points a knockout and 40 for beating a real player.', 'https://rearc33-afk.github.io/twaxitivity/play/duel.html', 'img/duel.jpg', true, true),
  ('Sky Strike', 'Fly a fighter jet. Shoot down enemy jets, dodge missiles, bomb anti-air guns and pick an upgrade after every wave. Pays 2 to 5 points a target and more for each wave.', 'https://rearc33-afk.github.io/twaxitivity/play/jets.html', 'img/jets.jpg', true, true),
  ('Corner Store', 'Run your own shop. Drive to the suppliers, stock your shelves, serve customers, add shelves and hire workers. Pays 10 to 40 points a day.', 'https://rearc33-afk.github.io/twaxitivity/play/store.html', 'img/store.jpg', true, true),
  ('Drip Kart', 'Kart racing with drifting, rockets and oil slicks. Three tracks, seven rivals. Pays 4 to 30 points a race.', 'https://rearc33-afk.github.io/twaxitivity/play/kart.html', 'img/kart.jpg', true, true),
  ('Drip Defense', 'Blobs are after Drip. Build and upgrade towers beside the path and hold out for 30 waves on three maps. Pays 3 to 10 points a wave.', 'https://rearc33-afk.github.io/twaxitivity/play/defense.html', 'img/defense.jpg', true, true),
  ('Cloud Machine', 'A water puzzle about fractions, made by the owner of Twaxitivity. Open and close gates until the water matches the target. 12 lessons, plus a builder for your own machines. Pays 10 points a lesson and 40 for finishing them all.', 'https://rearc33-afk.github.io/twaxitivity/play/cloud.html', 'img/cloud.jpg', true, true),
  ('Paint Panic', 'Run to paint the floor and cover more of it than anyone else before time runs out. Grab power-ups and splat people with paint bombs. Play with friends, and bots fill in. Pays 5 to 50 points a round.', 'https://rearc33-afk.github.io/twaxitivity/play/paint.html', 'img/paint.jpg', true, true),
  ('Bomb Tag', 'Someone has a bomb. Tag another player to get rid of it before it goes off. Last one standing wins. Play with friends, and bots fill in. Pays 3 points a blast you survive and 20 for winning.', 'https://rearc33-afk.github.io/twaxitivity/play/bomb.html', 'img/bomb.jpg', true, true),
  ('Disaster Island', 'Floods, meteors, tornadoes, earthquakes and more. Work out where to go and survive 45 seconds together on three islands. Pays 12 to 20 points when you survive.', 'https://rearc33-afk.github.io/twaxitivity/play/disaster.html', 'img/disaster.jpg', true, true),
  ('Drip Golf', 'Twelve holes of mini golf with windmills, portals, ice and bumpers. Pays 4 to 20 points a hole and 25 for finishing.', 'https://rearc33-afk.github.io/twaxitivity/play/golf.html', 'img/golf.jpg', true, true),
  ('Deep Catch', 'A fishing game with 25 kinds of fish in five places. Sell your catch, buy better gear and work your way down to The Deep. Pays 8 to 28 points for each new fish.', 'https://rearc33-afk.github.io/twaxitivity/play/fish.html', 'img/fish.jpg', true, true),
  ('Space Suspects', 'Someone on this space station is an impostor. Make a lobby, share the code with 4 to 10 friends, do your tasks, call meetings and vote out whoever did it. Real players only. Pays 3 points a task and 25 for winning.', 'https://rearc33-afk.github.io/twaxitivity/play/suspects.html', 'img/suspects.jpg', true, true),
  ('Snowfall Post', 'You are a cat with a mail van. Drive through a snowy little valley and carry packages to your neighbors before the northern lights come out. No rush, just warm windows, a soft radio and slippery roads. Pays 4 points a package and 15 for finishing the day.', 'https://rearc33-afk.github.io/twaxitivity/play/post.html', 'img/post.jpg', true, true),
  ('Twaxillion', 'Seven questions, 25 seconds each. Any right answer counts, but the rarer it is, the deeper you dive. A new dive every day, practice whenever you want, and lobbies with codes for up to 16 friends. Pays 5 to 40 points for the daily dive.', 'https://rearc33-afk.github.io/twaxitivity/play/twaxillion.html', 'img/twaxillion.jpg', true, true),
  ('Heros Legacy', 'A quiet island with big sunsets. Take quests, fight with combos, dodges and big moves, clear six dungeons and work your way from a rusty sword to muskets. Or ride out, sit down and watch the sky. Around 3 hours, or 20 minutes if you are really good. Pays 3 points a quest, 15 a dungeon and 60 for the ending.', 'https://rearc33-afk.github.io/twaxitivity/play/legacy.html', 'img/legacy.jpg', true, true),
  ('Swarm Night', 'You walk, your weapons fight by themselves. Pick up gems, choose upgrades, evolve ten weapons and survive 15 minutes until dawn against four bosses. Six heroes, three places and a camp shop that makes you stronger every night. Pays 2 points a minute and 30 for reaching dawn.', 'https://rearc33-afk.github.io/twaxitivity/play/swarm.html', 'img/swarm.jpg', true, true),
  ('Deep Drill', 'Dig for ore, fly back up before the fuel runs out, sell it and build a better drill. Gas, lava and twelve lost treasures wait on the way down to the Core, 900 meters below. Pays points for selling ore, goals and treasures, and 60 for the Core.', 'https://rearc33-afk.github.io/twaxitivity/play/drill.html', 'img/drill.jpg', true, true),
  ('Castle Line', 'Tower defense with five maps, three difficulties and 30 waves each. Eight towers with two ways to finish each one, a meteor, a freeze and a research tree. Play it upright or sideways. Pays 3 points every 5 waves and 15 to 45 for saving a castle.', 'https://rearc33-afk.github.io/twaxitivity/play/castle.html', 'img/castle.jpg', true, true),
  ('Burger Rush', 'Stack burgers, watch the stoves and keep the guests happy. Five kitchens with ten days each, critics, rush hours and eight upgrades. Finish day 5 to open the next kitchen. Pays 2 to 7 points a day.', 'https://rearc33-afk.github.io/twaxitivity/play/burger.html', 'img/burger.jpg', true, true),
  ('Beat Drop', 'A rhythm game with 15 songs and four difficulties. Hit the notes when they reach the line and hold the long ones. Plus a brand new Song of the Day, every day. Pays 3 to 20 points a song and more for the Song of the Day.', 'https://rearc33-afk.github.io/twaxitivity/play/beat.html', 'img/beat.jpg', true, true),
  ('Ink & Steel', 'A card adventure inside a living book. Pick one of three heroes, build your deck from over 50 cards and 18 relics, and choose your path through three chapters to The Author. Pays points for every fight, 12 for a boss and 40 or more for winning.', 'https://rearc33-afk.github.io/twaxitivity/play/ink.html', 'img/ink.jpg', true, true),
  ('Metro Mind', 'A city grows and everyone wants to go somewhere. Draw subway lines, add trains and tunnels, and keep the stations from getting too full. Four cities and a new City of the Day. Pays up to 45 points a game and 20 for reaching the goal of a city.', 'https://rearc33-afk.github.io/twaxitivity/play/metro.html', 'img/metro.jpg', true, true),
  ('Sunny Acres', 'Your own little farm. Grow 14 crops through four seasons, raise animals, cook, fill orders, win the fair and save up to light the old lighthouse again. Pays points for levels, goals, orders and ribbons, and 60 for the lighthouse.', 'https://rearc33-afk.github.io/twaxitivity/play/acres.html', 'img/acres.jpg', true, true),
  ('Beam Lab', 'Turn mirrors until every crystal glows. 90 laser puzzles with splitters, colors, filters and portals, plus a new puzzle every day. Pays 2 to 10 points a level and 11 to 20 for the daily puzzle.', 'https://rearc33-afk.github.io/twaxitivity/play/beam.html', 'img/beam.jpg', true, true),
  ('Goal Rush', '3D football with no rules. Three minutes, first to five, four arenas. Fill your fire shot and knock everyone over. Play with friends, and bots fill in. Pays 3 points a goal, 12 for winning and 4 for playing.', 'https://rearc33-afk.github.io/twaxitivity/play/goal.html', 'img/goal.jpg', true, true),
  ('Afermitive', 'Work at a law firm. Defend clients in court, take liars to trial as a prosecutor, or check house sales as a real estate lawyer. Read the papers, find the two lines that can''t both be true, shout objection, and rise from Intern to Name Partner. With a 15 day story, and an office to fill with nice things. Pays 5 points a file, 15 a won trial, 20 a promotion and 60 for the story.', 'https://rearc33-afk.github.io/twaxitivity/play/afermitive.html', 'img/afermitive.jpg', true, true),
  ('Farmers Market', 'Your own garden in a market town. Buy seeds before they sell out, plant them anywhere on your soil, and sell what you harvest. Plants keep growing while you are away. Rain, frost, lightning and moonlight change your fruits, and pets help out. Visit your neighbors and give them fruit. Pays 3 points for every new kind of plant, 5 for a hatched egg, and 10 to 55 when your sales pass a goal.', 'https://rearc33-afk.github.io/twaxitivity/play/market.html', 'img/market.jpg', true, true),
  ('Stickman Battlegrounds', 'Stickmen fight in a paper city that breaks. Six fighters with four moves each: chain your combo, dodge, block, and fill your ultimate to unlock four huge moves. Everyone online is in the same open arena with four NPCs, and you can ask any person or NPC for a 1v1. Pays 1 point for knocking out an NPC, 5 for a real player and 10 for every five in a row.', 'https://rearc33-afk.github.io/twaxitivity/play/stick.html', 'img/stick.jpg', true, true),
  ('Ski Resort Tycoon', 'Build your own ski resort by placing everything yourself: over 45 buildings, lifts and decorations, and ski runs you draw down the mountain. Balance power, tickets, food, beds and fun so more guests come. Then ride up and ski down with jumps and tricks. Other players build right next to you. Pays 3 points a ski run and 10 to 75 for guest goals.', 'https://rearc33-afk.github.io/twaxitivity/play/ski.html', 'img/ski.jpg', true, true)
  on conflict do nothing;

-- New descriptions, unless the owner already wrote their own.
update twax.games g set about = v.fresh, updated = now(), news = v.news from (values
  ('legacy', 'A quiet island with big sunsets. Take quests, fight monsters in turns, clear six dungeons and work your way from a rusty sword to muskets. Or ride out, sit down and watch the sky. Around 4 hours, or 20 minutes if you are really good. Pays 3 points a quest, 15 a dungeon and 60 for the ending.', 'A quiet island with big sunsets. Take quests, fight with combos, dodges and big moves, clear six dungeons and work your way from a rusty sword to muskets. Or ride out, sit down and watch the sky. Around 3 hours, or 20 minutes if you are really good. Pays 3 points a quest, 15 a dungeon and 60 for the ending.', 'Fights are live now: combos, dodges, moves with cooldowns, and friends hit the same monsters as you.'),
  ('legacy', 'A quiet island with big sunsets. Take quests, fight with combos, dodges and big moves, clear six dungeons and work your way from a rusty sword to muskets. Or ride out, sit down and watch the sky. Around 3 hours, or 20 minutes if you are really good. Pays 3 points a quest, 15 a dungeon and 60 for the ending.', 'A quiet island with big sunsets. Take quests, fight with combos, dodges and big moves, clear six dungeons and work your way from a rusty sword to muskets. Or ride out, sit down and watch the sky. Fight real people in the PVP arena, where everyone is equally strong. Around 3 hours, or 20 minutes if you are really good. Pays 3 points a quest, 15 a dungeon and 60 for the ending.', 'A PVP arena, and much tougher monsters'),
  ('afermitive', 'Work at a law firm. Defend clients in court, take liars to trial as a prosecutor, or check house sales as a real estate lawyer. Read the papers, find the two lines that can''t both be true, shout objection, and rise from Intern to Name Partner. With a 15 day story, and an office to fill with nice things. Pays 5 points a file, 15 a won trial, 20 a promotion and 60 for the story.', 'Work at a law firm as a defense lawyer, a prosecutor or a real estate lawyer. On your office computer you message clients and witnesses, order records and find the two lines that can''t both be true. Half of the cases settle. The others end in court, where you show your evidence. With a 15 day story. Pays 5 points a file, 10 a good settlement, 15 a won trial, 20 a promotion and 60 for the story.', 'Most of the work is on your computer now, and half of the cases settle'),
  ('cars', 'Pick a car in the lobby, walk through the gate and throw it at people. Every car has its own power: drive some, and go back in time with another. Pays 2 points a hit.', 'Pick a car in the lobby, walk through the gate and throw it at people. Drive some, go back in time with another, and watch out for car rain. Pays 2 points a hit.', 'Car rain, moon gravity, giant cars and gold rushes'),
  ('cars', 'Pick a car in the lobby, walk through the gate and throw it at people. Drive some, go back in time with another, and watch out for car rain. Pays 2 points a hit.', 'Pick a car in the lobby, walk through the gate and throw it at people. 41 cars, each with its own power: 19 unlock with car points and 20 with achievements. Watch out for car rain. Pays 2 points a hit.', '28 new cars: 8 for car points and 20 you get with achievements'),
  ('obby', '75 stages in the clouds: 25 easy, 25 medium and 25 hard. Your stage is saved. Pays 5, 10 or 20 points a stage and 100 for finishing.', '75 stages across five worlds: 25 easy, 25 medium and 25 hard, with 25 kinds of obstacles. Your stage is saved. Pays 5, 10 or 20 points a stage and 100 for finishing.', 'Rebuilt: 25 kinds of stages, five worlds and a gauntlet every 25 stages'),
  ('duel', 'One against one with a sword, a bow and a stack of blocks. First to 5 wins. Pays 5 points a knockout and 40 for beating a real player.', 'One against one with a sword, a bow, warp pearls and a stack of blocks, in three arenas. First to 5 wins. Pays 5 points a knockout and 40 for beating a real player.', 'Three arenas and warp pearls'),
  ('duel', 'One against one with a sword, a bow, warp pearls and a stack of blocks, in three arenas. First to 5 wins. Pays 5 points a knockout and 40 for beating a real player.', 'One against one with a sword, a bow, warp pearls and blocks. Fight real people, three bots or a trainer who tells you how to get better. Or join an open Hunger Games lobby: find chests, stay inside the circle and be the last one standing. Pays 5 points a knockout and 40 for beating real players.', 'Hunger Games, a trainer, and easy and hard bots'),
  ('jets', 'Fly a fighter jet. Shoot down enemy jets, dodge missiles and bomb anti-air guns, wave after wave. Pays 2 to 5 points a target and more for each wave.', 'Fly a fighter jet. Shoot down enemy jets, dodge missiles, bomb anti-air guns and pick an upgrade after every wave. Pays 2 to 5 points a target and more for each wave.', 'Upgrades after every wave, wingmen, night and storms')) as v(k, was, fresh, news)
  where g.author is null and g.url = 'https://rearc33-afk.github.io/twaxitivity/play/' || v.k || '.html' and g.about = v.was;
update twax.games set about = '150 stages across five worlds: 50 easy, 50 medium and 50 hard. Climb trusses and beat mixes of 28 kinds of obstacles. Your stage is saved. Pays 5, 10 or 20 points a stage and 100 for finishing.', updated = now(), news = '75 more stages, trusses to climb, and no two stages the same'
  where author is null and url = 'https://rearc33-afk.github.io/twaxitivity/play/obby.html' and about = '75 stages across five worlds: 25 easy, 25 medium and 25 hard, with 25 kinds of obstacles. Your stage is saved. Pays 5, 10 or 20 points a stage and 100 for finishing.';

create table if not exists twax.saves (who uuid references twax.users on delete cascade, game uuid references twax.games on delete cascade, data jsonb not null, at timestamptz not null default now(), primary key (who, game));
create table if not exists twax.plays (who uuid references twax.users on delete cascade, game uuid references twax.games on delete cascade, times int not null default 1, last timestamptz not null default now(), primary key (who, game));
create table if not exists twax.requests (id bigint generated always as identity primary key, target uuid not null references twax.users on delete cascade, by_who uuid not null references twax.users on delete cascade, kind text not null check (kind in ('ban', 'report')), reason text not null check (length(reason) between 3 and 300), at timestamptz not null default now(), status text not null default 'open' check (status in ('open', 'accepted', 'declined')), decided_by uuid references twax.users on delete set null);
create table if not exists twax.calls (who uuid primary key references twax.users on delete cascade, channel bigint not null references twax.channels on delete cascade, seen timestamptz not null default now());
create table if not exists twax.kicks (who uuid references twax.users on delete cascade, channel bigint references twax.channels on delete cascade, until timestamptz not null, primary key (who, channel));
drop table if exists twax.ai_use;
create table if not exists twax.log (id bigint generated always as identity primary key, at timestamptz not null default now(), who text not null, did text not null);
create table if not exists twax.events (id bigint generated always as identity primary key, title text not null check (length(title) between 1 and 60), about text not null default '' check (length(about) <= 300), channel bigint not null references twax.channels on delete cascade, starts timestamptz not null, mins int not null check (mins between 5 and 720), by_who uuid not null references twax.users on delete cascade, told int not null default 0);
create table if not exists twax.answers (event bigint references twax.events on delete cascade, who uuid references twax.users on delete cascade, going boolean not null, primary key (event, who));
revoke all on all tables in schema twax from public, anon, authenticated;

create or replace function twax.need(ok boolean, message text) returns void language plpgsql immutable set search_path = '' as $$ begin if ok is not true then raise exception '%', message using errcode = 'P0001'; end if; end $$;
create or replace function twax.rank(role text) returns int language sql immutable set search_path = '' as $$ select case role when 'owner' then 3 when 'head_admin' then 2 when 'admin' then 1 else 0 end $$;
create or replace function twax.opens(me twax.users, access int, owner uuid) returns boolean language sql immutable set search_path = '' as $$ select access = 0 or twax.rank(me.role) >= access or twax.rank(me.role) = 3 or owner is not distinct from me.id $$;
create or replace function twax.setting(k text) returns text language sql stable set search_path = '' as $$ select value from twax.settings where key = k $$;
create or replace function twax.words(body jsonb, field text, low int, high int, label text) returns text language plpgsql immutable set search_path = '' as $$
declare v text := btrim(coalesce(body ->> field, '')); begin
  perform twax.need(length(v) >= low, label || case when low <= 1 then ' can''t be empty.' else ' needs at least ' || low || ' characters.' end); perform twax.need(length(v) <= high, label || ' can be at most ' || high || ' characters.'); return v; end $$;
create or replace function twax.note(who text, did text) returns void language sql set search_path = '' as $$ insert into twax.log (who, did) values (who, did) $$;

-- Tells open pages that something changed. Carries ids only, never anything people wrote.
-- Web requests go through Supabase's pg_net. They are sent when the action finishes; the answer turns up a little later.
do $$ begin create extension if not exists pg_net; exception when others then raise notice 'pg_net is not available: game checks and emails will not work'; end $$;
create or replace function twax.web_get(url text) returns bigint language plpgsql set search_path = '' as $$ begin return net.http_get(url := url, headers := '{"User-Agent":"Twaxitivity game check","Accept":"*/*"}'::jsonb, timeout_milliseconds := 60000); exception when undefined_function or invalid_schema_name then raise exception 'Game checks are not turned on. The owner needs to enable pg_net in Supabase under Database, Extensions.' using errcode = 'P0001'; end $$;
create or replace function twax.web_answer(req bigint) returns jsonb language plpgsql stable set search_path = '' as $$ declare a jsonb; begin select jsonb_build_object('code', q.status_code, 'type', coalesce(q.content_type, q.headers ->> 'content-type', q.headers ->> 'Content-Type', ''), 'headers', coalesce((select jsonb_object_agg(lower(k), v) from jsonb_each_text(q.headers) h(k, v)), '{}'), 'body', left(q.content, 400000), 'error', coalesce(q.error_msg, case when q.timed_out then 'timeout' end)) into a from net._http_response q where q.id = req; return a; exception when undefined_table or invalid_schema_name then return null; end $$;
-- Sends an email through the owner's Gmail script, or through Resend (resend.com) if there is no script. Returns the request number, or null when email is off.
-- The script runs in the owner's Google account and only listens to requests that carry gmail_secret.
-- Resend can email anyone from a domain of your own; without one it only reaches the owner.
create or replace function twax.owner_mail() returns text language sql stable set search_path = '' as $$ select coalesce(nullif(twax.setting('buy_email'), ''), (select a.email from auth.users a join twax.users u on u.id = a.id where u.role = 'owner')) $$;
-- Members are only emailed once the owner picked a sender, so the owner's own address is never shown by accident.
create or replace function twax.mails_all() returns boolean language sql stable set search_path = '' as $$ select twax.setting('gmail_url') <> '' or (twax.setting('resend_key') <> '' and twax.setting('mail_from') <> '') $$;
create or replace function twax.mails_on() returns boolean language sql stable set search_path = '' as $$ select twax.setting('gmail_url') <> '' or twax.setting('resend_key') <> '' $$;
create or replace function twax.send_mail(mail text, subject text, body text) returns bigint language plpgsql set search_path = '' as $$
declare k text := twax.setting('resend_key'); sender text := nullif(twax.setting('mail_from'), ''); begin
  if twax.setting('gmail_url') <> '' and coalesce(mail, '') <> '' then return net.http_post(url := twax.setting('gmail_url'), body := jsonb_build_object('secret', twax.setting('gmail_secret'), 'to', mail, 'subject', left(subject, 150), 'text', body), headers := '{"Content-Type":"application/json"}'::jsonb, timeout_milliseconds := 30000); end if;
  if coalesce(k, '') = '' or coalesce(mail, '') = '' then return null; end if;
  return net.http_post(url := 'https://api.resend.com/emails', body := jsonb_build_object('from', 'Twaxitivity <' || coalesce(sender, 'onboarding@resend.dev') || '>', 'to', jsonb_build_array(mail), 'subject', left(subject, 150), 'text', body), headers := jsonb_build_object('Content-Type', 'application/json', 'Authorization', 'Bearer ' || k), timeout_milliseconds := 15000); exception when others then return null; end $$;
create or replace function twax.email_owner(subject text, body text) returns bigint language sql set search_path = '' as $$ select twax.send_mail(twax.owner_mail(), subject, body) $$;
-- Emails a member, at most 80 a day in all: Gmail allows 100, and the owner's purchase emails need room. Every email says how to stop them.
create or replace function twax.mail_member(t twax.users, k text, other uuid, subject text, body text) returns void language plpgsql set search_path = '' as $$
declare req bigint; begin
  if t.banned or (t.role <> 'owner' and not twax.mails_all()) or not twax.mails_on() then return; end if; if (select count(*) from twax.mails where at > now() - interval '24 hours') + (select count(*) from twax.code_sends where at > now() - interval '24 hours') >= 80 then return; end if;
  req := twax.send_mail(case when t.role = 'owner' then twax.owner_mail() else (select email from auth.users where id = t.id) end, subject, body || E'\n\nStop all emails from Twaxitivity: https://rearc33-afk.github.io/twaxitivity/#/stop/' || t.mail_code); if req is not null then insert into twax.mails (who, kind, about, req) values (t.id, k, other, req); end if; end $$;
create or replace function twax.mail_state(req bigint) returns text language sql stable set search_path = '' as $$ select case when req is null then 'off' when a is null then 'sending' when a ->> 'error' is not null or a ->> 'body' ~ '"ok":\s*false' or a ->> 'body' ~* '<html' and (a ->> 'code')::int between 200 and 299 then 'failed' when (a ->> 'code')::int between 200 and 299 or (a ->> 'code')::int in (302, 405) then 'sent' else 'failed' end from (select twax.web_answer(req) as a) q $$;

create or replace function twax.poke(topic text, event text, body jsonb default '{}') returns void language plpgsql set search_path = '' as $$
begin perform realtime.send(body, event, topic, true); exception when others then null; -- pages also refresh on a timer
end $$;

-- Ads people buy for their games with points. They show in the first row of Games and next to the chats.
create table if not exists twax.ads (game uuid primary key references twax.games on delete cascade, who uuid not null references twax.users on delete cascade, at timestamptz not null default now(), until timestamptz not null);
revoke all on twax.ads from public, anon, authenticated;

-- Vidz: recordings people post, and who is streaming right now. The files themselves are in Supabase Storage, for members only.
create table if not exists twax.vids (id uuid primary key default gen_random_uuid(), author uuid not null references twax.users on delete cascade, title text not null, about text not null default '', path text not null unique, thumb text not null default '', secs int not null, size bigint not null, at timestamptz not null default now());
create index if not exists vids_at on twax.vids (at desc);
create table if not exists twax.vid_seen (vid uuid references twax.vids on delete cascade, who uuid references twax.users on delete cascade, liked boolean not null default false, primary key (vid, who));
create table if not exists twax.lives (who uuid primary key references twax.users on delete cascade, title text not null, at timestamptz not null default now(), seen timestamptz not null default now());
create table if not exists twax.live_chat (id bigint generated always as identity primary key, host uuid not null references twax.users on delete cascade, who uuid not null references twax.users on delete cascade, body text not null default '' check (length(body) <= 200), points int not null default 0, at timestamptz not null default now());
create index if not exists live_chat_host on twax.live_chat (host, id desc);
revoke all on twax.vids, twax.vid_seen, twax.lives, twax.live_chat from public, anon, authenticated;
-- Storage asks these before it saves, shows or deletes a file. Everyone has their own folder.
create or replace function twax.vid_may(file text, doing text) returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from twax.users u where u.id = auth.uid() and not u.banned and case doing when 'see' then true when 'save' then twax.setting('vidz') = 'on' and split_part(file, '/', 1) = u.id::text and (select count(*) from twax.vids v where v.author = u.id) < 8 else split_part(file, '/', 1) = u.id::text or twax.rank(u.role) >= 1 end) $$;

-- Who may listen or talk on each live topic. Supabase asks this when a page connects.
create or replace function twax.may_hear(topic text) returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from twax.users u where u.id = auth.uid() and not u.banned and (topic in ('twax:all', 'twax:online') or topic = 'twax:user:' || u.id or (topic like 'twax:game:%' and exists (select 1 from twax.games g where g.id::text = split_part(topic, ':', 3) and g.published and not g.removed)) or (topic = 'twax:staff' and twax.rank(u.role) >= 1)
    or exists (select 1 from twax.calls c where c.who = u.id and topic = 'twax:call:' || c.channel)
    or exists (select 1 from twax.lives l where l.seen > now() - interval '90 seconds' and topic in ('twax:live:' || l.who, 'twax:livechat:' || l.who) and twax.setting('vidz') = 'on'))) $$;
create or replace function twax.may_talk(topic text) returns boolean language sql stable security definer set search_path = '' as $$ select twax.may_hear(topic) and topic not in ('twax:all', 'twax:staff') and topic not like 'twax:user:%' and topic not like 'twax:livechat:%' $$;
grant usage on schema twax to authenticated;
revoke all on all functions in schema twax from public, anon, authenticated;
grant execute on function twax.may_hear(text), twax.may_talk(text), twax.vid_may(text, text) to authenticated;
drop policy if exists "twax listen" on realtime.messages;
create policy "twax listen" on realtime.messages for select to authenticated using ((select realtime.topic()) like 'twax:%' and (select twax.may_hear((select realtime.topic()))));
drop policy if exists "twax talk" on realtime.messages;
create policy "twax talk" on realtime.messages for insert to authenticated with check ((select realtime.topic()) like 'twax:%' and (select twax.may_talk((select realtime.topic()))));
do $$ begin
  insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types) values ('vidz', 'vidz', false, 47185920, array['video/webm', 'video/mp4']) on conflict (id) do update set public = false, file_size_limit = excluded.file_size_limit, allowed_mime_types = excluded.allowed_mime_types;
  execute 'drop policy if exists "twax see vidz" on storage.objects'; execute 'create policy "twax see vidz" on storage.objects for select to authenticated using (bucket_id = ''vidz'' and twax.vid_may(name, ''see''))';
  execute 'drop policy if exists "twax save vidz" on storage.objects'; execute 'create policy "twax save vidz" on storage.objects for insert to authenticated with check (bucket_id = ''vidz'' and twax.vid_may(name, ''save''))';
  execute 'drop policy if exists "twax delete vidz" on storage.objects'; execute 'create policy "twax delete vidz" on storage.objects for delete to authenticated using (bucket_id = ''vidz'' and twax.vid_may(name, ''delete''))';
exception when others then raise notice 'Vidz storage is not set up: %', sqlerrm; end $$;

-- ---------- Money: one wallet per person, shared with Pixel Market ----------
create or replace function twax.market_name(uid uuid, n text) returns text language sql stable set search_path = '' as $$
  select case when exists (select 1 from market.users where lower(username) = lower(left(n, 16)) and twax is distinct from uid) then left(n, 11) || '_' || substr(md5(uid::text), 1, 4) else left(n, 16) end $$;
create or replace function twax.wallet(uid uuid) returns bigint language plpgsql set search_path = '' as $$
declare w bigint; u twax.users; begin
  select id into w from market.users where twax = uid; if w is not null then return w; end if; select * into u from twax.users where id = uid; if u.id is null then return null; end if;
  perform market.lock(); select id into w from market.users where twax = uid; if w is not null then return w; end if;
  insert into market.users (email, username, pass, is_admin, created_at, twax) values ('twax:' || uid, twax.market_name(uid, u.name), '', u.role = 'owner' and not exists (select 1 from market.users where is_admin), market.now_ms(), uid) returning id into w;
  perform market.move(w, 100000, 'Joining money'); perform market.changed(); return w; end $$;
-- New money comes only from here and from joining.
-- Pays whole points and keeps the rest for next time. Returns what was paid.
drop function if exists twax.reward(uuid, bigint, text);
create function twax.reward(uid uuid, amount bigint, why text) returns bigint language plpgsql set search_path = '' as $$
declare w bigint := twax.wallet(uid); pay bigint; begin perform market.lock(); select (u.change + amount) / 100 * 100 into pay from market.users u where u.id = w; update market.users u set change = u.change + amount - pay where u.id = w; if pay > 0 then insert into market.grants (user_id, amount, at) values (w, pay, market.now_ms()); perform market.move(w, pay, why); end if; perform market.changed(); return coalesce(pay, 0); end $$;
create or replace function twax.worth(w bigint) returns bigint language sql stable set search_path = '' as $$
  select u.cash + coalesce((select sum(market.cash_for(c, h.units)) from market.holdings h join market.companies c on c.id = h.company_id where h.user_id = u.id), 0)::bigint from market.users u where u.id = w $$;
-- The 3rds reward: ready 8 hours after the last claim, for 20 minutes. Claim it in time and the next one is double, up to a limit. Miss it and the next claim starts over at $100.
-- How much more each status earns from games, 3rds and events. Not from the Casino or donations.
create or replace function twax.bonus(role text) returns numeric language sql immutable set search_path = '' as $$ select case role when 'owner' then 1.6 when 'head_admin' then 1.4 when 'admin' then 1.2 when 'og' then 1.2 else 1 end $$;
create or replace function twax.thirds(uid uuid) returns jsonb language sql stable set search_path = '' as $$
  select jsonb_build_object('ready', d.last is null or d.last <= now() - interval '8 hours', 'next', d.last + interval '8 hours', 'ends', d.last + interval '8 hours 20 minutes', 'streak', k.s, 'amount', (least(10000 * (2::bigint ^ least(k.s, 30))::bigint, twax.setting('thirds_max')::bigint * 100) * twax.bonus((select role from twax.users where id = uid)))::bigint / 100 * 100) from (select 1) one left join twax.daily d on d.who = uid, lateral (select case when d.last > now() - interval '8 hours 20 minutes' then d.streak else 0 end as s) k $$;
drop function if exists twax.daily_state(uuid);
create or replace function twax.wallet_json(uid uuid) returns jsonb language sql stable set search_path = '' as $$
  select jsonb_build_object('cash', u.cash, 'worth', twax.worth(u.id), 'thirds', twax.thirds(uid)) from market.users u where u.twax = uid $$;
create or replace function twax.spend(uid uuid, points bigint, why text) returns void language plpgsql set search_path = '' as $$
declare w bigint := twax.wallet(uid); begin perform market.lock(); perform twax.need((select cash from market.users where id = w) >= points * 100, 'You need ' || points || ' points for that. You have ' || (select cash / 100 from market.users where id = w) || '.'); insert into market.grants (user_id, amount, at) values (w, -points * 100, market.now_ms()); perform market.move(w, -points * 100, why); perform market.changed(); end $$;
-- What everyone can see on someone's page.
create or replace function twax.page(t twax.users) returns jsonb language sql stable set search_path = '' as $$
  select jsonb_build_object('id', t.id, 'name', t.name, 'color', t.color, 'role', t.role, 'bio', t.bio, 'joined', t.created_at,
    'cash', w.cash, 'worth', w.worth, 'rank', (select 1 + count(*) from market.users o join twax.users ou on ou.id = o.twax and not ou.banned where o.id <> w.id and twax.worth(o.id) > w.worth),
    'shares', (select coalesce(jsonb_agg(jsonb_build_object('ticker', c.ticker, 'name', c.name, 'worth', market.cash_for(c, h.units)) order by market.cash_for(c, h.units) desc), '[]') from market.holdings h join market.companies c on c.id = h.company_id where h.user_id = w.id and h.units > 0 and c.status = 'open'),
    'messages', (select count(*) from twax.messages where author = t.id and not deleted), 'games', (select count(*) from twax.plays where who = t.id), 'plays', (select coalesce(sum(times), 0) from twax.plays where who = t.id),
    'favorite', (select g.title from twax.plays p join twax.games g on g.id = p.game and g.published and not g.removed where p.who = t.id order by p.times desc limit 1),
    'made', (select count(*) from twax.games where author = t.id and published and not removed), 'made_plays', (select coalesce(sum(plays), 0) from twax.games where author = t.id and published and not removed),
    'events', (select count(*) from twax.attended where who = t.id), 'streak', (twax.thirds(t.id) ->> 'streak')::int) from (select m.id, m.cash, twax.worth(m.id) as worth from market.users m where m.twax = t.id) w $$;

-- Signing up. The owner can say which emails may join (everything after the @). New people get a 6-digit code by email and need it to get in.
-- Accounts from before this keep working. The owner code skips both.
create or replace function twax.send_code(uid uuid, mail text) returns void language plpgsql set search_path = '' as $$
declare k twax.confirms; c text; r bigint; begin
  select * into k from twax.confirms where who = uid; if k.sent > now() - interval '60 seconds' and k.email = mail then return; end if;
  perform twax.need(twax.mails_all(), 'New accounts are paused: sending emails is not set up yet. Tell the owner.'); perform twax.need((select count(*) from twax.code_sends where who = uid and at > now() - interval '24 hours') < 6, 'You asked for too many codes. Try again tomorrow.');
  perform twax.need((select count(*) from twax.code_sends where at > now() - interval '24 hours') + (select count(*) from twax.mails where at > now() - interval '24 hours') < 95, 'Too many emails were sent today. Try again tomorrow.');
  c := lpad((('x' || substr(md5(gen_random_uuid()::text || gen_random_uuid()::text), 1, 7))::bit(28)::int % 1000000)::text, 6, '0'); r := twax.send_mail(mail, c || ' is your Twaxitivity code', E'Your code is ' || c || E'\n\nType it on Twaxitivity to finish making your account. It works for 30 minutes.\n\nIf you did not ask for this, ignore this email.');
  perform twax.need(r is not null, 'That email could not be sent. Try again later.'); insert into twax.code_sends (who) values (uid); insert into twax.confirms (who, email, hash, req) values (uid, mail, md5(uid::text || c), r) on conflict (who) do update set email = excluded.email, hash = excluded.hash, req = excluded.req, sent = now(), tries = 0, ok = false; end $$;
drop function if exists twax.join_site(uuid, jsonb);
-- Returns null when the account is made, or what is still missing.
create function twax.join_site(uid uuid, body jsonb) returns jsonb language plpgsql set search_path = '' as $$
declare n text := twax.words(body, 'name', 3, 18, 'Your username'); code text := upper(btrim(coalesce(body ->> 'code', ''))); boss boolean := false; mail text; dom text := lower(twax.setting('email_domain')); k twax.confirms; try text := btrim(coalesce(body ->> 'confirm', '')); begin
  perform twax.need(n ~ '^\w+$', 'Usernames can use letters, numbers and _ only.'); perform twax.need(not exists (select 1 from twax.users where lower(name) = lower(n)), 'That username is taken.');
  if code <> '' and code = twax.setting('owner_code') then perform twax.need(not exists (select 1 from twax.users where role = 'owner'), 'The owner code was already used.'); boss := true;
  elsif twax.setting('join_code') <> '' then perform twax.need(code = upper(twax.setting('join_code')), 'You need the join code to make an account. Ask someone who is already in.'); end if;
  if not boss then
    select lower(btrim(email)) into mail from auth.users where id = uid; if dom <> '' then perform twax.need(coalesce(split_part(mail, '@', 2) = dom and mail !~ '@.*@' and split_part(mail, '@', 1) !~ '\+', false), 'Only emails that end in @' || dom || ' can sign up.'); end if;
    if twax.setting('confirm_email') = 'on' then
      -- Someone who never typed their code doesn't get to keep an email address from its real owner.
      delete from auth.users a using twax.confirms c where a.id = c.who and a.id <> uid and not c.ok and c.sent < now() - interval '24 hours' and not exists (select 1 from twax.users where id = a.id);
      select * into k from twax.confirms where who = uid for update; if k.email is distinct from mail then k.ok := false; k.hash := null; end if;
      if not coalesce(k.ok, false) then
        if try = '' or k.hash is null then perform twax.send_code(uid, mail); return jsonb_build_object('confirm', mail); end if;
        if k.sent < now() - interval '30 minutes' or k.tries >= 6 then return jsonb_build_object('confirm', mail, 'why', 'That code does not work any more. Ask for a new one.'); end if;
        if k.hash <> md5(uid::text || try) then update twax.confirms set tries = tries + 1 where who = uid; return jsonb_build_object('confirm', mail, 'why', 'That is not the code. Check the newest email.'); end if;
        update twax.confirms set ok = true where who = uid;
      end if;
    end if;
  end if;
  insert into twax.users (id, name, color, role, approved) values (uid, n, coalesce(body ->> 'color', '#2f6bff'), case when boss then 'owner' else 'member' end, boss);
  perform twax.poke('twax:all', 'people'); return null; end $$;

-- Gamepasses: bought once with points inside a game. Removed ones are kept, so nobody loses what they paid for if they come back.
create table if not exists twax.passes (id bigint generated always as identity primary key, game uuid not null references twax.games on delete cascade, name text not null check (length(name) between 1 and 30), about text not null default '' check (length(about) <= 150), icon text not null default '⭐' check (length(icon) <= 8), price int not null check (price between 1 and 100000), live boolean not null default true, pos int not null default 0);
create unique index if not exists passes_name on twax.passes (game, lower(name));
create table if not exists twax.pass_sales (pass bigint not null references twax.passes on delete cascade, who uuid not null references twax.users on delete cascade, price int not null, got bigint not null, at timestamptz not null default now(), primary key (pass, who)); -- got: what the creator received, in cents
-- How long people played, counted by the database while their game is open. beats: the game someone has open now.
create table if not exists twax.playtime (who uuid not null references twax.users on delete cascade, game uuid not null references twax.games on delete cascade, secs bigint not null default 0, day date not null default current_date, today int not null default 0, primary key (who, game));
create table if not exists twax.beats (who uuid primary key references twax.users on delete cascade, game uuid not null references twax.games on delete cascade, last timestamptz not null default now());
alter table twax.passes add column if not exists stack boolean not null default false; -- Can be bought again and again, up to 10 times.
alter table twax.pass_sales add column if not exists times int not null default 1;
create index if not exists playtime_game on twax.playtime (game);
-- The same, day by day, for choosing which games to show. Starts with what was counted before.
create table if not exists twax.gamedays (game uuid not null references twax.games on delete cascade, who uuid not null references twax.users on delete cascade, day date not null default current_date, secs int not null default 0, primary key (game, who, day));
create index if not exists gamedays_day on twax.gamedays (day); revoke all on twax.gamedays from public, anon, authenticated; delete from twax.gamedays where day < current_date - 60;
insert into twax.gamedays (game, who, day, secs) select game, who, day, least(secs, 14400) from twax.playtime where secs > 0 on conflict do nothing;
-- What docs/rank.js needs about every game: the last 7 days, and how much people who like the same games as you play it.
create or replace function twax.ranks(viewer uuid) returns jsonb language sql stable set search_path = '' as $$
  with d as (select game, who, coalesce(sum(secs) filter (where day > current_date - 7), 0) w, count(*) filter (where day > current_date - 7 and secs >= 60) days, coalesce(sum(secs) filter (where day <= current_date - 7), 0) pw from twax.gamedays where day > current_date - 14 group by 1, 2),
  a as (select game, sum(w) w, count(*) filter (where w > 0) p, sum(days) d, sum(pw) pw from d group by 1),
  c as (select game, sum(n) filter (where n > 1) co from (select game, day, count(*) n from twax.gamedays where day > current_date - 7 and secs >= 60 group by 1, 2) x group by 1),
  q as (select p.game, count(*) o, count(*) filter (where t.secs >= 300) q from twax.plays p left join twax.playtime t on t.who = p.who and t.game = p.game group by 1),
  m as (select p.game, sum(s.price) sp from twax.pass_sales s join twax.passes p on p.id = s.pass where s.at > now() - interval '7 days' group by 1),
  mine as (select game, ln(1 + secs / 60.0) x from twax.playtime where who = viewer and secs >= 120),
  near as (select t.who, sum(i.x * ln(1 + t.secs / 60.0)) s from twax.playtime t join mine i on i.game = t.game where t.who <> viewer and t.secs >= 120 group by 1 order by 2 desc limit 40),
  sim as (select t.game, sum(n.s * ln(1 + t.secs / 60.0)) s from twax.playtime t join near n on n.who = t.who group by 1)
  select coalesce(jsonb_object_agg(g.id, jsonb_build_object('w', coalesce(a.w, 0), 'p', coalesce(a.p, 0), 'd', coalesce(a.d, 0), 'pw', coalesce(a.pw, 0), 'o', coalesce(q.o, 0), 'q', coalesce(q.q, 0), 'co', coalesce(c.co, 0), 'sp', coalesce(m.sp, 0), 's', round(coalesce(sim.s, 0)))), '{}')
  from twax.games g left join a on a.game = g.id left join c on c.game = g.id left join q on q.game = g.id left join m on m.game = g.id left join sim on sim.game = g.id where not g.removed and g.published and (a.game is not null or q.game is not null or sim.game is not null) $$;
revoke all on function twax.ranks(uuid) from public, anon, authenticated;
revoke all on twax.passes, twax.pass_sales, twax.playtime, twax.beats from public, anon, authenticated;
-- Who earns from a game: whoever made it. The owner earns from games they added by link, and from Car Slingers, Block Duel, Cloud Machine and Heros Legacy, but not from Twaxitivity's other games.
create or replace function twax.maker(g twax.games) returns uuid language sql stable set search_path = '' as $$ select coalesce(g.author, case when not g.pays or g.url ~ '^https://rearc33-afk\.github\.io/twaxitivity/play/(cars|duel|cloud|legacy)\.html$' then (select id from twax.users where role = 'owner' limit 1) end) $$;
-- Gamepasses that are built into the owner's games. The games know them by these names. A price that was changed later stays.
insert into twax.passes (game, name, about, icon, price, pos) select g.id, v.name, v.about, v.icon, v.price, v.pos from (values
  ('light-finger/', 'Double Money', 'Twice the cash from every job you get away with.', '💰', 300, 1),
  ('light-finger/', 'Double XP', 'Twice the XP from every job, so you level up faster.', '⚡', 300, 2),
  ('twaxitivity/play/cars.html', '2x Car Points', 'Every hit gives 2 car points, so you unlock cars twice as fast.', '✌️', 400, 1),
  ('twaxitivity/play/cars.html', 'Dragon Wagon', 'A special car. Its power sends ten cars flying in every direction.', '🐉', 600, 2),
  ('twaxitivity/play/duel.html', 'Trainer', 'Train with Coach Flint. He adapts to you and tells you how to get better while you fight.', '🧢', 300, 1),
  ('twaxitivity/play/legacy.html', '2x XP', 'Twice the XP from every fight and quest.', '⚡', 200, 1),
  ('twaxitivity/play/legacy.html', 'Weapon Skins', 'Lets you open skin crates for your swords and guns. Crates cost gold you find in the game.', '🎨', 200, 2),
  ('twaxitivity/play/legacy.html', '1.2x Money', '1.2 times the gold you find in the game. Every extra one multiplies it again.', '💰', 100, 3),
  ('twaxitivity/play/legacy.html', 'Starter Pack', 'A better sword, a better coat, 5 tonics and 3 bombs to begin with.', '🎒', 200, 4),
  ('twaxitivity/play/drill.html', '2x Ore Value', 'Every ore sells for twice as much.', '💎', 250, 1),
  ('twaxitivity/play/drill.html', 'Bigger Cargo', 'Your drill carries 50% more.', '📦', 150, 2),
  ('twaxitivity/play/castle.html', '2x Stars', 'Every star counts twice in the research tree.', '⭐', 200, 1),
  ('twaxitivity/play/castle.html', 'Dragon Tower', 'A ninth tower that breathes fire in a wide cone.', '🐲', 300, 2),
  ('twaxitivity/play/burger.html', '2x Tips', 'Guests tip twice as much.', '🪙', 200, 1),
  ('twaxitivity/play/burger.html', 'Robot Helper', 'A robot puts the food on the stoves for you and throws out what burns.', '🤖', 300, 2)) v(url, name, about, icon, price, pos)
  join twax.games g on g.url = 'https://rearc33-afk.github.io/' || v.url and g.author is null and not g.removed on conflict (game, lower(name)) do nothing;
update twax.passes p set stack = true from twax.games g where g.id = p.game and g.author is null and g.url = 'https://rearc33-afk.github.io/twaxitivity/play/legacy.html' and p.name = '1.2x Money';
create or replace function twax.game_json(g twax.games) returns jsonb language sql stable set search_path = '' as $$
  select jsonb_build_object('id', g.id, 'title', g.title, 'about', g.about, 'icon', g.icon, 'color', g.color, 'url', g.url, 'image', g.image, 'keys', g.save_keys, 'author', g.author, 'published', g.published, 'plays', g.plays, 'at', g.at, 'updated', g.updated, 'news', g.news, 'pays', g.pays, 'paid', g.paid, 'studio', coalesce(g.html like '<!--TWAX STUDIO-->%', false), 'undo', g.old_html is not null or g.code is not null, 'coded', g.code is not null, 'pic', g.pic) $$;

create or replace function twax.state(me twax.users) returns jsonb language sql stable set search_path = '' as $$
  select jsonb_build_object('me', jsonb_build_object('id', me.id, 'name', me.name, 'color', me.color, 'emoji', me.emoji, 'pic', me.pic, 'mailDm', me.mail_dm, 'mailThirds', me.mail_thirds, 'role', me.role, 'approved', me.approved, 'muted', me.muted_until, 'bio', me.bio), 'wallet', twax.wallet_json(me.id),
    'channels', (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'name', name, 'kind', kind, 'about', about, 'access', access, 'owner', owner, 'staff', access > 0, 'last', (select max(m.id) from twax.messages m where m.channel = c.id)) order by pos, id), '[]') from twax.channels c where twax.opens(me, access, owner)),
    'people', (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'name', name, 'color', color, 'emoji', emoji, 'pic', pic, 'role', role) || case when twax.rank(me.role) >= 1 then jsonb_build_object('approved', approved, 'muted', muted_until > now()) else '{}' end), '[]') from (select * from twax.users where not banned order by twax.rank(role) desc, lower(name) limit 2000) u),
    'gone', (select coalesce(jsonb_agg(url), '[]') from twax.games where removed and author is null and url is not null),
    -- Games people spend the most time in come first. Your own time in your own game doesn't count.
    'games', (select coalesce(jsonb_agg(twax.game_json(g) || jsonb_build_object('mins', s.secs / 60) order by s.secs desc, g.at), '[]') from twax.games g cross join lateral (select coalesce(sum(p.secs), 0)::bigint as secs from twax.playtime p where p.game = g.id and p.who is distinct from twax.maker(g)) s where not g.removed and (g.published or g.author = me.id)),
    'played', (select coalesce(jsonb_agg(p.game order by p.last desc), '[]') from twax.plays p where p.who = me.id), 'rank', twax.ranks(me.id),
    'calls', (select coalesce(jsonb_agg(jsonb_build_object('who', who, 'channel', channel)), '[]') from twax.calls k where seen > now() - interval '45 seconds' and (select twax.opens(me, h.access, h.owner) from twax.channels h where h.id = k.channel)),
    'dms', (select coalesce(jsonb_agg(jsonb_build_object('who', o.other, 'last', o.last, 'text', (select case when deleted then '' else left(body, 120) end from twax.dms where id = o.last), 'unread', o.last > coalesce((select d.last from twax.dm_read d where d.who = me.id and d.other = o.other), 0) and (select author from twax.dms where id = o.last) <> me.id) order by o.last desc), '[]') from (select case when lo = me.id then hi else lo end as other, max(id) as last from twax.dms where me.id in (lo, hi) group by 1) o join twax.users u on u.id = o.other and not u.banned),
    'blocked', (select coalesce(jsonb_agg(blocked), '[]') from twax.blocks where who = me.id),
    'gameCost', twax.setting('game_cost')::int, 'emails', twax.mails_on(), 'emailsAll', twax.mails_all(), 'thirdsMax', twax.setting('thirds_max')::int, 'playCap', twax.setting('play_cap')::int, 'casino', twax.setting('casino') = 'on', 'vidz', twax.setting('vidz') = 'on', 'liveChat', true, 'ogs', true, 'passes', true, 'chess', true, 'vidPay', true,
    'adPrice', twax.setting('ad_price')::int, 'adHours', twax.setting('ad_hours')::int, 'ads', (select coalesce(jsonb_agg(jsonb_build_object('game', a.game, 'who', a.who, 'until', a.until) order by a.at), '[]') from twax.ads a join twax.games g on g.id = a.game and g.published and not g.removed join twax.users u on u.id = a.who and not u.banned where a.until > now()),
    'lives', (select coalesce(jsonb_agg(jsonb_build_object('who', l.who, 'title', l.title, 'at', l.at) order by l.at), '[]') from twax.lives l join twax.users u on u.id = l.who and not u.banned where l.seen > now() - interval '45 seconds'),
    'events', (select coalesce(jsonb_agg(jsonb_build_object('id', e.id, 'title', e.title, 'about', e.about, 'channel', e.channel, 'starts', e.starts, 'mins', e.mins, 'by', e.by_who, 'staff', h.access > 0, 'going', (select coalesce(jsonb_agg(a.who), '[]') from twax.answers a join twax.users u on u.id = a.who and not u.banned where a.event = e.id and a.going), 'mine', (select a.going from twax.answers a where a.event = e.id and a.who = me.id), 'paid', exists (select 1 from twax.attended d where d.event = e.id and d.who = me.id)) order by e.starts), '[]') from twax.events e join twax.channels h on h.id = e.channel where e.starts + e.mins * interval '1 minute' > now() and twax.opens(me, h.access, h.owner)),
    'callApproval', twax.setting('call_approval') = 'on',
    'open', case when twax.rank(me.role) >= 1 then (select count(*) from twax.requests where status = 'open') end) $$;

-- Emails people whose 3rds reward just became ready, while there is still time. Runs every minute, and whenever a page is open.
create or replace function twax.mail_thirds() returns void language plpgsql set search_path = '' as $$
declare d record; t twax.users; begin
  if not twax.mails_on() then return; end if;
  for d in select q.who, q.last from twax.daily q where q.last <= now() - interval '8 hours' and q.last > now() - interval '8 hours 17 minutes' and q.told is distinct from q.last for update skip locked loop
    update twax.daily set told = d.last where who = d.who; select * into t from twax.users where id = d.who; if not t.mail_thirds or t.seen > now() - interval '2 minutes' then continue; end if;
    perform twax.mail_member(t, 'thirds', null, 'Your 3rds reward ends in ' || ceil(extract(epoch from d.last + interval '8 hours 20 minutes' - now()) / 60) || ' minutes', 'Hi ' || t.name || E',\n\nYour 3rds reward of ' || to_char(((twax.thirds(t.id) ->> 'amount')::bigint / 100), 'FM999,999,999') || ' points is ready. You have ' || ceil(extract(epoch from d.last + interval '8 hours 20 minutes' - now()) / 60) || E' minutes to claim it. If you miss it, your next one starts over at 100.\n\nClaim it: https://rearc33-afk.github.io/twaxitivity/#/profile/' || t.id);
  end loop; end $$;
do $$ begin create extension if not exists pg_cron with schema pg_catalog; perform cron.schedule('twax-thirds', '* * * * *', 'select twax.mail_thirds()'); exception when others then raise notice 'pg_cron is not available: 3rds emails only go out while someone has the site open'; end $$;

-- Posts each event's reminders in chat once: 10 minutes before, and when it starts. Any open page sets this off.
create or replace function twax.remind() returns void language plpgsql set search_path = '' as $$
declare e record; big bigint; i bigint; n int; begin
  select id into big from twax.channels where kind = 'text' order by pos, id limit 1;
  for e in select v.*, h.name as place, h.kind, h.access from twax.events v join twax.channels h on h.id = v.channel where v.told < 2 and v.starts < now() + interval '10 minutes' and v.starts + v.mins * interval '1 minute' > now() for update of v skip locked loop
    n := case when e.starts <= now() then 2 else 1 end; if n <= e.told then continue; end if; update twax.events set told = n where id = e.id; if e.access > 0 and e.kind = 'call' then continue; end if;
    insert into twax.messages (channel, author, body) values (case when e.kind = 'text' then e.channel else big end, e.by_who, '📅 ' || e.title || case when n = 2 then ' is starting now in ' else ' starts in ' || greatest(1, ceil(extract(epoch from e.starts - now()) / 60)) || ' min in ' end || case when e.kind = 'text' then '#' else '' end || e.place || '!') returning id into i;
    perform twax.poke('twax:all', 'chat', jsonb_build_object('channel', case when e.kind = 'text' then e.channel else big end, 'id', i)); end loop; end $$;

create or replace function twax.staff(me twax.users) returns jsonb language sql stable set search_path = '' as $$
  select jsonb_build_object(
    'requests', (select coalesce(jsonb_agg(jsonb_build_object('id', r.id, 'kind', r.kind, 'target', t.name, 'targetId', t.id, 'by', b.name, 'reason', r.reason, 'at', r.at) order by r.id desc), '[]') from twax.requests r join twax.users t on t.id = r.target join twax.users b on b.id = r.by_who where r.status = 'open'),
    'banned', (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'name', name, 'reason', ban_reason)), '[]') from twax.users where banned),
    'log', (select coalesce(jsonb_agg(jsonb_build_object('at', at, 'who', who, 'did', did) order by id desc), '[]') from (select * from twax.log order by id desc limit 40) l),
    'settings', case when me.role = 'owner' then (select jsonb_object_agg(key, case when key = 'resend_key' and value <> '' then 'set' else value end) from twax.settings where key not in ('owner_code', 'admin_chat')) end) $$;

create or replace function twax.drop_from_call(target uuid) returns void language plpgsql set search_path = '' as $$
declare c bigint; begin delete from twax.calls where who = target returning channel into c; if c is not null then perform twax.poke('twax:all', 'calls'); perform twax.poke('twax:call:' || c, 'gone', jsonb_build_object('who', target)); end if; end $$;

create or replace function twax.ban(me twax.users, t twax.users, why text) returns void language plpgsql set search_path = '' as $$
begin perform twax.need(twax.rank(me.role) >= 2, 'Only head admins and the owner can ban.'); perform twax.need(twax.rank(t.role) < twax.rank(me.role), 'You can''t ban someone at your level or above.');
  update twax.users set banned = true, ban_reason = left(why, 300), role = 'member' where id = t.id; update market.users set frozen = true where twax = t.id; delete from market.sessions where user_id in (select id from market.users where twax = t.id); update twax.requests set status = 'accepted', decided_by = me.id where target = t.id and status = 'open';
  delete from twax.lives where who = t.id; perform twax.poke('twax:live:' || t.id, 'end'); perform twax.drop_from_call(t.id); perform twax.note(me.name, 'banned ' || t.name || ': ' || why); perform twax.poke('twax:all', 'people'); perform twax.poke('twax:all', 'banned', jsonb_build_object('who', t.id)); end $$;

-- Reads the answers to a game check. When everything passes, charges the maker and adds the game.
create or replace function twax.plain(t text) returns text language sql immutable set search_path = '' as $$ select btrim(regexp_replace(replace(replace(replace(replace(replace(regexp_replace(t, '<[^>]*>', '', 'g'), '&amp;', '&'), '&#39;', ''''), '&quot;', '"'), '&lt;', '<'), '&gt;', '>'), '\s+', ' ', 'g')) $$;
create or replace function twax.judge(me twax.users, k twax.checks) returns jsonb language plpgsql set search_path = '' as $$
declare p jsonb := twax.web_answer(k.page); x jsonb := twax.web_answer(k.io1); y jsonb := twax.web_answer(k.io2); works text := 'wait'; multi text := 'wait'; why text; s1 text; s2 text; cost bigint := twax.setting('game_cost')::bigint; g twax.games; n text; html text; begin
  -- A sleeping Render server answers late or with an error at first, so ask again a few times.
  if (p ->> 'error' is not null or (p ->> 'code')::int in (429, 502, 503, 504)) and k.tries < 4 then update twax.checks set page = twax.web_get(k.url), io1 = twax.web_get(k.url || 'socket.io/?EIO=4&transport=polling&t=a'), io2 = twax.web_get(k.url || 'socket.io/?EIO=4&transport=polling&t=b'), tries = tries + 1 where id = k.id; return jsonb_build_object('works', 'wait', 'multi', 'wait', 'waking', true); end if;
  if p is not null then html := coalesce(p ->> 'body', '');
    if p ->> 'error' is not null then works := 'no'; why := 'The game did not answer. Open it on Render and check that it says Live.'; elsif (p ->> 'code')::int = 404 then works := 'no'; why := 'There is no page at that link. server.js has to send index.html for the address /.'; elsif (p ->> 'code')::int <> 200 then works := 'no'; why := 'The game answered with error ' || (p ->> 'code') || '. Look at the logs on Render.';
    elsif p ->> 'type' !~* 'html' or html !~* '<script|<canvas' then works := 'no'; why := 'That link opens, but it is not a game page.'; elsif p -> 'headers' ? 'x-frame-options' or p #>> '{headers,content-security-policy}' ~* 'frame-ancestors' then works := 'no'; why := 'The game refuses to open inside other sites. Ask ChatGPT to remove helmet, X-Frame-Options and frame-ancestors from server.js.'; else works := 'yes'; end if; end if;
  if works = 'no' then multi := 'skip'; elsif works = 'yes' and x is not null and y is not null then s1 := substring(x ->> 'body' from '"sid":"([^"]+)"'); s2 := substring(y ->> 'body' from '"sid":"([^"]+)"'); -- Two players have to get in at the same time.
    if (x ->> 'code')::int = 200 and (y ->> 'code')::int = 200 and s1 <> s2 then multi := 'yes'; else multi := 'no'; why := 'The game opens, but two players could not connect. Ask ChatGPT to add online multiplayer with Socket.IO to server.js, then update it on GitHub.'; end if; end if;
  if works = 'yes' and multi = 'yes' and html !~* 'socket\.io|\mio\s*\(|<script[^>]+src' then multi := 'no'; why := 'The server is ready for players, but the game page never connects to it. Ask ChatGPT to connect index.html with io().'; end if;
  if works <> 'yes' or multi <> 'yes' then return jsonb_build_object('works', works, 'multi', multi, 'why', why); end if;
  perform twax.need(not exists (select 1 from twax.games where url = k.url and not removed), 'That game is already on Twaxitivity.'); perform twax.spend(me.id, cost, 'Added a game'); update twax.checks set used = true where id = k.id; delete from twax.games where url = k.url;
  n := left(twax.plain(coalesce(substring(html from '(?i)<title[^>]*>(.*?)</title>'), '')), 40); if n = '' then n := initcap(replace(split_part(substr(k.url, 9), '.', 1), '-', ' ')); end if;
  insert into twax.games (title, about, url, color, author, published) values (left(n, 40), left(twax.plain(coalesce(substring(html from '(?i)<meta[^>]+name=["'']description["''][^>]+content="([^"]*)"'), '')), 500), k.url, me.color, me.id, true) returning * into g; perform twax.poke('twax:all', 'games'); return jsonb_build_object('works', works, 'multi', multi, 'game', twax.game_json(g), 'cost', cost); end $$;

drop function if exists twax.handle(twax.users, text, jsonb);
-- The Casino. Points only. Every card, spin and draw is made here, so nobody can change a result from the page.
-- In each game the house keeps between 5% and 20% of what is bet on average. In the coin flip the player wins 45% of flips, and nobody can be up more than 2,000 points from it in 24 hours. The page shows the odds. There is a limit on each bet and on losses in 24 hours.
create table if not exists twax.casino_bets (id bigint generated always as identity primary key, who uuid not null references twax.users on delete cascade, at timestamptz not null default now(), game text not null, bet int not null, win int not null);
create index if not exists casino_bets_who on twax.casino_bets (who, at desc);
create table if not exists twax.casino_hands (who uuid references twax.users on delete cascade, game text, bet int not null, data jsonb not null, at timestamptz not null default now(), primary key (who, game));
create table if not exists twax.casino_draws (day date primary key, nums int[] not null);
create table if not exists twax.casino_tickets (id bigint generated always as identity primary key, who uuid not null references twax.users on delete cascade, day date not null, nums int[] not null, win int);
create index if not exists casino_tickets_who on twax.casino_tickets (who, day);
create table if not exists twax.casino_wheel (who uuid primary key references twax.users on delete cascade, day date not null, spot int not null);
create table if not exists twax.boosts (who uuid primary key references twax.users on delete cascade, mult numeric not null, until timestamptz not null);
revoke all on twax.casino_bets, twax.casino_hands, twax.casino_draws, twax.casino_tickets, twax.casino_wheel, twax.boosts from public, anon, authenticated;
create or replace function twax.boost(uid uuid) returns numeric language sql stable set search_path = '' as $$ select coalesce((select mult from twax.boosts where who = uid and until > now()), 1) $$;
-- A fair whole number from 0 to n - 1. gen_random_uuid is made for secrets, so it can't be guessed.
create or replace function twax.rand(n int) returns int language sql volatile set search_path = '' as $$ select (('x' || substr(md5(gen_random_uuid()::text || gen_random_uuid()::text), 1, 13))::bit(52)::bigint % n)::int $$;
-- Cards are 0 to 51: the rank is card % 13 (0 is a two, 12 an ace) and the suit is card / 13.
create or replace function twax.cards(n int, gone int[]) returns int[] language plpgsql volatile set search_path = '' as $$ declare o int[] := '{}'; c int; begin while cardinality(o) < n loop c := twax.rand(52); if not c = any (o || coalesce(gone, '{}')) then o := o || c; end if; end loop; return o; end $$;
create or replace function twax.bj(h int[]) returns int language plpgsql immutable set search_path = '' as $$ declare t int := 0; a int := 0; c int; begin foreach c in array h loop c := c % 13; if c = 12 then t := t + 11; a := a + 1; else t := t + least(c + 2, 10); end if; end loop; while t > 21 and a > 0 loop t := t - 10; a := a - 1; end loop; return t; end $$;
-- The best straight in a set of ranks, by its highest card. -1 when there is none.
create or replace function twax.straight(rs int[]) returns int language plpgsql immutable set search_path = '' as $$ declare h int; begin for h in reverse 12..3 loop if h = any (rs) and h - 1 = any (rs) and h - 2 = any (rs) and h - 3 = any (rs) and (case when h = 3 then 12 else h - 4 end) = any (rs) then return h; end if; end loop; return -1; end $$;
-- How good the best five of seven cards are. Compare two of these with > and =.
create or replace function twax.hand(cs int[]) returns int[] language plpgsql immutable set search_path = '' as $$
declare fl int[]; rs int[]; q int; a4 int[]; a3 int[]; a2 int[]; begin
  select array_agg(x % 13 order by x % 13 desc) into fl from unnest(cs) x group by x / 13 having count(*) >= 5; if fl is not null then q := twax.straight(fl); if q >= 0 then return array[8, q]; end if; end if;
  select array_agg(rk order by rk desc), array_agg(rk order by rk desc) filter (where n = 4), array_agg(rk order by rk desc) filter (where n = 3), array_agg(rk order by rk desc) filter (where n = 2) into rs, a4, a3, a2 from (select x % 13 as rk, count(*) as n from unnest(cs) x group by 1) z;
  if a4 is not null then return array[7, a4[1], (select max(x) from unnest(rs) x where x <> a4[1])]; end if; if a3 is not null and (cardinality(a3) > 1 or a2 is not null) then return array[6, a3[1], greatest(coalesce(a3[2], -1), coalesce(a2[1], -1))]; end if;
  if fl is not null then return array[5] || fl[1:5]; end if; q := twax.straight(rs); if q >= 0 then return array[4, q]; end if; if a3 is not null then return array[3, a3[1]] || (array(select x from unnest(rs) x where x <> a3[1] order by x desc limit 2)); end if;
  if cardinality(a2) > 1 then return array[2, a2[1], a2[2], (select max(x) from unnest(rs) x where x <> a2[1] and x <> a2[2])]; end if; if a2 is not null then return array[1, a2[1]] || (array(select x from unnest(rs) x where x <> a2[1] order by x desc limit 3)); end if; return array[0] || rs[1:5]; end $$;
create or replace function twax.casino_lost(uid uuid) returns bigint language sql stable set search_path = '' as $$ select greatest(0, coalesce((select sum(bet - win) from twax.casino_bets where who = uid and at > now() - interval '24 hours'), 0) + coalesce((select sum(coalesce((data ->> 'in')::int, bet)) from twax.casino_hands where who = uid), 0)) $$;
-- Takes a bet (risk: the most this round can cost), or pays a win.
create or replace function twax.casino_take(me twax.users, bet int, risk int, game text) returns void language plpgsql set search_path = '' as $$ declare top int := twax.setting('casino_loss')::int; begin
  perform twax.need((select cash from market.users where id = twax.wallet(me.id)) >= risk * 100::bigint, case when risk > bet then 'You need ' || risk || ' points to play this hand to the end.' else 'You don''t have enough points for that.' end); perform twax.need(twax.casino_lost(me.id) + risk <= top, 'That could take you past the limit: nobody can lose more than ' || top || ' points here in 24 hours. Try a smaller bet, or come back later.'); perform twax.spend(me.id, bet, 'Casino: ' || game); end $$;
-- How many more points someone can win from the coin flip today. Losing first doesn't raise it above 2,000.
create or replace function twax.coin_room(uid uuid) returns bigint language sql stable set search_path = '' as $$ select greatest(0, 2000 - greatest(0, coalesce((select sum(win::bigint - bet) from twax.casino_bets where who = uid and game = 'coin' and at > now() - interval '24 hours'), 0))) $$;
create or replace function twax.casino_json(me twax.users) returns jsonb language sql stable set search_path = '' as $$
  select jsonb_build_object('on', twax.setting('casino') = 'on', 'coin5', true, 'coinroom', twax.coin_room(me.id), 'max', twax.setting('casino_max')::int, 'cap', twax.setting('casino_loss')::int, 'lost', twax.casino_lost(me.id), 'cash', (select cash from market.users where twax = me.id) / 100, 'boost', (select jsonb_build_object('mult', mult, 'until', until) from twax.boosts where who = me.id and until > now()),
    'wheel', not exists (select 1 from twax.casino_wheel where who = me.id and day = (now() at time zone 'utc')::date), 'midnight', ((now() at time zone 'utc')::date + 1)::timestamp at time zone 'utc',
    'bj', (select jsonb_build_object('bet', bet, 'in', data -> 'in', 'me', data -> 'me', 'dl', jsonb_build_array(data -> 'dl' -> 0)) from twax.casino_hands where who = me.id and game = 'bj'), 'poker', (select jsonb_build_object('bet', bet, 'me', data -> 'me', 'fl', data -> 'fl') from twax.casino_hands where who = me.id and game = 'poker'),
    'tickets', (select coalesce(jsonb_agg(nums order by id), '[]') from twax.casino_tickets where who = me.id and day = (now() at time zone 'utc')::date), 'draws', (select coalesce(jsonb_agg(jsonb_build_object('day', d.day, 'nums', d.nums, 'mine', (select coalesce(jsonb_agg(jsonb_build_object('nums', x.nums, 'win', x.win) order by x.id), '[]') from twax.casino_tickets x where x.who = me.id and x.day = d.day)) order by d.day desc), '[]') from (select * from twax.casino_draws order by day desc limit 3) d)) $$;
create or replace function twax.casino(me twax.users, b jsonb) returns jsonb language plpgsql set search_path = '' as $$
declare g text := b ->> 'g'; mv text := coalesce(b ->> 'move', ''); bet int := coalesce((b ->> 'bet')::int, 0); win int := 0; r jsonb := '{}'; n int; i int; x int; today date := (now() at time zone 'utc')::date; top int := twax.setting('casino_max')::int; h twax.casino_hands; a int[]; d int[]; e int[]; ns int[]; pt bigint; dl bigint; room bigint; ok boolean; tk record; q jsonb; tot int := 0; cash0 bigint; bnk text; begin
  perform twax.wallet(me.id); perform twax.need(twax.setting('casino') = 'on' or me.role = 'owner', 'The Casino is closed right now.'); perform pg_advisory_xact_lock(772, hashtext(me.id::text));
  -- Lottery tickets from earlier days: draw the numbers if nobody has yet, and pay.
  for tk in select * from twax.casino_tickets where who = me.id and day < today and casino_tickets.win is null for update loop
    insert into twax.casino_draws values (tk.day, array(select z + 1 from unnest(twax.cards(20, array(select generate_series(20, 51)))) with ordinality u(z, o) order by o limit 4)) on conflict do nothing; select nums into ns from twax.casino_draws where day = tk.day; select count(*) into n from unnest(tk.nums) z where z = any (ns); x := case n when 4 then 10000 when 3 then 400 when 2 then 60 else 0 end;
    update twax.casino_tickets set win = x where id = tk.id; if x > 0 then insert into twax.casino_bets (who, game, bet, win) values (me.id, 'lotto', 0, x); perform twax.reward(me.id, x * 100, 'Casino: lottery win'); end if; end loop;
  if g is null then return twax.casino_json(me); end if;
  if g = 'wheel' then -- Free, once a day. Six good spots, six bad ones, all equally likely. Each bad one is 20% bigger than its good twin.
    perform twax.need(not exists (select 1 from twax.casino_wheel where who = me.id and day = today), 'You already spun today. Come back tomorrow.'); i := twax.rand(12); insert into twax.casino_wheel values (me.id, today, i) on conflict (who) do update set day = excluded.day, spot = excluded.spot;
    x := (array[50, -60, 250, -300, 100, -120, 0, 0, 500, -600, 150, -180])[i + 1]; if i = 6 then insert into twax.boosts values (me.id, 2, now() + interval '30 minutes') on conflict (who) do update set mult = 2, until = excluded.until; elsif i = 7 then insert into twax.boosts values (me.id, 0.5, now() + interval '36 minutes') on conflict (who) do update set mult = 0.5, until = excluded.until; end if;
    if x > 0 then perform twax.reward(me.id, x * 100, 'Wheel of Fortune'); elsif x < 0 then select cash into cash0 from market.users where twax = me.id; x := -least(-x, cash0 / 100)::int; if x < 0 then perform twax.spend(me.id, -x, 'Wheel of Fortune'); end if; end if; return twax.casino_json(me) || jsonb_build_object('r', jsonb_build_object('spot', i, 'points', x)); end if;
  if g = 'lotto' then select array_agg(distinct z::int order by z::int) into a from jsonb_array_elements_text(b -> 'nums') z; perform twax.need(cardinality(a) = 4 and a[1] >= 1 and a[4] <= 20, 'Pick 4 different numbers from 1 to 20.'); perform twax.need((select count(*) from twax.casino_tickets where who = me.id and day = today) < 5, 'You can have 5 tickets a day.');
    perform twax.casino_take(me, 20, 20, 'lottery ticket'); insert into twax.casino_tickets (who, day, nums) values (me.id, today, a); insert into twax.casino_bets (who, game, bet, win) values (me.id, g, 20, 0); return twax.casino_json(me); end if;
  if g = 'coin' then -- A deal of five flips, called ahead of time and settled together, so nobody can stop halfway. Each one adds or takes 20% of all their points.
    perform twax.need(jsonb_typeof(b -> 'picks') = 'array', 'The coin flip changed. Reload the page.'); perform twax.need(jsonb_array_length(b -> 'picks') = 5 and (select bool_and(z in ('heads', 'tails')) from jsonb_array_elements_text(b -> 'picks') z), 'Call heads or tails for all 5 flips.');
    perform market.lock(); select cash / 100 into cash0 from market.users where twax = me.id; perform twax.need(cash0 >= 10, 'You need at least 10 points for this.'); perform twax.need(cash0 <= 500000000, 'You are too rich for this game.'); perform twax.need(twax.casino_lost(me.id) < twax.setting('casino_loss')::int, 'You reached the limit for losing points here in 24 hours. Come back later.');
    pt := cash0; room := twax.coin_room(me.id); q := '[]'; for mv in select z from jsonb_array_elements_text(b -> 'picks') with ordinality u(z, o) order by o loop ok := twax.rand(100) < 45; dl := greatest(1, round(pt * 0.2)); if ok then dl := least(dl, greatest(0, cash0 + room - pt)); else dl := -dl; end if; pt := pt + dl; q := q || jsonb_build_object('side', case when ok then mv when mv = 'heads' then 'tails' else 'heads' end, 'ok', ok, 'd', dl, 'now', pt); end loop;
    insert into twax.casino_bets (who, game, bet, win) values (me.id, g, greatest(0, cash0 - pt), greatest(0, pt - cash0)); if pt > cash0 then perform twax.reward(me.id, (pt - cash0) * 100, 'Casino: coin flip win'); elsif pt < cash0 then perform twax.spend(me.id, cash0 - pt, 'Casino: coin flip'); end if;
    return twax.casino_json(me) || jsonb_build_object('r', jsonb_build_object('from', cash0, 'flips', q)); end if;
  if g in ('bj', 'poker') then select * into h from twax.casino_hands where who = me.id and game = g; end if; if g in ('bj', 'poker') and mv <> 'deal' then perform twax.need(h.who is not null, 'Start a new hand first.'); bet := h.bet; end if;
  if g = 'roulette' then select coalesce(sum((z ->> 'a')::int), 0), bool_and((z ->> 'a')::int > 0 and (z ->> 'a')::int % 10 = 0 and z ->> 'k' ~ '^(red|black|odd|even|low|high|[dc][1-3]|n([0-9]|[12][0-9]|3[0-7]))$')::int into bet, n from jsonb_array_elements(b -> 'bets') z; perform twax.need(n = 1 and jsonb_array_length(b -> 'bets') <= 20, 'Put some chips on the table first.'); end if;
  if g not in ('bj', 'poker') or mv = 'deal' then perform twax.need(bet >= 10 and bet % 10 = 0, 'Bets go up in tens.'); perform twax.need(bet <= top, 'The most you can bet at once is ' || top || ' points.'); perform twax.need(h.who is null, 'Finish the hand you have first.'); end if;
  bnk := case g when 'bj' then 'blackjack' when 'poker' then 'hold''em' else g end;
  if g = 'dice' then n := (b ->> 'under')::int; perform twax.need(n between 5 and 46, 'Pick a chance from 5 to 46.'); perform twax.casino_take(me, bet, bet, bnk); i := 1 + twax.rand(100); if i <= n then win := floor(bet * round(92.0 / n, 2)); end if; r := jsonb_build_object('roll', i);
  elsif g = 'slots' then perform twax.casino_take(me, bet, bet, bnk); i := twax.rand(1000); a := array(select z from generate_series(0, 5) z order by gen_random_uuid()); n := case when i < 1 then 0 when i < 4 then 1 when i < 12 then 2 when i < 30 then 3 when i < 60 then 4 end; if n is not null then win := bet * (array[50, 20, 10, 5, 3])[n + 1]; a := array[n, n, n]; elsif i < 420 then win := bet * 3 / 2; x := twax.rand(3); a := case x when 0 then array[a[1], a[1], a[2]] when 1 then array[a[1], a[2], a[1]] else array[a[2], a[1], a[1]] end; else a := a[1:3]; end if; r := jsonb_build_object('reels', a);
  elsif g = 'plinko' then perform twax.casino_take(me, bet, bet, bnk); a := array(select twax.rand(2) from generate_series(1, 14)); select sum(z) into n from unnest(a) z; win := bet / 10 * (array[3, 5, 12, 15, 25, 50, 120, 500])[abs(n - 7) + 1]; r := jsonb_build_object('path', a, 'slot', n);
  elsif g = 'roulette' then perform twax.casino_take(me, bet, bet, bnk); i := twax.rand(38); -- 37 is the double zero.
    for q in select z from jsonb_array_elements(b -> 'bets') z loop x := (q ->> 'a')::int; mv := q ->> 'k'; if mv like 'n%' then if substr(mv, 2)::int = i then win := win + x * 36; end if; elsif i between 1 and 36 then if mv = 'red' and i = any ('{1,3,5,7,9,12,14,16,18,19,21,23,25,27,30,32,34,36}') or mv = 'black' and not i = any ('{1,3,5,7,9,12,14,16,18,19,21,23,25,27,30,32,34,36}') or mv = 'odd' and i % 2 = 1 or mv = 'even' and i % 2 = 0 or mv = 'low' and i <= 18 or mv = 'high' and i > 18 then win := win + x * 2; elsif mv = 'd' || ((i - 1) / 12 + 1) or mv = 'c' || ((i - 1) % 3 + 1) then win := win + x * 3; end if; end if; end loop; r := jsonb_build_object('n', i);
  elsif g = 'bj' then -- The dealer stands on 17 and wins ties. A blackjack pays 3 to 2.
    if mv = 'deal' then perform twax.casino_take(me, bet, bet, bnk); a := twax.cards(4, null); d := a[3:4]; a := a[1:2]; tot := bet; if twax.bj(a) = 21 or twax.bj(d) = 21 then win := case when twax.bj(a) = 21 and twax.bj(d) = 21 then bet when twax.bj(a) = 21 then bet * 5 / 2 else 0 end; r := jsonb_build_object('me', a, 'dl', d, 'done', true); else insert into twax.casino_hands (who, game, bet, data) values (me.id, g, bet, jsonb_build_object('me', a, 'dl', d, 'in', bet)); return twax.casino_json(me) || jsonb_build_object('r', jsonb_build_object('me', a, 'dl', d[1:1])); end if;
    else a := array(select z::int from jsonb_array_elements_text(h.data -> 'me') z); d := array(select z::int from jsonb_array_elements_text(h.data -> 'dl') z); tot := (h.data ->> 'in')::int; perform twax.need(mv in ('hit', 'stand', 'double'), 'Hit, stand or double?'); if mv = 'double' then perform twax.need(cardinality(a) = 2, 'You can only double on your first two cards.'); perform twax.casino_take(me, bet, bet, bnk); tot := bet * 2; end if; if mv <> 'stand' then a := a || twax.cards(1, a || d); end if;
      if mv = 'hit' and twax.bj(a) < 21 then update twax.casino_hands set data = data || jsonb_build_object('me', a) where who = me.id and game = g; return twax.casino_json(me) || jsonb_build_object('r', jsonb_build_object('me', a, 'dl', d[1:1])); end if; if twax.bj(a) <= 21 then while twax.bj(d) < 17 loop d := d || twax.cards(1, a || d); end loop; if twax.bj(d) > 21 or twax.bj(a) > twax.bj(d) then win := tot * 2; end if; end if; r := jsonb_build_object('me', a, 'dl', d, 'done', true); end if; bet := tot;
  elsif g = 'poker' then -- Texas hold'em against the dealer. First bet, see the flop, then add twice the bet or fold. Winning pays 2.4 times the first bet.
    if mv = 'deal' then perform twax.casino_take(me, bet, bet * 3, bnk); a := twax.cards(9, null); insert into twax.casino_hands (who, game, bet, data) values (me.id, g, bet, jsonb_build_object('me', a[1:2], 'dl', a[3:4], 'fl', a[5:7], 'tr', a[8:9], 'in', bet)); return twax.casino_json(me) || jsonb_build_object('r', jsonb_build_object('me', a[1:2], 'fl', a[5:7])); end if;
    perform twax.need(mv in ('call', 'fold'), 'Call or fold?'); a := array(select z::int from jsonb_array_elements_text(h.data -> 'me') z); d := array(select z::int from jsonb_array_elements_text(h.data -> 'dl') z); e := array(select z::int from jsonb_array_elements_text((h.data -> 'fl') || (h.data -> 'tr')) z); r := jsonb_build_object('me', a, 'dl', d, 'board', e, 'done', true, 'mine', twax.hand(a || e), 'theirs', twax.hand(d || e), 'fold', mv = 'fold');
    if mv = 'call' then perform twax.casino_take(me, bet * 2, bet * 2, bnk); if twax.hand(a || e) > twax.hand(d || e) then win := bet * 54 / 10; elsif twax.hand(a || e) = twax.hand(d || e) then win := bet * 3; end if; bet := bet * 3; end if;
  else perform twax.need(false, 'That game isn''t here.'); end if;
  delete from twax.casino_hands where who = me.id and game = g; insert into twax.casino_bets (who, game, bet, win) values (me.id, g, bet, win); if win > 0 then perform twax.reward(me.id, win * 100::bigint, 'Casino: ' || bnk || ' win'); end if;
  return twax.casino_json(me) || jsonb_build_object('r', r || jsonb_build_object('win', win, 'bet', bet)); end $$;

alter table twax.vid_seen add column if not exists times int not null default 1; -- How often someone opened a video. Stops at 3.
create or replace function twax.vid_json(me twax.users, v twax.vids) returns jsonb language sql stable set search_path = '' as $$
  select jsonb_build_object('id', v.id, 'author', v.author, 'title', v.title, 'about', v.about, 'path', v.path, 'thumb', v.thumb, 'secs', v.secs, 'at', v.at, 'views', coalesce(sum(s.times) filter (where s.who <> v.author), 0), 'likes', count(*) filter (where s.liked), 'mine', coalesce(bool_or(s.liked) filter (where s.who = me.id), false)) from (select 1) one left join twax.vid_seen s on s.vid = v.id $$;
create or replace function twax.live_msg(c twax.live_chat) returns jsonb language sql stable set search_path = '' as $$ select jsonb_build_object('id', c.id, 'who', c.who, 'name', (select name from twax.users where id = c.who), 'text', c.body, 'points', c.points, 'at', c.at) $$;
create or replace function twax.vidz(me twax.users, action text, b jsonb) returns jsonb language plpgsql set search_path = '' as $$
declare lvl int := twax.rank(me.role); v twax.vids; p text; n bigint; t text; o jsonb := '[]'; hst twax.users; c twax.live_chat; begin
  if b ? 'vid' then select * into v from twax.vids where id = (b ->> 'vid')::uuid; perform twax.need(v.id is not null, 'That video is gone.'); end if;
  if action in ('vid_post', 'live_start') then perform twax.need(twax.setting('vidz') = 'on', 'Vidz is turned off right now.'); perform twax.need(me.muted_until is null or me.muted_until < now(), 'You are muted, so you can''t post right now.'); end if;
  case action
  when 'vids' then
    if lvl = 3 then begin execute 'select coalesce(jsonb_agg(name), ''[]'') from (select name from storage.objects o where bucket_id = ''vidz'' and created_at < now() - interval ''1 hour'' and not exists (select 1 from twax.vids v where v.path = o.name) limit 20) q' into o; exception when others then o := '[]'; end; end if; -- Files nobody can see any more. The owner's page removes them.
    return jsonb_build_object('list', (select coalesce(jsonb_agg(twax.vid_json(me, q.r) order by q.at desc), '[]') from (select x as r, x.at from twax.vids x join twax.users u on u.id = x.author and not u.banned where (b ->> 'before') is null or x.at < (b ->> 'before')::timestamptz order by x.at desc limit 24) q), 'left', 8 - (select count(*) from twax.vids where author = me.id), 'loose', o);
  when 'vid' then return twax.vid_json(me, v);
  when 'vid_mine' then return (select coalesce(jsonb_agg(path), '[]') from twax.vids where author = me.id);
  when 'vid_post' then
    p := b ->> 'path'; perform twax.need(p ~ ('^' || me.id || '/[0-9a-f-]{36}\.(webm|mp4)$'), 'That video can''t be posted.'); perform pg_advisory_xact_lock(773);
    begin execute 'select (metadata ->> ''size'')::bigint from storage.objects where bucket_id = ''vidz'' and name = $1' into n using p; exception when others then n := null; end; perform twax.need(n > 0, 'The video did not arrive. Try again.');
    perform twax.need((select count(*) from twax.vids where author = me.id) < 8, 'You can have 8 videos at a time. Delete an old one first.'); perform twax.need((select count(*) from twax.vids where author = me.id and at > now() - interval '24 hours') < 6, 'You can post 6 videos a day.');
    perform twax.need((select coalesce(sum(size), 0) from twax.vids) + n < 900000000, 'Twaxitivity is out of room for videos. Someone has to delete an old one first.');
    t := coalesce(b ->> 'thumb', ''); perform twax.need(t = '' or (t ~ '^data:image/(jpeg|webp);base64,[A-Za-z0-9+/=]+$' and length(t) < 40000), 'That picture can''t be used.');
    insert into twax.vids (author, title, about, path, thumb, secs, size) values (me.id, twax.words(b, 'title', 2, 60, 'The title'), twax.words(b, 'about', 0, 300, 'The description'), p, t, least(600, greatest(1, (b ->> 'secs')::int)), n) returning * into v; perform twax.poke('twax:all', 'vidz'); return twax.vid_json(me, v);
  when 'vid_view' then -- Opening a video is a view. Each one pays its maker 20 points, up to 3 times for each person. Your own don't count.
    if v.author <> me.id then insert into twax.vid_seen (vid, who) values (v.id, me.id) on conflict (vid, who) do update set times = twax.vid_seen.times + 1 where twax.vid_seen.times < 3 returning times into n; if n > 0 then perform twax.reward(v.author, 2000, 'Someone watched ' || v.title); end if; end if; return twax.vid_json(me, v);
  when 'vid_like' then insert into twax.vid_seen (vid, who, liked, times) values (v.id, me.id, (b ->> 'on')::boolean, 0) on conflict (vid, who) do update set liked = excluded.liked; return twax.vid_json(me, v);
  when 'vid_delete' then perform twax.need(v.author = me.id or lvl >= 1, 'You can''t delete that.'); delete from twax.vids where id = v.id; if v.author <> me.id then perform twax.note(me.name, 'deleted a video by ' || (select name from twax.users where id = v.author) || ': ' || v.title); end if; perform twax.poke('twax:all', 'vidz'); return jsonb_build_object('path', v.path);
  -- Chat and donations on a stream. Only the database can write to its channel, so names and amounts are always real.
  when 'live_log' then return (select coalesce(jsonb_agg(twax.live_msg(q) order by q.id), '[]') from (select * from twax.live_chat where host = (b ->> 'host')::uuid order by id desc limit 60) q);
  when 'live_say', 'live_give' then
    select u.* into hst from twax.lives l join twax.users u on u.id = l.who and not u.banned where l.who = (b ->> 'host')::uuid and l.seen > now() - interval '90 seconds'; perform twax.need(hst.id is not null and twax.setting('vidz') = 'on', 'This stream is over.'); t := twax.words(b, 'text', case when action = 'live_say' then 1 else 0 end, 200, 'Your message'); perform twax.need(t = '' or me.muted_until is null or me.muted_until < now(), 'You are muted right now.');
    perform twax.need((select count(*) from twax.live_chat where who = me.id and at > now() - interval '10 seconds') < 5, 'Slow down a little.'); perform twax.need(action = 'live_give' or (select count(*) from twax.live_chat where host = hst.id and at > now() - interval '10 seconds') < 20, 'The chat is very busy. Try again in a moment.');
    if action = 'live_give' then perform twax.need(me.id <> hst.id, 'You can''t donate to yourself.'); perform twax.need(coalesce(b ->> 'points', '') ~ '^\d{1,5}$' and (b ->> 'points')::int between 1 and 10000, 'You can donate 1 to 10,000 points at a time.'); perform twax.need(me.created_at < now() - interval '1 day', 'New accounts can donate after one day.'); n := (b ->> 'points')::int; perform twax.spend(me.id, n, 'Donated to ' || hst.name); perform twax.reward(hst.id, n * 100, 'Donation from ' || me.name); end if;
    insert into twax.live_chat (host, who, body, points) values (hst.id, me.id, t, coalesce(n, 0)) returning * into c; perform twax.poke('twax:livechat:' || hst.id, 'say', twax.live_msg(c)); return twax.live_msg(c);
  when 'live_unsay' then select * into c from twax.live_chat where id = (b ->> 'id')::bigint; perform twax.need(c.id is not null, 'That message is gone.'); perform twax.need(c.points = 0, 'Donations stay in the chat.'); perform twax.need(me.id in (c.who, c.host) or lvl > (select twax.rank(role) from twax.users where id = c.who), 'You can''t delete that.'); delete from twax.live_chat where id = c.id; perform twax.poke('twax:livechat:' || c.host, 'gone', jsonb_build_object('id', c.id));
  when 'live_start' then delete from twax.live_chat where host = me.id; delete from twax.lives where seen < now() - interval '90 seconds'; perform twax.need((select count(*) from twax.lives where who <> me.id) < 5, '5 people are live already. Try again when someone stops.');
    insert into twax.lives (who, title) values (me.id, twax.words(b, 'title', 2, 60, 'The title')) on conflict (who) do update set title = excluded.title, at = now(), seen = now(); perform twax.poke('twax:all', 'vidz');
  when 'live_beat' then update twax.lives set seen = now() where who = me.id; return jsonb_build_object('in', found and twax.setting('vidz') = 'on');
  when 'live_stop' then delete from twax.lives where who = me.id; perform twax.poke('twax:all', 'vidz');
  when 'live_end' then perform twax.need(lvl >= 1, 'Staff only.'); perform twax.need((select twax.rank(role) from twax.users where id = (b ->> 'who')::uuid) < lvl, 'You can''t stop someone at your level or above.'); delete from twax.lives where who = (b ->> 'who')::uuid; perform twax.note(me.name, 'stopped the stream of ' || (select name from twax.users where id = (b ->> 'who')::uuid)); perform twax.poke('twax:live:' || (b ->> 'who'), 'end'); perform twax.poke('twax:all', 'vidz');
  end case; return '{}'; end $$;

-- ---------- Chess ----------
-- The database knows the rules, so a changed page can't play an illegal move, stop the clock or make up a result.
insert into twax.settings values ('chess_ranks', '[{"name":"Pawn","icon":"♟","from":0},{"name":"Knight","icon":"♞","from":900},{"name":"Bishop","icon":"♝","from":1100},{"name":"Rook","icon":"♜","from":1300},{"name":"Queen","icon":"♛","from":1500},{"name":"King","icon":"♚","from":1750},{"name":"Grandmaster","icon":"👑","from":2000}]') on conflict do nothing;
create table if not exists twax.chess_elo (who uuid primary key references twax.users on delete cascade, elo int not null default 800, peak int not null default 800, w int not null default 0, d int not null default 0, l int not null default 0, day date not null default current_date, paid int not null default 0);
create table if not exists twax.chess_tours (id bigint generated always as identity primary key, name text not null, starts timestamptz not null, mins int not null, base int not null, inc int not null, weekly boolean not null default false, done boolean not null default false, unique (name, starts));
create table if not exists twax.chess_players (tour bigint not null references twax.chess_tours on delete cascade, who uuid not null references twax.users on delete cascade, score int not null default 0, games int not null default 0, wins int not null default 0, seen timestamptz, foe uuid, place int, primary key (tour, who));
create table if not exists twax.chess_games (id uuid primary key default gen_random_uuid(), white uuid references twax.users on delete set null, black uuid references twax.users on delete set null, host uuid not null references twax.users on delete cascade, code text, target uuid references twax.users on delete cascade, side text not null default 'r', base int not null, inc int not null, rated boolean not null default true, tour bigint references twax.chess_tours on delete set null,
  pos jsonb not null default '{"b":"rnbqkbnrpppppppp................................PPPPPPPPRNBQKBNR","t":"w","c":"KQkq","e":-1,"h":0}', keys text[] not null default '{}', moves text not null default '', n int not null default 0, wms int not null default 0, bms int not null default 0, last timestamptz not null default now(), status text not null default 'open' check (status in ('open', 'on', 'done')), result text, why text, draw uuid, we int, be int, wd int, bd int, at timestamptz not null default now(), ended timestamptz); -- we, be: ratings before. wd, bd: how they changed.
create index if not exists chess_games_white on twax.chess_games (white, at desc); create index if not exists chess_games_black on twax.chess_games (black, at desc); create index if not exists chess_games_status on twax.chess_games (status) where status <> 'done';
revoke all on twax.chess_elo, twax.chess_tours, twax.chess_players, twax.chess_games from public, anon, authenticated;
-- Is square i (0 is a8, 63 is h1) attacked by white (w) or black?
create or replace function twax.ch_hit(b text, i int, w boolean) returns boolean language plpgsql immutable set search_path = '' as $$
declare r int := i / 8; f int := i % 8; q int; g int; k int; c text; dx int[] := '{-1,-1,1,1,-1,1,0,0}'; dy int[] := '{-1,1,-1,1,0,0,-1,1}'; nx int[] := '{-2,-2,-1,-1,1,1,2,2}'; ny int[] := '{-1,1,-2,2,-2,2,-1,1}'; begin
  q := r + (case when w then 1 else -1 end); if q between 0 and 7 then if f > 0 and substr(b, q * 8 + f, 1) = (case when w then 'P' else 'p' end) then return true; end if; if f < 7 and substr(b, q * 8 + f + 2, 1) = (case when w then 'P' else 'p' end) then return true; end if; end if;
  for k in 1..8 loop
    q := r + nx[k]; g := f + ny[k]; if q between 0 and 7 and g between 0 and 7 and substr(b, q * 8 + g + 1, 1) = (case when w then 'N' else 'n' end) then return true; end if;
    q := r + dx[k]; g := f + dy[k]; if q between 0 and 7 and g between 0 and 7 and substr(b, q * 8 + g + 1, 1) = (case when w then 'K' else 'k' end) then return true; end if;
    while q between 0 and 7 and g between 0 and 7 loop c := substr(b, q * 8 + g + 1, 1); if c <> '.' then if c = (case when w then 'Q' else 'q' end) or c = (case when k <= 4 then case when w then 'B' else 'b' end else case when w then 'R' else 'r' end end) then return true; end if; exit; end if; q := q + dx[k]; g := g + dy[k]; end loop;
  end loop; return false; end $$;
-- Plays a move from square i to j. Gives the new position, or nothing when the move is not allowed.
create or replace function twax.ch_go(p jsonb, i int, j int, q text) returns jsonb language plpgsql immutable set search_path = '' as $$
declare b text := p ->> 'b'; w boolean := p ->> 't' = 'w'; c text := substr(b, i + 1, 1); x text := substr(b, j + 1, 1); u text := lower(c); dr int := j / 8 - i / 8; df int := j % 8 - i % 8; s int; k int; ep int := (p ->> 'e')::int; cs text := p ->> 'c'; e2 int := -1; take boolean; begin
  if i = j or i not between 0 and 63 or j not between 0 and 63 or c = '.' or (c = upper(c)) <> w or (x <> '.' and (x = upper(x)) = w) then return null; end if; take := x <> '.';
  if u = 'p' then
    s := case when w then -1 else 1 end; if df = 0 then if take then return null; end if; if dr = s then null; elsif dr = 2 * s and i / 8 = (case when w then 6 else 1 end) and substr(b, i + s * 8 + 1, 1) = '.' then e2 := i + s * 8; else return null; end if; elsif abs(df) = 1 and dr = s then if not take then if j <> ep then return null; end if; b := overlay(b placing '.' from j - s * 8 + 1 for 1); take := true; end if; else return null; end if;
    if (j < 8 or j > 55) <> (coalesce(q, '') in ('q', 'r', 'b', 'n')) then return null; end if;
  else if coalesce(q, '') <> '' then return null; end if;
    if u = 'n' then if abs(dr * df) <> 2 then return null; end if;
    elsif u = 'k' and dr = 0 and abs(df) = 2 then
      if i <> (case when w then 60 else 4 end) or position(case when df > 0 then case when w then 'K' else 'k' end else case when w then 'Q' else 'q' end end in cs) = 0 then return null; end if; for k in least(i, case when df > 0 then 63 - case when w then 0 else 56 end else i - 4 end) + 1 .. greatest(i, case when df > 0 then 63 - case when w then 0 else 56 end else i - 4 end) - 1 loop if substr(b, k + 1, 1) <> '.' then return null; end if; end loop;
      if twax.ch_hit(b, i, not w) or twax.ch_hit(b, i + sign(df)::int, not w) then return null; end if; b := overlay(b placing '.' from case when df > 0 then j + 2 else j - 1 end for 1); b := overlay(b placing case when w then 'R' else 'r' end from case when df > 0 then j else j + 2 end for 1);
    elsif u = 'k' then if abs(dr) > 1 or abs(df) > 1 then return null; end if;
    else if not ((u in ('b', 'q') and abs(dr) = abs(df)) or (u in ('r', 'q') and (dr = 0 or df = 0))) then return null; end if; s := sign(dr)::int * 8 + sign(df)::int; k := i + s; while k <> j loop if substr(b, k + 1, 1) <> '.' then return null; end if; k := k + s; end loop; end if;
  end if;
  b := overlay(b placing '.' from i + 1 for 1); b := overlay(b placing case when coalesce(q, '') <> '' then case when w then upper(q) else q end else c end from j + 1 for 1); if twax.ch_hit(b, position(case when w then 'K' else 'k' end in b) - 1, not w) then return null; end if;
  foreach k in array array[i, j] loop cs := translate(cs, case k when 60 then 'KQ' when 4 then 'kq' when 63 then 'K' when 56 then 'Q' when 7 then 'k' when 0 then 'q' else '' end, ''); end loop;
  return jsonb_build_object('b', b, 't', case when w then 'b' else 'w' end, 'c', cs, 'e', e2, 'h', case when u = 'p' or take then 0 else (p ->> 'h')::int + 1 end); end $$;
create or replace function twax.ch_any(p jsonb) returns boolean language plpgsql immutable set search_path = '' as $$
declare b text := p ->> 'b'; w boolean := p ->> 't' = 'w'; i int; j int; c text; begin for i in 0..63 loop c := substr(b, i + 1, 1); if c = '.' or (c = upper(c)) <> w then continue; end if; for j in 0..63 loop if twax.ch_go(p, i, j, case when lower(c) = 'p' and (j < 8 or j > 55) then 'q' else '' end) is not null then return true; end if; end loop; end loop; return false; end $$;
create or replace function twax.ch_key(p jsonb) returns text language plpgsql immutable set search_path = '' as $$
declare e int := (p ->> 'e')::int; r int; x int; real boolean := false; begin if e >= 0 then r := e + case when p ->> 't' = 'w' then 8 else -8 end; foreach x in array '{-1,1}'::int[] loop if e % 8 + x between 0 and 7 and lower(substr(p ->> 'b', r + x + 1, 1)) = 'p' and twax.ch_go(p, r + x, e, '') is not null then real := true; end if; end loop; end if; return (p ->> 'b') || (p ->> 't') || (p ->> 'c') || case when real then e::text else '' end; end $$;
-- Too few pieces left for anyone to win
create or replace function twax.ch_bare(b text) returns boolean language sql immutable set search_path = '' as $$ with l as (select lower(substr(b, i + 1, 1)) c, (i / 8 + i) % 2 s from generate_series(0, 63) i where lower(substr(b, i + 1, 1)) not in ('.', 'k')) select (select count(*) from l) = 0 or ((select count(*) from l) = 1 and (select c from l) in ('b', 'n')) or (not exists (select 1 from l where c <> 'b') and (select count(distinct s) from l) = 1) $$;
create or replace function twax.ch_json(g twax.chess_games) returns jsonb language sql stable set search_path = '' as $$ select jsonb_build_object('id', g.id, 'white', g.white, 'black', g.black, 'host', g.host, 'code', g.code, 'base', g.base, 'inc', g.inc, 'rated', g.rated, 'tour', g.tour, 'moves', g.moves, 'n', g.n, 'w', g.wms, 'b', g.bms, 'ago', greatest(0, floor(extract(epoch from now() - g.last) * 1000)), 'status', g.status, 'result', g.result, 'why', g.why, 'draw', g.draw, 'we', g.we, 'be', g.be, 'wd', g.wd, 'bd', g.bd, 'at', g.at, 'side', g.side) $$;
create or replace function twax.ch_elo(uid uuid) returns twax.chess_elo language plpgsql set search_path = '' as $$ declare e twax.chess_elo; begin insert into twax.chess_elo (who) values (uid) on conflict do nothing; select * into e from twax.chess_elo where who = uid; return e; end $$;
create or replace function twax.ch_tell(g twax.chess_games) returns void language plpgsql set search_path = '' as $$ begin perform twax.poke('twax:user:' || g.white, 'chess', twax.ch_json(g)); perform twax.poke('twax:user:' || g.black, 'chess', twax.ch_json(g)); end $$;
-- Ends a game: ratings, tournament score and points.
create or replace function twax.ch_end(gid uuid, res text, reason text) returns twax.chess_games language plpgsql set search_path = '' as $$
declare g twax.chess_games; a twax.chess_elo; z twax.chess_elo; s numeric; ex numeric; da int := 0; dz int := 0; ka int; kz int; u record; begin
  select * into g from twax.chess_games where id = gid and status = 'on' for update; if g.id is null then select * into g from twax.chess_games where id = gid; return g; end if; a := twax.ch_elo(g.white); z := twax.ch_elo(g.black); s := case res when '1-0' then 1 when '0-1' then 0 else .5 end;
  if res <> '*' and g.rated and g.n >= 2 and (g.tour is not null or (select count(*) from twax.chess_games q where q.status = 'done' and q.rated and q.wd is not null and q.tour is null and q.ended > now() - interval '24 hours' and least(q.white, q.black) = least(g.white, g.black) and greatest(q.white, q.black) = greatest(g.white, g.black)) < 6) then
    ex := 1 / (1 + power(10::numeric, (z.elo - a.elo) / 400.0)); ka := case when a.w + a.d + a.l < 15 then 40 when a.elo < 1900 then 24 else 16 end; kz := case when z.w + z.d + z.l < 15 then 40 when z.elo < 1900 then 24 else 16 end; da := greatest(100 - a.elo, round(ka * (s - ex))); dz := greatest(100 - z.elo, round(kz * (ex - s)));
    update twax.chess_elo set elo = elo + da, peak = greatest(peak, elo + da), w = w + (s = 1)::int, d = d + (s = .5)::int, l = l + (s = 0)::int where who = g.white; update twax.chess_elo set elo = elo + dz, peak = greatest(peak, elo + dz), w = w + (s = 0)::int, d = d + (s = .5)::int, l = l + (s = 1)::int where who = g.black;
    if g.n >= 16 then for u in select * from (values (g.white, s), (g.black, 1 - s)) v(who, pt) loop update twax.chess_elo set paid = case when day = current_date then paid + 1 else 1 end, day = current_date where who = u.who and (day <> current_date or paid < 10); if found then perform twax.reward(u.who, (case u.pt when 1 then 800 when .5 then 400 else 200 end)::bigint, 'Chess'); end if; end loop; end if;
  else da := null; dz := null; end if;
  if g.tour is not null and res <> '*' then update twax.chess_players set score = score + (2 * s)::int, games = games + 1, wins = wins + (s = 1)::int, foe = g.black where tour = g.tour and who = g.white; update twax.chess_players set score = score + (2 - 2 * s)::int, games = games + 1, wins = wins + (s = 0)::int, foe = g.white where tour = g.tour and who = g.black; end if;
  update twax.chess_games set status = 'done', result = res, why = reason, ended = now(), wd = da, bd = dz, draw = null where id = gid returning * into g; perform twax.ch_tell(g); return g; end $$;
-- Time ran out, or someone never showed up.
create or replace function twax.ch_late(g twax.chess_games) returns twax.chess_games language plpgsql set search_path = '' as $$
declare w boolean := g.pos ->> 't' = 'w'; gone numeric := extract(epoch from now() - g.last) * 1000; begin if g.status <> 'on' then return g; end if; if g.n < 2 then if gone > 45000 then if g.tour is not null then update twax.chess_players set seen = null where tour = g.tour and who = case when w then g.white else g.black end; end if; return twax.ch_end(g.id, '*', 'noshow'); end if; return g; end if;
  if gone > (case when w then g.wms else g.bms end) + 300 then return twax.ch_end(g.id, case when (g.pos ->> 'b') !~ case when w then '[pnbrq]' else '[PNBRQ]' end then '½-½' when w then '0-1' else '1-0' end, 'time'); end if; return g; end $$;
create or replace function twax.ch_start(gid uuid, a uuid, z uuid) returns twax.chess_games language plpgsql set search_path = '' as $$ declare g twax.chess_games; begin update twax.chess_games set white = a, black = z, status = 'on', last = now(), at = now(), wms = base * 1000, bms = base * 1000, we = (twax.ch_elo(a)).elo, be = (twax.ch_elo(z)).elo, keys = array[twax.ch_key(pos)] where id = gid returning * into g; delete from twax.chess_games where status = 'open' and id <> gid and host in (a, z); perform twax.ch_tell(g); return g; end $$;
-- The weekly tournaments, in New York time: Tuesday 5 PM, Friday 5 PM and Sunday 3 PM. Makes the next ones, and pays the ones that are over.
create or replace function twax.ch_tours() returns void language plpgsql set search_path = '' as $$
declare t record; l timestamp := now() at time zone 'America/New_York'; s timestamp; p record; n int; begin
  for t in select * from (values ('Tuesday Arena', 2, 17, 45, 300, 0), ('Friday Blitz', 5, 17, 30, 180, 2), ('Sunday Rapid', 0, 15, 60, 600, 0)) v(name, dow, hr, mins, base, inc) loop s := date_trunc('day', l) + ((t.dow - extract(dow from l)::int + 7) % 7) * interval '1 day' + t.hr * interval '1 hour'; if s + t.mins * interval '1 minute' < l then s := s + interval '7 days'; end if; insert into twax.chess_tours (name, starts, mins, base, inc, weekly) values (t.name, s at time zone 'America/New_York', t.mins, t.base, t.inc, true) on conflict do nothing; end loop;
  for t in select * from twax.chess_tours where not done and starts + mins * interval '1 minute' < now() for update skip locked loop
    if t.starts + (t.mins + 2 * t.base / 60 + 5) * interval '1 minute' > now() and exists (select 1 from twax.chess_games where tour = t.id and status = 'on') then continue; end if; for p in select * from twax.chess_games where tour = t.id and status = 'on' loop perform twax.ch_end(p.id, '*', 'over'); end loop; select count(*) into n from twax.chess_players where tour = t.id and games > 0; update twax.chess_tours set done = true where id = t.id;
    for p in select who, games, row_number() over (order by score desc, wins desc, games, who) r from twax.chess_players where tour = t.id and games > 0 loop update twax.chess_players set place = p.r where tour = t.id and who = p.who; if n >= 3 then if p.r <= 3 then perform twax.reward(p.who, (array[30000, 15000, 7500])[p.r]::bigint, t.name || ', place ' || p.r); elsif p.games >= 2 then perform twax.reward(p.who, 1500, t.name); end if; end if; end loop; perform twax.poke('twax:all', 'chess');
  end loop; end $$;
create or replace function twax.chess(me twax.users, action text, b jsonb) returns jsonb language plpgsql set search_path = '' as $$
declare lvl int := twax.rank(me.role); g twax.chess_games; o twax.chess_games; t twax.chess_tours; p jsonb; m text; w boolean; gone int; q record; v text; left0 int; begin
  if b ? 'id' then select * into g from twax.chess_games where id = (b ->> 'id')::uuid; perform twax.need(g.id is not null, 'That game is gone.'); end if; if b ? 'tour' then select * into t from twax.chess_tours where id = (b ->> 'tour')::bigint; perform twax.need(t.id is not null, 'That tournament is gone.'); end if;
  case action
  when 'chess' then
    perform twax.ch_elo(me.id); perform twax.ch_tours(); delete from twax.chess_games where status = 'open' and last < now() - case when code is null and target is null then interval '60 seconds' else interval '60 minutes' end; for g in select * from twax.chess_games where status = 'on' and last < now() - interval '45 seconds' loop perform twax.ch_late(g); end loop;
    return jsonb_build_object('me', (select to_jsonb(e) from twax.chess_elo e where who = me.id), 'ranks', twax.setting('chess_ranks')::jsonb, 'top', (select coalesce(jsonb_agg(jsonb_build_object('who', e.who, 'elo', e.elo, 'peak', e.peak, 'w', e.w, 'd', e.d, 'l', e.l) order by e.elo desc, e.w desc), '[]') from (select x.* from twax.chess_elo x join twax.users u on u.id = x.who and not u.banned where x.w + x.d + x.l > 0 order by x.elo desc, x.w desc limit 100) e),
      'open', (select coalesce(jsonb_agg(twax.ch_json(x) order by x.at), '[]') from twax.chess_games x join twax.users u on u.id = x.host where x.status = 'open' and x.code is null and (x.target is null or me.id in (x.target, x.host))), 'on', (select coalesce(jsonb_agg(twax.ch_json(x) order by (me.id in (x.white, x.black)) desc, x.we + x.be desc), '[]') from (select * from twax.chess_games where status = 'on' order by at desc limit 30) x), 'mine', (select coalesce(jsonb_agg(twax.ch_json(x) order by x.at desc), '[]') from (select * from twax.chess_games where status = 'done' and result <> '*' and me.id in (white, black) order by at desc limit 30) x),
      'tours', (select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'name', x.name, 'starts', x.starts, 'mins', x.mins, 'base', x.base, 'inc', x.inc, 'weekly', x.weekly, 'done', x.done, 'in', exists (select 1 from twax.chess_players where tour = x.id and who = me.id), 'n', (select count(*) from twax.chess_players where tour = x.id), 'top', (select coalesce(jsonb_agg(jsonb_build_object('who', y.who, 'score', y.score, 'games', y.games, 'wins', y.wins) order by y.score desc, y.wins desc, y.games, y.who), '[]') from (select * from twax.chess_players where tour = x.id order by score desc, wins desc, games, who limit 50) y)) order by x.done, case when x.done then -extract(epoch from x.starts) else extract(epoch from x.starts) end), '[]') from (select * from twax.chess_tours where not done union all (select * from twax.chess_tours z where z.done and exists (select 1 from twax.chess_players where tour = z.id and games > 0) order by starts desc limit 4)) x), 'now', now());
  when 'chess_get' then if g.status = 'open' and g.host = me.id then update twax.chess_games set last = now() where id = g.id; end if; perform twax.need(g.status <> 'open' or g.code is null or g.host = me.id, 'That game is private.'); g := twax.ch_late(g); return twax.ch_json(g);
  when 'chess_games' then return (select coalesce(jsonb_agg(twax.ch_json(x) order by x.at desc), '[]') from (select * from twax.chess_games where status = 'done' and result <> '*' and (b ->> 'who')::uuid in (white, black) order by at desc limit 40) x);
  when 'chess_seek' then -- Play someone: whoever is waiting, one person, or anyone who has the code.
    perform pg_advisory_xact_lock(773); select * into o from twax.chess_games where status = 'on' and me.id in (white, black) limit 1; o := case when o.id is null then o else twax.ch_late(o) end; if o.status = 'on' then return twax.ch_json(o); end if; delete from twax.chess_games where status = 'open' and host = me.id; perform twax.need((b ->> 'base')::int between 30 and 3600 and (b ->> 'inc')::int between 0 and 30, 'Pick another time.'); v := coalesce(b ->> 'side', 'r'); perform twax.need(v in ('w', 'b', 'r'), 'Pick a color.');
    if not coalesce((b ->> 'private')::boolean, false) and not b ? 'who' then select x.* into o from twax.chess_games x join twax.users u on u.id = x.host and not u.banned where x.status = 'open' and x.code is null and x.target is null and x.last > now() - interval '20 seconds' and x.base = (b ->> 'base')::int and x.inc = (b ->> 'inc')::int and x.rated = (b ->> 'rated')::boolean and not exists (select 1 from twax.blocks k where (k.who = me.id and k.blocked = x.host) or (k.who = x.host and k.blocked = me.id)) order by abs((twax.ch_elo(x.host)).elo - (twax.ch_elo(me.id)).elo) limit 1; if o.id is not null then w := random() < .5; return twax.ch_json(twax.ch_start(o.id, case when w then me.id else o.host end, case when w then o.host else me.id end)); end if; end if;
    if b ? 'who' then perform twax.need((b ->> 'who')::uuid <> me.id and exists (select 1 from twax.users where id = (b ->> 'who')::uuid and not banned) and not exists (select 1 from twax.blocks k where (k.who = me.id and k.blocked = (b ->> 'who')::uuid) or (k.who = (b ->> 'who')::uuid and k.blocked = me.id)), 'You can''t challenge that person.'); end if;
    insert into twax.chess_games (host, code, target, side, base, inc, rated) values (me.id, case when coalesce((b ->> 'private')::boolean, false) then upper(translate(substr(md5(random()::text), 1, 5), '01', 'xy')) end, (b ->> 'who')::uuid, v, (b ->> 'base')::int, (b ->> 'inc')::int, (b ->> 'rated')::boolean) returning * into g; if g.target is not null then perform twax.poke('twax:user:' || g.target, 'chess', twax.ch_json(g)); end if; return twax.ch_json(g);
  when 'chess_join' then perform pg_advisory_xact_lock(773); if b ? 'code' then select * into g from twax.chess_games where status = 'open' and code = upper(btrim(b ->> 'code')); perform twax.need(g.id is not null, 'No game has that code.'); end if; perform twax.need(g.status = 'open', 'That game already started.'); perform twax.need(g.host <> me.id, 'That is your own game. Send the code to a friend.'); perform twax.need(g.target is null or g.target = me.id, 'That challenge is for someone else.'); perform twax.need(not exists (select 1 from twax.chess_games where status = 'on' and (me.id in (white, black) or g.host in (white, black))), 'One of you is still playing another game.'); w := case g.side when 'w' then false when 'b' then true else random() < .5 end; return twax.ch_json(twax.ch_start(g.id, case when w then me.id else g.host end, case when w then g.host else me.id end));
  when 'chess_cancel' then delete from twax.chess_games where status = 'open' and (host = me.id or target = me.id) and (not b ? 'id' or id = (b ->> 'id')::uuid);
  when 'chess_move' then
    select * into g from twax.chess_games where id = g.id for update; g := twax.ch_late(g); if g.status <> 'on' or g.n <> (b ->> 'n')::int then return twax.ch_json(g); end if; w := g.pos ->> 't' = 'w'; perform twax.need(me.id = case when w then g.white else g.black end, 'It isn''t your turn.'); m := b ->> 'm'; perform twax.need(m ~ '^[a-h][1-8][a-h][1-8][qrbn]?$', 'That is not a move.');
    p := twax.ch_go(g.pos, (56 - ascii(substr(m, 2, 1))) * 8 + ascii(substr(m, 1, 1)) - 97, (56 - ascii(substr(m, 4, 1))) * 8 + ascii(substr(m, 3, 1)) - 97, substr(m, 5, 1)); perform twax.need(p is not null, 'That move isn''t allowed.'); gone := case when g.n < 2 then 0 else greatest(0, floor(extract(epoch from now() - g.last) * 1000) - 150) end; left0 := greatest(100, case when w then g.wms else g.bms end - gone) + case when g.n < 2 then 0 else g.inc * 1000 end;
    update twax.chess_games set pos = p, keys = case when (p ->> 'h')::int = 0 then array[twax.ch_key(p)] else keys || twax.ch_key(p) end, moves = btrim(moves || ' ' || m), n = n + 1, last = now(), wms = case when w then left0 else wms end, bms = case when w then bms else left0 end, draw = case when draw = me.id then draw end where id = g.id returning * into g;
    if not twax.ch_any(p) then g := case when twax.ch_hit(p ->> 'b', position(case when w then 'k' else 'K' end in p ->> 'b') - 1, w) then twax.ch_end(g.id, case when w then '1-0' else '0-1' end, 'mate') else twax.ch_end(g.id, '½-½', 'stalemate') end; elsif twax.ch_bare(p ->> 'b') then g := twax.ch_end(g.id, '½-½', 'material'); elsif (p ->> 'h')::int >= 100 then g := twax.ch_end(g.id, '½-½', 'fifty'); elsif (select count(*) from unnest(g.keys) k where k = twax.ch_key(p)) >= 3 then g := twax.ch_end(g.id, '½-½', 'repeat'); elsif g.n >= 500 then g := twax.ch_end(g.id, '½-½', 'fifty'); else perform twax.ch_tell(g); end if; return twax.ch_json(g);
  when 'chess_resign' then perform twax.need(me.id in (g.white, g.black), 'That isn''t your game.'); g := twax.ch_late(g); if g.status = 'on' then g := twax.ch_end(g.id, case when g.n < 2 then '*' when me.id = g.white then '0-1' else '1-0' end, case when g.n < 2 then 'noshow' else 'resign' end); end if; return twax.ch_json(g);
  when 'chess_draw' then perform twax.need(me.id in (g.white, g.black) and g.n >= 2, 'You can offer a draw after the first moves.'); g := twax.ch_late(g); if g.status = 'on' then if not coalesce((b ->> 'yes')::boolean, true) then update twax.chess_games set draw = null where id = g.id returning * into g; perform twax.ch_tell(g); elsif g.draw is not null and g.draw <> me.id then g := twax.ch_end(g.id, '½-½', 'agreed'); else update twax.chess_games set draw = me.id where id = g.id returning * into g; perform twax.ch_tell(g); end if; end if; return twax.ch_json(g);
  when 'chess_enter' then perform twax.need(not t.done and t.starts + t.mins * interval '1 minute' > now(), 'That tournament is over.'); if (b ->> 'on')::boolean then insert into twax.chess_players (tour, who) values (t.id, me.id) on conflict do nothing; else delete from twax.chess_players where tour = t.id and who = me.id and games = 0; update twax.chess_players set seen = null where tour = t.id and who = me.id; end if; perform twax.poke('twax:all', 'chess');
  when 'chess_arena' then -- Sent every few seconds by everyone who waits for their next opponent.
    perform pg_advisory_xact_lock(773); select * into o from twax.chess_games where status = 'on' and me.id in (white, black) limit 1; if o.id is not null then o := twax.ch_late(o); if o.status = 'on' then return twax.ch_json(o); end if; end if; if t.starts > now() or t.starts + t.mins * interval '1 minute' < now() then return null; end if; update twax.chess_players set seen = now() where tour = t.id and who = me.id; perform twax.need(found, 'Join the tournament first.');
    select x.who into q from twax.chess_players x, twax.chess_players y where x.tour = t.id and y.tour = t.id and y.who = me.id and x.who <> me.id and x.seen > now() - interval '9 seconds' and not exists (select 1 from twax.chess_games where status = 'on' and x.who in (white, black)) order by (x.who = y.foe or x.foe = me.id), abs(x.score - y.score), x.seen limit 1; if q.who is null then return null; end if;
    w := (select count(*) filter (where white = me.id) <= count(*) filter (where black = me.id) from twax.chess_games where tour = t.id and me.id in (white, black)); insert into twax.chess_games (host, base, inc, rated, tour) values (me.id, t.base, t.inc, true, t.id) returning * into g; return twax.ch_json(twax.ch_start(g.id, case when w then me.id else q.who end, case when w then q.who else me.id end));
  when 'chess_tour' then perform twax.need(lvl >= 1, 'Only staff can make tournaments.'); if b ? 'drop' then delete from twax.chess_tours where id = (b ->> 'drop')::bigint and not weekly and starts > now(); else perform twax.need((b ->> 'starts')::timestamptz between now() - interval '1 minute' and now() + interval '60 days', 'Pick a time in the next 60 days.'); perform twax.need((b ->> 'mins')::int between 10 and 180 and (b ->> 'base')::int between 30 and 1800 and (b ->> 'inc')::int between 0 and 30, 'Pick other times.'); perform twax.need((select count(*) from twax.chess_tours where not done and not weekly) < 6, 'There are 6 extra tournaments already.'); insert into twax.chess_tours (name, starts, mins, base, inc) values (twax.words(b, 'name', 2, 40, 'The name'), (b ->> 'starts')::timestamptz, (b ->> 'mins')::int, (b ->> 'base')::int, (b ->> 'inc')::int); perform twax.note(me.name, 'made the chess tournament ' || (b ->> 'name')); end if; perform twax.poke('twax:all', 'chess');
  when 'chess_ranks' then perform twax.need(lvl = 3, 'Only the owner can change the ranks.'); p := b -> 'ranks'; perform twax.need(jsonb_typeof(p) = 'array' and jsonb_array_length(p) between 2 and 12 and (p -> 0 ->> 'from') = '0', 'The first rank has to start at 0.'); gone := -1; for p in select value from jsonb_array_elements(p) loop perform twax.words(p, 'name', 1, 20, 'The name of a rank'); perform twax.need(coalesce(p ->> 'from', '') ~ '^\d{1,4}$' and (p ->> 'from')::int > gone, 'Every rank has to start higher than the one before.'); gone := (p ->> 'from')::int; end loop; update twax.settings set value = (select jsonb_agg(jsonb_build_object('name', btrim(x ->> 'name'), 'icon', coalesce(nullif(left(x ->> 'icon', 8), ''), '♟'), 'from', (x ->> 'from')::int))::text from jsonb_array_elements(b -> 'ranks') x) where key = 'chess_ranks'; perform twax.poke('twax:all', 'chess');
  end case; return jsonb_build_object('ok', true); end $$;

create or replace function twax.handle(me twax.users, action text, b jsonb) returns jsonb language plpgsql set search_path = '' as $$
declare lvl int := twax.rank(me.role); t twax.users; g twax.games; c twax.channels; m twax.messages; v text; w text; i bigint; ok boolean; was bigint; day0 bigint; ps twax.passes; ev twax.events; at_time timestamptz; it twax.items; o twax.orders; k twax.checks; j jsonb; begin
  if b ? 'user' then select * into t from twax.users where id = (b ->> 'user')::uuid; perform twax.need(t.id is not null, 'That person is no longer here.'); end if;
  if b ? 'game' then select * into g from twax.games where id = (b ->> 'game')::uuid and not removed; perform twax.need(g.id is not null and (g.published or g.author = me.id), 'That game is no longer here.'); end if;
  if b ? 'channel' then select * into c from twax.channels where id = (b ->> 'channel')::bigint; perform twax.need(c.id is not null, 'That channel is gone.'); perform twax.need(action in ('call_beat', 'call_leave') or twax.opens(me, c.access, c.owner), 'You can''t open that channel.'); end if;
  case action
  when 'state' then if me.seen is null or me.seen < now() - interval '25 seconds' or ((b ->> 'far')::boolean and (me.far is null or me.far < now() - interval '25 seconds')) then update twax.users set seen = now(), far = case when (b ->> 'far')::boolean then now() end where id = me.id; end if; perform twax.wallet(me.id); perform twax.remind(); perform twax.mail_thirds(); j := twax.state(me); v := md5(j::text); -- When nothing changed since last time, say so instead of sending it all again.
    -- A backup for who is online. Normally only the people without a live connection, and everyone for someone who has none.
    return case when b ->> 'have' = v then '{"same": true}'::jsonb else j || jsonb_build_object('mark', v) end || jsonb_build_object('on', (select coalesce(jsonb_agg(id), '[]') from twax.users where not banned and case when (b ->> 'far')::boolean then seen else far end > now() - interval '70 seconds'));
  when 'profile' then
    v := twax.words(b, 'name', 3, 18, 'Your username'); perform twax.need(v ~ '^\w+$', 'Usernames can use letters, numbers and _ only.'); perform twax.need(not exists (select 1 from twax.users where lower(name) = lower(v) and id <> me.id), 'That username is taken.');
    perform twax.need(coalesce(b ->> 'color', '') ~ '^#[0-9a-f]{6}$', 'Pick a color.'); update twax.users set name = v, color = b ->> 'color', bio = case when b ? 'bio' then twax.words(b, 'bio', 0, 300, 'Your bio') else bio end where id = me.id; update market.users set username = twax.market_name(me.id, v) where twax = me.id; perform twax.poke('twax:all', 'people');
  when 'look' then
    perform twax.need(coalesce(b ->> 'color', '') ~ '^#[0-9a-f]{6}$', 'Pick a color.'); v := btrim(coalesce(b ->> 'emoji', '')); perform twax.need(length(v) <= 8 and v !~ '[A-Za-z<>&"]', 'Pick an emoji.'); w := b ->> 'data'; perform twax.need(w is null or (length(w) <= 60000 and w ~ '^data:image/(webp|jpeg|png);base64,[A-Za-z0-9+/]+=*$'), 'That picture is too big or can''t be used.');
    if w is not null then insert into twax.pics values (me.id, w) on conflict (who) do update set data = excluded.data; elsif not coalesce((b ->> 'keep')::boolean, false) then delete from twax.pics where who = me.id; end if;
    update twax.users set color = b ->> 'color', emoji = nullif(v, ''), pic = case when w is not null then greatest(pic + 1, extract(epoch from now())::int) when exists (select 1 from twax.pics where who = me.id) then pic else 0 end where id = me.id; perform twax.poke('twax:all', 'people');
  when 'pics' then perform twax.need(jsonb_typeof(b -> 'ids') = 'array' and jsonb_array_length(b -> 'ids') <= 40, 'Too many pictures at once.'); return (select coalesce(jsonb_object_agg(p.who, p.data), '{}') from twax.pics p join twax.users u on u.id = p.who and not u.banned where p.who::text in (select jsonb_array_elements_text(b -> 'ids')));
  when 'look_clear' then
    perform twax.need(t.id is not null and lvl >= 2 and twax.rank(t.role) < lvl, 'You can''t do that.'); delete from twax.pics where who = t.id; update twax.users set pic = 0, emoji = null where id = t.id; perform twax.note(me.name, 'removed the picture of ' || t.name); perform twax.poke('twax:all', 'people');
  when 'delete_me' then perform twax.need(me.role <> 'owner', 'The owner account can''t be deleted here.'); perform twax.drop_from_call(me.id); update market.users set frozen = true, username = 'left_' || id where twax = me.id; delete from market.sessions where user_id in (select id from market.users where twax = me.id); delete from auth.users where id = me.id; perform twax.poke('twax:all', 'people');

  -- Profiles and money
  -- One person's email, for staff and OGs only, and never of someone above them.
  when 'email_of' then perform twax.need(lvl >= 1 or me.role = 'og', 'Only admins and OGs can see emails.'); perform twax.need(t.id is not null, 'Pick a person.'); perform twax.need(twax.rank(t.role) <= lvl, 'You can''t see the email of someone above your level.'); return jsonb_build_object('email', (select email from auth.users where id = t.id));
  when 'page' then if t.id is null then t := me; end if; perform twax.need(not t.banned, 'That person is banned.'); perform twax.wallet(t.id); return twax.page(t);
  when 'bio' then update twax.users set bio = twax.words(b, 'text', 0, 300, 'Your bio') where id = me.id;
  when 'thirds', 'daily' then
    perform pg_advisory_xact_lock(771, hashtext(me.id::text)); j := twax.thirds(me.id); perform twax.need((j ->> 'ready')::boolean, 'You already claimed your 3rds. Come back later.'); i := (j ->> 'amount')::bigint; w := (j ->> 'streak');
    insert into twax.daily as d (who, last, streak) values (me.id, now(), 1) on conflict (who) do update set last = now(), streak = w::int + 1, claims = d.claims + 1; perform twax.reward(me.id, i, '3rds reward, ' || (w::int + 1) || ' in a row'); return twax.wallet_json(me.id) || jsonb_build_object('got', i);
  when 'earn' then -- Points from playing one of Twaxitivity's own games: at most 1 a second of play, 150 at once, and a limit every 24 hours.
    perform twax.need(g.pays, 'That game doesn''t pay points.'); select last into at_time from twax.plays where who = me.id and game = g.id; perform twax.need(at_time > now() - interval '6 hours', 'Start the game first.'); perform pg_advisory_xact_lock(771, hashtext(me.id::text)); i := (b ->> 'points')::numeric; perform twax.need(i between 1 and 1000, 'That is not a score.');
    insert into twax.earned (who, last) values (me.id, at_time) on conflict (who) do update set start = case when twax.earned.start < now() - interval '24 hours' then now() else twax.earned.start end, total = case when twax.earned.start < now() - interval '24 hours' then 0 else twax.earned.total end, last = greatest(twax.earned.last, at_time);
    select least(i, 150, floor(extract(epoch from now() - e.last))::bigint, twax.setting('play_cap')::bigint - e.total) into i from twax.earned e where who = me.id; i := greatest(i, 0); was := 0; if i > 0 then update twax.earned set total = total + i, last = now() where who = me.id; was := twax.reward(me.id, (i * 100 * twax.boost(me.id) * twax.bonus(me.role))::bigint, 'Playing ' || g.title); end if;
    return jsonb_build_object('got', i, 'paid', was / 100, 'full', (select total >= twax.setting('play_cap')::int from twax.earned where who = me.id), 'cash', (select cash from market.users where twax = me.id));
  when 'mail_prefs' then update twax.users set mail_dm = coalesce((b ->> 'dm')::boolean, mail_dm), mail_thirds = coalesce((b ->> 'thirds')::boolean, mail_thirds) where id = me.id;
  when 'market_pass' then i := twax.wallet(me.id); perform twax.need(not (select frozen from market.users where id = i), 'Your market account is frozen. Ask the owner about it.'); delete from market.sessions where user_id = i and expires < market.now_ms() + 29 * 86400000::bigint; return market.start_session(i);
  when 'event_claim' then -- Paid for turning up: being in the call, or writing in the chat, while the event is on.
    select e.* into ev from twax.events e join twax.channels h on h.id = e.channel where e.id = (b ->> 'event')::bigint and e.starts <= now() and e.starts + e.mins * interval '1 minute' > now() and twax.opens(me, h.access, h.owner); perform twax.need(ev.id is not null, 'That event is not on right now.');
    select * into c from twax.channels where id = ev.channel; perform twax.need(case when c.kind = 'call' then exists (select 1 from twax.calls where who = me.id and channel = c.id and seen > now() - interval '45 seconds') else exists (select 1 from twax.messages where author = me.id and channel = c.id and at >= ev.starts) end, case when c.kind = 'call' then 'Join the call first.' else 'Say something in the chat first.' end);
    perform pg_advisory_xact_lock(771, hashtext(me.id::text)); perform twax.need(not exists (select 1 from twax.attended where who = me.id and event = ev.id), 'You already got paid for this event.'); i := case when (select count(*) from twax.attended where who = me.id and at > now() - interval '20 hours') < 3 then (15000 * twax.bonus(me.role))::bigint else 0 end;
    insert into twax.attended (who, event) values (me.id, ev.id); insert into twax.answers (event, who, going) values (ev.id, me.id, true) on conflict (event, who) do update set going = true; if i > 0 then i := twax.reward(me.id, i, 'Joined the event ' || ev.title); end if; perform twax.poke('twax:all', 'events'); return jsonb_build_object('got', i);

  -- Chat
  when 'messages' then
    return (select coalesce(jsonb_agg(jsonb_build_object('id', q.id, 'author', q.author, 'name', u.name, 'color', u.color, 'role', u.role, 'body', case when q.deleted then null else q.body end, 'at', q.at) order by q.id), '[]')
      from (select * from twax.messages where channel = c.id and (b ->> 'before' is null or id < (b ->> 'before')::bigint) and (b ->> 'after' is null or id > (b ->> 'after')::bigint) order by id desc limit 50) q join twax.users u on u.id = q.author);
  when 'send' then
    perform twax.need(c.kind = 'text', 'You can''t type in a call channel.'); perform twax.need(me.muted_until is null or me.muted_until < now(), 'You are muted until ' || to_char(me.muted_until at time zone 'UTC', 'HH24:MI') || ' UTC.');
    perform twax.need((select count(*) from twax.messages where author = me.id and at > now() - interval '10 seconds') < 8, 'Slow down a little.');
    insert into twax.messages (channel, author, body) values (c.id, me.id, twax.words(b, 'text', 1, 1000, 'Your message')) returning * into m; i := m.id;
    -- In chats everyone may read, the message goes along, so nobody has to ask for it. Limited chats only get the number.
    perform twax.poke('twax:all', 'chat', jsonb_build_object('channel', c.id, 'id', i) || case when c.access = 0 then jsonb_build_object('prev', (select max(id) from twax.messages where channel = c.id and id < i), 'm', jsonb_build_object('id', i, 'author', me.id, 'name', me.name, 'color', me.color, 'role', me.role, 'body', m.body, 'at', m.at)) else '{}' end);
  when 'delete' then
    select * into m from twax.messages where id = (b ->> 'id')::bigint; perform twax.need(m.id is not null, 'That message is gone.'); select * into t from twax.users where id = m.author;
    perform twax.need(exists (select 1 from twax.channels h where h.id = m.channel and twax.opens(me, h.access, h.owner)), 'You can''t open that channel.'); perform twax.need(m.author = me.id or (lvl >= 2 and twax.rank(t.role) < lvl), 'You can''t delete that message.'); update twax.messages set deleted = true, body = '' where id = m.id;
    if m.author <> me.id then perform twax.note(me.name, 'deleted a message by ' || t.name); end if; perform twax.poke('twax:all', 'chat', jsonb_build_object('channel', m.channel, 'id', m.id, 'edit', true));
  when 'channel_add' then -- Anyone can make chats and calls of their own.
    perform twax.need(me.approved or lvl > 0 or twax.setting('call_approval') = 'off' or b ->> 'kind' = 'text', 'An admin needs to approve you before you can make calls.'); perform twax.need(lvl = 3 or (select count(*) from twax.channels where owner = me.id) < case when lvl > 0 then 10 else 3 end, 'You already have as many chats and calls as you can make. Delete one first.');
    v := twax.words(b, 'name', 1, 24, 'The name'); perform twax.need(not exists (select 1 from twax.channels where lower(name) = lower(v)), 'There is already a channel with that name.'); perform twax.need(b ->> 'kind' in ('text', 'call'), 'Pick a chat or a call.'); i := coalesce((b ->> 'access')::int, 0); perform twax.need(i between 0 and 2, 'Pick who can join.');
    insert into twax.channels (name, kind, about, access, owner) values (v, b ->> 'kind', left(btrim(coalesce(b ->> 'about', '')), 80), i, me.id) returning id into i; perform twax.poke('twax:all', 'people'); return jsonb_build_object('id', i);
  when 'channel_edit' then
    perform twax.need(lvl = 3 or c.owner = me.id, 'Only the person who made this, or the site owner, can change it.'); v := twax.words(b, 'name', 1, 24, 'The name'); perform twax.need(not exists (select 1 from twax.channels where lower(name) = lower(v) and id <> c.id), 'There is already a channel with that name.'); i := coalesce((b ->> 'access')::int, c.access); perform twax.need(i between 0 and 2, 'Pick who can join.');
    perform twax.need(c.pos <> 1 or i = 0, 'The big chat has to stay open to everyone.'); perform twax.need(c.id::text <> twax.setting('admin_chat') or i > 0, 'The admins chat can''t be opened to everyone. Purchases are posted there.'); update twax.channels set name = v, about = left(btrim(coalesce(b ->> 'about', '')), 80), access = i where id = c.id returning * into c;
    for t in select u.* from twax.calls q join twax.users u on u.id = q.who where q.channel = c.id loop if not twax.opens(t, c.access, c.owner) then perform twax.drop_from_call(t.id); end if; end loop; if c.owner is distinct from me.id then perform twax.note(me.name, 'changed the settings of ' || c.name); end if; perform twax.poke('twax:all', 'people');
  when 'channel_remove' then
    select * into t from twax.users where id = c.owner; perform twax.need(lvl = 3 or c.owner = me.id or (lvl = 2 and t.id is not null and twax.rank(t.role) < 2), 'You can''t delete that channel.'); perform twax.need(c.pos <> 1, 'The big chat has to stay.'); perform twax.need(c.id::text <> twax.setting('admin_chat'), 'The admins chat has to stay. Purchases are posted there.'); delete from twax.channels where id = c.id; if c.owner is distinct from me.id then perform twax.note(me.name, 'removed the channel ' || c.name); end if; perform twax.poke('twax:all', 'people');

  -- Private messages
  when 'dm_list' then
    perform twax.need(t.id is not null and t.id <> me.id, 'Pick someone to message.'); select coalesce(max(id), 0) into i from twax.dms where lo = least(me.id, t.id) and hi = greatest(me.id, t.id); if i > 0 then insert into twax.dm_read values (me.id, t.id, i) on conflict (who, other) do update set last = greatest(twax.dm_read.last, excluded.last); end if;
    return (select coalesce(jsonb_agg(jsonb_build_object('id', q.id, 'author', q.author, 'body', case when q.deleted then null else q.body end, 'at', q.at) order by q.id), '[]') from (select * from twax.dms d where d.lo = least(me.id, t.id) and d.hi = greatest(me.id, t.id) and (b ->> 'before' is null or d.id < (b ->> 'before')::bigint) order by d.id desc limit 50) q);
  when 'ad_buy' then perform twax.need(g.id is not null and g.published, 'Publish your game first.'); perform twax.need(g.author = me.id or lvl = 3, 'You can only advertise your own games.'); perform twax.need((b ->> 'price')::int = twax.setting('ad_price')::int, 'The price just changed. Look at it again.'); perform pg_advisory_xact_lock(774);
    perform twax.need((select count(*) from twax.ads where until > now() and game <> g.id) < 12, 'All the ad spots are taken right now. Try again when one ends.'); perform twax.need(coalesce((select until from twax.ads where game = g.id), now()) < now() + interval '7 days', 'That game already has ads for a week.');
    if twax.setting('ad_price')::int > 0 then perform twax.spend(me.id, twax.setting('ad_price')::bigint, 'Ad for ' || g.title); end if;
    insert into twax.ads (game, who, until) values (g.id, me.id, now() + twax.setting('ad_hours')::int * interval '1 hour') on conflict (game) do update set who = excluded.who, at = case when ads.until > now() then ads.at else now() end, until = greatest(ads.until, now()) + twax.setting('ad_hours')::int * interval '1 hour'; perform twax.poke('twax:all', 'games'); return jsonb_build_object('until', (select until from twax.ads where game = g.id));
  when 'ad_stop' then perform twax.need(lvl >= 1 or exists (select 1 from twax.ads where game = g.id and who = me.id), 'You can''t stop that ad.'); delete from twax.ads where game = g.id; perform twax.poke('twax:all', 'games');
  when 'casino' then return twax.casino(me, b);
  when 'chess', 'chess_get', 'chess_games', 'chess_seek', 'chess_join', 'chess_cancel', 'chess_move', 'chess_resign', 'chess_draw', 'chess_enter', 'chess_arena', 'chess_tour', 'chess_ranks' then return twax.chess(me, action, b);
  when 'vids', 'vid', 'vid_mine', 'vid_post', 'vid_view', 'vid_like', 'vid_delete', 'live_start', 'live_beat', 'live_stop', 'live_end', 'live_say', 'live_give', 'live_log', 'live_unsay' then return twax.vidz(me, action, b);
  when 'typing' then -- Only for Twexts and limited chats: tells the people who may see them. Open chats don't need the database.
    if t.id is not null then if t.id <> me.id and not t.banned and not exists (select 1 from twax.blocks where (who = me.id and blocked = t.id) or (who = t.id and blocked = me.id)) then perform twax.poke('twax:user:' || t.id, 'typing', jsonb_build_object('who', me.id, 'on', coalesce((b ->> 'on')::boolean, true))); end if;
    elsif c.id is not null and c.access > 0 then for t in select * from twax.users u where u.id <> me.id and not u.banned and twax.opens(u, c.access, c.owner) limit 60 loop perform twax.poke('twax:user:' || t.id, 'typing', jsonb_build_object('who', me.id, 'c', c.id, 'on', coalesce((b ->> 'on')::boolean, true))); end loop; end if;
  when 'dm_send' then
    perform twax.need(t.id is not null and t.id <> me.id, 'Pick someone to message.'); perform twax.need(not t.banned, 'That person is banned.'); perform twax.need(me.muted_until is null or me.muted_until < now(), 'You are muted right now.'); perform twax.need(not exists (select 1 from twax.blocks where who = me.id and blocked = t.id), 'You blocked this person. Unblock them to write.'); perform twax.need(not exists (select 1 from twax.blocks where who = t.id and blocked = me.id), 'You can''t message this person.');
    perform twax.need((select count(*) from twax.dms where author = me.id and at > now() - interval '10 seconds') < 8, 'Slow down a little.'); insert into twax.dms (lo, hi, author, body) values (least(me.id, t.id), greatest(me.id, t.id), me.id, twax.words(b, 'text', 1, 1000, 'Your message')) returning id into i; perform twax.poke('twax:user:' || t.id, 'dm', jsonb_build_object('who', me.id));
    if t.mail_dm and (t.seen is null or t.seen < now() - interval '2 minutes') and not exists (select 1 from twax.mails where who = t.id and kind = 'dm' and about = me.id and at > now() - interval '30 minutes') and (select count(*) from twax.mails where who = t.id and kind = 'dm' and at > now() - interval '24 hours') < 10 then perform twax.mail_member(t, 'dm', me.id, me.name || ' Twexted you', 'Hi ' || t.name || E',\n\n' || me.name || E' sent you a Twext on Twaxitivity.\n\nRead it: https://rearc33-afk.github.io/twaxitivity/#/chat/@' || me.id); end if; perform twax.poke('twax:user:' || me.id, 'dm', jsonb_build_object('who', t.id));
  when 'dm_delete' then update twax.dms set deleted = true, body = '' where id = (b ->> 'id')::bigint and author = me.id returning case when lo = me.id then hi else lo end into t.id; perform twax.need(t.id is not null, 'You can only delete your own messages.'); perform twax.poke('twax:user:' || t.id, 'dm', jsonb_build_object('who', me.id));
  when 'block' then perform twax.need(t.id is not null and t.id <> me.id, 'Pick someone.'); if (b ->> 'on')::boolean then insert into twax.blocks values (me.id, t.id) on conflict do nothing; else delete from twax.blocks where who = me.id and blocked = t.id; end if;

  -- Shop
  when 'shop' then return jsonb_build_object('items', (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'name', name, 'about', about, 'icon', icon, 'image', image, 'price', price, 'stock', stock) order by price, id), '[]') from twax.items where not deleted), 'mine', (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'name', name, 'price', price, 'at', at, 'status', status, 'mail', twax.mail_state(mail)) order by id desc), '[]') from (select * from twax.orders where who = me.id order by id desc limit 50) q),
      'orders', case when lvl >= 1 then (select coalesce(jsonb_agg(jsonb_build_object('id', q.id, 'who', q.who, 'name', q.name, 'price', q.price, 'note', q.note, 'at', q.at, 'status', q.status, 'mail', twax.mail_state(q.mail)) order by q.status = 'new' desc, q.id desc), '[]') from (select * from twax.orders order by status = 'new' desc, id desc limit 100) q) end);
  when 'item_add', 'item_edit' then perform twax.need(lvl = 3, 'Only the owner can change the shop.'); i := (b ->> 'price')::numeric; perform twax.need(i between 1 and 1000000, 'The price has to be 1 to 1,000,000 points.'); w := nullif(btrim(coalesce(b ->> 'image', '')), ''); perform twax.need(w is null or w ~ '^https://[^\s"''<>]+$', 'The picture link has to start with https://'); perform twax.need(coalesce(b ->> 'stock', '') = '' or b ->> 'stock' ~ '^\d{1,6}$', 'How many has to be a number.');
    if action = 'item_edit' then update twax.items set name = twax.words(b, 'name', 1, 60, 'The name'), about = twax.words(b, 'about', 0, 300, 'The description'), icon = coalesce(nullif(left(b ->> 'icon', 8), ''), '🎁'), image = w, price = i, stock = nullif(b ->> 'stock', '')::int where id = (b ->> 'item')::bigint and not deleted; perform twax.need(found, 'That is no longer in the shop.');
    else insert into twax.items (name, about, icon, image, price, stock) values (twax.words(b, 'name', 1, 60, 'The name'), twax.words(b, 'about', 0, 300, 'The description'), coalesce(nullif(left(b ->> 'icon', 8), ''), '🎁'), w, i, nullif(b ->> 'stock', '')::int); end if; perform twax.poke('twax:all', 'shop');
  when 'item_delete' then perform twax.need(lvl = 3, 'Only the owner can delete things from the shop.'); update twax.items set deleted = true where id = (b ->> 'item')::bigint; perform twax.poke('twax:all', 'shop');
  when 'buy' then
    select * into it from twax.items where id = (b ->> 'item')::bigint and not deleted for update; perform twax.need(it.id is not null, 'That is no longer in the shop.'); perform twax.need(it.price = (b ->> 'price')::int, 'The price changed. Look again before you buy.'); perform twax.need(it.stock is null or it.stock > 0, 'Sold out.'); w := twax.words(b, 'note', 0, 200, 'The note');
    perform twax.spend(me.id, it.price, 'Bought ' || it.name); update twax.items set stock = stock - 1 where id = it.id and stock is not null; insert into twax.orders (who, item, name, price, note) values (me.id, it.id, it.name, it.price, w) returning * into o;
    i := twax.email_owner(me.name || ' bought ' || it.name, me.name || ' bought ' || it.name || ' for ' || it.price || ' points on Twaxitivity.' || case when w <> '' then E'\n\nTheir note: ' || w else '' end || E'\n\nOrder number ' || o.id || E'. Open the Shop tab to mark it done or refund it.\nhttps://rearc33-afk.github.io/twaxitivity/#/shop'); update twax.orders set mail = i where id = o.id;
    insert into twax.messages (channel, author, body) values (twax.setting('admin_chat')::bigint, me.id, '🛒 I bought ' || it.icon || ' ' || it.name || ' for ' || it.price || ' points. Order ' || o.id || '.' || case when w <> '' then ' Note: ' || w else '' end) returning id into i; perform twax.poke('twax:all', 'chat', jsonb_build_object('channel', twax.setting('admin_chat')::bigint, 'id', i)); perform twax.poke('twax:all', 'shop');
    return jsonb_build_object('order', o.id, 'emailed', (select mail is not null from twax.orders where id = o.id));
  when 'order' then
    select * into o from twax.orders where id = (b ->> 'order')::bigint for update; perform twax.need(o.id is not null and lvl >= 1, 'Staff only.'); perform twax.need(o.status = 'new', 'That order is already finished.'); v := b ->> 'status'; perform twax.need(v in ('done', 'refunded'), 'Pick done or refund.'); perform twax.need(v = 'done' or lvl = 3, 'Only the owner can refund.');
    update twax.orders set status = v where id = o.id; if v = 'refunded' then perform twax.reward(o.who, o.price * 100::bigint, 'Refund for ' || o.name); update twax.items set stock = stock + 1 where id = o.item and stock is not null; end if; perform twax.note(me.name, case v when 'done' then 'finished' else 'refunded' end || ' order ' || o.id || ' (' || o.name || ')'); perform twax.poke('twax:all', 'shop');
  when 'email_test' then perform twax.need(lvl = 3, 'Owner only.'); i := twax.email_owner('Twaxitivity test email', 'It works! Twaxitivity can send you emails now.'); perform twax.need(i is not null, 'Turn emails on first.'); return jsonb_build_object('id', i);
  when 'email_state' then perform twax.need(lvl = 3, 'Owner only.'); j := twax.web_answer((b ->> 'id')::bigint); return jsonb_build_object('state', twax.mail_state((b ->> 'id')::bigint), 'why', left(coalesce(j ->> 'error', j ->> 'body'), 300));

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
    select e.* into ev from twax.events e join twax.channels h on h.id = e.channel where e.id = (b ->> 'event')::bigint and e.starts + e.mins * interval '1 minute' > now() and twax.opens(me, h.access, h.owner); perform twax.need(ev.id is not null, 'That event is over or was cancelled.');
    insert into twax.answers (event, who, going) values (ev.id, me.id, (b ->> 'going')::boolean) on conflict (event, who) do update set going = excluded.going; perform twax.poke('twax:all', 'events');

  -- Moderation
  when 'role' then
    v := b ->> 'role'; perform twax.need(v in ('member', 'og', 'admin', 'head_admin'), 'Pick a status.'); perform twax.need(lvl >= 2, 'Only head admins and the owner can change someone''s status.'); perform twax.need(twax.rank(t.role) < lvl, 'You can''t change the status of head admins or the owner.');
    perform twax.need(twax.rank(v) < lvl, 'Only the owner can make head admins.'); update twax.users set role = v, approved = approved or v <> 'member' where id = t.id;
    select * into t from twax.users where id = t.id; if exists (select 1 from twax.calls q join twax.channels h on h.id = q.channel where q.who = t.id and not twax.opens(t, h.access, h.owner)) then perform twax.drop_from_call(t.id); end if; perform twax.note(me.name, 'made ' || t.name || ' ' || case v when 'member' then 'a member' when 'og' then 'an OG' when 'admin' then 'an admin' else 'a head admin' end); perform twax.poke('twax:all', 'people');
  when 'mute' then
    perform twax.need(lvl >= 2 and twax.rank(t.role) < lvl, 'You can''t mute that person.'); i := least(greatest(coalesce((b ->> 'minutes')::int, 10), 0), 10080); update twax.users set muted_until = case when i = 0 then null else now() + i * interval '1 minute' end where id = t.id; perform twax.note(me.name, case when i = 0 then 'unmuted ' || t.name else 'muted ' || t.name || ' for ' || i || ' minutes' end); perform twax.poke('twax:all', 'people');
  when 'ban' then perform twax.ban(me, t, twax.words(b, 'reason', 3, 300, 'The reason'));
  when 'unban' then perform twax.need(lvl >= 2, 'Only head admins and the owner can unban.'); update twax.users set banned = false, ban_reason = null where id = t.id; update market.users set frozen = false where twax = t.id; perform twax.note(me.name, 'unbanned ' || t.name); perform twax.poke('twax:all', 'people');
  when 'request' then
    v := case when lvl >= 1 or me.role = 'og' then 'ban' else 'report' end; -- Admins and OGs ask for a ban, everyone else can only report.
    perform twax.need(t.id <> me.id and t.role <> 'owner', 'You can''t report that person.'); perform twax.need((select count(*) from twax.requests where by_who = me.id and at > now() - interval '1 hour') < 10, 'You have sent a lot of these. Try again in an hour.');
    insert into twax.requests (target, by_who, kind, reason) values (t.id, me.id, v, twax.words(b, 'reason', 3, 300, 'The reason')); perform twax.poke('twax:staff', 'requests');
  when 'decide' then
    perform twax.need(lvl >= 2, 'Only head admins and the owner can decide.'); select u.* into t from twax.requests r join twax.users u on u.id = r.target where r.id = (b ->> 'id')::bigint and r.status = 'open'; perform twax.need(t.id is not null, 'Someone already handled that.'); select reason into w from twax.requests where id = (b ->> 'id')::bigint;
    if (b ->> 'accept')::boolean then perform twax.ban(me, t, w); else update twax.requests set status = 'declined', decided_by = me.id where id = (b ->> 'id')::bigint; perform twax.note(me.name, 'declined a request about ' || t.name); end if; perform twax.poke('twax:staff', 'requests');
  when 'approve' then perform twax.need(lvl >= 1 and twax.rank(t.role) < lvl, 'You can''t do that.'); update twax.users set approved = (b ->> 'on')::boolean where id = t.id; if not (b ->> 'on')::boolean then perform twax.drop_from_call(t.id); end if; perform twax.note(me.name, case when (b ->> 'on')::boolean then 'approved ' else 'removed approval from ' end || t.name || ' for calls'); perform twax.poke('twax:all', 'people');
  when 'staff' then perform twax.need(lvl >= 1, 'Staff only.'); return twax.staff(me);
  when 'setting' then
    perform twax.need(lvl = 3, 'Only the owner can change settings.'); v := b ->> 'key'; w := btrim(coalesce(b ->> 'value', '')); perform twax.need((v = 'join_code' and length(w) <= 30) or (v = 'email_domain' and (w = '' or w ~* '^@?[a-z0-9-]+(\.[a-z0-9-]+)+$')) or (v in ('confirm_email', 'casino', 'vidz') and w in ('on', 'off')) or (v = 'casino_max' and w ~ '^\d{1,5}0$') or (v = 'casino_loss' and w ~ '^\d{2,7}$') or (v = 'call_approval' and w in ('on', 'off')) or (v in ('game_cost', 'ad_price') and w ~ '^\d{1,6}$') or (v = 'ad_hours' and w ~ '^[1-9]\d{0,2}$') or (v = 'buy_email' and (w = '' or w ~ '^[^\s@]+@[^\s@]+\.[^\s@]+$')) or (v = 'mail_from' and (w = '' or w ~ '^[^\s@<>]+@[^\s@<>]+\.[^\s@<>]+$')) or (v = 'gmail_url' and (w = '' or w ~ '^https://script\.google\.com/macros/s/[\w-]{20,200}/exec$')) or (v = 'thirds_max' and w ~ '^\d{3,7}$') or (v = 'play_cap' and w ~ '^\d{1,6}$') or (v = 'resend_key' and (w = '' or w ~ '^re_\w{8,200}$')), 'That setting doesn''t look right.'); if v = 'email_domain' then w := lower(ltrim(w, '@')); end if; update twax.settings set value = w where key = v; perform twax.poke('twax:all', 'people');

  -- Calls
  when 'call_invite' then -- Rings someone, even while they are playing. They choose whether to join.
    perform twax.need(c.kind = 'call', 'That isn''t a call channel.'); perform twax.need(t.id is not null and t.id <> me.id and not t.banned, 'Pick someone to invite.'); perform twax.need(me.muted_until is null or me.muted_until < now(), 'You are muted right now.');
    perform twax.need(not exists (select 1 from twax.blocks where (who = me.id and blocked = t.id) or (who = t.id and blocked = me.id)), 'You can''t invite this person.'); perform twax.need(twax.opens(t, c.access, c.owner) and (t.approved or twax.rank(t.role) > 0 or twax.setting('call_approval') = 'off'), t.name || ' can''t join that call.');
    perform twax.need(not exists (select 1 from twax.calls where who = t.id and channel = c.id and seen > now() - interval '45 seconds'), t.name || ' is already in that call.'); perform twax.need(not exists (select 1 from twax.invites where who = me.id and other = t.id and at > now() - interval '20 seconds'), 'You just invited ' || t.name || '. Give them a moment.'); perform twax.need((select count(*) from twax.invites where who = me.id and at > now() - interval '1 minute') < 8, 'Slow down a little.');
    insert into twax.invites values (me.id, t.id, c.id) on conflict (who, other) do update set channel = excluded.channel, at = now(); perform twax.poke('twax:user:' || t.id, 'invite', jsonb_build_object('who', me.id, 'channel', c.id));
  when 'call_join' then
    perform twax.need(c.kind = 'call', 'That isn''t a call channel.'); perform twax.need(me.approved or twax.setting('call_approval') = 'off', 'An admin needs to approve you before you can join calls.'); perform twax.need(not exists (select 1 from twax.kicks where who = me.id and channel = c.id and until > now()), 'You were kicked from this call. Try again in a few minutes.');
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
    return jsonb_build_object('html', coalesce(g.html, g.code), 'save', (select jsonb_build_object('data', data, 'at', at) from twax.saves where who = me.id and game = g.id), 'passes', (select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'name', p.name, 'about', p.about, 'icon', p.icon, 'price', p.price, 'owned', twax.maker(g) = me.id or exists (select 1 from twax.pass_sales s where s.pass = p.id and s.who = me.id), 'stack', p.stack, 'times', coalesce((select s.times from twax.pass_sales s where s.pass = p.id and s.who = me.id), 0) + case when twax.maker(g) = me.id then 1 else 0 end, 'more', p.stack and coalesce((select s.times from twax.pass_sales s where s.pass = p.id and s.who = me.id), 0) + case when twax.maker(g) = me.id then 1 else 0 end < 10) order by p.pos, p.id), '[]') from twax.passes p where p.game = g.id and p.live));
  when 'play_beat' then -- Sent every minute while a game is open. Every 5 minutes pay its creator 20 points. At most 4 hours a day for each player and game.
    perform pg_advisory_xact_lock(772, hashtext(me.id::text)); select last into at_time from twax.beats where who = me.id and game = g.id; insert into twax.beats (who, game) values (me.id, g.id) on conflict (who) do update set game = excluded.game, last = now();
    if at_time > now() - interval '150 seconds' and twax.maker(g) is distinct from me.id then
      insert into twax.playtime (who, game) values (me.id, g.id) on conflict (who, game) do update set day = current_date, today = case when twax.playtime.day = current_date then twax.playtime.today else 0 end returning secs, today into was, day0;
      i := greatest(0, least(90, floor(extract(epoch from now() - at_time))::bigint, 14400 - day0)); update twax.playtime set secs = was + i, today = day0 + i where who = me.id and game = g.id;
      insert into twax.gamedays (game, who, secs) values (g.id, me.id, i) on conflict (game, who, day) do update set secs = least(14400, twax.gamedays.secs + excluded.secs);
      if twax.maker(g) is not null and (was + i) / 300 > was / 300 then perform twax.reward(twax.maker(g), 2000, 'People playing ' || g.title); end if;
    end if;
  when 'passes' then
    ok := twax.maker(g) = me.id; return jsonb_build_object('mine', coalesce(ok, false), 'list', (select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'name', p.name, 'about', p.about, 'icon', p.icon, 'price', p.price, 'owned', exists (select 1 from twax.pass_sales s where s.pass = p.id and s.who = me.id), 'stack', p.stack, 'times', coalesce((select s.times from twax.pass_sales s where s.pass = p.id and s.who = me.id), 0) + case when twax.maker(g) = me.id then 1 else 0 end, 'more', p.stack and coalesce((select s.times from twax.pass_sales s where s.pass = p.id and s.who = me.id), 0) + case when twax.maker(g) = me.id then 1 else 0 end < 10, 'sold', case when ok then (select coalesce(sum(s.times), 0) from twax.pass_sales s where s.pass = p.id) end) order by p.pos, p.id), '[]') from twax.passes p where p.game = g.id and p.live))
      || case when ok then jsonb_build_object('mins', (select coalesce(sum(secs), 0) / 60 from twax.playtime where game = g.id), 'played', (select coalesce(sum(floor(secs / 300)), 0) * 20 from twax.playtime where game = g.id), 'sales', (select coalesce(sum(s.got), 0)::bigint / 10 from twax.pass_sales s join twax.passes p on p.id = s.pass where p.game = g.id)) else '{}' end;
  when 'passes_put' then -- The creator's whole list. One with the same name stays the same pass, so its buyers keep it.
    perform twax.need(twax.maker(g) = me.id, 'That isn''t your game.'); perform twax.need(coalesce(g.html, g.code) is not null, 'Paste the code of your game first.'); perform twax.need(jsonb_typeof(b -> 'passes') = 'array' and jsonb_array_length(b -> 'passes') <= 10, 'A game can have 10 gamepasses.');
    update twax.passes set live = false where game = g.id; i := 0;
    for j in select value from jsonb_array_elements(b -> 'passes') loop
      i := i + 1; perform twax.need(coalesce(j ->> 'price', '') ~ '^\d{1,6}$' and (j ->> 'price')::int between 1 and 100000, 'A gamepass costs 1 to 100,000 points.');
      insert into twax.passes (game, name, about, icon, price, pos) values (g.id, twax.words(j, 'name', 1, 30, 'The name of a gamepass'), twax.words(j, 'about', 0, 150, 'What it does'), coalesce(nullif(left(j ->> 'icon', 8), ''), '⭐'), (j ->> 'price')::int, i) on conflict (game, lower(name)) do update set name = excluded.name, about = excluded.about, icon = excluded.icon, price = excluded.price, pos = excluded.pos, live = true;
    end loop;
  when 'pass_buy' then -- 80% goes to the creator, 10% is shared by the admins and up, and the last 10% is gone. In games without a creator 90% is gone. Creators own one of each, and can buy more of the ones that stack.
    perform pg_advisory_xact_lock(772, hashtext(me.id::text)); select * into ps from twax.passes where id = (b ->> 'pass')::bigint and live; perform twax.need(ps.id is not null, 'That gamepass is not for sale any more.'); select * into g from twax.games where id = ps.game and published and not removed; perform twax.need(g.id is not null, 'That game is no longer here.');
    perform twax.need(ps.stack or twax.maker(g) is distinct from me.id, 'You made this game, so you already have all its gamepasses.'); perform twax.need(not exists (select 1 from twax.pass_sales where pass = ps.id and who = me.id and (not ps.stack or times >= case when twax.maker(g) = me.id then 9 else 10 end)), case when ps.stack then 'You have 10 of these, and that is the most.' else 'You already own this gamepass.' end); perform twax.need((b ->> 'price')::int = ps.price, 'The price just changed to ' || ps.price || ' points. Try again.'); perform twax.need(me.created_at < now() - interval '1 day', 'New accounts can buy gamepasses after one day.');
    perform twax.spend(me.id, ps.price, 'Gamepass ' || ps.name || ' in ' || g.title); insert into twax.pass_sales (pass, who, price, got) values (ps.id, me.id, ps.price, case when twax.maker(g) is null then 0 else ps.price * 80::bigint end) on conflict (pass, who) do update set times = twax.pass_sales.times + 1, price = twax.pass_sales.price + excluded.price, got = twax.pass_sales.got + excluded.got, at = now(); if twax.maker(g) is not null then perform twax.reward(twax.maker(g), ps.price * 80::bigint, 'Sold the gamepass ' || ps.name); end if;
    select ps.price * 10::bigint / nullif(count(*), 0) into i from twax.users where twax.rank(role) >= 1 and not banned; if i > 0 then for t in select * from twax.users where twax.rank(role) >= 1 and not banned loop perform twax.reward(t.id, i, 'Your share of a gamepass sale'); end loop; end if;
  when 'save' then
    perform twax.need(octet_length((b -> 'data')::text) <= 262144, 'That save is too big to sync.'); perform twax.need(jsonb_typeof(b -> 'data') is not null, 'Nothing to save.'); insert into twax.saves (who, game, data) values (me.id, g.id, b -> 'data') on conflict (who, game) do update set data = excluded.data, at = now(); return (select jsonb_build_object('ok', true, 'at', at) from twax.saves where who = me.id and game = g.id);
  when 'game_put' then -- Create or update a game you made.
    perform twax.need(g.id is not null or lvl = 3 or b ->> 'html' like '<!--TWAX STUDIO-->%', 'Make your game on the Create page, or add it by its link.');
    if g.id is null then perform twax.need((select count(*) from twax.games where author = me.id and not removed) < 30, 'You can have 30 games. Delete one first.'); else perform twax.need(g.author = me.id and g.html is not null, 'That isn''t your game.'); end if; v := b ->> 'html'; perform twax.need(length(coalesce(v, '')) between 20 and 600000, 'The game is empty or too big.');
    ok := coalesce((b ->> 'publish')::boolean, false) and not coalesce(g.paid, false) and v like '<!--TWAX STUDIO-->%'; if ok then perform twax.spend(me.id, twax.setting('game_cost')::bigint, 'Published a game'); end if; -- Drafts and updates are free.
    if g.id is null then insert into twax.games (title, about, icon, color, html, author, published) values (twax.words(b, 'title', 1, 40, 'The name'), twax.words(b, 'about', 0, 500, 'The description'), coalesce(nullif(left(b ->> 'icon', 8), ''), '🎮'), coalesce(b ->> 'color', '#2f6bff'), v, me.id, coalesce((b ->> 'publish')::boolean, false)) returning * into g;
    else update twax.games set title = twax.words(b, 'title', 1, 40, 'The name'), about = twax.words(b, 'about', 0, 500, 'The description'), icon = coalesce(nullif(left(b ->> 'icon', 8), ''), '🎮'), color = coalesce(b ->> 'color', color), old_html = case when html <> v then html else old_html end, html = v, updated = case when published then now() else updated end, news = case when published then nullif(twax.words(b, 'news', 0, 200, 'What''s new'), '') else news end, published = coalesce((b ->> 'publish')::boolean, published) where id = g.id returning * into g; end if; if ok then update twax.games set paid = true where id = g.id returning * into g; end if;
    perform twax.poke('twax:all', 'games'); return twax.game_json(g);
  when 'game_undo' then perform twax.need(g.author = me.id and g.old_html is not null, 'There is nothing to undo.'); update twax.games set html = old_html, old_html = html, updated = now(), news = null where id = g.id returning * into g; perform twax.poke('twax:all', 'games'); return twax.game_json(g);
  when 'game_edit' then -- Changes the page of a game added by link. Only the site owner can change where it points.
    perform twax.need(g.url is not null and (lvl = 3 or g.author = me.id), 'That isn''t your game.'); v := case when lvl = 3 then twax.words(b, 'url', 9, 300, 'The link') else g.url end; perform twax.need(v ~ '^https://[^\s"''<>]+$', 'The link has to start with https://'); perform twax.need(not exists (select 1 from twax.games where url = v and id <> g.id), 'Another game already uses that link.'); w := nullif(btrim(b ->> 'image'), ''); perform twax.need(w is null or w ~ '^(https://|img/)[^\s"''<>]+$', 'The picture link has to start with https://');
    update twax.games set title = twax.words(b, 'title', 1, 40, 'The name'), about = twax.words(b, 'about', 0, 500, 'The description'), icon = coalesce(nullif(left(b ->> 'icon', 8), ''), '🎮'), url = v, image = w, save_keys = case when lvl = 3 then coalesce((select array_agg(btrim(z)) from unnest(string_to_array(b ->> 'keys', ',')) z where btrim(z) <> ''), '{}') else save_keys end, updated = now(), news = nullif(twax.words(b, 'news', 0, 200, 'What''s new'), '') where id = g.id;
    if coalesce(b ->> 'code', '') <> '' then perform twax.need(length(b ->> 'code') between 20 and 600000, 'The code is too short or too big.'); update twax.games set old_html = code, code = b ->> 'code' where id = g.id; end if; perform twax.poke('twax:all', 'games');
  when 'game_back' then -- Swaps with the version before. No code means the one at the link.
    perform twax.need(g.url is not null and (lvl = 3 or g.author = me.id), 'That isn''t your game.'); perform twax.need(g.code is not null or g.old_html is not null, 'There is nothing to go back to.'); update twax.games set code = old_html, old_html = code, updated = now(), news = null where id = g.id; perform twax.poke('twax:all', 'games');
  when 'game_pic' then -- The thumbnail of a game: an uploaded picture, a link to one, or nothing.
    perform twax.need(g.author = me.id or (lvl = 3 and g.url is not null), 'That isn''t your game.'); w := b ->> 'data'; perform twax.need(w is null or (length(w) <= 60000 and w ~ '^data:image/(webp|jpeg|png);base64,[A-Za-z0-9+/]+=*$') or (length(w) <= 300 and w ~ '^https://[^\s"''<>]+$'), 'That picture can''t be used.');
    if w like 'https://%' then update twax.games set image = w where id = g.id; w := null; elsif w is null and g.pic = 0 then update twax.games set image = null where id = g.id; end if;
    if w is null then delete from twax.game_pics where game = g.id; else insert into twax.game_pics values (g.id, w) on conflict (game) do update set data = excluded.data; end if; update twax.games set pic = case when w is null then 0 else greatest(pic + 1, extract(epoch from now())::int) end where id = g.id; perform twax.poke('twax:all', 'games');
  when 'game_pics' then perform twax.need(jsonb_typeof(b -> 'ids') = 'array' and jsonb_array_length(b -> 'ids') <= 40, 'Too many pictures at once.'); return (select coalesce(jsonb_object_agg(p.game, p.data), '{}') from twax.game_pics p join twax.games x on x.id = p.game and not x.removed and (x.published or x.author = me.id) where p.game::text in (select jsonb_array_elements_text(b -> 'ids')));
  when 'game_html' then perform twax.need(g.author = me.id or twax.maker(g) = me.id, 'That isn''t your game.'); return to_jsonb(coalesce(g.html, g.code));
  -- Adding a game by its Render link: check it, then charge for it.
  when 'game_check' then
    v := regexp_replace(lower(btrim(coalesce(b ->> 'url', ''))), '^http://', 'https://'); if v !~ '^https://' then v := 'https://' || v; end if; v := substring(v from '^https://([a-z0-9][a-z0-9-]{0,62}\.onrender\.com)(?:[/?#:]|$)'); perform twax.need(v is not null, 'Paste your Render link. It looks like https://my-game.onrender.com'); v := 'https://' || v || '/';
    perform twax.need(not exists (select 1 from twax.games where url = v and not removed), 'That game is already on Twaxitivity.'); perform twax.need((select cash from market.users where id = twax.wallet(me.id)) >= twax.setting('game_cost')::bigint * 100, 'You need ' || twax.setting('game_cost') || ' points to add a game. Claim your 3rds reward, play games or join events to get more.'); perform twax.need((select count(*) from twax.checks where who = me.id and at > now() - interval '1 hour') < 15, 'You have checked a lot of links. Try again in an hour.'); perform twax.need((select count(*) from twax.games where author = me.id and not removed) < 30, 'You can have 30 games. Delete one first.');
    insert into twax.checks (who, url, page, io1, io2) values (me.id, v, twax.web_get(v), twax.web_get(v || 'socket.io/?EIO=4&transport=polling&t=a'), twax.web_get(v || 'socket.io/?EIO=4&transport=polling&t=b')) returning * into k; return jsonb_build_object('check', k.id, 'url', k.url);
  when 'game_check_state' then
    select * into k from twax.checks where id = (b ->> 'check')::bigint and who = me.id for update; perform twax.need(k.id is not null and not k.used and k.at > now() - interval '15 minutes', 'That check is too old. Start again.'); return twax.judge(me, k);
  when 'game_link' then -- The owner adds a game that lives at its own address.
    perform twax.need(lvl = 3, 'Only the owner can add games by link.'); v := twax.words(b, 'url', 9, 300, 'The link'); perform twax.need(v ~ '^https://[^\s"''<>]+$', 'The link has to start with https://'); perform twax.need(not exists (select 1 from twax.games where url = v and not removed), 'That game is already here.'); delete from twax.games where url = v;
    insert into twax.games (title, about, icon, color, url, image, save_keys, published) values (twax.words(b, 'title', 1, 40, 'The name'), twax.words(b, 'about', 0, 500, 'The description'), coalesce(nullif(left(b ->> 'icon', 8), ''), '🎮'), coalesce(b ->> 'color', '#2f6bff'), v, nullif(btrim(b ->> 'image'), ''), coalesce((select array_agg(btrim(z)) from unnest(string_to_array(b ->> 'keys', ',')) z where btrim(z) <> ''), '{}'), true); perform twax.poke('twax:all', 'games');
  when 'game_remove' then
    select * into t from twax.users where id = g.author; perform twax.need(g.author is not distinct from me.id or lvl = 3 or (lvl = 2 and g.author is not null and twax.rank(t.role) < 2), 'You can''t remove that game.'); update twax.games set removed = true, published = false where id = g.id; if g.author is distinct from me.id then perform twax.note(me.name, 'removed the game ' || g.title); end if; perform twax.poke('twax:all', 'games');
  else perform twax.need(false, 'Unknown action.');
  end case; return '{"ok":true}'; end $$;

create or replace function public.twax(action text, body jsonb default '{}') returns jsonb language plpgsql security definer set search_path = '' as $$
declare me twax.users; todo jsonb; begin
  perform twax.need(auth.uid() is not null, 'Log in first.'); select * into me from twax.users where id = auth.uid();
  if me.id is null then if action <> 'join' then return '{"join":true}'; end if; todo := twax.join_site(auth.uid(), body); if todo is not null then return todo; end if; select * into me from twax.users where id = auth.uid(); return twax.state(me); end if;
  if me.banned then return jsonb_build_object('banned', coalesce(me.ban_reason, '')); end if; return twax.handle(me, action, body); end $$;
revoke all on all functions in schema twax from public, anon, authenticated;
grant execute on function twax.may_hear(text), twax.may_talk(text), twax.vid_may(text, text) to authenticated;
-- What the sign-up page needs to know before anyone is logged in.
create or replace function public.twax_rules() returns jsonb language sql stable security definer set search_path = '' as $$ select jsonb_build_object('domain', twax.setting('email_domain'), 'confirm', twax.setting('confirm_email') = 'on') $$;
revoke all on function public.twax_rules() from public;
grant execute on function public.twax_rules() to anon, authenticated;
-- The link at the end of every email.
create or replace function public.twax_stop(code uuid) returns boolean language plpgsql security definer set search_path = '' as $$ begin update twax.users set mail_dm = false, mail_thirds = false where mail_code = code; return found; end $$;
revoke all on function public.twax_stop(uuid) from public;
grant execute on function public.twax_stop(uuid) to anon, authenticated;
revoke all on function public.twax(text, jsonb) from public, anon;
grant execute on function public.twax(text, jsonb) to authenticated;

-- The market owner is always the Twaxitivity owner.
update market.users m set is_admin = false where is_admin and not exists (select 1 from twax.users u where u.id = m.twax and u.role = 'owner'); update market.users m set is_admin = true from twax.users u where u.id = m.twax and u.role = 'owner' and not m.is_admin;

-- Nobody has part of a point: what people had behind the decimal point waits in change until it makes a whole one. From here on the database refuses anything else.
do $$ begin
  perform market.lock();
  insert into market.grants (user_id, amount, at) select id, -(cash % 100), market.now_ms() from market.users where cash % 100 <> 0;
  update market.users set change = change + cash % 100, cash = cash - cash % 100 where cash % 100 <> 0;
  update market.holdings set invested = invested / 100 * 100, fresh = least(fresh, invested) / 100 * 100 where invested % 100 <> 0 or fresh % 100 <> 0;
  update market.transfers set owed = owed / 100 * 100 where owed % 100 <> 0;
  alter table market.users drop constraint if exists whole_points; alter table market.users add constraint whole_points check (cash % 100 = 0);
end $$;

-- Index funds used to have a price of their own. Money that is still waiting in them buys stocks now. Everyone keeps their shares.
do $$ begin perform market.lock(); perform market.fund_invest(id) from market.companies where kind = 'index' and status = 'open'; perform market.changed(); end $$;
select value as "Your owner code (keep it private)" from twax.settings where key = 'owner_code';
