-- Kea launch: Supabase serves the analyst, the private Mac only researches.
--
-- December 9, 2026 (Dylan): nobody connects to the Mac at launch. The Mac pushes finished calls,
-- memos and news scans here with the service role key (outbound only) and picks up analysis
-- requests from a queue. The app and the web version read straight from these tables. Chat with
-- Kea runs in the `kea-chat` Edge Function. Every write a user can make is rate limited in the
-- database, so the limits hold no matter which client calls PostgREST.

-- ---------------------------------------------------------------------------
-- Published calls: one row per company, readable by anyone (the showcase before sign-up)
-- ---------------------------------------------------------------------------
create table public.kea_calls (
    ticker text primary key check (ticker ~ '^[A-Z][A-Z0-9.\-]{0,9}$'),
    cik text check (cik is null or cik ~ '^[0-9]{10}$'),
    company text not null check (char_length(company) <= 200),
    -- The desk row exactly as the app decodes it (AnalystDesk.Company), so new fields need no migration.
    call jsonb not null check (pg_column_size(call) <= 16384),
    label text not null check (label in ('Strong Buy', 'Buy', 'Hold', 'Avoid', 'Strong Avoid')),
    written_on date,
    price_date date,
    position int not null default 0,
    updated_at timestamptz not null default now()
);
alter table public.kea_calls enable row level security;
create policy "kea_calls: anyone reads" on public.kea_calls for select to anon, authenticated using (true);
revoke insert, update, delete on public.kea_calls from anon, authenticated;

-- ---------------------------------------------------------------------------
-- Full memos and news scans: signed-in readers only (the account is what opens the memo)
-- ---------------------------------------------------------------------------
create table public.kea_memos (
    ticker text primary key references public.kea_calls (ticker) on delete cascade,
    memo jsonb not null check (pg_column_size(memo) <= 262144),
    written_on date,
    updated_at timestamptz not null default now()
);
alter table public.kea_memos enable row level security;
create policy "kea_memos: signed-in reads" on public.kea_memos for select to authenticated using (true);
revoke insert, update, delete on public.kea_memos from anon, authenticated;

create table public.kea_news (
    ticker text primary key check (ticker ~ '^[A-Z][A-Z0-9.\-]{0,9}$'),
    scan jsonb not null check (pg_column_size(scan) <= 131072),
    scanned_at timestamptz not null default now()
);
alter table public.kea_news enable row level security;
create policy "kea_news: signed-in reads" on public.kea_news for select to authenticated using (true);
revoke insert, update, delete on public.kea_news from anon, authenticated;

-- Strategy lenses and desk-wide facts (one row each, keyed by name).
create table public.kea_desk (
    key text primary key check (key in ('lenses', 'meta')),
    value jsonb not null check (pg_column_size(value) <= 131072),
    updated_at timestamptz not null default now()
);
alter table public.kea_desk enable row level security;
create policy "kea_desk: signed-in reads" on public.kea_desk for select to authenticated using (true);
revoke insert, update, delete on public.kea_desk from anon, authenticated;

-- ---------------------------------------------------------------------------
-- Analysis requests: a queue the Mac drains. One request per user per day, 25 waiting in all.
-- ---------------------------------------------------------------------------
create table public.analysis_requests (
    id bigint generated always as identity primary key,
    user_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
    ticker text not null check (ticker ~ '^[A-Z][A-Z0-9.\-]{0,9}$'),
    cik text check (cik is null or cik ~ '^[0-9]{10}$'),
    status text not null default 'queued' check (status in ('queued', 'running', 'published', 'failed', 'declined')),
    step text check (step is null or char_length(step) <= 200),
    error text check (error is null or char_length(error) <= 300),
    created_at timestamptz not null default now(),
    started_at timestamptz,
    finished_at timestamptz
);
create index analysis_requests_queue on public.analysis_requests (status, created_at);
create index analysis_requests_user on public.analysis_requests (user_id, created_at);

alter table public.analysis_requests enable row level security;
create policy "analysis_requests: insert own" on public.analysis_requests
    for insert to authenticated
    with check (user_id = (select auth.uid()) and status = 'queued' and step is null and error is null
                and started_at is null and finished_at is null);
-- Everyone signed in sees the queue state per ticker (so two people asking for one company share
-- the run), but only their own rows carry their id.
create policy "analysis_requests: read own" on public.analysis_requests
    for select to authenticated using (user_id = (select auth.uid()));
revoke update, delete on public.analysis_requests from anon, authenticated;

create or replace function public.analysis_requests_limit()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
    if (select count(*) from public.analysis_requests
        where user_id = new.user_id and created_at > now() - interval '24 hours' and status <> 'declined') >= 1 then
        raise exception 'kea_limit: one new analysis per day' using errcode = 'P0001';
    end if;
    if (select count(*) from public.analysis_requests where status = 'queued') >= 25 then
        raise exception 'kea_limit: the analysis queue is full' using errcode = 'P0001';
    end if;
    if exists (select 1 from public.analysis_requests
               where ticker = new.ticker and status in ('queued', 'running')) then
        raise exception 'kea_limit: already being analyzed' using errcode = 'P0001';
    end if;
    return new;
end;
$$;
create trigger analysis_requests_limit before insert on public.analysis_requests
    for each row execute function public.analysis_requests_limit();

-- The latest request state for a ticker, for anyone signed in (no user ids leave the function).
create or replace function public.analysis_status(p_ticker text)
returns table (ticker text, status text, step text, created_at timestamptz, started_at timestamptz, finished_at timestamptz)
language sql
stable
security definer
set search_path = ''
as $$
    select r.ticker, r.status, r.step, r.created_at, r.started_at, r.finished_at
    from public.analysis_requests r
    where r.ticker = upper(p_ticker)
    order by r.created_at desc
    limit 1;
$$;
revoke all on function public.analysis_status(text) from public, anon;
grant execute on function public.analysis_status(text) to authenticated;

-- ---------------------------------------------------------------------------
-- Chat allowance: the kea-chat function takes a slot before every model call.
-- 30 messages per user per day, 6 per minute, and a global daily spend cap for all members.
-- ---------------------------------------------------------------------------
create table public.chat_usage (
    user_id uuid not null references auth.users (id) on delete cascade,
    day date not null default (now() at time zone 'utc')::date,
    messages int not null default 0,
    cost_usd numeric(10, 4) not null default 0,
    last_minute timestamptz,
    last_minute_count int not null default 0,
    primary key (user_id, day)
);
alter table public.chat_usage enable row level security;
create policy "chat_usage: read own" on public.chat_usage for select to authenticated using (user_id = (select auth.uid()));
revoke insert, update, delete on public.chat_usage from anon, authenticated;

create table public.kea_limits (
    key text primary key,
    value numeric not null
);
alter table public.kea_limits enable row level security;
revoke all on public.kea_limits from anon, authenticated;
insert into public.kea_limits (key, value) values
    ('chat_per_user_per_day', 30), ('chat_per_user_per_minute', 6), ('chat_usd_per_day_all_members', 5);

-- Called by the Edge Function with the service role. Returns 'ok' or the reason it refused.
create or replace function public.take_chat_slot(p_user uuid)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
    today date := (now() at time zone 'utc')::date;
    usage_row public.chat_usage;
    per_day numeric := (select value from public.kea_limits where key = 'chat_per_user_per_day');
    per_minute numeric := (select value from public.kea_limits where key = 'chat_per_user_per_minute');
    usd_cap numeric := (select value from public.kea_limits where key = 'chat_usd_per_day_all_members');
begin
    if (select coalesce(sum(cost_usd), 0) from public.chat_usage where day = today) >= usd_cap then
        return 'daily_budget';
    end if;
    insert into public.chat_usage (user_id, day) values (p_user, today) on conflict do nothing;
    select * into usage_row from public.chat_usage where user_id = p_user and day = today for update;
    if usage_row.messages >= per_day then return 'per_day'; end if;
    if usage_row.last_minute is not null and usage_row.last_minute > now() - interval '1 minute' then
        if usage_row.last_minute_count >= per_minute then return 'per_minute'; end if;
        update public.chat_usage set messages = messages + 1, last_minute_count = last_minute_count + 1
        where user_id = p_user and day = today;
    else
        update public.chat_usage set messages = messages + 1, last_minute = now(), last_minute_count = 1
        where user_id = p_user and day = today;
    end if;
    return 'ok';
end;
$$;
revoke all on function public.take_chat_slot(uuid) from public, anon, authenticated;

create or replace function public.record_chat_cost(p_user uuid, p_cost numeric)
returns void
language sql
security definer
set search_path = ''
as $$
    update public.chat_usage set cost_usd = cost_usd + greatest(p_cost, 0)
    where user_id = p_user and day = (now() at time zone 'utc')::date;
$$;
revoke all on function public.record_chat_cost(uuid, numeric) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Write limits on the tables members already write to (events, feedback, watchlists)
-- ---------------------------------------------------------------------------
create or replace function public.per_user_write_limit()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
    per_minute int := tg_argv[0]::int;
    per_day int := tg_argv[1]::int;
    recent int;
    today int;
begin
    execute format('select count(*) from public.%I where user_id = $1 and %I > now() - interval ''1 minute''',
                   tg_table_name, tg_argv[2]) into recent using new.user_id;
    if recent >= per_minute then
        raise exception 'kea_limit: too many writes, slow down' using errcode = 'P0001';
    end if;
    execute format('select count(*) from public.%I where user_id = $1 and %I > now() - interval ''1 day''',
                   tg_table_name, tg_argv[2]) into today using new.user_id;
    if today >= per_day then
        raise exception 'kea_limit: daily limit reached' using errcode = 'P0001';
    end if;
    return new;
end;
$$;
-- Arguments: per minute, per day, the timestamp column. Table names come from the trigger, never input.
create trigger events_mirror_limit before insert on public.events_mirror
    for each row execute function public.per_user_write_limit('120', '5000', 'received_at');
create trigger feedback_limit before insert on public.feedback
    for each row execute function public.per_user_write_limit('5', '30', 'created_at');
