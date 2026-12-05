#!/usr/bin/env bash
set -euo pipefail
: "${DATABASE_URL:?Disposable CI database required}"
# Fixed, deliberately disposable fixtures. Never execute against hosted data.
psql "$DATABASE_URL" -v ON_ERROR_STOP=1 <<'SQL'
INSERT INTO public."Challenge"(id,slug,title,description,difficulty,"challengeType",status,"isVisible","scoringMode",points,"initialPoints","minPoints","decayRate","firstBloodBonus","maxAttempts","updatedAt") VALUES('cconcurrency000000000001','ci-concurrent-practice','Concurrent solve','CI only','EASY','JEOPARDY_TEXT','PUBLISHED',true,'STATIC',50,50,0,1,10,0,now());
INSERT INTO public."FlagConfiguration"(id,"challengeId","flagType","flagDigest","updatedAt") VALUES('cconcurrentflag000000001','cconcurrency000000000001','STATIC_EXACT',repeat('9',64),now());
INSERT INTO strawlabs_private.practice_enabled VALUES('cconcurrency000000000001');
TRUNCATE strawlabs_private.submit_bucket;
SQL
submit(){ psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -Atc "SET ROLE service_role; SELECT strawlabs_edge.practice_submit(repeat('$1',64),repeat('3',64),'ci-concurrent-practice',repeat('9',64),repeat('9',64));"; }
submit 1 & a=$!
submit 1 & b=$!
submit 2 & c=$!
wait "$a"; wait "$b"; wait "$c"
psql "$DATABASE_URL" -v ON_ERROR_STOP=1 <<'SQL'
DO $$ BEGIN
 IF (SELECT count(*) FROM public."Solve" WHERE "challengeId"='cconcurrency000000000001')<>2 OR (SELECT count(*) FROM public."Solve" WHERE "challengeId"='cconcurrency000000000001' AND "isFirstBlood")<>1 OR (SELECT coalesce(sum(t."deltaPoints"),0) FROM public."ScoreTransaction" t JOIN public."Solve" s ON s.id=t."solveId" WHERE s."challengeId"='cconcurrency000000000001')<>110 THEN RAISE EXCEPTION 'Concurrent solve invariants failed'; END IF;
END $$;
SQL
