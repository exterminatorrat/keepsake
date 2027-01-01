-- Groups with several people, who shares what with whom, and the locations themselves.
--
-- Rules this file enforces:
--   * Sharing starts switched off. Each person turns it on or off for each group.
--   * A group sees where someone was only for the times that person was sharing with that group,
--     and only as many days back as that person allows.
--   * Someone who joins sees nothing from before they joined.
--   * The server refuses to keep a location measured while its owner was sharing with nobody.
--   * Ending a trip switches off sharing for everyone in it, for good.
--   * Sending the same location twice is harmless, and an older one never replaces a newer one.
--
-- People reach other people's rows only through the functions at the end of this file.
begin;

create role keepsake_sync nologin noinherit nosuperuser nocreatedb nocreaterole noreplication nobypassrls;

-- ---------------------------------------------------------------------------
-- Groups: several per person, several people in each
-- ---------------------------------------------------------------------------

-- The starter group is the one made at sign-up by create_solo_group. A person has at most one.
-- A standing group (family, friends) stays on. A trip can be ended.
alter table public.groups
  drop constraint groups_owner_id_key,
  add column kind text not null default 'standing' check (kind in ('standing', 'trip')),
  add column starter boolean not null default false,
  add column ended_at timestamptz,
  add constraint groups_only_trips_end check (ended_at is null or kind = 'trip'),
  add constraint groups_starter_is_standing check (not starter or kind = 'standing'),
  add constraint groups_owner_operation_key unique (owner_id, create_operation_id);
update public.groups set starter = true;
create unique index groups_one_starter_idx on public.groups(owner_id) where starter;

alter table public.group_members
  drop constraint group_members_group_id_key,
  drop constraint group_members_group_id_user_id_fkey,
  drop constraint group_members_role_check,
  add constraint group_members_role_check check (role in ('owner', 'member')),
  add constraint group_members_group_id_fkey
    foreign key (group_id) references public.groups(id) on delete restrict,
  add constraint group_members_user_id_fkey
    foreign key (user_id) references auth.users(id) on delete cascade,
  add column display_name text
    check (char_length(display_name) between 1 and 40 and display_name !~ U&'[\0001-\001F\007F-\009F]'),
  -- How many days back this group may see this person's day: 0 is none, null is everything shared.
  add column history_days smallint default 7 check (history_days in (0, 1, 7, 30));
create unique index group_members_one_owner_idx on public.group_members(group_id) where role = 'owner';

-- The current app reads its one group straight from these tables, so keep that view as it was.
drop policy groups_read_self on public.groups;
create policy groups_read_self on public.groups for select to authenticated, keepsake_group_writer
  using (owner_id = (select auth.uid()) and starter);

-- One row for each stretch of time a person shared with a group. No open row means sharing is off.
create table private.sharing_periods (
  group_id uuid not null,
  user_id uuid not null,
  from_time timestamptz not null,
  to_time timestamptz,
  primary key (group_id, user_id, from_time),
  foreign key (group_id, user_id) references public.group_members(group_id, user_id) on delete cascade,
  check (to_time > from_time)
);
create unique index sharing_periods_one_open_idx on private.sharing_periods(group_id, user_id) where to_time is null;
create index sharing_periods_user_idx on private.sharing_periods(user_id, from_time);

-- One active invite per group. Only a hash of the code is kept.
create table private.group_invites (
  group_id uuid primary key references public.groups(id) on delete cascade,
  code_hash bytea not null unique,
  created_at timestamptz not null default now(),
  expires_at timestamptz not null
);

create table private.join_attempts (
  user_id uuid primary key references auth.users(id) on delete cascade,
  window_started_at timestamptz not null,
  attempts integer not null
);

-- ---------------------------------------------------------------------------
-- Locations
-- ---------------------------------------------------------------------------

-- The phone creates the id when it saves a location, so a repeat is recognised.
create table public.location_points (
  user_id uuid not null references auth.users(id) on delete cascade,
  id uuid not null,
  recording_id uuid,
  observed_at timestamptz not null,
  received_at timestamptz not null default now(),
  latitude double precision not null check (latitude between -90 and 90),
  longitude double precision not null check (longitude between -180 and 180),
  horizontal_accuracy real not null check (horizontal_accuracy between 0 and 1000000),
  altitude real,
  vertical_accuracy real,
  speed real,
  course real,
  stationary boolean not null default false,
  quality text check (quality in ('precise', 'weak', 'approximate', 'delayed')),
  movement text check (movement in ('unknown', 'stationary', 'walking', 'running', 'cycling', 'automotive')),
  break_before text check (break_before in ('start', 'resumed', 'signalLoss', 'timeGap', 'implausibleJump')),
  primary key (user_id, id)
);
create index location_points_user_time_idx on public.location_points(user_id, observed_at desc);

create table private.live_locations (
  user_id uuid primary key references auth.users(id) on delete cascade,
  observed_at timestamptz not null,
  received_at timestamptz not null,
  latitude double precision not null,
  longitude double precision not null,
  horizontal_accuracy real not null,
  speed real,
  course real,
  stationary boolean not null,
  quality text,
  movement text
) with (fillfactor = 70);

create table private.device_status (
  user_id uuid primary key references auth.users(id) on delete cascade,
  last_contact_at timestamptz not null,
  battery_level real check (battery_level between 0 and 1),
  battery_charging boolean,
  low_power boolean,
  tidied_at timestamptz not null default now()
) with (fillfactor = 70);

-- Remembers what was deleted, so a late retry from the phone can't bring it back.
create table private.history_deletions (
  user_id uuid not null references auth.users(id) on delete cascade,
  from_time timestamptz not null,
  to_time timestamptz not null,
  primary key (user_id, from_time, to_time),
  check (from_time <= to_time)
);

-- ---------------------------------------------------------------------------
-- Closed by default
-- ---------------------------------------------------------------------------

do $$
declare
  v_table regclass;
begin
  foreach v_table in array array['public.location_points', 'private.sharing_periods', 'private.group_invites',
      'private.join_attempts', 'private.live_locations', 'private.device_status', 'private.history_deletions']::regclass[]
  loop
    execute format('alter table %s enable row level security', v_table);
    execute format('alter table %s force row level security', v_table);
    execute format('revoke all on %s from public, anon, authenticated', v_table);
  end loop;
end;
$$;

grant select on public.location_points to authenticated;
create policy location_points_read_self on public.location_points for select to authenticated
  using (user_id = (select auth.uid()));

grant usage on schema public, private to keepsake_sync;
grant execute on function private.current_auth_context() to keepsake_sync;
grant select, insert on public.groups to keepsake_sync;
grant update (ended_at) on public.groups to keepsake_sync;
grant select, insert, delete on public.group_members to keepsake_sync;
grant update (display_name, history_days) on public.group_members to keepsake_sync;
grant select, insert, delete on public.location_points to keepsake_sync;
grant select, insert, update, delete on private.sharing_periods, private.group_invites, private.join_attempts,
  private.live_locations, private.device_status, private.history_deletions to keepsake_sync;

-- Functions owned by keepsake_sync check membership before they read anyone else's row.
-- Writing is narrower: the policies below limit it to the caller, or to the owner of the group.
create policy groups_sync_read on public.groups for select to keepsake_sync using (true);
create policy groups_sync_insert on public.groups for insert to keepsake_sync
  with check (owner_id = (select auth.uid()) and not starter);
create policy groups_sync_end on public.groups for update to keepsake_sync
  using (owner_id = (select auth.uid())) with check (owner_id = (select auth.uid()));

create policy group_members_sync_read on public.group_members for select to keepsake_sync using (true);
create policy group_members_sync_insert on public.group_members for insert to keepsake_sync
  with check (user_id = (select auth.uid()) and (role = 'member' or exists (
    select 1 from public.groups g where g.id = group_id and g.owner_id = (select auth.uid()))));
create policy group_members_sync_update on public.group_members for update to keepsake_sync
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));
create policy group_members_sync_delete on public.group_members for delete to keepsake_sync
  using (role = 'member' and (user_id = (select auth.uid()) or exists (
    select 1 from public.groups g where g.id = group_id and g.owner_id = (select auth.uid()))));

create policy sharing_periods_sync_read on private.sharing_periods for select to keepsake_sync using (true);
create policy sharing_periods_sync_insert on private.sharing_periods for insert to keepsake_sync
  with check (user_id = (select auth.uid()));
create policy sharing_periods_sync_close on private.sharing_periods for update to keepsake_sync
  using (user_id = (select auth.uid()) or exists (
    select 1 from public.groups g where g.id = group_id and g.owner_id = (select auth.uid())))
  with check (to_time is not null);
create policy sharing_periods_sync_delete on private.sharing_periods for delete to keepsake_sync
  using (user_id = (select auth.uid()) or exists (
    select 1 from public.groups g where g.id = group_id and g.owner_id = (select auth.uid())));

create policy location_points_sync_read on public.location_points for select to keepsake_sync using (true);
create policy location_points_sync_insert on public.location_points for insert to keepsake_sync
  with check (user_id = (select auth.uid()));
create policy location_points_sync_delete on public.location_points for delete to keepsake_sync
  using (user_id = (select auth.uid()));

create policy history_deletions_sync on private.history_deletions for all to keepsake_sync
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));
create policy join_attempts_sync on private.join_attempts for all to keepsake_sync
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));
create policy group_invites_sync on private.group_invites for all to keepsake_sync
  using (true) with check (true);
create policy live_locations_sync_read on private.live_locations for select to keepsake_sync using (true);
create policy live_locations_sync_insert on private.live_locations for insert to keepsake_sync
  with check (user_id = (select auth.uid()));
create policy live_locations_sync_update on private.live_locations for update to keepsake_sync
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));
create policy live_locations_sync_delete on private.live_locations for delete to keepsake_sync
  using (user_id = (select auth.uid()));
create policy device_status_sync_read on private.device_status for select to keepsake_sync using (true);
create policy device_status_sync_insert on private.device_status for insert to keepsake_sync
  with check (user_id = (select auth.uid()));
create policy device_status_sync_update on private.device_status for update to keepsake_sync
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));

-- ---------------------------------------------------------------------------
-- Helpers
-- ---------------------------------------------------------------------------

create function private.require_user() returns uuid
language plpgsql stable security invoker set search_path = ''
as $$
declare
  v_user uuid;
  v_role text;
begin
  select user_id, user_role into v_user, v_role from private.current_auth_context();
  if v_user is null or v_role is distinct from 'authenticated' then
    raise exception using errcode = '42501', message = 'authentication_required';
  end if;
  return v_user;
end;
$$;

create function private.hash_invite_code(p_code text) returns bytea
language sql immutable security invoker set search_path = ''
as $$ select sha256(convert_to(upper(regexp_replace(p_code, '[^0-9A-Za-z]', '', 'g')), 'UTF8')); $$;

-- Tidies a name the person typed. Null when it can't be used.
create function private.clean_name(p_name text, p_max integer) returns text
language sql immutable security invoker set search_path = ''
as $$
  select case when octet_length(p_name) <= 4096 and char_length(n) between 1 and p_max
      and n !~ U&'[\0001-\001F\007F-\009F]'
      and n !~ U&'^[\0009-\000D\0020\0085\00A0\1680\2000-\200A\2028\2029\202F\205F\3000]*$'
    then n end
  from (select normalize(btrim(p_name), NFC) as n) as cleaned;
$$;

create function private.clean_display_name(p_name text) returns text
language plpgsql immutable security invoker set search_path = ''
as $$
declare
  v_name text := private.clean_name(p_name, 40);
begin
  if v_name is null then
    raise exception using errcode = 'KSL01', message = 'invalid_display_name';
  end if;
  return v_name;
end;
$$;

create function private.require_group_owner(p_group_id uuid) returns uuid
language plpgsql stable security invoker set search_path = ''
as $$
declare
  v_user uuid := private.require_user();
begin
  if not exists (select 1 from public.groups where id = p_group_id and owner_id = v_user) then
    raise exception using errcode = 'KSL02', message = 'not_group_owner';
  end if;
  return v_user;
end;
$$;

-- Changes to one group, or to one person's locations, happen one at a time.
-- Where a function needs both, it takes the person's lock first.
create function private.lock_group(p_group_id uuid) returns void
language sql security invoker set search_path = ''
as $$ select pg_advisory_xact_lock(hashtextextended('keepsake.group:' || p_group_id::text, 0)); $$;
create function private.lock_user(p_user_id uuid) returns void
language sql security invoker set search_path = ''
as $$ select pg_advisory_xact_lock(hashtextextended('keepsake.user:' || p_user_id::text, 0)); $$;

create function private.active_group_count(p_user_id uuid) returns bigint
language sql stable security invoker set search_path = ''
as $$
  select count(*) from public.group_members m join public.groups g on g.id = m.group_id
  where m.user_id = p_user_id and g.ended_at is null;
$$;

-- ---------------------------------------------------------------------------
-- Making and ending groups
-- ---------------------------------------------------------------------------

-- Same behaviour as before for the group made at sign-up, now that a person may own more than one.
drop function private.create_solo_group_impl(uuid, text);
create function private.create_solo_group_impl(p_operation_id uuid, p_name text)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_owner uuid;
  v_role text;
  v_name text;
  v_group public.groups%rowtype;
  v_outcome text;
begin
  select user_id, user_role into v_owner, v_role from private.current_auth_context();
  if v_owner is null or v_role is distinct from 'authenticated' then
    raise exception using errcode = '42501', message = 'authentication_required';
  end if;
  if p_operation_id is null or p_name is null or octet_length(p_name) > 4096 then
    raise exception using errcode = 'KSG01', message = 'invalid_group_name';
  end if;
  v_name := normalize(btrim(p_name), NFC);
  if char_length(v_name) not between 1 and 80
     or v_name ~ U&'[\0001-\001F\007F-\009F]'
     or v_name ~ U&'^[\0009-\000D\0020\0085\00A0\1680\2000-\200A\2028\2029\202F\205F\3000]*$' then
    raise exception using errcode = 'KSG01', message = 'invalid_group_name';
  end if;

  insert into public.groups(owner_id, name, create_operation_id, starter)
    values (v_owner, v_name, p_operation_id, true)
    on conflict (owner_id) where starter do nothing returning * into v_group;
  if found then
    insert into public.group_members(group_id, user_id, role) values (v_group.id, v_owner, 'owner');
    v_outcome := 'created';
  else
    select * into strict v_group from public.groups where owner_id = v_owner and starter;
    if v_group.create_operation_id <> p_operation_id then
      raise exception using errcode = 'KSG02', message = 'solo_group_exists';
    end if;
    if v_group.name <> v_name then
      raise exception using errcode = 'KSG03', message = 'operation_conflict';
    end if;
    v_outcome := 'replayed';
  end if;
  if (select count(*) from public.group_members where group_id = v_group.id and user_id = v_owner and role = 'owner') <> 1 then
    raise exception using errcode = 'KSG04', message = 'group_invariant_failed';
  end if;
  return pg_catalog.jsonb_build_object('outcome', v_outcome, 'group', pg_catalog.jsonb_build_object(
    'id', v_group.id, 'owner_id', v_group.owner_id, 'name', v_group.name, 'created_at', v_group.created_at
  ));
end;
$$;

revoke all on function private.create_solo_group_impl(uuid, text) from public, anon, authenticated;
grant execute on function private.create_solo_group_impl(uuid, text) to authenticated;

create function private.create_group_impl(p_operation_id uuid, p_name text, p_kind text, p_display_name text)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_user uuid := private.require_user();
  v_display_name text := private.clean_display_name(p_display_name);
  v_name text := private.clean_name(p_name, 80);
  v_group public.groups%rowtype;
begin
  if v_name is null then
    raise exception using errcode = 'KSG01', message = 'invalid_group_name';
  end if;
  if p_operation_id is null or p_kind is null or p_kind not in ('standing', 'trip') then
    raise exception using errcode = 'KSL05', message = 'invalid_request';
  end if;
  perform private.lock_user(v_user);
  select * into v_group from public.groups where owner_id = v_user and create_operation_id = p_operation_id;
  if found then
    if v_group.name <> v_name or v_group.kind <> p_kind then
      raise exception using errcode = 'KSG03', message = 'operation_conflict';
    end if;
    return jsonb_build_object('outcome', 'replayed', 'group_id', v_group.id);
  end if;
  if private.active_group_count(v_user) >= 20 then
    return jsonb_build_object('outcome', 'too_many_groups');
  end if;
  insert into public.groups(owner_id, name, create_operation_id, kind)
    values (v_user, v_name, p_operation_id, p_kind) returning * into v_group;
  insert into public.group_members(group_id, user_id, role, display_name, history_days)
    values (v_group.id, v_user, 'owner', v_display_name, case when p_kind = 'trip' then null else 7 end);
  return jsonb_build_object('outcome', 'created', 'group_id', v_group.id);
end;
$$;

-- Ends a trip for everyone. What was shared during it stays readable to the people in it.
create function private.end_trip_impl(p_group_id uuid) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_user uuid := private.require_group_owner(p_group_id);
  v_group public.groups%rowtype;
  v_now timestamptz;
begin
  perform private.lock_group(p_group_id);
  select * into strict v_group from public.groups where id = p_group_id;
  if v_group.kind <> 'trip' then
    raise exception using errcode = 'KSL07', message = 'not_a_trip';
  end if;
  if v_group.ended_at is null then
    v_now := clock_timestamp();
    update public.groups set ended_at = v_now where id = p_group_id returning * into v_group;
    delete from private.sharing_periods where group_id = p_group_id and to_time is null and from_time >= v_now;
    update private.sharing_periods set to_time = v_now where group_id = p_group_id and to_time is null;
    delete from private.group_invites where group_id = p_group_id;
  end if;
  return jsonb_build_object('outcome', 'ended', 'ended_at', v_group.ended_at);
end;
$$;

-- ---------------------------------------------------------------------------
-- Joining and leaving
-- ---------------------------------------------------------------------------

create function private.create_group_invite_impl(p_group_id uuid) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_user uuid := private.require_group_owner(p_group_id);
  -- 32 letters and digits, without I, L, O and U, which are easy to misread.
  v_alphabet constant text := '0123456789ABCDEFGHJKMNPQRSTVWXYZ';
  v_random bytea;
  v_code text := '';
  v_expires timestamptz := now() + interval '48 hours';
begin
  perform private.lock_group(p_group_id);
  if exists (select 1 from public.groups where id = p_group_id and ended_at is not null) then
    raise exception using errcode = 'KSL08', message = 'trip_ended';
  end if;
  v_random := uuid_send(gen_random_uuid()) || uuid_send(gen_random_uuid());
  -- The first six bytes of a random uuid are fully random; 32 divides 256, so there is no bias.
  for i in 0..3 loop
    v_code := v_code || substr(v_alphabet, (get_byte(v_random, i) & 31) + 1, 1);
  end loop;
  for i in 16..19 loop
    v_code := v_code || substr(v_alphabet, (get_byte(v_random, i) & 31) + 1, 1);
  end loop;
  insert into private.group_invites(group_id, code_hash, created_at, expires_at)
    values (p_group_id, private.hash_invite_code(v_code), now(), v_expires)
    on conflict (group_id) do update
      set code_hash = excluded.code_hash, created_at = excluded.created_at, expires_at = excluded.expires_at;
  return jsonb_build_object('code', v_code, 'expires_at', v_expires);
end;
$$;

create function private.cancel_group_invite_impl(p_group_id uuid) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_user uuid := private.require_group_owner(p_group_id);
begin
  delete from private.group_invites where group_id = p_group_id;
  return jsonb_build_object('outcome', 'cancelled');
end;
$$;

-- A new member starts with sharing switched off.
-- Wrong codes return an outcome instead of an error, because an error would undo the attempt count.
create function private.join_group_impl(p_code text, p_display_name text) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_user uuid := private.require_user();
  v_name text := private.clean_display_name(p_display_name);
  v_attempts integer;
  v_group uuid;
  v_kind text;
begin
  if p_code is null or octet_length(p_code) > 64 then
    return jsonb_build_object('outcome', 'invalid_code');
  end if;

  insert into private.join_attempts as a (user_id, window_started_at, attempts)
    values (v_user, now(), 1)
    on conflict (user_id) do update set
      window_started_at = case when a.window_started_at < now() - interval '1 hour'
        then excluded.window_started_at else a.window_started_at end,
      attempts = case when a.window_started_at < now() - interval '1 hour' then 1 else a.attempts + 1 end
    returning attempts into v_attempts;
  if v_attempts > 10 then
    return jsonb_build_object('outcome', 'too_many_attempts');
  end if;

  select group_id into v_group from private.group_invites
    where code_hash = private.hash_invite_code(p_code) and expires_at > now();
  if not found then
    return jsonb_build_object('outcome', 'invalid_code');
  end if;

  -- One join at a time per group. Look again afterwards: the invite may have just been cancelled.
  perform private.lock_group(v_group);
  if not exists (select 1 from private.group_invites where group_id = v_group
      and code_hash = private.hash_invite_code(p_code) and expires_at > now()) then
    return jsonb_build_object('outcome', 'invalid_code');
  end if;
  if exists (select 1 from public.group_members where group_id = v_group and user_id = v_user) then
    return jsonb_build_object('outcome', 'already_member', 'group_id', v_group);
  end if;
  if (select count(*) from public.group_members where group_id = v_group) >= 30 then
    return jsonb_build_object('outcome', 'group_full');
  end if;
  if private.active_group_count(v_user) >= 20 then
    return jsonb_build_object('outcome', 'too_many_groups');
  end if;

  select kind into strict v_kind from public.groups where id = v_group;
  insert into public.group_members(group_id, user_id, role, joined_at, display_name, history_days)
    values (v_group, v_user, 'member', clock_timestamp(), v_name, case when v_kind = 'trip' then null else 7 end);
  return jsonb_build_object('outcome', 'joined', 'group_id', v_group);
end;
$$;

create function private.leave_group_impl(p_group_id uuid) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_user uuid := private.require_user();
begin
  if exists (select 1 from public.group_members
      where group_id = p_group_id and user_id = v_user and role = 'owner') then
    raise exception using errcode = 'KSL03', message = 'owner_cannot_leave';
  end if;
  delete from public.group_members where group_id = p_group_id and user_id = v_user;
  return jsonb_build_object('outcome', case when found then 'left' else 'not_a_member' end);
end;
$$;

-- Removing someone also cancels the invite code, so they can't walk back in with it.
create function private.remove_group_member_impl(p_group_id uuid, p_user_id uuid) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_user uuid := private.require_group_owner(p_group_id);
  v_removed boolean;
begin
  if p_user_id = v_user then
    raise exception using errcode = 'KSL03', message = 'owner_cannot_leave';
  end if;
  perform private.lock_group(p_group_id);
  delete from private.group_invites where group_id = p_group_id;
  delete from public.group_members where group_id = p_group_id and user_id = p_user_id;
  v_removed := found;
  return jsonb_build_object('outcome', case when v_removed then 'removed' else 'not_a_member' end);
end;
$$;

create function private.set_display_name_impl(p_group_id uuid, p_display_name text) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_user uuid := private.require_user();
  v_name text := private.clean_display_name(p_display_name);
begin
  update public.group_members set display_name = v_name where group_id = p_group_id and user_id = v_user;
  if not found then
    raise exception using errcode = 'KSL04', message = 'not_a_member';
  end if;
  return jsonb_build_object('outcome', 'saved', 'display_name', v_name);
end;
$$;

-- ---------------------------------------------------------------------------
-- What each person shares with each group
-- ---------------------------------------------------------------------------

-- p_at is when the person pressed the switch, which may be before the phone had a connection again.
-- Switching off always wins: with a wrong clock on the phone, it still ends sharing now.
create function private.set_sharing_impl(p_group_id uuid, p_sharing boolean, p_at timestamptz) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_user uuid := private.require_user();
  v_joined timestamptz;
  v_ended timestamptz;
  v_open timestamptz;
  v_previous timestamptz;
  v_now timestamptz;
  v_at timestamptz;
begin
  if p_sharing is null or not coalesce(isfinite(p_at), true) then
    raise exception using errcode = 'KSL05', message = 'invalid_request';
  end if;
  perform private.lock_user(v_user);
  perform private.lock_group(p_group_id);
  v_now := clock_timestamp();
  select m.joined_at, g.ended_at into v_joined, v_ended
    from public.group_members m join public.groups g on g.id = m.group_id
    where m.group_id = p_group_id and m.user_id = v_user;
  if not found then
    raise exception using errcode = 'KSL04', message = 'not_a_member';
  end if;
  select from_time into v_open from private.sharing_periods
    where group_id = p_group_id and user_id = v_user and to_time is null;

  if p_sharing and v_ended is not null then
    raise exception using errcode = 'KSL08', message = 'trip_ended';
  elsif p_sharing and v_open is null then
    select max(to_time) into v_previous from private.sharing_periods
      where group_id = p_group_id and user_id = v_user;
    v_at := least(greatest(coalesce(p_at, v_now), v_previous, v_joined), v_now);
    insert into private.sharing_periods(group_id, user_id, from_time) values (p_group_id, v_user, v_at);
  elsif not p_sharing and v_open is not null then
    v_at := least(greatest(coalesce(p_at, v_now), v_open), v_now);
    if v_at > v_open then
      update private.sharing_periods set to_time = v_at
        where group_id = p_group_id and user_id = v_user and to_time is null;
    else
      delete from private.sharing_periods
        where group_id = p_group_id and user_id = v_user and to_time is null;
    end if;
  end if;
  return jsonb_build_object('outcome', case when p_sharing then 'on' else 'off' end);
end;
$$;

create function private.set_history_sharing_impl(p_group_id uuid, p_days integer) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_user uuid := private.require_user();
begin
  if p_days is not null and p_days not in (0, 1, 7, 30) then
    raise exception using errcode = 'KSL05', message = 'invalid_request';
  end if;
  update public.group_members set history_days = p_days where group_id = p_group_id and user_id = v_user;
  if not found then
    raise exception using errcode = 'KSL04', message = 'not_a_member';
  end if;
  return jsonb_build_object('outcome', 'saved', 'history_days', p_days);
end;
$$;

-- ---------------------------------------------------------------------------
-- Receiving locations
-- ---------------------------------------------------------------------------

-- Answers for every location in the request, in the same order:
--   stored     saved now
--   duplicate  already here from an earlier try
--   expired    older than the history period, so not kept
--   not_shared measured while the person was sharing with no group, so not kept
--   deleted    falls in a period the person deleted
--   future     measured ahead of the server's clock; keep it and try again later
--   invalid    can't be used; trying again won't help
create function private.record_locations_impl(p_points jsonb, p_device jsonb) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_user uuid := private.require_user();
  v_now timestamptz;
  v_cutoff timestamptz;
  v_item jsonb;
  v_point public.location_points%rowtype;
  v_status text;
  v_results jsonb := '[]'::jsonb;
  v_newest public.location_points%rowtype;
  v_level real;
  v_charging boolean;
  v_low_power boolean;
  v_tidied timestamptz;
begin
  if p_points is null or jsonb_typeof(p_points) <> 'array' then
    raise exception using errcode = 'KSL05', message = 'invalid_request';
  end if;
  if jsonb_array_length(p_points) > 100 or octet_length(p_points::text) > 262144 then
    raise exception using errcode = 'KSL06', message = 'batch_too_large';
  end if;

  -- One request at a time per person, so a retry can't race a deletion or an earlier copy of itself.
  perform private.lock_user(v_user);
  v_now := clock_timestamp();
  v_cutoff := v_now - interval '90 days';

  for v_item in select value from jsonb_array_elements(p_points) loop
    v_point := null;
    begin
      v_point.user_id := v_user;
      v_point.id := (v_item->>'id')::uuid;
      v_point.recording_id := (v_item->>'recording_id')::uuid;
      v_point.observed_at := (v_item->>'observed_at')::timestamptz;
      v_point.received_at := v_now;
      v_point.latitude := (v_item->>'latitude')::double precision;
      v_point.longitude := (v_item->>'longitude')::double precision;
      v_point.horizontal_accuracy := (v_item->>'horizontal_accuracy')::real;
      v_point.altitude := (v_item->>'altitude')::real;
      v_point.vertical_accuracy := (v_item->>'vertical_accuracy')::real;
      v_point.speed := (v_item->>'speed')::real;
      v_point.course := (v_item->>'course')::real;
      v_point.stationary := coalesce((v_item->>'stationary')::boolean, false);
      v_point.quality := v_item->>'quality';
      v_point.movement := v_item->>'movement';
      v_point.break_before := v_item->>'break_before';

      if v_point.id is null or v_point.observed_at is null or not isfinite(v_point.observed_at) then
        v_status := 'invalid';
      elsif v_point.observed_at > v_now + interval '5 minutes' then
        v_status := 'future';
      elsif v_point.observed_at < v_cutoff then
        v_status := 'expired';
      elsif exists (select 1 from private.history_deletions d where d.user_id = v_user
          and v_point.observed_at between d.from_time and d.to_time) then
        v_status := 'deleted';
      elsif not exists (select 1 from private.sharing_periods s where s.user_id = v_user
          and v_point.observed_at >= s.from_time and (s.to_time is null or v_point.observed_at <= s.to_time)) then
        v_status := 'not_shared';
      else
        insert into public.location_points values (v_point.*) on conflict (user_id, id) do nothing;
        v_status := case when found then 'stored' else 'duplicate' end;
        if v_status = 'stored' and (v_newest.observed_at is null or v_point.observed_at > v_newest.observed_at) then
          v_newest := v_point;
        end if;
      end if;
    exception
      -- One unusable location must not hold back the others.
      when data_exception or not_null_violation or check_violation then
        v_status := 'invalid';
    end;
    v_results := v_results || jsonb_build_object('id', v_item->>'id', 'status', v_status);
  end loop;

  if v_newest.observed_at is not null then
    insert into private.live_locations as l (user_id, observed_at, received_at, latitude, longitude,
        horizontal_accuracy, speed, course, stationary, quality, movement)
      values (v_user, v_newest.observed_at, v_now, v_newest.latitude, v_newest.longitude,
        v_newest.horizontal_accuracy, v_newest.speed, v_newest.course, v_newest.stationary,
        v_newest.quality, v_newest.movement)
      on conflict (user_id) do update set
        observed_at = excluded.observed_at, received_at = excluded.received_at,
        latitude = excluded.latitude, longitude = excluded.longitude,
        horizontal_accuracy = excluded.horizontal_accuracy, speed = excluded.speed,
        course = excluded.course, stationary = excluded.stationary,
        quality = excluded.quality, movement = excluded.movement
      where excluded.observed_at > l.observed_at;
  end if;

  -- Battery is a nicety. A bad value is dropped, never a reason to refuse locations.
  begin
    v_level := (p_device->>'battery_level')::real;
    if v_level not between 0 and 1 then v_level := null; end if;
    v_charging := (p_device->>'battery_charging')::boolean;
    v_low_power := (p_device->>'low_power')::boolean;
  exception when data_exception then
    v_level := null; v_charging := null; v_low_power := null;
  end;
  insert into private.device_status(user_id, last_contact_at, battery_level, battery_charging, low_power)
    values (v_user, v_now, v_level, v_charging, v_low_power)
    on conflict (user_id) do update set
      last_contact_at = excluded.last_contact_at, battery_level = excluded.battery_level,
      battery_charging = excluded.battery_charging, low_power = excluded.low_power
    returning tidied_at into v_tidied;

  -- Once an hour, remove this person's old rows, so no scheduled job is needed.
  -- Locations shared with a trip stay, because they are the trip's timeline.
  if v_tidied < v_now - interval '1 hour' then
    delete from public.location_points where user_id = v_user and id in (
      select p.id from public.location_points p
        where p.user_id = v_user and p.observed_at < v_cutoff
          and not exists (select 1 from private.sharing_periods s join public.groups g on g.id = s.group_id
            where s.user_id = v_user and g.kind = 'trip'
              and p.observed_at >= s.from_time and (s.to_time is null or p.observed_at <= s.to_time))
        order by p.observed_at limit 5000);
    delete from private.sharing_periods s where s.user_id = v_user and s.to_time < v_cutoff
      and exists (select 1 from public.groups g where g.id = s.group_id and g.kind = 'standing');
    delete from private.history_deletions where user_id = v_user and to_time < v_cutoff;
    update private.device_status set tidied_at = v_now where user_id = v_user;
  end if;

  return jsonb_build_object('results', v_results, 'server_time', v_now);
end;
$$;

create function private.delete_location_history_impl(p_from timestamptz, p_to timestamptz) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_user uuid := private.require_user();
  v_from timestamptz := coalesce(p_from, '-infinity');
  v_to timestamptz;
  v_deleted bigint;
begin
  perform private.lock_user(v_user);
  v_to := least(coalesce(p_to, 'infinity'), clock_timestamp());
  if v_from > v_to then
    raise exception using errcode = 'KSL05', message = 'invalid_request';
  end if;
  delete from private.history_deletions
    where user_id = v_user and from_time >= v_from and to_time <= v_to;
  insert into private.history_deletions(user_id, from_time, to_time) values (v_user, v_from, v_to)
    on conflict do nothing;
  delete from public.location_points where user_id = v_user and observed_at between v_from and v_to;
  get diagnostics v_deleted = row_count;
  delete from private.live_locations where user_id = v_user and observed_at between v_from and v_to;
  return jsonb_build_object('outcome', 'deleted', 'count', v_deleted);
end;
$$;

-- ---------------------------------------------------------------------------
-- Reading
-- ---------------------------------------------------------------------------

create function private.my_groups_impl() returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_user uuid := private.require_user();
begin
  return coalesce((
    select jsonb_agg(jsonb_build_object(
        'id', g.id, 'name', g.name, 'kind', g.kind, 'ended_at', g.ended_at, 'role', m.role,
        'display_name', m.display_name, 'history_days', m.history_days,
        'sharing', exists (select 1 from private.sharing_periods s
          where s.group_id = g.id and s.user_id = v_user and s.to_time is null),
        'member_count', (select count(*) from public.group_members c where c.group_id = g.id)
      ) order by m.joined_at, g.id)
    from public.group_members m join public.groups g on g.id = m.group_id
    where m.user_id = v_user), '[]'::jsonb);
end;
$$;

-- Everything the family map needs, in one request.
create function private.group_snapshot_impl(p_group_id uuid) returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_user uuid := private.require_user();
  v_group public.groups%rowtype;
  v_members jsonb;
begin
  select g.* into v_group from public.groups g
    join public.group_members m on m.group_id = g.id and m.user_id = v_user
    where g.id = p_group_id;
  if not found then
    raise exception using errcode = 'KSL04', message = 'not_a_member';
  end if;

  select jsonb_agg(jsonb_build_object(
      'user_id', m.user_id, 'display_name', m.display_name, 'role', m.role,
      'is_you', m.user_id = v_user,
      'sharing', case when s.user_id is null then 'off' when l.user_id is null then 'waiting' else 'on' end,
      'history_days', m.history_days,
      'location', case when l.user_id is null then null else jsonb_build_object(
        'latitude', l.latitude, 'longitude', l.longitude, 'horizontal_accuracy', l.horizontal_accuracy,
        'speed', l.speed, 'course', l.course, 'stationary', l.stationary, 'quality', l.quality,
        'movement', l.movement, 'observed_at', l.observed_at, 'received_at', l.received_at) end,
      'device', case when d.user_id is null then null else jsonb_build_object(
        'battery_level', d.battery_level, 'battery_charging', d.battery_charging,
        'low_power', d.low_power, 'last_contact_at', d.last_contact_at) end
    ) order by m.joined_at, m.user_id) into v_members
  from public.group_members m
  left join private.sharing_periods s
    on s.group_id = m.group_id and s.user_id = m.user_id and s.to_time is null
  left join private.live_locations l on l.user_id = s.user_id and l.observed_at >= s.from_time
  left join private.device_status d on d.user_id = s.user_id and d.last_contact_at >= s.from_time
  where m.group_id = p_group_id;

  return jsonb_build_object(
    'group', jsonb_build_object('id', v_group.id, 'name', v_group.name, 'kind', v_group.kind,
      'ended_at', v_group.ended_at),
    'server_time', clock_timestamp(), 'members', v_members);
end;
$$;

-- One person's day as this group may see it, oldest first, up to 2,000 locations at a time.
-- "next" is null on the last page; otherwise send it back as p_after to get the following page.
create function private.member_day_impl(
  p_group_id uuid, p_user_id uuid, p_from timestamptz, p_to timestamptz, p_after jsonb) returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_user uuid := private.require_user();
  v_viewer_joined timestamptz;
  v_days smallint;
  v_from timestamptz;
  v_after_time timestamptz;
  v_after_id uuid;
  v_points jsonb;
  v_count bigint;
  v_next jsonb;
begin
  if p_from is null or p_to is null or not isfinite(p_from) or not isfinite(p_to)
     or p_to < p_from or p_to - p_from > interval '48 hours' then
    raise exception using errcode = 'KSL05', message = 'invalid_request';
  end if;
  begin
    v_after_time := (p_after->>'observed_at')::timestamptz;
    v_after_id := (p_after->>'id')::uuid;
  exception when data_exception then
    raise exception using errcode = 'KSL05', message = 'invalid_request';
  end;

  select viewer.joined_at, target.history_days into v_viewer_joined, v_days
    from public.group_members viewer
    join public.group_members target on target.group_id = viewer.group_id and target.user_id = p_user_id
    where viewer.group_id = p_group_id and viewer.user_id = v_user;
  if not found then
    raise exception using errcode = 'KSL04', message = 'not_a_member';
  end if;
  v_from := p_from;
  if p_user_id <> v_user then
    if v_days = 0 then
      return jsonb_build_object('outcome', 'not_shared', 'points', '[]'::jsonb, 'next', null);
    end if;
    v_from := greatest(p_from, v_viewer_joined, now() - make_interval(days => v_days));
  end if;

  with visible as (
    select p.*, s.from_time as period
    from private.sharing_periods s
    join public.location_points p on p.user_id = s.user_id
      and p.observed_at >= s.from_time and (s.to_time is null or p.observed_at <= s.to_time)
    where s.group_id = p_group_id and s.user_id = p_user_id
      and p.observed_at >= v_from and p.observed_at <= p_to
  ), once as (
    -- A location on the exact edge of two periods appears once.
    select distinct on (observed_at, id) * from visible order by observed_at, id, period
  ), marked as (
    -- The line must not be drawn across a time that wasn't shared.
    select *, lag(period) over (order by observed_at, id) is distinct from period as first_in_period from once
  ), page as (
    select * from marked
    where v_after_time is null or v_after_id is null or (observed_at, id) > (v_after_time, v_after_id)
    order by observed_at, id limit 2001
  ), numbered as (
    select *, row_number() over (order by observed_at, id) as n from page
  )
  select coalesce(jsonb_agg(jsonb_build_object(
        'id', id, 'observed_at', observed_at, 'latitude', latitude, 'longitude', longitude,
        'horizontal_accuracy', horizontal_accuracy, 'speed', speed, 'course', course,
        'stationary', stationary, 'quality', quality, 'movement', movement,
        'break_before', coalesce(break_before, case when first_in_period then 'resumed' end)
      ) order by n) filter (where n <= 2000), '[]'::jsonb),
      count(*),
      jsonb_agg(jsonb_build_object('observed_at', observed_at, 'id', id)) filter (where n = 2000) -> 0
    into v_points, v_count, v_next
  from numbered;
  return jsonb_build_object('outcome', 'ok', 'points', v_points,
    'next', case when v_count > 2000 then v_next end);
end;
$$;

-- ---------------------------------------------------------------------------
-- What the app may call
-- ---------------------------------------------------------------------------

create function public.create_group_invite(p_group_id uuid) returns jsonb
language sql security invoker set search_path = ''
as $$ select private.create_group_invite_impl(p_group_id); $$;
create function public.cancel_group_invite(p_group_id uuid) returns jsonb
language sql security invoker set search_path = ''
as $$ select private.cancel_group_invite_impl(p_group_id); $$;
create function public.join_group(p_code text, p_display_name text) returns jsonb
language sql security invoker set search_path = ''
as $$ select private.join_group_impl(p_code, p_display_name); $$;
create function public.leave_group(p_group_id uuid) returns jsonb
language sql security invoker set search_path = ''
as $$ select private.leave_group_impl(p_group_id); $$;
create function public.remove_group_member(p_group_id uuid, p_user_id uuid) returns jsonb
language sql security invoker set search_path = ''
as $$ select private.remove_group_member_impl(p_group_id, p_user_id); $$;
create function public.set_display_name(p_group_id uuid, p_display_name text) returns jsonb
language sql security invoker set search_path = ''
as $$ select private.set_display_name_impl(p_group_id, p_display_name); $$;
create function public.create_group(p_operation_id uuid, p_name text, p_kind text, p_display_name text)
returns jsonb language sql security invoker set search_path = ''
as $$ select private.create_group_impl(p_operation_id, p_name, p_kind, p_display_name); $$;
create function public.end_trip(p_group_id uuid) returns jsonb
language sql security invoker set search_path = ''
as $$ select private.end_trip_impl(p_group_id); $$;
create function public.set_sharing(p_group_id uuid, p_sharing boolean, p_at timestamptz default null) returns jsonb
language sql security invoker set search_path = ''
as $$ select private.set_sharing_impl(p_group_id, p_sharing, p_at); $$;
create function public.set_history_sharing(p_group_id uuid, p_days integer) returns jsonb
language sql security invoker set search_path = ''
as $$ select private.set_history_sharing_impl(p_group_id, p_days); $$;
create function public.record_locations(p_points jsonb, p_device jsonb default null) returns jsonb
language sql security invoker set search_path = ''
as $$ select private.record_locations_impl(p_points, p_device); $$;
create function public.delete_location_history(p_from timestamptz default null, p_to timestamptz default null)
returns jsonb language sql security invoker set search_path = ''
as $$ select private.delete_location_history_impl(p_from, p_to); $$;
create function public.my_groups() returns jsonb
language sql stable security invoker set search_path = ''
as $$ select private.my_groups_impl(); $$;
create function public.group_snapshot(p_group_id uuid) returns jsonb
language sql stable security invoker set search_path = ''
as $$ select private.group_snapshot_impl(p_group_id); $$;
create function public.member_day(
  p_group_id uuid, p_user_id uuid, p_from timestamptz, p_to timestamptz, p_after jsonb default null)
returns jsonb language sql stable security invoker set search_path = ''
as $$ select private.member_day_impl(p_group_id, p_user_id, p_from, p_to, p_after); $$;

-- The hosted migration role can hand functions to another role only while it may act as it.
grant keepsake_group_writer, keepsake_sync to current_user with inherit false, set true;
grant create on schema private to keepsake_group_writer, keepsake_sync;
alter function private.create_solo_group_impl(uuid, text) owner to keepsake_group_writer;
do $$
declare
  v_api constant text[] := array[
    'create_group', 'end_trip', 'create_group_invite', 'cancel_group_invite', 'join_group', 'leave_group',
    'remove_group_member', 'set_display_name', 'set_sharing', 'set_history_sharing', 'record_locations',
    'delete_location_history', 'my_groups', 'group_snapshot', 'member_day'];
  v_helpers constant text[] := array[
    'require_user', 'require_group_owner', 'hash_invite_code', 'clean_name', 'clean_display_name', 'lock_group',
    'lock_user', 'active_group_count'];
  v_function record;
begin
  for v_function in
    select p.oid::regprocedure as signature, p.pronamespace = 'public'::regnamespace as is_public,
      p.proname = any(v_helpers) as is_helper
    from pg_proc p
    where (p.pronamespace = 'public'::regnamespace and p.proname = any(v_api))
      or (p.pronamespace = 'private'::regnamespace
        and (p.proname = any(v_helpers) or p.proname = any(select name || '_impl' from unnest(v_api) as name)))
  loop
    execute format('revoke all on function %s from public, anon, authenticated', v_function.signature);
    if not v_function.is_helper then
      execute format('grant execute on function %s to authenticated', v_function.signature);
    end if;
    if not v_function.is_public then
      execute format('alter function %s owner to keepsake_sync', v_function.signature);
    end if;
  end loop;
end;
$$;
revoke create on schema private from keepsake_group_writer, keepsake_sync;
grant keepsake_group_writer, keepsake_sync to current_user with set false;

commit;
