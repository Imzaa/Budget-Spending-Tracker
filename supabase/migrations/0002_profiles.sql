-- BudgetTracking — public.profiles table synced from auth.users
-- Automatically creates a profile row whenever a new user registers via Supabase Auth,
-- and backfills any existing auth.users rows.

create table if not exists public.profiles (
  id uuid primary key references auth.users (id) on delete cascade,
  email text not null,
  display_name text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  device_id text,
  deleted_at timestamptz
);

create trigger trg_profiles_updated before update on public.profiles
  for each row execute function set_updated_at();

alter table public.profiles enable row level security;

create policy "own profile" on public.profiles
  for all using (auth.uid() = id) with check (auth.uid() = id);

-- Automatically insert into public.profiles when a new user signs up
create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  insert into public.profiles (id, email, display_name)
  values (
    new.id,
    coalesce(new.email, ''),
    nullif(trim(coalesce(new.raw_user_meta_data ->> 'display_name', '')), '')
  )
  on conflict (id) do nothing;
  return new;
end;
$$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_user();

-- Backfill any users who registered before this migration ran
insert into public.profiles (id, email, display_name)
select
  id,
  coalesce(email, ''),
  nullif(trim(coalesce(raw_user_meta_data ->> 'display_name', '')), '')
from auth.users
on conflict (id) do nothing;
