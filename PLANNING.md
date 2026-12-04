# Budget & Spending Tracker — Consolidated Plan (Decision-Locked)

**Project:** BudgetTracking
**Date:** 2026-12-04
**Status:** Implementation — Phase 0 complete; Phase 1 complete; Phase 2 core built (QR scanner, share sheet, statement import, insights, rollover, email webhook); Phase 3 email function written, notification listener + PayNet OFP pending. In user-testing/fix-mode: features land first, fixes are triaged one by one.
**Sources:** merged from `budget_tracking_plan.md` (product spec) and prior `PLANNING.md` (engineering plan)

---

## 1. Vision

A cross-platform personal finance tracker for **Malaysia (MYR)** that minimizes manual entry through receipt/QR scanning, share-sheet extraction, and automated payment detection — while tracking spending against daily budgets and savings goals, synced in real time across all of the user's devices.

**Target user:** Malaysians who spend through a mix of bank cards, FPX online payments, DuitNow QR, e-wallets (TNG, GrabPay, ShopeePay, GXBank), and cash. The app must be fully useful with **no bank connection at all** — bank linking is an accelerator, never a dependency.

---

## 2. Decision Log (locked)

| Decision | Choice | Rationale (vs. alternative) |
|---|---|---|
| Cross-platform app | **Flutter** (iOS + Android + Web) | Single codebase; strong camera/QR/share-extension plugin ecosystem; Drift/PowerSync offline stores. RN+Expo kept as fallback only if Flutter blocks a required native capability. |
| Backend | **Supabase** (Postgres + RLS + Realtime + Storage + Edge Functions) | Kills the riskiest component of a custom stack: a hand-built event-log sync engine with conflict resolution and tombstones. Auth with multi-device sessions comes free. Custom Node/Go backend was rejected for this reason. |
| Offline-first client DB | **PowerSync** over SQLite, syncing to Supabase Postgres | Offline scans (weak signal in malls/parking) sync automatically on reconnect; client-generated UUIDs + last-write-wins per field prevent cross-device collisions. |
| Receipt/screenshot extraction | **Gemini multimodal API** via Supabase Edge Functions, strict JSON output | One call handles thermal receipts (mixed EN/BM), MAE/CIMB/TNG confirmation screenshots, and PDFs without maintaining per-bank layout parsers. ML Kit + layout parsers rejected: breaks every time a bank redesigns its receipt screen. Trade-off accepted: images go to cloud when user taps scan; human-in-the-loop confirmation retained. |
| QR decoding | On-device **EMVCo QR parser** | Instant DuitNow QR decode at the counter before anything hits the cloud. |
| Bank connectivity | **Phased, behind a `BankLinkProvider` interface** | Tier 1–2 (notifications/share/email/statement import) at launch; Brankas aggregator later; PayNet OFP when approved. Never merchant payment gateways (Billplz etc.). |

Accepted trade-offs: cloud dependency + per-receipt API cost for scanning (a few cents/receipt — negligible for personal use); Supabase vendor lock-in mitigated by standard Postgres schema.

---

## 3. Core Features

### F1 — Receipt & DuitNow QR Scanning
One unified camera/upload button handling three input types:

| Input | Flow | Extracted fields |
|---|---|---|
| Physical thermal receipt | Camera capture → auto-crop → Gemini extraction | Merchant, date/time, line items, SST/service charge, total (RM), suggested category |
| DuitNow QR (live scan) | On-device EMVCo parser — no OCR, no cloud | Merchant, city, dynamic amount if encoded; user confirms/pays |
| Digital receipt screenshot / PDF | Gallery upload or **Share Sheet** from banking/e-wallet apps (MAE, CIMB OCTO, TNG, GrabPay, GXBank, RHB, PB engage) | Amount, merchant, bank/wallet source, DuitNow/FPX reference ID, timestamp |

- **Human-in-the-loop:** extracted fields always shown for confirmation before saving. Auto-save only when confidence > 95%.
- **Category learning:** merchant → category suggested via directory + fuzzy match; user corrections train the local map.

### F2 — Automatic Payment Detection (dual-track)
1. **Share-to-App (iOS & Android):** native Share Extension target for images/PDFs. User shares receipt → Gemini parses → confirm. 100% reliable on both platforms, one tap, zero compliance hurdles.
2. **Android notification listening:** opt-in `NotificationListenerService` with parsers for top MY banks/e-wallets ("You paid RM18.50 to ZUS COFFEE via DuitNow QR" → pending transaction).
3. **iOS fallback:** Apple Shortcuts template (Apple Pay/Wallet triggers) + inbound email parsing for bank/FPX/e-wallet email receipts.
4. **Dedup engine (from Phase 1):** `(amount, timestamp ± 5 min, reference_id)` — prevents double-logging when a payment is caught by both notification and shared receipt. Sources flagged on every record from day one.

### F3 — Daily Budget & Savings Goals
- Daily spending limit (fixed, e.g. RM 50/day, or auto-derived from monthly budget minus fixed bills).
- **Safe-to-Spend Today:** live progress ring; optional rollover mode (unused daily budget carries forward or sweeps into a savings goal).
- Threshold alerts at 80% and 100%.
- Monthly category budgets (food, transport, bills).
- Savings goals: name, target amount, target date; auto-computed required daily/weekly/monthly contribution; optionally linked to a real account/pocket (GXBank Saving Pocket, MAE Tabung, ASB) so transfers in auto-increment progress.
- Insights: burn-rate projection ("at this rate you'll exceed budget on the 24th"), weekly summaries, category trends.

### F4 — Owner-to-Owner Transfers (self-transfers)
- Receipt/transaction recognized as a transfer between the user's own accounts (Maybank → TNG, CIMB → GXBank) → logged as **`TRANSFER`, never `EXPENSE`/`INCOME`** — moving your own money never distorts spending or budgets.
- **Double-entry:** debits source account, credits destination atomically.
- **Auto-recognition:** matches saved account aliases, account holder name, or last-4 digits on receipts → suggests "Internal Transfer: Maybank → GXBank".
- If destination account is linked to a savings goal, progress increments automatically.
- Requires registered "my accounts" so the matcher knows owner pairs.

### F5 — Multi-Device Real-Time Sync
- **Local-first:** scans and edits work offline; sync on reconnect (PowerSync).
- Real-time: changes on Phone A appear on tablet/web within ~1s (Supabase Realtime).
- Conflict resolution: last-write-wins per field, client-generated UUIDs, `updated_at` + `device_id` + tombstones on every mutable row.
- Auth: email/pass + social/passkey; device management screen.

---

## 4. Bank Connectivity Strategy (Malaysia)

| Tier | Approach | Phase |
|---|---|---|
| 1 | Push notification + email parsing (free, works with every MY bank/e-wallet today) | Launch |
| 2 | Share-sheet receipt AI | Launch |
| 2.5 | **Statement import** — PDF/CSV/Excel from Maybank2u, CIMB Clicks (fully allowed, very effective, free) | Early |
| 3 | Regional aggregator (**Brankas** first candidate; Salt Edge/Finverse alternates) behind `BankLinkProvider` | Later |
| 4 | **PayNet Open Finance Malaysia** (BNM mandate, phased from Jan 2028 for major banks) | Long-term |

Rules:
- **Never** merchant payment gateways (Billplz, Curlec, HitPay, ToyyibPay) — those collect payments from customers, they don't pull personal spending history.
- Plaid/TrueLayer/Tink don't support Malaysian banks — ruled out.
- PayNet OFP: consent is time-boxed (max 6 months for PFM recurring access) → **consent dashboard + renewal nudges are a hard UX requirement**; budget tracking silently breaking after 6 months is a churn risk. Onboarding is aimed at regulated participants — apply early, don't depend on it.

Abstraction (keep from day one):

```
interface BankLinkProvider {
  listInstitutions(): Institution[]
  initiateLink(userId, institutionId): ConsentFlow
  handleCallback(callback): LinkedAccount
  fetchTransactions(accountId, since): Transaction[]
  refreshConsent(consentId): ConsentStatus
}
```

Implementations later: `PaynetOfpProvider`, `AggregatorProvider`. Phase 1 file-based import sits outside the interface but feeds the same transaction pipeline.

---

## 5. Architecture

```mermaid
flowchart LR
    subgraph Clients["User Devices (iOS, Android, Web)"]
        UI["Flutter App"]
        LocalDB["PowerSync SQLite (Offline-First)"]
        ShareExt["Share Extension & Camera/QR"]
        NotifListener["Android Notification Listener / iOS Shortcuts"]
    end
    subgraph Backend["Supabase"]
        Auth["Auth & Multi-Device Sessions"]
        PG["PostgreSQL + RLS + Realtime"]
        Storage["Encrypted Receipt Storage"]
        Edge["Edge Functions"]
    end
    subgraph External["External Services"]
        AI["Gemini Multimodal API"]
        EmailIn["Inbound Email Parser Webhook"]
        OpenBank["Later: Brankas / PayNet OFP"]
    end
    ShareExt --> UI
    NotifListener --> UI
    UI <--> LocalDB
    LocalDB <-->|PowerSync offline sync| PG
    UI -->|Upload image/PDF| Storage
    UI -->|Parse request| Edge
    EmailIn -->|Webhook| Edge
    Edge --> AI
    Edge --> PG
    OpenBank -.->|Phase 4| Edge
```

Hosting/serving: Supabase with a Singapore-region project (latency + PDPA data-residency consideration).

---

## 6. Data Model (core)

```
User ─┬─ Device (id, last_sync_seq)
      ├─ Account (bank/ewallet/credit_card/cash; institution; masked number
      │            or alias; owner flag; current_balance; linked provider id?)
      ├─ Consent (provider, status, expires_at)         ← renewal tracking
      ├─ Budget (daily/monthly; category?; limit; rollover_mode)
      ├─ SavingsGoal (name, target, current, target_date, linked_account_id)
      ├─ Transaction ─┬─ type: EXPENSE | INCOME | TRANSFER
      │               ├─ source_account_id (FK), destination_account_id (FK, TRANSFER only)
      │               ├─ merchant/counterparty, category
      │               ├─ source_channel: CAMERA | SHARE_SHEET | NOTIFICATION | EMAIL | MANUAL | IMPORT
      │               ├─ reference_id (DuitNow/FPX ref) + dedup_hash
      │               └─ occurred_at
      ├─ Receipt (transaction_id, storage_path, raw_extracted_json, confidence)
      └─ Category / MerchantRule (merchant → category, learned)

Every mutable row: updated_at, device_id, deleted_at (tombstone) — F5 sync.
```

Key integrity rules: transfers always double-entry (source debit + destination credit, atomic); TRANSFER rows excluded from budget/spend computation; dedup_hash unique-constrained.

---

## 7. Roadmap

### Phase 0 — Foundations (2–3 weeks)
Repo + CI; Flutter app shell with navigation; Supabase project (auth, schema, RLS); PowerSync wiring; Gemini extraction spike against ~20 real Malaysian receipts (physical + DuitNow screenshots) to validate quality before building the pipeline.

### Phase 1 — MVP: capture, budget, goals, sync (6–8 weeks)
- Auth + account setup (Maybank, CIMB, TNG, GXBank, Cash, …).
- Manual entry; camera receipt scanning + DuitNow QR screenshots via Gemini; confirmation screen.
- `EXPENSE` / `INCOME` / `TRANSFER` with double-entry balance updates (F4 core).
- Daily budget dashboard, savings goals with progress (F3).
- **Multi-device sync ships with MVP** — retrofitting sync is painful.
- Dedup engine v1 (sources flagged, hash matching).

### Phase 2 — Frictionless capture (4–6 weeks)
- Native Share Sheet integration (iOS & Android).
- Live DuitNow EMVCo QR scanner.
- Statement import (PDF/CSV/Excel from Maybank2u/CIMB Clicks).
- Email notification parsing (dedicated inbound address + webhook).
- Android notification listener (opt-in) with pre-configured MY bank parsers.
- Insights dashboards, burn-rate projections.

### Phase 3 — Bank connectivity (timeline external — apply early)
- **Submit PayNet OFP Data Consumer application at the start of Phase 1** (approval is the long pole).
- Brankas aggregator integration behind `BankLinkProvider`.
- Consent dashboard + 6-month renewal UX when live.

### Phase 4 — Hardening & polish
- Biometric app lock; end-to-end encrypted receipt backups.
- PDPA data export/delete controls; monthly insights.
- Recurring payment detection (Netflix, telco bills); merchant directory crowdsourcing.
- Out of scope until here: multi-currency/travel, shared household budgets, investments/EPF.

---

## 8. Security, Privacy & Compliance (PDPA)

- Financial data is sensitive: explicit consent flows, data minimization (masked account numbers), export/delete-account capability, breach notification process.
- Receipts encrypted at rest (Supabase Storage); tokens in a secrets vault, never on the sync path.
- TLS everywhere; passkeys/WebAuthn supported; refresh-token rotation.
- Receipt images only leave the device when the user taps scan (privacy selling point to document).
- **Never store bank credentials** — OFP/aggregator flows keep user authentication at the bank.

---

## 9. Key Risks

| Risk | Mitigation |
|---|---|
| Gemini misreads crumpled receipts / screenshots | Human-in-the-loop confirmation; never auto-write below 95% confidence |
| Extraction cost / API changes | Strict JSON schema, prompt versioned in Edge Function; extraction interface abstracted so a local model can be swapped in later |
| Supabase/PowerSync limits hit at scale | Standard Postgres schema; exportable; personal-scale usage is far below limits |
| Dedup complexity (same txn from 3 sources) | Central dedup on `(amount, timestamp ± 5 min, reference_id)`; sources flagged from Phase 1; merge UI in Phase 2 |
| Sync conflicts corrupting financial data | PowerSync LWW-per-field + client UUIDs; extensive tests; atomic double-entry transfers |
| PayNet OFP onboarding slow/rejected | Phases 1–2 fully useful without it; Brankas fallback |
| 6-month consent expiry (OFP) | Renewal reminders at T-2 weeks; graceful degradation to manual |
| Scope creep | Shared budgets, investments, EPF explicitly out of scope until Phase 4+ |

---

## 10. Immediate Next Steps

1. Scaffold Phase 0: Flutter app shell, Supabase project, Postgres schema + RLS, PowerSync wiring.
2. Gemini extraction spike: 20 real Malaysian receipts (thermal + DuitNow screenshots) → measure JSON extraction quality.
3. Apply to PayNet OFP Data Consumer portal (long pole — start now, expect 2027+ availability).
4. Trial Brankas Malaysian coverage in parallel (due diligence only, no integration yet).
