# BudgetTracking

Personal budget & spending tracker for Malaysia (MYR). Offline-first, multi-device
sync, AI receipt extraction. Phase 0 scaffold.

**Locked stack:** Flutter · Supabase (Postgres + RLS + Realtime + Storage + Edge
Functions) · PowerSync · Gemini multimodal extraction · on-device EMVCo QR.

See `PLANNING.md` for the full decision-locked plan.

## Layout

```
app/                        Flutter app (iOS, Android, Web)
supabase/
  migrations/               Postgres schema + RLS (apply with supabase CLI)
  functions/extract-receipt Edge Function: Gemini structured extraction
```

## Setup (Phase 0)

1. **Flutter SDK** — cloned to `C:\flutter` (this machine). Ensure
   `C:\flutter\bin` is on PATH, then `flutter doctor`.
2. **Supabase project** — create at supabase.com (Singapore region), then:
   ```bash
   supabase link --project-ref <ref>
   supabase db push            # applies supabase/migrations
   supabase functions deploy extract-receipt
   ```
   Set the function secret: `GEMINI_API_KEY` (Google AI Studio).
3. **App config** — create `app/lib/config.dart` from `app/lib/config.example.dart`
   and fill in your Supabase URL + anon key.
4. **Run** — `cd app && flutter run` (or `flutter run -d chrome` for web).

## Sync architecture

PowerSync (client SQLite) syncs tables listed in
`app/lib/powersync/sync_rules.yaml` to Supabase Postgres; client-generated UUIDs
+ per-field last-write-wins; `updated_at` / `device_id` / `deleted_at` on every
mutable row. Realtime changes push to other devices within ~1s.

## Extraction flow

Camera/gallery → upload to Supabase Storage → call `extract-receipt` Edge
Function → Gemini returns strict-JSON fields → user confirms on the review
screen → transaction saved (auto-save only at confidence ≥ 0.95).
