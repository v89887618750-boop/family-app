-- =====================================================================
-- Исправление: infinite recursion in policy for relation "family_members".
--
-- Причина: политика family_members ссылается на families, а families —
-- обратно на family_members. Postgres зацикливается.
--
-- Решение: проверки членства выносим в SECURITY DEFINER-функции.
-- Они выполняются от владельца таблиц и RLS не применяют, поэтому
-- рекурсии нет.
--
-- Выполнить целиком в SQL Editor. Скрипт идемпотентен.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. Функции-проверки
-- ---------------------------------------------------------------------
create or replace function public.is_family_member(p_family uuid)
returns boolean
language sql security definer set search_path = public stable
as $$
  select exists (
    select 1 from public.family_members m
     where m.family_id = p_family and m.user_id = auth.uid()
  );
$$;

create or replace function public.is_family_owner(p_family uuid)
returns boolean
language sql security definer set search_path = public stable
as $$
  select exists (
    select 1 from public.families f
     where f.id = p_family and f.created_by = auth.uid()
  );
$$;

create or replace function public.is_space_member(p_space uuid)
returns boolean
language sql security definer set search_path = public stable
as $$
  select exists (
    select 1 from public.space_members sm
     where sm.space_id = p_space and sm.user_id = auth.uid()
  );
$$;

create or replace function public.is_space_owner(p_space uuid)
returns boolean
language sql security definer set search_path = public stable
as $$
  select exists (
    select 1 from public.spaces s
     where s.id = p_space and s.owner_id = auth.uid()
  );
$$;

create or replace function public.shares_family_with(p_user uuid)
returns boolean
language sql security definer set search_path = public stable
as $$
  select exists (
    select 1
      from public.family_members me
      join public.family_members other on other.family_id = me.family_id
     where me.user_id = auth.uid() and other.user_id = p_user
  );
$$;

grant execute on function public.is_family_member(uuid)   to authenticated;
grant execute on function public.is_family_owner(uuid)    to authenticated;
grant execute on function public.is_space_member(uuid)    to authenticated;
grant execute on function public.is_space_owner(uuid)     to authenticated;
grant execute on function public.shares_family_with(uuid) to authenticated;

-- ---------------------------------------------------------------------
-- 2. Пересоздаём политики без перекрёстных ссылок
-- ---------------------------------------------------------------------

-- profiles
drop policy if exists profiles_read on public.profiles;
create policy profiles_read on public.profiles for select
  using (user_id = auth.uid() or public.shares_family_with(user_id));

-- families
drop policy if exists families_select_member on public.families;
create policy families_select_member on public.families for select
  using (public.is_family_member(id));

-- family_members
drop policy if exists family_members_select on public.family_members;
create policy family_members_select on public.family_members for select
  using (user_id = auth.uid() or public.is_family_owner(family_id));

drop policy if exists family_members_delete_owner on public.family_members;
create policy family_members_delete_owner on public.family_members for delete
  using (public.is_family_owner(family_id));

-- spaces
drop policy if exists spaces_select on public.spaces;
create policy spaces_select on public.spaces for select
  using (
    owner_id = auth.uid()
    or (visibility = 'family' and public.is_family_member(family_id))
    or public.is_space_member(id)
  );

-- space_members
drop policy if exists space_members_select on public.space_members;
create policy space_members_select on public.space_members for select
  using (user_id = auth.uid() or public.is_space_owner(space_id));

drop policy if exists space_members_insert_owner on public.space_members;
create policy space_members_insert_owner on public.space_members for insert
  with check (public.is_space_owner(space_id));

drop policy if exists space_members_delete_owner on public.space_members;
create policy space_members_delete_owner on public.space_members for delete
  using (public.is_space_owner(space_id));

-- family_data
drop policy if exists family_data_read on public.family_data;
create policy family_data_read on public.family_data for select
  using (
    owner = auth.uid()
    or (visibility = 'family' and public.is_family_member(family_id))
    or (visibility = 'custom' and public.is_space_member(space_id))
  );

drop policy if exists family_data_insert on public.family_data;
create policy family_data_insert on public.family_data for insert
  with check (
    owner = auth.uid()
    and (family_id is null or public.is_family_member(family_id))
  );

drop policy if exists family_data_update on public.family_data;
create policy family_data_update on public.family_data for update
  using (
    owner = auth.uid()
    or (visibility = 'family' and public.is_family_member(family_id))
  )
  with check (
    owner = auth.uid()
    or (visibility = 'family' and public.is_family_member(family_id))
  );

drop policy if exists family_data_delete on public.family_data;
create policy family_data_delete on public.family_data for delete
  using (owner = auth.uid());

-- ---------------------------------------------------------------------
-- 3. Проверка: рекурсии больше нет, политики на месте
-- ---------------------------------------------------------------------
select tablename, count(*) as policies
  from pg_policies
 where schemaname = 'public'
 group by tablename
 order by tablename;

select proname
  from pg_proc
 where proname in (
   'is_family_member','is_family_owner',
   'is_space_member','is_space_owner','shares_family_with'
 );
