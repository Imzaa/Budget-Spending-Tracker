-- BudgetTracking — Complete Planning Schema Alignment (Migration 0004)
-- Adds missing F1-F5 / Section 5 / Section 6 columns & tables:
--   transactions: transfer_pair_id, payment_method, is_pending_review, transfer_subtype
--   budgets: rollover_mode
--   receipts: ocr_raw_text
--   new tables: devices, consents
--   storage: private 'receipts' bucket + per-user RLS
--   publication: adds profiles, devices, consents to powersync publication

-- ============ alter existing tables ============
alter table public.transactions
  add column if not exists transfer_pair_id uuid references public.transactions (id) on delete set null,
  add column if not exists payment_method text,
  add column if not exists is_pending_review boolean not null default false,
  add column if not exists transfer_subtype text;

create index if not exists idx_transactions_pending
  on public.transactions (user_id, is_pending_review)
  where deleted_at is null and is_pending_review = true;

alter table public.budgets
  add column if not exists rollover_mode text not null default 'NONE';

update public.budgets
  set rollover_mode = 'WEEKLY'
  where rollover_enabled = true and rollover_mode = 'NONE';

alter table public.receipts
  add column if not exists ocr_raw_text text;

-- ============ devices (F5 multi-device tracking) ============
create table if not exists public.devices (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users (id) on delete cascade,
  device_name text not null,
  platform text not null,
  last_sync_at timestamptz not null default now(),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  device_id text,
  deleted_at timestamptz
);

create index if not exists idx_devices_user
  on public.devices (user_id) where deleted_at is null;

drop trigger if exists trg_devices_updated on public.devices;
create trigger trg_devices_updated before update on public.devices
  for each row execute function set_updated_at();

alter table public.devices enable row level security;

drop policy if exists "own rows" on public.devices;
create policy "own rows" on public.devices
  for all using (auth.uid() = user_id) with check (auth.uid() = user_id);

grant select, insert, update, delete on public.devices to authenticated;

-- ============ consents (Section 5 BankLinkProvider consent tracking) ============
create table if not exists public.consents (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users (id) on delete cascade,
  provider text not null check (provider in ('PAYNET_OFP', 'BRANKAS', 'STATEMENT_IMPORT')),
  institution_id text not null,
  institution_name text not null,
  status text not null default 'ACTIVE' check (status in ('ACTIVE', 'EXPIRING_SOON', 'EXPIRED', 'REVOKED')),
  granted_at timestamptz not null default now(),
  expires_at timestamptz not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  device_id text,
  deleted_at timestamptz
);

create index if not exists idx_consents_user
  on public.consents (user_id, expires_at) where deleted_at is null;

drop trigger if exists trg_consents_updated on public.consents;
create trigger trg_consents_updated before update on public.consents
  for each row execute function set_updated_at();

alter table public.consents enable row level security;

drop policy if exists "own rows" on public.consents;
create policy "own rows" on public.consents
  for all using (auth.uid() = user_id) with check (auth.uid() = user_id);

grant select, insert, update, delete on public.consents to authenticated;

-- ============ double-entry transfer accounting (insert + soft-delete reversal) ============
create or replace function public.apply_account_balance()
returns trigger language plpgsql as $$
begin
  if tg_op = 'INSERT' then
    if new.deleted_at is not null then
      return new;
    end if;

    if new.type = 'EXPENSE' and new.source_account_id is not null then
      update public.accounts set current_balance = current_balance - new.amount_myr
        where id = new.source_account_id and user_id = new.user_id;
    elseif new.type = 'INCOME' and new.source_account_id is not null then
      update public.accounts set current_balance = current_balance + new.amount_myr
        where id = new.source_account_id and user_id = new.user_id;
    elseif new.type = 'TRANSFER' then
      if new.source_account_id is not null then
        update public.accounts set current_balance = current_balance - new.amount_myr
          where id = new.source_account_id and user_id = new.user_id;
      end if;
      if new.destination_account_id is not null then
        update public.accounts set current_balance = current_balance + new.amount_myr
          where id = new.destination_account_id and user_id = new.user_id;
      end if;
    end if;
    return new;
  end if;

  if tg_op = 'UPDATE' then
    -- Soft-delete reversal
    if old.deleted_at is null and new.deleted_at is not null then
      if old.type = 'EXPENSE' and old.source_account_id is not null then
        update public.accounts set current_balance = current_balance + old.amount_myr
          where id = old.source_account_id and user_id = old.user_id;
      elseif old.type = 'INCOME' and old.source_account_id is not null then
        update public.accounts set current_balance = current_balance - old.amount_myr
          where id = old.source_account_id and user_id = old.user_id;
      elseif old.type = 'TRANSFER' then
        if old.source_account_id is not null then
          update public.accounts set current_balance = current_balance + old.amount_myr
            where id = old.source_account_id and user_id = old.user_id;
        end if;
        if old.destination_account_id is not null then
          update public.accounts set current_balance = current_balance - old.amount_myr
            where id = old.destination_account_id and user_id = old.user_id;
        end if;
      end if;
    end if;
    return new;
  end if;

  return new;
end;
$$;

drop trigger if exists trg_transactions_balance on public.transactions;
create trigger trg_transactions_balance
  after insert or update on public.transactions
  for each row execute function public.apply_account_balance();

-- ============ PowerSync publication ============
do $$
begin
  if exists (select 1 from pg_publication where pubname = 'powersync') then
    begin
      alter publication powersync add table public.profiles;
    exception when duplicate_object then null;
    end;
    begin
      alter publication powersync add table public.devices;
    exception when duplicate_object then null;
    end;
    begin
      alter publication powersync add table public.consents;
    exception when duplicate_object then null;
    end;
  end if;
end $$;

-- ============ private receipt image storage bucket ============
insert into storage.buckets (id, name, public)
values ('receipts', 'receipts', false)
on conflict (id) do nothing;

drop policy if exists "receipts_select_own" on storage.objects;
create policy "receipts_select_own" on storage.objects
  for select to authenticated
  using (bucket_id = 'receipts' and (storage.foldername(name))[1] = auth.uid()::text);

drop policy if exists "receipts_insert_own" on storage.objects;
create policy "receipts_insert_own" on storage.objects
  for insert to authenticated
  with check (bucket_id = 'receipts' and (storage.foldername(name))[1] = auth.uid()::text);

drop policy if exists "receipts_update_own" on storage.objects;
create policy "receipts_update_own" on storage.objects
  for update to authenticated
  using (bucket_id = 'receipts' and (storage.foldername(name))[1] = auth.uid()::text);

drop policy if exists "receipts_delete_own" on storage.objects;
create policy "receipts_delete_own" on storage.objects
  for delete to authenticated
  using (bucket_id = 'receipts' and (storage.foldername(name))[1] = auth.uid()::text);
