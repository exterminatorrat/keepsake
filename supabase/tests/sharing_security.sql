-- All people, places and times here are made up.
begin;
set local search_path = public, extensions, pg_temp;
select no_plan();

insert into auth.users(id, email) values
  ('a0000000-0000-4000-8000-000000000001', 'owner@example.invalid'),
  ('a0000000-0000-4000-8000-000000000002', 'member@example.invalid'),
  ('a0000000-0000-4000-8000-000000000003', 'stranger@example.invalid'),
  ('a0000000-0000-4000-8000-000000000004', 'late@example.invalid');

create table pg_temp.saved(key text primary key, value text);
grant all on pg_temp.saved to authenticated;
create function pg_temp.act_as(n integer) returns void language sql as $$
  select set_config('request.jwt.claims',
    format('{"sub":"a0000000-0000-4000-8000-00000000000%s","role":"authenticated"}', n), true); $$;
create function pg_temp.person(n integer) returns uuid language sql immutable as $$
  select format('a0000000-0000-4000-8000-00000000000%s', n)::uuid; $$;
create function pg_temp.saved_id(k text) returns uuid language sql as $$ select value::uuid from pg_temp.saved where key = k; $$;
create function pg_temp.point(n integer, at timestamptz, lat double precision default 10) returns jsonb language sql as $$
  select jsonb_build_object('id', format('b0000000-0000-4000-8000-%s', lpad(n::text, 12, '0')), 'observed_at', at,
    'latitude', lat, 'longitude', 20, 'horizontal_accuracy', 8, 'speed', 1.2, 'stationary', false,
    'quality', 'precise', 'movement', 'walking'); $$;
create function pg_temp.statuses(p jsonb) returns text[] language sql as $$
  select array_agg(value->>'status' order by ordinality)
  from jsonb_array_elements(record_locations(p)->'results') with ordinality; $$;
create function pg_temp.member(g uuid, n integer) returns jsonb language sql as $$
  select value from jsonb_array_elements(group_snapshot(g)->'members') where value->>'user_id' = pg_temp.person(n)::text; $$;
create function pg_temp.day(g uuid, n integer) returns text[] language sql as $$
  select coalesce(array_agg(right(value->>'id', 3) order by ordinality), '{}')
  from jsonb_array_elements(member_day(g, pg_temp.person(n), now() - interval '40 hours', now() + interval '1 hour')->'points') with ordinality; $$;

-- Structure ----------------------------------------------------------------

select ok(not rolcanlogin and not rolbypassrls and not rolsuper and not rolcreaterole, 'keepsake_sync has no login or global authority')
  from pg_roles where rolname = 'keepsake_sync';
select ok(not pg_has_role('authenticated', 'keepsake_sync', 'MEMBER') and not pg_has_role('anon', 'keepsake_sync', 'MEMBER'),
  'clients cannot become keepsake_sync');
select is(array_agg(c.oid::regclass::text order by 1), null, 'every table in public and private forces row security')
  from pg_class c where c.relnamespace in ('public'::regnamespace, 'private'::regnamespace) and c.relkind in ('r', 'p')
    and not (c.relrowsecurity and c.relforcerowsecurity);
select is(array_agg(p.oid::regprocedure::text order by 1), null, 'no function in public runs with its owner''s rights')
  from pg_proc p where p.pronamespace = 'public'::regnamespace and p.prosecdef;
select is(array_agg(p.oid::regprocedure::text order by 1), null, 'every elevated function has a narrow owner and an empty search path')
  from pg_proc p where p.pronamespace = 'private'::regnamespace and p.prosecdef
    and not (p.proowner in ('keepsake_sync'::regrole, 'keepsake_group_writer'::regrole) and p.proconfig @> array['search_path=""']);
select is(array_agg(p.oid::regprocedure::text order by 1), null, 'anonymous callers can run nothing')
  from pg_proc p where p.pronamespace in ('public'::regnamespace, 'private'::regnamespace) and has_function_privilege('anon', p.oid, 'EXECUTE');
select is(array_agg(p.oid::regprocedure::text order by 1), null, 'signed-in callers can run only the app functions, not the helpers')
  from pg_proc p where p.pronamespace = 'private'::regnamespace and p.proname not like '%\_impl' and has_function_privilege('authenticated', p.oid, 'EXECUTE');
select is(array_agg(c.oid::regclass::text order by 1), null, 'clients hold no direct rights on private tables')
  from pg_class c where c.relnamespace = 'private'::regnamespace and c.relkind = 'r'
    and (has_table_privilege('authenticated', c.oid, 'SELECT,INSERT,UPDATE,DELETE') or has_table_privilege('anon', c.oid, 'SELECT,INSERT,UPDATE,DELETE'));
select ok(not has_table_privilege('authenticated', 'public.location_points', 'INSERT,UPDATE,DELETE'), 'clients cannot write locations directly');
select ok(not has_table_privilege('anon', 'public.location_points', 'SELECT'), 'anonymous callers cannot read locations');
select has_index('public', 'location_points', 'location_points_user_time_idx', 'days are read through an index');

set local role anon;
select throws_ok($$select public.my_groups()$$, '42501', null, 'anonymous callers cannot list groups');
select throws_ok($$select * from public.location_points$$, '42501', null, 'anonymous callers cannot select locations');
reset role;
select set_config('request.jwt.claims', '{"role":"authenticated"}', true);
set local role authenticated;
select throws_ok($$select public.record_locations('[]')$$, '42501', 'authentication_required', 'a session without a person is refused');
reset role;

-- Making a group and joining -------------------------------------------------

set local role authenticated;
select pg_temp.act_as(1);
select lives_ok($$select create_solo_group('c0000000-0000-4000-8000-000000000001', 'Starter')$$, 'the sign-up group still works');
insert into pg_temp.saved values ('family', create_group('c0000000-0000-4000-8000-000000000002', ' Family ', 'standing', 'Ada')->>'group_id');
select is(create_group('c0000000-0000-4000-8000-000000000002', 'Family', 'standing', 'Ada'),
  jsonb_build_object('outcome', 'replayed', 'group_id', pg_temp.saved_id('family')), 'making the same group twice gives the same group');
select throws_ok($$select create_group('c0000000-0000-4000-8000-000000000002', 'Other', 'standing', 'Ada')$$, 'KSG03', null, 'a repeated request cannot change the name');
select throws_ok($$select create_group('c0000000-0000-4000-8000-000000000009', E'\t', 'standing', 'Ada')$$, 'KSG01', null, 'an empty name is refused');
select throws_ok($$select create_group('c0000000-0000-4000-8000-000000000009', 'X', 'party', 'Ada')$$, 'KSL05', null, 'an unknown kind is refused');
select throws_ok($$select create_group('c0000000-0000-4000-8000-000000000009', 'X', 'trip', '  ')$$, 'KSL01', null, 'an empty display name is refused');
select results_eq($$select name from public.groups$$, array['Starter'], 'the current app still sees exactly its one group');
select is(jsonb_array_length(my_groups()), 2, 'the new app sees both groups');
insert into pg_temp.saved values ('code', create_group_invite(pg_temp.saved_id('family'))->>'code');
select matches((select value from pg_temp.saved where key = 'code'), '^[0-9A-HJKMNP-TV-Z]{8}$', 'the code is eight easy characters');
reset role;
select is((select count(*) from private.group_invites where code_hash = convert_to((select value from pg_temp.saved where key = 'code'), 'UTF8')), 0::bigint, 'the code itself is not stored');
set local role authenticated;

select pg_temp.act_as(3);
select throws_ok(format('select create_group_invite(%L)', pg_temp.saved_id('family')), 'KSL02', null, 'a stranger cannot make a code');
select throws_ok(format('select group_snapshot(%L)', pg_temp.saved_id('family')), 'KSL04', null, 'a stranger cannot open the map');
select throws_ok(format('select member_day(%L, %L, now() - interval ''1 day'', now())', pg_temp.saved_id('family'), pg_temp.person(1)), 'KSL04', null, 'a stranger cannot open a day');
select is(join_group('WRONG123', 'Eve')->>'outcome', 'invalid_code', 'a wrong code does not work');
select join_group('WRONG123', 'Eve') from generate_series(1, 9);
select is(join_group((select value from pg_temp.saved where key = 'code'), 'Eve')->>'outcome', 'too_many_attempts', 'guessing is stopped after ten tries, even with the right code');

select pg_temp.act_as(2);
select is(join_group(lower(left((select value from pg_temp.saved where key = 'code'), 4)) || '-' || right((select value from pg_temp.saved where key = 'code'), 4), 'Bo')->>'outcome',
  'joined', 'the code works in small letters with a dash');
select is(join_group((select value from pg_temp.saved where key = 'code'), 'Bo')->>'outcome', 'already_member', 'joining twice is harmless');
select is((select count(*) from public.group_members), 1::bigint, 'reading the table directly shows only your own membership');
select is((select count(*) from public.groups), 0::bigint, 'reading the table directly shows no group of someone else');
select throws_ok(format('select create_group_invite(%L)', pg_temp.saved_id('family')), 'KSL02', null, 'a member cannot make a code');
select throws_ok(format('select remove_group_member(%L, %L)', pg_temp.saved_id('family'), pg_temp.person(1)), 'KSL02', null, 'a member cannot remove the owner');

-- Sharing starts off ---------------------------------------------------------

select is(pg_temp.member(pg_temp.saved_id('family'), 2)->>'sharing', 'off', 'sharing is off after joining');
select is(pg_temp.statuses(jsonb_build_array(pg_temp.point(1, now()))), array['not_shared'], 'a location is refused while sharing with nobody');
select is((select count(*) from public.location_points), 0::bigint, 'and nothing of it is kept');
reset role;
-- Everything in this file runs in one instant, so move the past into place by hand.
update public.group_members set joined_at = now() - interval '20 days' where user_id in (pg_temp.person(1), pg_temp.person(2));
set local role authenticated;
select throws_ok(format('select set_sharing(%L, true)', gen_random_uuid()), 'KSL04', null, 'you cannot share with a group you are not in');
select is(set_sharing(pg_temp.saved_id('family'), true, now() - interval '3 hours')->>'outcome', 'on', 'sharing can start at the moment the switch was pressed');
select is(pg_temp.member(pg_temp.saved_id('family'), 2)->>'sharing', 'waiting', 'nothing received yet');
select is(pg_temp.statuses(jsonb_build_array(pg_temp.point(10, now() - interval '4 hours'), pg_temp.point(11, now() - interval '2 hours'), pg_temp.point(12, now() - interval '1 hour', 11))),
  array['not_shared', 'stored', 'stored'], 'only what was measured while sharing is kept');

select pg_temp.act_as(1);
select is(pg_temp.member(pg_temp.saved_id('family'), 2)->>'sharing', 'on', 'the owner sees the member sharing');
select is((pg_temp.member(pg_temp.saved_id('family'), 2)->'location'->>'latitude')::float, 11::float, 'and their newest location');
select is(pg_temp.day(pg_temp.saved_id('family'), 2), array['011', '012'], 'and their day in order');
select is((select count(*) from public.location_points), 0::bigint, 'reading the table directly shows nobody else''s locations');
select throws_ok(format('select member_day(%L, %L, now() - interval ''1 day'', now())', pg_temp.saved_id('family'), pg_temp.person(3)), 'KSL04', null, 'a day of someone outside the group cannot be opened');
select throws_ok(format('select member_day(%L, %L, now() - interval ''5 days'', now())', pg_temp.saved_id('family'), pg_temp.person(2)), 'KSL05', null, 'at most two days at a time');

-- Sending the same thing again, out of order, or damaged ----------------------

select pg_temp.act_as(2);
select is(pg_temp.statuses(jsonb_build_array(pg_temp.point(12, now() - interval '1 hour', 11))), array['duplicate'], 'the same location twice is recognised');
select is(pg_temp.statuses(jsonb_build_array(pg_temp.point(13, now() - interval '90 minutes', 50))), array['stored'], 'an older location still arrives late');
select is((pg_temp.member(pg_temp.saved_id('family'), 2)->'location'->>'latitude')::float, 11::float, 'but does not replace the newer live one');
select is(pg_temp.statuses(jsonb_build_array(
    pg_temp.point(20, now() + interval '1 hour'),
    pg_temp.point(21, now() - interval '91 days'),
    pg_temp.point(22, now(), 95),
    pg_temp.point(23, now()) - 'latitude',
    pg_temp.point(24, now()) || '{"movement":"flying"}',
    pg_temp.point(25, now()) || '{"observed_at":"nonsense"}',
    pg_temp.point(26, now()) || '{"id":"nonsense"}',
    '"text"'::jsonb,
    pg_temp.point(27, now(), 12))),
  array['future', 'expired', 'invalid', 'invalid', 'invalid', 'invalid', 'invalid', 'invalid', 'stored'],
  'one bad location does not hold back the good ones');
select throws_ok($$select record_locations((select jsonb_agg(pg_temp.point(n, now())) from generate_series(100, 200) n))$$, 'KSL06', null, 'more than 100 at once is refused');
select throws_ok($$select record_locations('{}')$$, 'KSL05', null, 'something that is not a list is refused');
select lives_ok($$select record_locations('[]', '{"battery_level":0.4,"battery_charging":true,"low_power":false}')$$, 'a sign of life without a location is fine');
select is((pg_temp.member(pg_temp.saved_id('family'), 2)->'device'->>'battery_level')::numeric, 0.4, 'the battery level is shown');
select lives_ok($$select record_locations('[]', '{"battery_level":"full"}')$$, 'a bad battery value is ignored');

-- Turning sharing off and on --------------------------------------------------

select is(set_sharing(pg_temp.saved_id('family'), false, now() - interval '70 minutes')->>'outcome', 'off', 'sharing can stop at the moment the switch was pressed');
select is(pg_temp.statuses(jsonb_build_array(pg_temp.point(30, now() - interval '30 minutes'))), array['not_shared'], 'locations after that are refused');
select pg_temp.act_as(1);
select is(pg_temp.member(pg_temp.saved_id('family'), 2) - 'user_id' - 'display_name' - 'role' - 'is_you' - 'history_days',
  '{"sharing":"off","location":null,"device":null}'::jsonb, 'no location and no battery is shown while sharing is off');
select is(pg_temp.day(pg_temp.saved_id('family'), 2), array['011', '013'], 'the day stops where sharing stopped');
select pg_temp.act_as(2);
select set_sharing(pg_temp.saved_id('family'), true, now() - interval '40 minutes');
select pg_temp.act_as(1);
select is(pg_temp.member(pg_temp.saved_id('family'), 2)->>'sharing', 'on', 'after turning it on again, a newer location shows');
select is(pg_temp.day(pg_temp.saved_id('family'), 2), array['011', '013', '027'], 'the part in between stays hidden');
select is((select value->>'break_before' from jsonb_array_elements(member_day(pg_temp.saved_id('family'), pg_temp.person(2), now() - interval '1 day', now())->'points') where value->>'id' like '%027'),
  'resumed', 'and no line is drawn across it');
select pg_temp.act_as(2);
select set_sharing(pg_temp.saved_id('family'), true, now() - interval '3 days');
select pg_temp.act_as(1);
select is(pg_temp.day(pg_temp.saved_id('family'), 2), array['011', '013', '027'], 'turning on twice, with an older time, reveals nothing');
select pg_temp.act_as(2);
select is(set_sharing(pg_temp.saved_id('family'), false, now() - interval '9 days')->>'outcome', 'off', 'a wrong phone clock cannot keep sharing on');
select is(pg_temp.member(pg_temp.saved_id('family'), 2)->>'sharing', 'off', 'it is off');
select set_sharing(pg_temp.saved_id('family'), true, now() - interval '9 days');

-- How far back a group may look ------------------------------------------------

select pg_temp.act_as(2);
select throws_ok(format('select set_history_sharing(%L, 365)', pg_temp.saved_id('family')), 'KSL05', null, 'only the offered lengths are accepted');
select set_history_sharing(pg_temp.saved_id('family'), 0);
select is(array_length(pg_temp.day(pg_temp.saved_id('family'), 2), 1) > 0, true, 'you still see your own day');
select pg_temp.act_as(1);
select is(member_day(pg_temp.saved_id('family'), pg_temp.person(2), now() - interval '1 day', now()),
  '{"outcome":"not_shared","points":[],"next":null}'::jsonb, 'with history off, the group sees no day');
select isnt(pg_temp.member(pg_temp.saved_id('family'), 2)->>'sharing', 'off', 'while live sharing is a separate choice');
select pg_temp.act_as(2);
select set_history_sharing(pg_temp.saved_id('family'), 1);
reset role;
update private.sharing_periods set from_time = now() - interval '12 days', to_time = null
  where user_id = pg_temp.person(2) and from_time = (select max(from_time) from private.sharing_periods where user_id = pg_temp.person(2));
set local role authenticated;
select pg_temp.statuses(jsonb_build_array(pg_temp.point(40, now() - interval '30 hours')));
select pg_temp.act_as(1);
select ok(not ('040' = any(pg_temp.day(pg_temp.saved_id('family'), 2))), 'one day back means one day back');
select pg_temp.act_as(2);
select set_history_sharing(pg_temp.saved_id('family'), 7);
select pg_temp.act_as(1);
select ok('040' = any(pg_temp.day(pg_temp.saved_id('family'), 2)), 'seven days back shows it');

-- Someone who joins later --------------------------------------------------------

select pg_temp.act_as(1);
update pg_temp.saved set value = create_group_invite(pg_temp.saved_id('family'))->>'code' where key = 'code';
select pg_temp.act_as(4);
select is(join_group((select value from pg_temp.saved where key = 'code'), 'Cy')->>'outcome', 'joined', 'a third person joins');
select is(pg_temp.day(pg_temp.saved_id('family'), 2), '{}'::text[], 'and sees no day from before they joined');

-- Deleting history -----------------------------------------------------------------

select pg_temp.act_as(2);
select ok((delete_location_history(null, null)->>'count')::integer > 0, 'you can delete your history');
select is((select count(*) from public.location_points), 0::bigint, 'nothing is left');
select is(pg_temp.statuses(jsonb_build_array(pg_temp.point(11, now() - interval '2 hours'), pg_temp.point(41, now() - interval '3 hours'))), array['deleted', 'deleted'],
  'a late retry from the phone cannot bring it back');
select pg_temp.act_as(1);
select is(pg_temp.member(pg_temp.saved_id('family'), 2)->'location', 'null'::jsonb, 'the live location is gone too');

-- Leaving and being removed -----------------------------------------------------------

select throws_ok(format('select leave_group(%L)', pg_temp.saved_id('family')), 'KSL03', null, 'the owner cannot leave');
select pg_temp.act_as(4);
select set_sharing(pg_temp.saved_id('family'), true);
select is(leave_group(pg_temp.saved_id('family'))->>'outcome', 'left', 'a member can leave');
select is(leave_group(pg_temp.saved_id('family'))->>'outcome', 'not_a_member', 'leaving twice is harmless');
select throws_ok(format('select group_snapshot(%L)', pg_temp.saved_id('family')), 'KSL04', null, 'a former member cannot open the map');
select throws_ok(format('select member_day(%L, %L, now() - interval ''1 day'', now())', pg_temp.saved_id('family'), pg_temp.person(2)), 'KSL04', null, 'or a day');
select is(pg_temp.statuses(jsonb_build_array(pg_temp.point(50, clock_timestamp()))), array['not_shared'], 'and their locations are no longer kept');
select pg_temp.act_as(1);
select is(pg_temp.member(pg_temp.saved_id('family'), 4), null, 'the group no longer sees them');
update pg_temp.saved set value = create_group_invite(pg_temp.saved_id('family'))->>'code' where key = 'code';
select is(remove_group_member(pg_temp.saved_id('family'), pg_temp.person(2))->>'outcome', 'removed', 'the owner can remove someone');
select pg_temp.act_as(2);
select throws_ok(format('select group_snapshot(%L)', pg_temp.saved_id('family')), 'KSL04', null, 'the removed person cannot open the map');
select is(join_group((select value from pg_temp.saved where key = 'code'), 'Bo')->>'outcome', 'invalid_code', 'or come back with the old code');

-- Trips ---------------------------------------------------------------------------------

select pg_temp.act_as(1);
insert into pg_temp.saved values ('trip', create_group('c0000000-0000-4000-8000-000000000003', 'Day out', 'trip', 'Ada')->>'group_id');
insert into pg_temp.saved values ('trip_code', create_group_invite(pg_temp.saved_id('trip'))->>'code');
select throws_ok(format('select end_trip(%L)', pg_temp.saved_id('family')), 'KSL07', null, 'a family group cannot be ended');
select pg_temp.act_as(4);
select join_group((select value from pg_temp.saved where key = 'trip_code'), 'Cy');
reset role;
update public.group_members set joined_at = now() - interval '10 hours' where group_id = pg_temp.saved_id('trip');
set local role authenticated;
select set_sharing(pg_temp.saved_id('trip'), true, now() - interval '5 hours');
select pg_temp.statuses(jsonb_build_array(pg_temp.point(60, now() - interval '4 hours'), pg_temp.point(61, now() - interval '1 minute')));
select throws_ok(format('select end_trip(%L)', pg_temp.saved_id('trip')), 'KSL02', null, 'only the owner ends a trip');
select pg_temp.act_as(1);
select is(pg_temp.member(pg_temp.saved_id('trip'), 4)->>'sharing', 'on', 'during the trip the owner sees the others');
select is(end_trip(pg_temp.saved_id('trip'))->>'outcome', 'ended', 'the owner ends the trip');
select is(end_trip(pg_temp.saved_id('trip'))->>'outcome', 'ended', 'ending twice is harmless');
select is(pg_temp.member(pg_temp.saved_id('trip'), 4) - 'user_id' - 'display_name' - 'role' - 'is_you' - 'history_days',
  '{"sharing":"off","location":null,"device":null}'::jsonb, 'after the end nobody sees where the others are');
select is(pg_temp.day(pg_temp.saved_id('trip'), 4), array['060', '061'], 'but the trip''s own route stays');
select throws_ok(format('select create_group_invite(%L)', pg_temp.saved_id('trip')), 'KSL08', null, 'no new code after the end');
select pg_temp.act_as(4);
select throws_ok(format('select set_sharing(%L, true)', pg_temp.saved_id('trip')), 'KSL08', null, 'sharing cannot be turned on again');
select is(set_sharing(pg_temp.saved_id('trip'), false)->>'outcome', 'off', 'turning it off is always fine');
select is(pg_temp.statuses(jsonb_build_array(pg_temp.point(62, clock_timestamp()))), array['not_shared'], 'the server keeps nothing new after the end');
select is(pg_temp.statuses(jsonb_build_array(pg_temp.point(63, now() - interval '2 hours'))), array['stored'], 'but a route from during the trip can still arrive late');
select set_history_sharing(pg_temp.saved_id('trip'), 0);
select pg_temp.act_as(1);
select is(member_day(pg_temp.saved_id('trip'), pg_temp.person(4), now() - interval '1 day', now())->>'outcome', 'not_shared', 'each person can still take their route back');
select pg_temp.act_as(2);
select is(join_group((select value from pg_temp.saved where key = 'trip_code'), 'Bo')->>'outcome', 'invalid_code', 'nobody can join an ended trip');

-- Old locations are cleaned up, except on trips ---------------------------------------------

reset role;
insert into public.location_points(user_id, id, observed_at, latitude, longitude, horizontal_accuracy) values
  (pg_temp.person(4), 'd0000000-0000-4000-8000-000000000001', now() - interval '100 days', 1, 1, 5),
  (pg_temp.person(4), 'd0000000-0000-4000-8000-000000000002', now() - interval '120 days', 1, 1, 5);
insert into private.sharing_periods values (pg_temp.saved_id('trip'), pg_temp.person(4), now() - interval '101 days', now() - interval '99 days');
update private.device_status set tidied_at = now() - interval '2 hours' where user_id = pg_temp.person(4);
set local role authenticated;
select pg_temp.act_as(4);
select record_locations('[]');
select results_eq($$select id from public.location_points where observed_at < now() - interval '90 days'$$,
  array['d0000000-0000-4000-8000-000000000001'::uuid], 'after 90 days only a trip''s route is kept');

-- Long days come in pages --------------------------------------------------------------------

reset role;
insert into public.location_points(user_id, id, observed_at, latitude, longitude, horizontal_accuracy)
  select pg_temp.person(4), gen_random_uuid(), now() - interval '4 hours' + n * interval '1 second', 1, 1, 5 from generate_series(1, 4500) n;
set local role authenticated;
select set_history_sharing(pg_temp.saved_id('trip'), null);
select pg_temp.act_as(1);
create temp table pages on commit drop as
  with recursive page as (
    select 1 as n, member_day(pg_temp.saved_id('trip'), pg_temp.person(4), now() - interval '1 day', now()) as body
    union all
    select n + 1, member_day(pg_temp.saved_id('trip'), pg_temp.person(4), now() - interval '1 day', now(), body->'next') from page where body->'next' <> 'null'::jsonb
  ) select * from page;
select is((select array_agg(jsonb_array_length(body->'points') order by n) from pages), array[2000, 2000, 503], 'a long day comes in pages');
select is((select count(distinct p->>'id') from pages, jsonb_array_elements(body->'points') p), 4503::bigint, 'with nothing missing or repeated');

reset role;
select * from finish();
rollback;
