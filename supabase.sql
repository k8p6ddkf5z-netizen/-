-- شغّل هذا الملف كاملًا مرة واحدة في Supabase: SQL Editor → New query → Run.
create extension if not exists pgcrypto;

create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  email text unique not null,
  full_name text not null default '',
  employee_no text not null default '',
  role text not null default 'employee' check (role in ('employee','leader')),
  created_at timestamptz not null default now()
);

create or replace function public.create_profile_for_new_user()
returns trigger language plpgsql security definer set search_path = public
as $$
begin
  insert into public.profiles (id,email,full_name,employee_no,role)
  values (new.id, new.email, coalesce(new.raw_user_meta_data->>'full_name',''), coalesce(new.raw_user_meta_data->>'employee_no',''), 'employee')
  on conflict (id) do update set email = excluded.email;
  return new;
end;
$$;

drop trigger if exists on_auth_user_created_profile on auth.users;
create trigger on_auth_user_created_profile
after insert on auth.users for each row execute procedure public.create_profile_for_new_user();

create or replace function public.is_leader()
returns boolean language sql stable security definer set search_path = public
as $$ select exists (select 1 from public.profiles where id = auth.uid() and role = 'leader'); $$;

create table if not exists public.requests (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  type text not null check (type in ('department_submission','investigator_request','inquiry','complaint','objection','account_request')),
  title text not null,
  details text not null,
  status text not null default 'new' check (status in ('new','in_progress','completed')),
  created_at timestamptz not null default now()
);

create table if not exists public.points (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  value integer not null check (value > 0 and value <= 10000),
  reason text not null,
  awarded_by uuid not null references auth.users(id),
  created_at timestamptz not null default now()
);

create table if not exists public.documents (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  url text not null,
  created_by uuid not null references auth.users(id),
  created_at timestamptz not null default now()
);

alter table public.profiles enable row level security;
alter table public.requests enable row level security;
alter table public.points enable row level security;
alter table public.documents enable row level security;

drop policy if exists "profiles read self or leader" on public.profiles;
create policy "profiles read self or leader" on public.profiles for select to authenticated using (id = auth.uid() or public.is_leader());
-- لا توجد سياسة UPDATE/INSERT للمستخدمين على profiles؛ تغيير الدور يتم من مسؤول المشروع فقط.

drop policy if exists "requests read own or leader" on public.requests;
create policy "requests read own or leader" on public.requests for select to authenticated using (user_id = auth.uid() or public.is_leader());
drop policy if exists "employees create own requests" on public.requests;
create policy "employees create own requests" on public.requests for insert to authenticated with check (user_id = auth.uid());
drop policy if exists "leaders update requests" on public.requests;
create policy "leaders update requests" on public.requests for update to authenticated using (public.is_leader()) with check (public.is_leader());

drop policy if exists "points read own or leader" on public.points;
create policy "points read own or leader" on public.points for select to authenticated using (user_id = auth.uid() or public.is_leader());
drop policy if exists "leaders award points" on public.points;
create policy "leaders award points" on public.points for insert to authenticated with check (public.is_leader() and awarded_by = auth.uid());

drop policy if exists "authenticated read documents" on public.documents;
create policy "authenticated read documents" on public.documents for select to authenticated using (true);
drop policy if exists "leaders manage documents" on public.documents;
create policy "leaders manage documents" on public.documents for all to authenticated using (public.is_leader()) with check (public.is_leader() and created_by = auth.uid());

grant usage on schema public to authenticated;
grant select on public.profiles to authenticated;
grant select, insert, update on public.requests to authenticated;
grant select, insert on public.points to authenticated;
grant select, insert, update, delete on public.documents to authenticated;
