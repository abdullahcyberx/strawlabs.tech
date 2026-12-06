#!/usr/bin/env bash
set -euo pipefail
: "${DATABASE_URL:?Disposable CI database required}"
# Hard guard against running this fixture against a real Supabase database.
[[ "$DATABASE_URL" == 'postgresql://postgres:local_ci_only@localhost:5432/strawlabs_ci' ]] || { echo 'Refusing non-CI database'; exit 1; }
psql "$DATABASE_URL" -v ON_ERROR_STOP=1 <<'SQL'
INSERT INTO strawlabs_private.solo_event(id,slug,title,description,starts_at,ends_at,state,created_by)
VALUES('ci-race-event','ci-ops-race','Race fixture','CI only',clock_timestamp()-interval '1 minute',clock_timestamp()+interval '1 hour','PUBLISHED','c000000000000000000000020');
INSERT INTO strawlabs_private.solo_challenge(id,event_id,title,description,category,difficulty,initial_points,min_points,decay,scoring,bonus,max_attempts,flag_type,digest,visibility)
VALUES('c777777777777777777777777','ci-race-event','Race fixture','CI only','Misc','EASY',100,100,1,'STATIC',10,0,'STATIC_EXACT',repeat('ac',32),'PUBLIC');
INSERT INTO strawlabs_private.solo_hint(id,challenge_id,title,content,cost) VALUES('ci-race-hint','c777777777777777777777777','Race hint','CI only',7);
DO $$ DECLARE i int; aid uuid; uid text; token text; BEGIN
 FOR i IN 1..12 LOOP
  aid:=('10000000-0000-4000-8000-'||lpad(i::text,12,'0'))::uuid;uid:='ci-race-user-'||i;token:='8c'||lpad(to_hex(i),62,'0');
  INSERT INTO auth.users(id,email,email_confirmed_at) VALUES(aid,'ci-race-'||i||'@example.invalid',now());
  INSERT INTO public."User"(id,username,"displayName",email,"passwordHash","updatedAt") VALUES(uid,'ci_race_'||i,'Race user','ci-race-'||i||'@example.invalid','SUPABASE_AUTH_ONLY',now());
  INSERT INTO public."UserRole"("userId","roleId") SELECT uid,id FROM public."Role" WHERE name='PARTICIPANT';
  INSERT INTO strawlabs_private.auth_link(auth_id,user_id) VALUES(aid,uid);
  INSERT INTO strawlabs_private.solo_entry(event_id,user_id,username) VALUES('ci-race-event',uid,'ci_race_'||i);
  IF strawlabs_edge.session_create_guarded(aid,token,repeat('d',64),'0') IS NULL THEN RAISE EXCEPTION 'Race session fixture failed'; END IF;
 END LOOP;
END $$;
SQL
out=$(mktemp -d); trap 'rm -rf "$out"' EXIT
# Phase 1: 24 concurrent unlock calls, two per participant.
pids=()
for i in $(seq 1 12); do
 for j in 1 2; do
  psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -Atc "SET ROLE service_role; SELECT strawlabs_edge.solo_ops('8c'||lpad(to_hex($i),62,'0'),repeat('d',64),'unlock','c777777777777777777777777','{\"hintId\":\"ci-race-hint\"}');" > "$out/unlock-$i-$j" & pids+=($!)
 done
done
for pid in "${pids[@]}"; do wait "$pid"; done
# Phase 2: 24 simultaneous correct submissions, two per participant.
pids=()
for i in $(seq 1 12); do
 for j in 1 2; do
  psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -Atc "SET ROLE service_role; SELECT strawlabs_edge.solo_write('8c'||lpad(to_hex($i),62,'0'),repeat('d',64),'submit','ci-ops-race','c777777777777777777777777',repeat('ac',32),repeat('ac',32));" > "$out/submit-$i-$j" & pids+=($!)
 done
done
for pid in "${pids[@]}"; do wait "$pid"; done
psql "$DATABASE_URL" -v ON_ERROR_STOP=1 <<'SQL'
DO $$ BEGIN
 IF (SELECT count(*) FROM strawlabs_private.solo_hint_unlock WHERE event_id='ci-race-event')<>12 OR (SELECT sum(cost) FROM strawlabs_private.solo_hint_unlock WHERE event_id='ci-race-event')<>84 THEN RAISE EXCEPTION 'Duplicate or lost hint deductions'; END IF;
 IF (SELECT count(*) FROM strawlabs_private.solo_attempt WHERE event_id='ci-race-event' AND correct)<>12 OR (SELECT count(*) FROM strawlabs_private.solo_attempt WHERE event_id='ci-race-event' AND first_blood)<>1 THEN RAISE EXCEPTION 'Concurrent scoring invariant failed'; END IF;
 IF (SELECT sum(points) FROM strawlabs_private.solo_rank('ci-race-event',clock_timestamp()))<>1126 THEN RAISE EXCEPTION 'Concurrent net scoring mismatch'; END IF;
END $$;
SQL
echo 'PASS: 12 participants; 24 hint unlocks and 24 concurrent flag submissions; exactly 12 solves, 12 charges, 1 First Blood.'
