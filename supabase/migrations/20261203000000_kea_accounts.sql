-- Kea accounts, onboarding, watchlists, referrals, feedback and event mirror.
-- December 3, 2026. See docs/ACCOUNTS-AND-GROWTH-PLAN.md.
--
-- Every table has row-level security: a signed-in user reads and writes only their own rows.
-- The Kea server uses the service role key, which bypasses RLS, to read across users.
-- Functions that must cross users (referrals, account deletion, new-user setup) are
-- SECURITY DEFINER with a fixed search_path and return only what the caller may see.

create extension if not exists pgcrypto with schema extensions;

-- ---------------------------------------------------------------------------
-- profiles: one per auth user, created by trigger
-- ---------------------------------------------------------------------------
create table public.profiles (
    id uuid primary key references auth.users (id) on delete cascade,
    first_name text check (first_name is null or char_length(first_name) between 1 and 40),
    created_at timestamptz not null default now(),
    onboarding_variant text check (onboarding_variant is null or char_length(onboarding_variant) <= 40),
    onboarding_completed_at timestamptz,
    referral_code text not null unique check (referral_code ~ '^[A-HJ-NP-Z2-9]{7}$'),
    referred_by uuid references public.profiles (id) on delete set null
);

alter table public.profiles enable row level security;

create policy "profiles: read own" on public.profiles
    for select to authenticated using (id = (select auth.uid()));
create policy "profiles: update own" on public.profiles
    for update to authenticated using (id = (select auth.uid())) with check (id = (select auth.uid()));

-- Users may change only these columns; the referral code and inviter are set by functions.
revoke insert, update, delete on public.profiles from anon, authenticated;
grant select on public.profiles to authenticated;
grant update (first_name, onboarding_variant, onboarding_completed_at) on public.profiles to authenticated;

-- ---------------------------------------------------------------------------
-- onboarding_responses: one row per question answered (or skipped)
-- ---------------------------------------------------------------------------
create table public.onboarding_responses (
    id bigint generated always as identity primary key,
    user_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
    question_key text not null check (question_key ~ '^[a-z][a-z0-9_]{0,39}$'),
    answer jsonb not null default 'null'::jsonb check (pg_column_size(answer) <= 2048),
    skipped boolean not null default false,
    step_index smallint not null check (step_index between 0 and 50),
    seconds_on_step numeric(8, 2) check (seconds_on_step is null or seconds_on_step between 0 and 86400),
    variant text check (variant is null or char_length(variant) <= 40),
    created_at timestamptz not null default now()
);
create index onboarding_responses_user on public.onboarding_responses (user_id, created_at);

alter table public.onboarding_responses enable row level security;
create policy "onboarding_responses: insert own" on public.onboarding_responses
    for insert to authenticated with check (user_id = (select auth.uid()));
create policy "onboarding_responses: read own" on public.onboarding_responses
    for select to authenticated using (user_id = (select auth.uid()));
revoke update, delete on public.onboarding_responses from anon, authenticated;

-- ---------------------------------------------------------------------------
-- investor_profiles: what Kea tailors to, derived from the answers
-- ---------------------------------------------------------------------------
create table public.investor_profiles (
    user_id uuid primary key default auth.uid() references auth.users (id) on delete cascade,
    experience text check (experience in ('just_starting', 'few_years', 'seasoned')),
    goals text[] not null default '{}'
        check (goals <@ array['find_stocks', 'understand_holdings', 'buy_sell_timing', 'learn_analysis']::text[]),
    horizon text check (horizon in ('months', 'few_years', 'five_plus')),
    risk_comfort text check (risk_comfort in ('sell', 'wait', 'buy_more')),
    check_in_frequency text check (check_in_frequency in ('daily', 'weekly', 'monthly', 'rarely')),
    holdings text[] not null default '{}' check (cardinality(holdings) <= 200),
    brokerage_linked boolean not null default false,
    updated_at timestamptz not null default now()
);

alter table public.investor_profiles enable row level security;
create policy "investor_profiles: read own" on public.investor_profiles
    for select to authenticated using (user_id = (select auth.uid()));
create policy "investor_profiles: insert own" on public.investor_profiles
    for insert to authenticated with check (user_id = (select auth.uid()));
create policy "investor_profiles: update own" on public.investor_profiles
    for update to authenticated using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));
revoke delete on public.investor_profiles from anon, authenticated;

-- ---------------------------------------------------------------------------
-- watchlists and their items
-- ---------------------------------------------------------------------------
create table public.watchlists (
    id uuid primary key default gen_random_uuid(),
    user_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
    name text not null default 'My watchlist' check (char_length(name) between 1 and 40),
    is_default boolean not null default false,
    created_at timestamptz not null default now()
);
create unique index watchlists_one_default on public.watchlists (user_id) where is_default;

alter table public.watchlists enable row level security;
create policy "watchlists: read own" on public.watchlists
    for select to authenticated using (user_id = (select auth.uid()));
create policy "watchlists: insert own" on public.watchlists
    for insert to authenticated with check (user_id = (select auth.uid()));
create policy "watchlists: update own" on public.watchlists
    for update to authenticated using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));
create policy "watchlists: delete own" on public.watchlists
    for delete to authenticated using (user_id = (select auth.uid()));

create table public.watchlist_items (
    id uuid primary key default gen_random_uuid(),
    watchlist_id uuid not null references public.watchlists (id) on delete cascade,
    user_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
    ticker text not null check (ticker ~ '^[A-Z][A-Z0-9.\-]{0,9}$'),
    cik text check (cik is null or cik ~ '^[0-9]{10}$'),
    source text not null default 'manual'
        check (source in ('manual', 'onboarding', 'company_page', 'kea_suggestion', 'inviter', 'brokerage')),
    added_at timestamptz not null default now(),
    unique (watchlist_id, ticker)
);
create index watchlist_items_user on public.watchlist_items (user_id, added_at desc);

alter table public.watchlist_items enable row level security;
create policy "watchlist_items: read own" on public.watchlist_items
    for select to authenticated using (user_id = (select auth.uid()));
create policy "watchlist_items: insert own" on public.watchlist_items
    for insert to authenticated with check (
        user_id = (select auth.uid())
        and exists (select 1 from public.watchlists w where w.id = watchlist_id and w.user_id = (select auth.uid())));
create policy "watchlist_items: delete own" on public.watchlist_items
    for delete to authenticated using (user_id = (select auth.uid()));
revoke update on public.watchlist_items from anon, authenticated;

-- ---------------------------------------------------------------------------
-- referrals: written only by accept_referral / record_activation
-- ---------------------------------------------------------------------------
create table public.referrals (
    id bigint generated always as identity primary key,
    code text not null,
    inviter_id uuid references auth.users (id) on delete set null,
    invitee_id uuid not null unique references auth.users (id) on delete cascade,
    via text not null check (via in ('link', 'code')),
    opened_at timestamptz,
    signed_up_at timestamptz not null default now(),
    activated_at timestamptz
);
create index referrals_inviter on public.referrals (inviter_id);

alter table public.referrals enable row level security;
create policy "referrals: inviter or invitee reads own" on public.referrals
    for select to authenticated using (inviter_id = (select auth.uid()) or invitee_id = (select auth.uid()));
revoke insert, update, delete on public.referrals from anon, authenticated;

-- ---------------------------------------------------------------------------
-- feedback: bug reports and ideas from inside the app
-- ---------------------------------------------------------------------------
create table public.feedback (
    id uuid primary key default gen_random_uuid(),
    user_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
    kind text not null check (kind in ('bug', 'idea', 'praise', 'other')),
    body text not null check (char_length(body) between 1 and 4000),
    screen text check (screen is null or char_length(screen) <= 80),
    app_version text check (app_version is null or char_length(app_version) <= 20),
    build text check (build is null or char_length(build) <= 20),
    device text check (device is null or char_length(device) <= 60),
    os_version text check (os_version is null or char_length(os_version) <= 20),
    screenshot_path text check (screenshot_path is null or char_length(screenshot_path) <= 200),
    status text not null default 'new' check (status in ('new', 'seen', 'fixed', 'wont_fix')),
    created_at timestamptz not null default now()
);

alter table public.feedback enable row level security;
create policy "feedback: insert own" on public.feedback
    for insert to authenticated with check (user_id = (select auth.uid()) and status = 'new');
revoke select, update, delete on public.feedback from anon, authenticated;

-- ---------------------------------------------------------------------------
-- events_mirror: Kea's own copy of funnel and key product events
-- ---------------------------------------------------------------------------
create table public.events_mirror (
    id bigint generated always as identity primary key,
    user_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
    event text not null check (event ~ '^[a-z][a-z0-9_]{0,59}$'),
    properties jsonb not null default '{}'::jsonb check (pg_column_size(properties) <= 4096),
    -- The app's id for the event, so a retried upload is stored once.
    client_event_id text unique check (client_event_id is null or char_length(client_event_id) <= 64),
    session_id text check (session_id is null or char_length(session_id) <= 64),
    app_version text check (app_version is null or char_length(app_version) <= 20),
    occurred_at timestamptz not null default now(),
    received_at timestamptz not null default now()
);
create index events_mirror_user on public.events_mirror (user_id, occurred_at);
create index events_mirror_event on public.events_mirror (event, occurred_at);

alter table public.events_mirror enable row level security;
create policy "events_mirror: insert own" on public.events_mirror
    for insert to authenticated with check (user_id = (select auth.uid()));
revoke select, update, delete on public.events_mirror from anon, authenticated;

-- ---------------------------------------------------------------------------
-- New user: profile with a unique referral code and a default watchlist
-- ---------------------------------------------------------------------------
create or replace function public.new_referral_code()
returns text
language plpgsql
volatile
set search_path = ''
as $$
declare
    alphabet constant text := 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';  -- no I, O, 0, 1
    candidate text;
begin
    loop
        candidate := '';
        for i in 1..7 loop
            candidate := candidate || substr(alphabet, 1 + (get_byte(extensions.gen_random_bytes(1), 0) % 32), 1);
        end loop;
        exit when not exists (select 1 from public.profiles where referral_code = candidate);
    end loop;
    return candidate;
end;
$$;
revoke all on function public.new_referral_code() from public, anon, authenticated;

create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
    given text := nullif(trim(coalesce(new.raw_user_meta_data ->> 'first_name', '')), '');
begin
    insert into public.profiles (id, first_name, referral_code)
    values (new.id, case when char_length(given) <= 40 then given end, public.new_referral_code());
    insert into public.watchlists (user_id, name, is_default) values (new.id, 'My watchlist', true);
    return new;
end;
$$;
revoke all on function public.handle_new_user() from public, anon, authenticated;

create trigger on_auth_user_created
    after insert on auth.users
    for each row execute function public.handle_new_user();

-- ---------------------------------------------------------------------------
-- Referral functions
-- ---------------------------------------------------------------------------

-- What the invite screen shows before sign-up: the inviter's first name and a few tickers.
create or replace function public.referral_preview(code text)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
    inviter public.profiles;
    tickers text[];
begin
    if code is null or upper(trim(code)) !~ '^[A-HJ-NP-Z2-9]{7}$' then
        return jsonb_build_object('valid', false);
    end if;
    select * into inviter from public.profiles where referral_code = upper(trim(code));
    if not found then
        return jsonb_build_object('valid', false);
    end if;
    select coalesce(array_agg(ticker), '{}') into tickers from (
        select i.ticker from public.watchlist_items i
        join public.watchlists w on w.id = i.watchlist_id
        where w.user_id = inviter.id and w.is_default
        order by i.added_at desc limit 5) recent;
    return jsonb_build_object('valid', true, 'first_name', inviter.first_name, 'tickers', to_jsonb(tickers));
end;
$$;
revoke all on function public.referral_preview(text) from public;
grant execute on function public.referral_preview(text) to anon, authenticated;

-- Records the signed-in caller as invited by `code`. Idempotent; never self-referral.
create or replace function public.accept_referral(code text, via text default 'code')
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
    caller uuid := auth.uid();
    inviter public.profiles;
begin
    if caller is null then
        raise exception 'Sign in first.' using errcode = '42501';
    end if;
    if via not in ('link', 'code') then
        raise exception 'Unknown referral channel.' using errcode = '22023';
    end if;
    if code is null or upper(trim(code)) !~ '^[A-HJ-NP-Z2-9]{7}$' then
        return jsonb_build_object('accepted', false, 'reason', 'unknown_code');
    end if;
    select * into inviter from public.profiles where referral_code = upper(trim(code));
    if not found then
        return jsonb_build_object('accepted', false, 'reason', 'unknown_code');
    end if;
    if inviter.id = caller then
        return jsonb_build_object('accepted', false, 'reason', 'self');
    end if;
    if exists (select 1 from public.referrals where invitee_id = caller) then
        return jsonb_build_object('accepted', true, 'already', true);
    end if;
    insert into public.referrals (code, inviter_id, invitee_id, via, opened_at)
    values (inviter.referral_code, inviter.id, caller, via, case when via = 'link' then now() end);
    update public.profiles set referred_by = inviter.id where id = caller and referred_by is null;
    return jsonb_build_object('accepted', true, 'inviter_first_name', inviter.first_name);
end;
$$;
revoke all on function public.accept_referral(text, text) from public, anon;
grant execute on function public.accept_referral(text, text) to authenticated;

-- Marks the caller's referral activated (first memo opened or first question asked).
create or replace function public.record_activation()
returns void
language sql
security definer
set search_path = ''
as $$
    update public.referrals set activated_at = now()
    where invitee_id = auth.uid() and activated_at is null;
$$;
revoke all on function public.record_activation() from public, anon;
grant execute on function public.record_activation() to authenticated;

-- ---------------------------------------------------------------------------
-- Delete my account: every row the caller owns goes with the auth user (cascades).
-- Screenshots in Storage are removed by the server's cleanup (Storage files can't be
-- deleted from SQL); their feedback rows, which point to them, are deleted here.
-- ---------------------------------------------------------------------------
create or replace function public.delete_my_account()
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
    caller uuid := auth.uid();
begin
    if caller is null then
        raise exception 'Sign in first.' using errcode = '42501';
    end if;
    delete from public.feedback where user_id = caller;
    delete from public.events_mirror where user_id = caller;
    delete from public.onboarding_responses where user_id = caller;
    delete from public.watchlist_items where user_id = caller;
    delete from public.watchlists where user_id = caller;
    delete from public.investor_profiles where user_id = caller;
    delete from public.referrals where invitee_id = caller;
    update public.referrals set inviter_id = null where inviter_id = caller;
    delete from public.profiles where id = caller;
    delete from auth.users where id = caller;
end;
$$;
revoke all on function public.delete_my_account() from public, anon;
grant execute on function public.delete_my_account() to authenticated;

-- ---------------------------------------------------------------------------
-- Storage: private bucket for feedback screenshots (users upload to their own folder only)
-- ---------------------------------------------------------------------------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('feedback-screenshots', 'feedback-screenshots', false, 2097152, array['image/jpeg', 'image/png'])
on conflict (id) do nothing;

create policy "feedback-screenshots: insert own folder" on storage.objects
    for insert to authenticated
    with check (bucket_id = 'feedback-screenshots' and (storage.foldername(name))[1] = (select auth.uid())::text);
-- No select, update or delete policies: only the service role can read or remove screenshots.
