-- BudgetTracking — initial schema (Phase 0)
-- Supabase Postgres. Every mutable row carries updated_at, device_id, deleted_at
-- for PowerSync last-write-wins sync.

create extension if not exists "pgcrypto";

-- ============ enums ============
create type account_type as enum ('BANK', 'EWALLET', 'CREDIT_CARD', 'CASH');
create type transaction_type as enum ('EXPENSE', 'INCOME', 'TRANSFER');
create type source_channel as enum ('CAMERA', 'SHARE_SHEET', 'NOTIFICATION', 'EMAIL', 'MANUAL', 'IMPORT');
create type budget_period as enum ('DAILY', 'MONTHLY');

-- ============ accounts ============
create table accounts (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users (id) on delete cascade,
  name text not null,
  institution text,
  account_type account_type not null,
  last4_or_alias text,           -- owner-transfer matching
  current_balance numeric(14, 2) not null default 0,
  is_owner_registered boolean not null default false,  -- participates in F4 transfer matching
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  device_id text,
  deleted_at timestamptz
);

-- ============ transactions ============
create table transactions (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users (id) on delete cascade,
  type transaction_type not null,
  amount_myr numeric(14, 2) not null check (amount_myr > 0),
  source_account_id uuid references accounts (id),
  destination_account_id uuid references accounts (id),  -- TRANSFER only
  merchant_or_counterparty text,
  category text,
  source_channel source_channel not null default 'MANUAL',
  reference_id text,            -- DuitNow/FPX ref for dedup
  dedup_hash text,
  occurred_at timestamptz not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  device_id text,
  deleted_at timestamptz,
  check (type != 'TRANSFER' or (source_account_id is not null and destination_account_id is not null)),
  check (type = 'TRANSFER' or destination_account_id is null)
);
create index idx_transactions_user_time on transactions (user_id, occurred_at desc);
create index idx_transactions_dedup on transactions (user_id, dedup_hash);
create unique index uq_transactions_dedup
  on transactions (user_id, dedup_hash) where dedup_hash is not null and deleted_at is null;

-- ============ budgets ============
create table budgets (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users (id) on delete cascade,
  period budget_period not null,
  category text,                -- null = overall budget
  limit_myr numeric(14, 2) not null check (limit_myr > 0),
  rollover_enabled boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  device_id text,
  deleted_at timestamptz
);

-- ============ savings goals ============
create table savings_goals (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users (id) on delete cascade,
  name text not null,
  target_amount_myr numeric(14, 2) not null check (target_amount_myr > 0),
  current_amount_myr numeric(14, 2) not null default 0,
  target_date date,
  linked_account_id uuid references accounts (id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  device_id text,
  deleted_at timestamptz
);

-- ============ receipts ============
create table receipts (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users (id) on delete cascade,
  transaction_id uuid references transactions (id) on delete set null,
  storage_path text,
  raw_extracted_json jsonb,
  confidence numeric(5, 2),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  device_id text,
  deleted_at timestamptz
);

-- ============ merchant rules (learned category map) ============
create table merchant_rules (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users (id) on delete cascade,
  merchant_pattern text not null,
  category text not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  device_id text,
  deleted_at timestamptz,
  unique (user_id, merchant_pattern)
);

-- ============ updated_at trigger ============
create or replace function set_updated_at()
returns trigger language plpgsql as $$
begin
  new.updated_at = now();
  return new;
end;
$$;

create trigger trg_accounts_updated before update on accounts
  for each row execute function set_updated_at();
create trigger trg_transactions_updated before update on transactions
  for each row execute function set_updated_at();
create trigger trg_budgets_updated before update on budgets
  for each row execute function set_updated_at();
create trigger trg_savings_goals_updated before update on savings_goals
  for each row execute function set_updated_at();
create trigger trg_receipts_updated before update on receipts
  for each row execute function set_updated_at();
create trigger trg_merchant_rules_updated before update on merchant_rules
  for each row execute function set_updated_at();

-- ============ double-entry transfer accounting (F4) ============
-- A TRANSFER debits the source account and credits the destination
-- atomically. Expense/income adjust the single involved account.
create or replace function apply_account_balance()
returns trigger language plpgsql as $$
declare
  delta numeric(14, 2);
begin
  -- skip balance updates for edits: Phase 0 inserts only; update handling
  -- (reverse-and-reapply) lands with the edit UI in Phase 1.
  if tg_op != 'INSERT' or new.deleted_at is not null then
    return new;
  end if;

  if new.type = 'EXPENSE' then
    update accounts set current_balance = current_balance - new.amount_myr
      where id = new.source_account_id and user_id = new.user_id;
  elseif new.type = 'INCOME' then
    update accounts set current_balance = current_balance + new.amount_myr
      where id = new.source_account_id and user_id = new.user_id;
  elseif new.type = 'TRANSFER' then
    update accounts set current_balance = current_balance - new.amount_myr
      where id = new.source_account_id and user_id = new.user_id;
    update accounts set current_balance = current_balance + new.amount_myr
      where id = new.destination_account_id and user_id = new.user_id;
  end if;
  return new;
end;
$$;

create trigger trg_transactions_balance after insert on transactions
  for each row execute function apply_account_balance();

-- ============ RLS ============
alter table accounts enable row level security;
alter table transactions enable row level security;
alter table budgets enable row level security;
alter table savings_goals enable row level security;
alter table receipts enable row level security;
alter table merchant_rules enable row level security;

create policy "own rows" on accounts
  for all using (auth.uid() = user_id) with check (auth.uid() = user_id);
create policy "own rows" on transactions
  for all using (auth.uid() = user_id) with check (auth.uid() = user_id);
create policy "own rows" on budgets
  for all using (auth.uid() = user_id) with check (auth.uid() = user_id);
create policy "own rows" on savings_goals
  for all using (auth.uid() = user_id) with check (auth.uid() = user_id);
create policy "own rows" on receipts
  for all using (auth.uid() = user_id) with check (auth.uid() = user_id);
create policy "own rows" on merchant_rules
  for all using (auth.uid() = user_id) with check (auth.uid() = user_id);
