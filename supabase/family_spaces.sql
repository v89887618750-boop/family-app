-- =====================================================================
-- Семьи и пространства: личные аккаунты + точечный доступ к спискам.
--
-- Сценарий заказчика:
--   * у каждого свой аккаунт (моя почта, почта тёти — разные);
--   * древо, дни рождения, вишлисты, рецепты, чат — общие для семьи;
--   * дела и покупки — личные, видны только владельцу, пока он сам
--     не поделится ими с конкретными людьми.
--
-- Модель:
--   profiles          — имя/аватар пользователя
--   families          — семья (код приглашения)
--   family_members    — кто в семье (owner/member)
--   spaces            — «пространство» списка: Личное, Общее, Дача…
--   space_members     — кому пространство видно (для visibility = 'custom')
--   family_data       — строки данных: family_id + space_id + visibility
--
-- visibility:
--   'private' — только владелец (owner = auth.uid())
--   'family'  — все участники семьи
--   'custom'  — владелец + участники space_members
--
-- Выполнять целиком в Supabase → SQL Editor. Скрипт идемпотентен.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. Профили, семьи, участники
-- ---------------------------------------------------------------------
create table if not exists public.profiles (
  user_id    uuid primary key references auth.users (id) on delete cascade,
  full_name  text,
  photo_path text,
  updated_at timestamptz not null default now()
);

create table if not exists public.families (
  id          uuid primary key default gen_random_uuid(),
  name        text not null default 'Наша семья',
  invite_code text not null unique
              default upper(substr(md5(random()::text), 1, 8)),
  created_by  uuid not null default auth.uid()
              references auth.users (id) on delete cascade,
  created_at  timestamptz not null default now()
);

create table if not exists public.family_members (
  family_id  uuid not null references public.families (id) on delete cascade,
  user_id    uuid not null references auth.users (id) on delete cascade,
  role       text not null default 'member' check (role in ('owner', 'member')),
  joined_at  timestamptz not null default now(),
  primary key (family_id, user_id)
);

-- ---------------------------------------------------------------------
-- 2. Пространства (заменяют «комнаты» с паролями)
-- ---------------------------------------------------------------------
create table if not exists public.spaces (
  id         uuid primary key default gen_random_uuid(),
  family_id  uuid references public.families (id) on delete cascade,
  name       text not null,
  owner_id   uuid not null default auth.uid()
             references auth.users (id) on delete cascade,
  visibility text not null default 'private'
             check (visibility in ('private', 'family', 'custom')),
  created_at timestamptz not null default now()
);

create table if not exists public.space_members (
  space_id  uuid not null references public.spaces (id) on delete cascade,
  user_id   uuid not null references auth.users (id) on delete cascade,
  added_at  timestamptz not null default now(),
  primary key (space_id, user_id)
);

-- ---------------------------------------------------------------------
-- 3. Данные: привязка к семье и пространству
-- ---------------------------------------------------------------------
alter table public.family_data
  add column if not exists family_id uuid references public.families (id) on delete cascade;
alter table public.family_data
  add column if not exists space_id uuid references public.spaces (id) on delete set null;
alter table public.family_data
  add column if not exists visibility text not null default 'family'
  check (visibility in ('private', 'family', 'custom'));

create index if not exists family_data_family_idx on public.family_data (family_id);
create index if not exists family_data_space_idx  on public.family_data (space_id);

-- Дерево, ДР, вишлисты, рецепты, чат — всегда семейные.
update public.family_data
   set visibility = 'family'
 where table_name in ('family_members', 'relations', 'birthdays', 'gifts', 'recipes', 'messages', 'families', 'families_members');

-- Дела, покупки, заметки — личные по умолчанию.
update public.family_data
   set visibility = 'private'
 where table_name in ('tasks', 'purchases', 'notes')
   and visibility = 'family';

-- ---------------------------------------------------------------------
-- 4. RLS
-- ---------------------------------------------------------------------
alter table public.profiles        enable row level security;
alter table public.families        enable row level security;
alter table public.family_members  enable row level security;
alter table public.spaces          enable row level security;
alter table public.space_members   enable row level security;
alter table public.family_data     enable row level security;

-- profiles: свой профиль; остальные профили видны членам общей семьи.
drop policy if exists profiles_read on public.profiles;
create policy profiles_read on public.profiles
  for select using (
    user_id = auth.uid()
    or exists (
      select 1
        from public.family_members me
        join public.family_members other on other.family_id = me.family_id
       where me.user_id = auth.uid() and other.user_id = profiles.user_id
    )
  );

drop policy if exists profiles_write_own on public.profiles;
create policy profiles_write_own on public.profiles
  for insert with check (user_id = auth.uid());

drop policy if exists profiles_update_own on public.profiles;
create policy profiles_update_own on public.profiles
  for update using (user_id = auth.uid()) with check (user_id = auth.uid());

-- families: видят участники; создаёт любой; правит владелец.
drop policy if exists families_select_member on public.families;
create policy families_select_member on public.families
  for select using (
    exists (
      select 1 from public.family_members m
       where m.family_id = families.id and m.user_id = auth.uid()
    )
  );

drop policy if exists families_insert_self on public.families;
create policy families_insert_self on public.families
  for insert with check (created_by = auth.uid());

drop policy if exists families_update_owner on public.families;
create policy families_update_owner on public.families
  for update using (created_by = auth.uid()) with check (created_by = auth.uid());

drop policy if exists families_delete_owner on public.families;
create policy families_delete_owner on public.families
  for delete using (created_by = auth.uid());

-- family_members: свои членства + владелец видит всех в семье.
-- INSERT только через join_family() (security definer), политик insert нет.
drop policy if exists family_members_select on public.family_members;
create policy family_members_select on public.family_members
  for select using (
    user_id = auth.uid()
    or exists (
      select 1 from public.families f
       where f.id = family_id and f.created_by = auth.uid()
    )
  );

drop policy if exists family_members_delete_owner on public.family_members;
create policy family_members_delete_owner on public.family_members
  for delete using (
    exists (
      select 1 from public.families f
       where f.id = family_id and f.created_by = auth.uid()
    )
  );

-- spaces: владелец; семейные — всей семье; custom — участникам space_members.
drop policy if exists spaces_select on public.spaces;
create policy spaces_select on public.spaces
  for select using (
    owner_id = auth.uid()
    or visibility = 'family'
       and exists (
         select 1 from public.family_members m
          where m.family_id = spaces.family_id and m.user_id = auth.uid()
       )
    or exists (
      select 1 from public.space_members sm
       where sm.space_id = spaces.id and sm.user_id = auth.uid()
    )
  );

drop policy if exists spaces_insert_own on public.spaces;
create policy spaces_insert_own on public.spaces
  for insert with check (owner_id = auth.uid());

drop policy if exists spaces_update_owner on public.spaces;
create policy spaces_update_owner on public.spaces
  for update using (owner_id = auth.uid()) with check (owner_id = auth.uid());

drop policy if exists spaces_delete_owner on public.spaces;
create policy spaces_delete_owner on public.spaces
  for delete using (owner_id = auth.uid());

-- space_members: вижу те, где я есть, или пространства, которыми владею.
drop policy if exists space_members_select on public.space_members;
create policy space_members_select on public.space_members
  for select using (
    user_id = auth.uid()
    or exists (
      select 1 from public.spaces s
       where s.id = space_id and s.owner_id = auth.uid()
    )
  );

-- Делиться пространством может только его владелец.
drop policy if exists space_members_insert_owner on public.space_members;
create policy space_members_insert_owner on public.space_members
  for insert with check (
    exists (
      select 1 from public.spaces s
       where s.id = space_id and s.owner_id = auth.uid()
    )
  );

drop policy if exists space_members_delete_owner on public.space_members;
create policy space_members_delete_owner on public.space_members
  for delete using (
    exists (
      select 1 from public.spaces s
       where s.id = space_id and s.owner_id = auth.uid()
    )
  );

-- family_data: главное правило доступа к строкам.
drop policy if exists family_data_select_own on public.family_data;
drop policy if exists family_data_insert_own on public.family_data;
drop policy if exists family_data_update_own on public.family_data;
drop policy if exists family_data_delete_own on public.family_data;

drop policy if exists family_data_read on public.family_data;
create policy family_data_read on public.family_data
  for select using (
    owner = auth.uid()                                  -- своё всегда вижу
    or visibility = 'family'
       and exists (
         select 1 from public.family_members m
          where m.family_id = family_data.family_id
            and m.user_id = auth.uid()
       )
    or visibility = 'custom'
       and exists (
         select 1 from public.space_members sm
          where sm.space_id = family_data.space_id
            and sm.user_id = auth.uid()
       )
  );

drop policy if exists family_data_insert on public.family_data;
create policy family_data_insert on public.family_data
  for insert with check (
    owner = auth.uid()
    and (
      family_id is null
      or exists (
        select 1 from public.family_members m
         where m.family_id = family_data.family_id
           and m.user_id = auth.uid()
      )
    )
  );

drop policy if exists family_data_update on public.family_data;
create policy family_data_update on public.family_data
  for update
  using (
    owner = auth.uid()
    or visibility = 'family'
       and exists (
         select 1 from public.family_members m
          where m.family_id = family_data.family_id
            and m.user_id = auth.uid()
       )
  )
  with check (
    owner = auth.uid()
    or visibility = 'family'
       and exists (
         select 1 from public.family_members m
          where m.family_id = family_data.family_id
            and m.user_id = auth.uid()
       )
  );

drop policy if exists family_data_delete on public.family_data;
create policy family_data_delete on public.family_data
  for delete using (owner = auth.uid());

-- ---------------------------------------------------------------------
-- 5. Функции: создать семью, вступить по коду, создать пространство
-- ---------------------------------------------------------------------
create or replace function public.create_family(p_name text)
returns uuid
language plpgsql security definer set search_path = public
as $$
declare f uuid;
begin
  insert into public.families (name, created_by)
  values (coalesce(nullif(trim(p_name), ''), 'Наша семья'), auth.uid())
  returning id into f;

  insert into public.family_members (family_id, user_id, role)
  values (f, auth.uid(), 'owner');

  insert into public.spaces (family_id, name, owner_id, visibility)
  values (f, 'Общее', auth.uid(), 'family');

  return f;
end;
$$;

create or replace function public.join_family(p_code text)
returns uuid
language plpgsql security definer set search_path = public
as $$
declare f public.families;
begin
  select * into f from public.families where invite_code = upper(trim(p_code));
  if f.id is null then
    raise exception 'Код приглашения не найден';
  end if;

  insert into public.family_members (family_id, user_id, role)
  values (f.id, auth.uid(), 'member')
  on conflict do nothing;

  return f.id;
end;
$$;

create or replace function public.create_personal_space()
returns uuid
language plpgsql security definer set search_path = public
as $$
declare s uuid;
begin
  insert into public.spaces (name, owner_id, visibility)
  values ('Личное', auth.uid(), 'private')
  returning id into s;
  return s;
end;
$$;

grant execute on function public.create_family()         to authenticated;
grant execute on function public.join_family(text)       to authenticated;
grant execute on function public.create_personal_space() to authenticated;

-- ---------------------------------------------------------------------
-- Текущая семья пользователя: одна строка (id, name, invite_code, role).
create or replace function public.my_family()
returns table (id uuid, name text, invite_code text, role text)
language sql security definer set search_path = public
as $$
  select f.id, f.name, f.invite_code, m.role
    from public.family_members m
    join public.families f on f.id = m.family_id
   where m.user_id = auth.uid()
   order by f.created_at
   limit 1;
$$;

grant execute on function public.my_family() to authenticated;
-- 6. Проверка
-- ---------------------------------------------------------------------
select table_name, visibility, count(*) as rows
  from public.family_data
 group by table_name, visibility
 order by table_name;

select count(*) as rows_without_family
  from public.family_data
 where visibility = 'family' and family_id is null;
