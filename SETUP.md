# Phase 0 Setup Guide — Supabase, PowerSync, First Run

Step-by-step instructions to take the scaffold from code-only to a running app
connected to real services. Everything that requires a browser login is done in
your browser; everything else is CLI commands run from `D:\Project\BudgetTracking`.

> **PATH note:** the CLI tools were installed at `C:\supabase-cli` (supabase),
> `C:\flutter\bin` (flutter), and `C:\Program Files\Git\cmd` (git). New
> terminals/VS Code must be restarted to pick these up. Verify with
> `supabase --version` (expect 3.5.0) and `flutter --version` (expect 3.50.1).

---

## Step 1 — Create the Supabase project (Singapore region)

1. Go to <https://supabase.com> → **Sign in** (GitHub login is fine).
2. Click **New project**.
   - **Name:** `budgettracking`
   - **Database password:** generate a strong one and save it (needed rarely,
     e.g. for PowerSync direct connection).
   - **Region:** **Singapore (ap-southeast-1)** — lowest latency from Malaysia,
     and keeps PDPA data-residency considerations in mind.
3. Wait ~2 minutes for provisioning.

### Collect your project credentials

From **Project Settings → API** in the Supabase dashboard, copy:

| Credential | Used for |
|---|---|
| **Project URL** (`https://<ref>.supabase.co`) | `config.dart` + PowerSync connector |
| **Publishable ("anon") key** | `config.dart` |
| **Project ref** (the `<ref>` part of the URL) | CLI commands |

From **Project Settings → Data API**, note the service is exposed at
`https://<ref>.supabase.co/rest/v1` — this is what PowerSync uploads hit.

---

## Step 2 — Link the project and push the schema

Run from `D:\Project\BudgetTracking`:

```bash
supabase login
```
(A browser window opens; approve the CLI access.)

```bash
supabase link --project-ref <your-project-ref>
```

```bash
supabase db push
```

This applies `supabase/migrations/0001_initial_schema.sql`: the 6 tables, RLS
policies, sync columns, dedup index, and the transfer double-entry balance
trigger. Verify in the dashboard under **Table Editor** — you should see
`accounts`, `transactions`, `budgets`, `savings_goals`, `receipts`,
`merchant_rules`.

**Smoke-test RLS** (optional): in the dashboard, SQL Editor, run:

```sql
select * from transactions;   -- should return empty, not an error
```

---

## Step 3 — Get a Gemini API key and deploy the Edge Function

1. Go to <https://aistudio.google.com/apikey> → **Create API key** (free tier is
   sufficient for Phase 0). Copy the key.

2. Set it as the function secret:

```bash
supabase secrets set GEMINI_API_KEY=<your-gemini-key>
```

3. Deploy the extraction function:

```bash
supabase functions deploy extract-receipt
```

4. Smoke-test it (requires a signed-in user JWT, so for now just check it
   responds — expect `{"error":"unauthorized"}`):

```bash
curl -s -X POST "https://<ref>.supabase.co/functions/v1/extract-receipt" ^
  -H "Content-Type: application/json" -d "{}"
```

---

## Step 4 — Create the PowerSync Cloud instance

PowerSync sits between the app and Supabase Postgres: it streams changes to the
device's SQLite and receives uploads.

1. Go to <https://powersync.journey.io> → sign up (PowerSync Cloud).
2. **Create deployment** → choose **Singapore** region.
3. **Connect your database** → choose **Supabase** as the source:
   - Paste your **Supabase project URL** and **service role key**
     (Project Settings → API → `service_role`; keep it secret).
   - Alternatively paste the database connection string with the
     `?sslmode=require` suffix (found in Project Settings → Database).
4. PowerSync validates the connection and replications. It will provision
   **your-instance-name.powersync.journey.io** (or similar).

### Configure the sync streams

In the PowerSync instance's **Sync Streams** config, define the Edition 3 stream
for our tables, scoped per user:

```yaml
config:
  edition: 3

streams:
  by_user:
    auto_subscribe: true
    queries:
      - SELECT * FROM profiles WHERE id = auth.user_id()
      - SELECT * FROM accounts WHERE user_id = auth.user_id()
      - SELECT * FROM transactions WHERE user_id = auth.user_id()
      - SELECT * FROM budgets WHERE user_id = auth.user_id()
      - SELECT * FROM savings_goals WHERE user_id = auth.user_id()
      - SELECT * FROM receipts WHERE user_id = auth.user_id()
      - SELECT * FROM merchant_rules WHERE user_id = auth.user_id()
      - SELECT * FROM devices WHERE user_id = auth.user_id()
      - SELECT * FROM consents WHERE user_id = auth.user_id()
```

> **Note:** Whenever new tables are added to `public`, ensure PowerSync's
> `powersync_*` replication role has `SELECT` granted on them (handled for
> existing and future tables by `supabase/migrations/0005_powersync_grants.sql`).

### Authenticate with Supabase JWTs

In the PowerSync instance settings → **Client Auth**:

- Enable **Use Supabase Auth** (recommended — automatically sets the JWKS URL and `aud: authenticated`).
- Or if configuring custom JWT / JWKS manually:
  - Set **JWT Audience (`aud`)** to `authenticated` (Supabase Auth always emits `"aud": "authenticated"`; missing this causes `401 PSYNC_S2105: Unexpected "aud" claim value: "authenticated"`).
  - Paste your **JWKS URI** (`https://<ref>.supabase.co/auth/v1/.well-known/jwks.json`) or **Supabase JWT secret**.

With this, the Supabase access token from `supabase_flutter` doubles as the
PowerSync token — exactly what `SupabaseBackendConnector` in the app does.

### Get your PowerSync URL

Copy the instance URL, e.g.
`https://<instance-id>.powersync.journey.io`.

---

## Step 5 — Fill in app config

```bash
cd app
copy lib\config.example.dart lib\config.dart
```

Edit `app/lib/config.dart`:

```dart
const String kSupabaseUrl = "https://<ref>.supabase.co";
const String kSupabaseAnonKey = "<publishable/anon key>";
const String kPowerSyncUrl = "https://<instance>.powersync.journey.io";
```

`config.dart` is gitignored — never commit real keys.

---

## Step 6 — Run the app

```bash
cd app
flutter pub get
flutter run
```

Pick a device (Android emulator, Chrome). On **Chrome**, note PowerSync's web
support uses WASM SQLite — if the first web run errors on the database, test on
Android first, or run `flutter run -d chrome --wasm`.

Expected result: the shell app opens with the bottom navigation (Home,
Transactions, Goals, Settings) and the scan FAB. Screens are placeholders —
sync connects silently in the background once you sign in (sign-in UI is
Phase 1's first task).

---

## Troubleshooting

| Symptom | Fix |
|---|---|
| `supabase: command not found` after install | Restart terminal; check `C:\supabase-cli` on PATH |
| `db push` fails on trigger creation | The balance trigger uses plpgsql — ensure the migration ran in full; re-run `supabase db push` |
| PowerSync connection test fails | Use the **service_role** key, not the anon key; ensure SSL mode required |
| App connects but no data syncs | Sync Streams config missing the `by_user` definition; check PowerSync dashboard's replication status |
| PowerSync Sync Streams validation fails with `permission denied` | PowerSync's `powersync_*` role needs `SELECT` granted on newly added tables (handled by `0005_powersync_grants.sql`) |
| Web build errors on SQLite | Use `--wasm` flag or test on Android emulator |
| Gemini function 500 `gemini_api_key_not_configured` | Re-run `supabase secrets set GEMINI_API_KEY=...` and redeploy |

### Auth email rate limits

Supabase throttles auth emails server-side (defaults on the free plan:
**3 sign-up emails per hour per email address** and 30 total per hour).
Hitting it during sign-up/testing shows
`over_email_send_rate_limit` / `over_request_rate_limit`.

The app already mitigates this (60-second resend cooldown, honest error
messaging). To loosen the limits themselves or remove the email step while
developing:

- **Disable email confirmation (dev):** Supabase dashboard →
  Authentication → Providers → Email → turn off **Confirm email**.
- **Raise limits (paid plans):** Supabase dashboard →
  Authentication → Rate Limits → increase *Email sending* /
  *OTP & confirmation* intervals.
- Alternative for testing without emails: create the user directly in the
  dashboard (Authentication → Users → Add user → set password manually,
  auto-confirm).
