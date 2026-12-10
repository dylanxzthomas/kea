// Test double for npm:@supabase/supabase-js, used only by handler_test.ts. It answers the few calls
// the kea-chat handler makes (auth.getUser, from().select()..., rpc) from in-memory tables.

type Row = { [key: string]: unknown };

export const fake = {
  slot: "ok" as string,
  rpcError: false,
  costs: [] as number[],
  users: { "good.jwt.sig": { id: "user-1" } } as { [jwt: string]: { id: string } },
  tables: {} as { [table: string]: Row[] },
  reset() {
    this.slot = "ok";
    this.rpcError = false;
    this.costs = [];
    this.tables = {
      kea_calls: [{ ticker: "NVDA", call: { ticker: "NVDA", company: "Nvidia", cik: "0001045810", label: "Strong Buy",
        conviction: "high", implied_annual_return: 0.15, required_return: 0.09, summary: "Why Nvidia.", written_on: "2026-11-26" } }],
      kea_desk: [{ key: "meta", value: { budget_can_run: true } }],
      analysis_requests: [],
      kea_memos: [{ ticker: "NVDA", memo: { ticker: "NVDA", company: "Nvidia", label: "Strong Buy", reasons: [{ text: "Demand." }] } }],
      profiles: [{ id: "user-1", first_name: "Dylan" }],
      investor_profiles: [{ user_id: "user-1", experience: "just_starting", goals: ["find_stocks"] }],
      watchlist_items: [{ user_id: "user-1", ticker: "AAPL" }],
    };
  },
};
fake.reset();

class Query {
  filters: [string, unknown][] = [];
  single = false;
  table: string;
  constructor(table: string) { this.table = table; }
  select() { return this; }
  order() { return this; }
  limit() { return this; }
  in() { return this; }
  eq(key: string, value: unknown) { this.filters.push([key, value]); return this; }
  maybeSingle() { this.single = true; return this; }
  then(resolve: (value: { data: unknown; error: null }) => void) {
    const rows = (fake.tables[this.table] ?? []).filter((r) => this.filters.every(([k, v]) => r[k] === v));
    resolve({ data: this.single ? rows[0] ?? null : rows, error: null });
  }
}

export type SupabaseClient = ReturnType<typeof createClient>;

export function createClient(_url: string, _key: string, _options?: unknown) {
  return {
    auth: {
      getUser: async (jwt: string) => fake.users[jwt]
        ? { data: { user: fake.users[jwt] }, error: null }
        : { data: { user: null }, error: { message: "invalid" } },
    },
    from: (table: string) => new Query(table),
    rpc: async (name: string, args: { p_user: string; p_cost?: number }) => {
      if (fake.rpcError) return { data: null, error: { message: "down" } };
      if (name === "take_chat_slot") return { data: fake.slot, error: null };
      fake.costs.push(args.p_cost ?? 0);
      return { data: null, error: null };
    },
  };
}
