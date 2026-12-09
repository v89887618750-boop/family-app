-- =====================================================================
-- Домохозяйства (households): настоящая изоляция данных на уровне БД.
--
-- Выполнить в Supabase: Dashboard → SQL Editor → вставить целиком → Run.
-- Скрипт идемпотентен: повторный запуск ничего не ломает.
--
-- Что делает:
--   1. создаёт households и household_members;
--   2. добавляет family_data.household_id и переносит старые данные;
--   3. включает RLS: строки видны только участникам своего домохозяйства;
--   4. добавляет функции create_household() и join_household(код).
--
-- После этого «пароль комнаты» больше не нужен: доступ решает Postgres.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. Домохозяйства и участники
-- ---------------------------------------------------------------------
create table if not exists public.households (
  id          uuid        primary key default gen_random_uuid(),
  name        text        not null default 'Моя семья',
  -- Код приглашения: его передают родным, чтобы войти в домохозяйство.
  invite_code text        not null unique
                          default upper(substr(md5(random()::text), 1, 8)),
  created_by  uuid        not null default auth.uid()
                          references auth.users (id) on delete cascade,
  created_at  timestamptz not null default now()
);

create table if not exists public.household_members (
  household_id uuid        not null references public.households (id) on delete cascade,
  user_id      uuid        not null references auth.users (id) on delete cascade,
  role         text        not null default 'member'
                           check (role in ('owner', 'member')),
  joined_at    timestamptz not null default now(),
  primary key (household_id, user_id)
);

-- ---------------------------------------------------------------------
-- 2. household_id в данных + перенос существующих строк
-- ---------------------------------------------------------------------
alter table public.family_data
  add column if not exists household_id uuid
  references public.households (id) on delete cascade;

create index if not exists family_data_household_idx
  on public.family_data (household_id);

-- Каждому текущему владельцу создаём домохозяйство и переносим его строки.
do $$
declare
  r record;
  h uuid;
begin
  for r in
    select distinct owner
    from public.family_data
    where household_id is null and owner is not null
  loop
    insert into public.households (name, created_by)
    values ('Моя семья', r.owner)
    returning id into h;

    insert into public.household_members (household_id, user_id, role)
    values (h, r.owner, 'owner')
    on conflict do nothing;

    update public.family_data
       set household_id = h
     where owner = r.owner and household_id is null;
  end loop;
end $$;

-- ---------------------------------------------------------------------
-- 3. RLS
-- ---------------------------------------------------------------------
alter table public.households        enable row level security;
alter table public.household_members enable row level security;
alter table public.family_data       enable row level security;

-- --- households ---
drop policy if exists households_select_member on public.households;
create policy households_select_member on public.households
  for select using (
    exists (
      select 1 from public.household_members m
       where m.household_id = households.id and m.user_id = auth.uid()
    )
  );

drop policy if exists households_insert_self on public.households;
create policy households_insert_self on public.households
  for insert with check (created_by = auth.uid());

drop policy if exists households_update_owner on public.households;
create policy households_update_owner on public.households
  for update using (created_by = auth.uid())
  with check (created_by = auth.uid());

drop policy if exists households_delete_owner on public.households;
create policy households_delete_owner on public.households
  for delete using (created_by = auth.uid());

-- --- household_members ---
-- Вижу свои членства; владелец видит всех участников своего дома.
drop policy if exists household_members_select on public.household_members;
create policy household_members_select on public.household_members
  for select using (
    user_id = auth.uid()
    or exists (
      select 1 from public.households h
       where h.id = household_id and h.created_by = auth.uid()
    )
  );

-- Вступать можно только через join_household() (security definer),
-- поэтому прямой INSERT запрещён: политик insert нет.
drop policy if exists household_members_delete_owner on public.household_members;
create policy household_members_delete_owner on public.household_members
  for delete using (
    exists (
      select 1 from public.households h
       where h.id = household_id and h.created_by = auth.uid()
    )
  );

-- --- family_data: только своё домохозяйство ---
drop policy if exists family_data_select_own  on public.family_data;
drop policy if exists family_data_insert_own  on public.family_data;
drop policy if exists family_data_update_own  on public.family_data;
drop policy if exists family_data_delete_own  on public.family_data;

drop policy if exists family_data_household_select on public.family_data;
create policy family_data_household_select on public.family_data
  for select using (
    exists (
      select 1 from public.household_members m
       where m.household_id = family_data.household_id
         and m.user_id = auth.uid()
    )
  );

drop policy if exists family_data_household_insert on public.family_data;
create policy family_data_household_insert on public.family_data
  for insert with check (
    exists (
      select 1 from public.household_members m
       where m.household_id = family_data.household_id
         and m.user_id = auth.uid()
    )
  );

drop policy if exists family_data_household_update on public.family_data;
create policy family_data_household_update on public.family_data
  for update
  using (
    exists (
      select 1 from public.household_members m
       where m.household_id = family_data.household_id
         and m.user_id = auth.uid()
    )
  )
  with check (
    exists (
      select 1 from public.household_members m
       where m.household_id = family_data.household_id
         and m.user_id = auth.uid()
    )
  );

drop policy if exists family_data_household_delete on public.family_data;
create policy family_data_household_delete on public.family_data
  for delete using (
    exists (
      select 1 from public.household_members m
       where m.household_id = family_data.household_id
         and m.user_id = auth.uid()
    )
  );

-- ---------------------------------------------------------------------
-- 4. Функции: создать дом и вступить по коду
-- ---------------------------------------------------------------------
create or replace function public.create_household(p_name text)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  h uuid;
begin
  insert into public.households (name, created_by)
  values (coalesce(nullif(trim(p_name), ''), 'Моя семья'), auth.uid())
  returning id into h;

  insert into public.household_members (household_id, user_id, role)
  values (h, auth.uid(), 'owner');

  return h;
end;
$$;

create or replace function public.join_household(p_code text)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  h public.households;
begin
  select * into h
    from public.households
   where invite_code = upper(trim(p_code));

  if h.id is null then
    raise exception 'Код приглашения не найден';
  end if;

  insert into public.household_members (household_id, user_id, role)
  values (h.id, auth.uid(), 'member')
  on conflict do nothing;

  return h.id;
end;
$$;

grant execute on function public.create_household(text) to authenticated;
grant execute on function public.join_household(text)     to authenticated;

-- ---------------------------------------------------------------------
-- 5. Проверка
-- ---------------------------------------------------------------------
-- Должно быть по строке на каждого участника каждого дома:
select h.name as household, m.role, u.email
  from public.households h
  join public.household_members m on m.household_id = h.id
  left join auth.users u on u.id = m.user_id
 order by h.created_at, m.joined_at;

-- Строк без домохозяйства быть не должно:
select count(*) as rows_without_household
  from public.family_data
 where household_id is null;
