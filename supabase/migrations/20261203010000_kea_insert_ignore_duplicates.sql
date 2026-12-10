-- The app inserts events and feedback with PostgREST's "resolution=ignore-duplicates"
-- (INSERT ... ON CONFLICT (id) DO NOTHING). ON CONFLICT needs SELECT on the conflict column and a
-- SELECT policy, so each table gets both, limited to the user's own rows. Feedback screenshots stay
-- insert-only (the app uploads each to a unique path without x-upsert).
-- Applied to the live project on December 3, 2026 after the first sign-up's events got 403s.

grant select (id) on public.events_mirror to authenticated;
create policy "events_mirror: read own" on public.events_mirror
    for select to authenticated using (user_id = (select auth.uid()));

grant select (id) on public.feedback to authenticated;
create policy "feedback: read own" on public.feedback
    for select to authenticated using (user_id = (select auth.uid()));

