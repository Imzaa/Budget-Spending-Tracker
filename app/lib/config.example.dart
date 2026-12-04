// Copy to config.dart and fill in your Supabase project credentials.
// config.dart is gitignored — never commit real keys.
//
// Supabase Project Settings → API:
//   supabaseUrl:    "https://<project-ref>.supabase.co"
//   supabaseAnonKey: the "anon / public" key (safe to ship in the client,
//                    data access is governed by RLS)
const String kSupabaseUrl = "https://YOUR_PROJECT.supabase.co";
const String kSupabaseAnonKey = "YOUR_ANON_KEY";

// PowerSync service URL (PowerSync Cloud or self-hosted instance),
// connected to the same Supabase Postgres.
const String kPowerSyncUrl = "https://YOUR_POWERSYNC.powersync.journey.io";
