# The same person's requests and changes to the same group happen one after another. Made-up data.
setup
{
  INSERT INTO auth.users(id,email) VALUES
    ('a1000000-0000-4000-8000-000000000001','race-owner@example.invalid'),
    ('a1000000-0000-4000-8000-000000000002','race-member@example.invalid');
  INSERT INTO public.groups(id, owner_id, name, create_operation_id, kind)
    VALUES ('c1000000-0000-4000-8000-000000000001','a1000000-0000-4000-8000-000000000001','Race','c1000000-0000-4000-8000-000000000002','trip');
  INSERT INTO public.group_members(group_id, user_id, role, joined_at) VALUES
    ('c1000000-0000-4000-8000-000000000001','a1000000-0000-4000-8000-000000000001','owner', now() - interval '1 day');
}
setup
{
  INSERT INTO public.group_members(group_id, user_id, role, joined_at) VALUES
    ('c1000000-0000-4000-8000-000000000001','a1000000-0000-4000-8000-000000000002','member', now() - interval '1 day');
  INSERT INTO private.sharing_periods VALUES
    ('c1000000-0000-4000-8000-000000000001','a1000000-0000-4000-8000-000000000002', now() - interval '1 day', NULL);
}

teardown
{
  BEGIN;
  SET CONSTRAINTS ALL DEFERRED;
  DELETE FROM public.group_members WHERE group_id = 'c1000000-0000-4000-8000-000000000001';
  DELETE FROM public.groups WHERE id = 'c1000000-0000-4000-8000-000000000001';
  DELETE FROM auth.users WHERE id IN ('a1000000-0000-4000-8000-000000000001','a1000000-0000-4000-8000-000000000002');
  COMMIT;
}

session "phone"
step "p_begin" { BEGIN; SET LOCAL ROLE authenticated; SELECT set_config('request.jwt.claims',json_build_object('sub','a1000000-0000-4000-8000-000000000002','role','authenticated')::text,true) IS NOT NULL AS ok; }
step "p_send" { SELECT r->>'status' AS status FROM jsonb_array_elements(public.record_locations(jsonb_build_array(jsonb_build_object('id','b1000000-0000-4000-8000-000000000001','observed_at', now() - interval '1 minute','latitude',1,'longitude',1,'horizontal_accuracy',5)))->'results') r; }
step "p_commit" { COMMIT; }

session "retry"
step "r_begin" { BEGIN; SET LOCAL ROLE authenticated; SELECT set_config('request.jwt.claims',json_build_object('sub','a1000000-0000-4000-8000-000000000002','role','authenticated')::text,true) IS NOT NULL AS ok; }
step "r_send" { SELECT r->>'status' AS status FROM jsonb_array_elements(public.record_locations(jsonb_build_array(jsonb_build_object('id','b1000000-0000-4000-8000-000000000001','observed_at', now() - interval '1 minute','latitude',1,'longitude',1,'horizontal_accuracy',5)))->'results') r; }
step "r_delete" { SELECT public.delete_location_history()->>'count' AS deleted; }
step "r_resume" { SELECT public.set_sharing('c1000000-0000-4000-8000-000000000001', true)->>'outcome' AS outcome; }
step "r_commit" { COMMIT; }

session "owner"
step "o_begin" { BEGIN; SET LOCAL ROLE authenticated; SELECT set_config('request.jwt.claims',json_build_object('sub','a1000000-0000-4000-8000-000000000001','role','authenticated')::text,true) IS NOT NULL AS ok; }
step "o_end" { SELECT public.end_trip('c1000000-0000-4000-8000-000000000001')->>'outcome' AS outcome; }
step "o_remove" { SELECT public.remove_group_member('c1000000-0000-4000-8000-000000000001','a1000000-0000-4000-8000-000000000002')->>'outcome' AS outcome; }
step "o_commit" { COMMIT; }

session "check"
step "check" { SELECT (SELECT count(*) FROM public.location_points WHERE user_id = 'a1000000-0000-4000-8000-000000000002') AS points,
  (SELECT count(*) FROM private.live_locations WHERE user_id = 'a1000000-0000-4000-8000-000000000002') AS live,
  (SELECT count(*) FROM private.sharing_periods WHERE to_time IS NULL AND group_id = 'c1000000-0000-4000-8000-000000000001') AS open_sharing; }

# The same location sent twice at once is kept once.
permutation "p_begin" "r_begin" "p_send" "r_send" "p_commit" "r_commit" "check"
# Deleting waits for a request in progress, then removes what it saved.
permutation "p_begin" "r_begin" "p_send" "r_delete" "p_commit" "r_commit" "check"
# A request that waited for the deletion can't bring the location back.
permutation "p_begin" "r_begin" "r_delete" "p_send" "r_commit" "p_commit" "check"
# Turning sharing on can't slip past the end of a trip.
permutation "o_begin" "r_begin" "o_end" "r_resume" "o_commit" "r_commit" "check"
# Nor past being removed.
permutation "o_begin" "r_begin" "o_remove" "r_resume" "o_commit" "r_commit" "check"
