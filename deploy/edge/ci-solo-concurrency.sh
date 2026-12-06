#!/usr/bin/env bash
set -euo pipefail
: "${DATABASE_URL:?Disposable CI database required}"
# The earlier test left ci-solo ended. Reopen only in the disposable CI fixture.
psql "$DATABASE_URL" -v ON_ERROR_STOP=1 <<'SQL'
UPDATE strawlabs_private.solo_event SET ends_at=clock_timestamp()+interval '1 hour',freeze_at=NULL WHERE slug='ci-solo';
INSERT INTO strawlabs_private.solo_challenge(id,event_id,title,description,category,difficulty,initial_points,min_points,decay,scoring,bonus,max_attempts,flag_type,digest)
SELECT 'c111111111111111111111111',id,'Concurrent CI challenge','CI only','Misc','EASY',100,100,1,'STATIC',10,0,'STATIC_EXACT',repeat('e3',32) FROM strawlabs_private.solo_event WHERE slug='ci-solo';
TRUNCATE strawlabs_private.submit_bucket;
SQL
submit(){ psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -Atc "SET ROLE service_role; SELECT strawlabs_edge.solo_write(repeat('$1',32),repeat('d1',32),'submit','ci-solo','c111111111111111111111111',repeat('e3',32),repeat('e3',32));"; }
submit c1 & a=$!
submit c1 & b=$!
submit c2 & c=$!
wait "$a"; wait "$b"; wait "$c"
psql "$DATABASE_URL" -v ON_ERROR_STOP=1 <<'SQL'
DO $$ BEGIN
 IF (SELECT count(*) FROM strawlabs_private.solo_attempt WHERE challenge_id='c111111111111111111111111' AND correct)<>2 OR (SELECT count(*) FROM strawlabs_private.solo_attempt WHERE challenge_id='c111111111111111111111111' AND first_blood)<>1 THEN RAISE EXCEPTION 'Concurrent solo duplicate or first blood invariant failed'; END IF;
END $$;
SQL
