"""Static checks on the Supabase migration: row-level security everywhere, no cross-user reads,
and callable functions pinned to an empty search_path. No database needed."""
import re
import unittest
from pathlib import Path

MIGRATIONS = sorted((Path(__file__).resolve().parent.parent / "supabase" / "migrations").glob("*.sql"))
SQL = "\n".join(path.read_text() for path in MIGRATIONS)
TABLES = re.findall(r"create table public\.(\w+)", SQL)
POLICIES = re.findall(r'create policy "[^"]+" on (public\.\w+|storage\.objects)\s+(.*?);', SQL, re.S)
FUNCTIONS = {m.group(1): m.group(0) for m in re.finditer(
    r"create or replace function public\.(\w+)\(.*?\n\$\$;", SQL, re.S)}
CALLABLE = {"referral_preview", "accept_referral", "record_activation", "delete_my_account"}
# December 9 launch: Kea's published research is readable (calls by anyone, the rest by signed-in
# users) and written only by the Mac's service-role sync; kea_limits is configuration nobody reads.
USER_TABLES = {"profiles", "onboarding_responses", "investor_profiles", "watchlists", "watchlist_items",
               "referrals", "feedback", "events_mirror", "analysis_requests", "chat_usage"}
PUBLISHED = {"kea_calls", "kea_memos", "kea_news", "kea_desk"}
LOCKED = {"kea_limits"}
SERVICE_ONLY = {"take_chat_slot", "record_chat_cost"}


class SchemaTests(unittest.TestCase):
    def test_expected_tables(self):
        self.assertTrue(MIGRATIONS)
        self.assertEqual(set(TABLES), USER_TABLES | PUBLISHED | LOCKED)

    def test_every_table_has_rls_and_a_policy(self):
        for table in TABLES:
            self.assertIn(f"alter table public.{table} enable row level security;", SQL, table)
            has_policy = any(target == f"public.{table}" for target, _ in POLICIES)
            if table in LOCKED:
                self.assertFalse(has_policy, f"{table} must stay unreadable")
                self.assertIn(f"revoke all on public.{table} from anon, authenticated;", SQL, table)
            else:
                self.assertTrue(has_policy, f"{table} has no policy")

    def test_published_research_is_read_only_to_readers(self):
        for table in PUBLISHED:
            bodies = [" ".join(b.split()) for target, b in POLICIES if target == f"public.{table}"]
            self.assertTrue(bodies, table)
            self.assertTrue(all(b.startswith("for select") for b in bodies), f"{table} lets readers write")
            self.assertIn(f"revoke insert, update, delete on public.{table} from anon, authenticated;", SQL, table)
            if table != "kea_calls":
                self.assertTrue(all(re.match(r"for select to authenticated\b", b) for b in bodies), f"{table} reaches signed-out users")

    def test_policies_never_open_rows_to_others(self):
        for target, body in POLICIES:
            if target.removeprefix("public.") in PUBLISHED:
                continue
            text = " ".join(body.split())
            self.assertNotIn("using (true)", text, target)
            self.assertNotIn("check (true)", text, target)
            self.assertNotRegex(text, r"\bto (anon|public)\b", f"{target} policy reaches signed-out users")
            self.assertIn("auth.uid()", text, f"{target} policy doesn't tie rows to the caller")

    def test_select_policies_are_own_rows_only(self):
        for target, body in POLICIES:
            if target.removeprefix("public.") in PUBLISHED:
                continue
            text = " ".join(body.split())
            if text.startswith("for select"):
                using = re.search(r"using \((.*)\)$", text).group(1)
                for clause in re.split(r"\bor\b", using):
                    self.assertRegex(clause.strip(), r"^\(?\w+ = \(select auth\.uid\(\)\)\)?$", f"{target}: {clause}")

    def test_no_public_read_on_feedback_screenshots(self):
        self.assertIn("'feedback-screenshots', 'feedback-screenshots', false", SQL)
        storage = [body for target, body in POLICIES if target == "storage.objects"]
        self.assertTrue(storage)
        self.assertTrue(all(" ".join(b.split()).startswith("for insert") for b in storage))

    def test_callable_functions_are_definer_with_empty_search_path(self):
        self.assertTrue(CALLABLE <= set(FUNCTIONS), set(FUNCTIONS))
        for name in CALLABLE:
            body = FUNCTIONS[name]
            self.assertIn("security definer", body, name)
            self.assertIn("set search_path = ''", body, name)
            self.assertIn(f"revoke all on function public.{name}", SQL, name)

    def test_only_the_preview_reaches_signed_out_users(self):
        grants = re.findall(r"grant execute on function public\.(\w+)\([^)]*\) to ([\w, ]+);", SQL)
        for name, roles in grants:
            if "anon" in roles:
                self.assertEqual(name, "referral_preview")

    def test_definer_functions_use_the_caller_identity(self):
        for name in ("accept_referral", "record_activation", "delete_my_account"):
            self.assertIn("auth.uid()", FUNCTIONS[name], name)
        self.assertIn("inviter.id = caller", FUNCTIONS["accept_referral"])

    def test_chat_allowance_is_only_callable_by_the_service_role(self):
        for name in SERVICE_ONLY:
            body = FUNCTIONS[name]
            self.assertIn("security definer", body, name)
            self.assertIn("set search_path = ''", body, name)
            self.assertRegex(SQL, rf"revoke all on function public\.{name}\([^)]*\) from public, anon, authenticated;", name)
            self.assertNotRegex(SQL, rf"grant execute on function public\.{name}\(", name)

    def test_user_writes_are_rate_limited_in_the_database(self):
        self.assertIn("create trigger analysis_requests_limit before insert on public.analysis_requests", SQL)
        self.assertIn("create trigger events_mirror_limit before insert on public.events_mirror", SQL)
        self.assertIn("create trigger feedback_limit before insert on public.feedback", SQL)
        self.assertIn("'kea_limit: one new analysis per day'", FUNCTIONS["analysis_requests_limit"])
        # The dynamic SQL quotes identifiers with %I and binds the user id; nothing is concatenated.
        limit = FUNCTIONS["per_user_write_limit"]
        self.assertIn("format('select count(*) from public.%I where user_id = $1", limit)
        self.assertIn("using new.user_id", limit)
        self.assertNotIn("||", limit)

    def test_new_users_get_a_profile_code_and_watchlist(self):
        self.assertIn("after insert on auth.users", SQL)
        self.assertIn("public.new_referral_code()", FUNCTIONS["handle_new_user"])
        self.assertIn("insert into public.watchlists", FUNCTIONS["handle_new_user"])

    def test_users_cannot_rewrite_referral_fields(self):
        self.assertIn("grant update (first_name, onboarding_variant, onboarding_completed_at) on public.profiles to authenticated;", SQL)
        self.assertIn("revoke insert, update, delete on public.referrals from anon, authenticated;", SQL)


if __name__ == "__main__":
    unittest.main()
