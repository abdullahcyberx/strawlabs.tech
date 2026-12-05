\set ON_ERROR_STOP on
-- Disposable CI database only. Stage 1 CI fixture already created the first participant.
DO $$ BEGIN
 IF has_function_privilege('anon','strawlabs_edge.practice_submit(text,text,text,text,text)','EXECUTE') OR has_function_privilege('authenticated','strawlabs_edge.practice_submit(text,text,text,text,text)','EXECUTE') OR NOT has_function_privilege('service_role','strawlabs_edge.practice_submit(text,text,text,text,text)','EXECUTE') THEN RAISE EXCEPTION 'RPC privileges incorrect'; END IF;
END $$;
INSERT INTO auth.users VALUES('00000000-0000-4000-8000-000000000002','second@example.invalid',now());
INSERT INTO public."User"(id,username,"displayName",email,"passwordHash","updatedAt") VALUES('c000000000000000000000002','second','Second User','second@example.invalid','SUPABASE_AUTH_ONLY',now());
INSERT INTO strawlabs_private.auth_link VALUES('00000000-0000-4000-8000-000000000002','c000000000000000000000002');
INSERT INTO public."UserRole"("userId","roleId") SELECT 'c000000000000000000000002',id FROM public."Role" WHERE name='PARTICIPANT';
INSERT INTO public."Challenge"(id,slug,title,description,difficulty,"challengeType",status,"isVisible","scoringMode",points,"initialPoints","minPoints","decayRate","firstBloodBonus","maxAttempts","updatedAt") VALUES('cpractice0000000000000001','ci-practice','CI Practice','CI only','EASY','JEOPARDY_TEXT','PUBLISHED',true,'DYNAMIC',100,100,60,2,10,2,now());
INSERT INTO public."FlagConfiguration"(id,"challengeId","flagType","flagDigest","updatedAt") VALUES('cflag00000000000000000001','cpractice0000000000000001','STATIC_EXACT',repeat('f',64),now());
INSERT INTO strawlabs_private.practice_enabled VALUES('cpractice0000000000000001');
SET ROLE service_role;
DO $$ DECLARE j jsonb; h1 text:=repeat('1',64); h2 text:=repeat('2',64); csrf text:=repeat('3',64); good text:=repeat('f',64); bad text:=repeat('e',64); BEGIN
 PERFORM strawlabs_edge.session_create('00000000-0000-4000-8000-000000000001',h1,csrf);
 PERFORM strawlabs_edge.session_create('00000000-0000-4000-8000-000000000002',h2,csrf);
 j:=strawlabs_edge.practice_list(NULL,'','','','','newest',false,1,20);
 IF (j#>>'{pagination,total}') IS DISTINCT FROM '1' OR j::text LIKE '%flagDigest%' THEN RAISE EXCEPTION 'catalog failed'; END IF;
 j:=strawlabs_edge.practice_detail(NULL,'ci-practice'); IF j#>>'{challenge,slug}' IS DISTINCT FROM 'ci-practice' THEN RAISE EXCEPTION 'detail failed'; END IF;
 j:=strawlabs_edge.practice_submit(h1,bad,'ci-practice',good,good); IF j->>'httpStatus' IS DISTINCT FROM '403' THEN RAISE EXCEPTION 'csrf failed'; END IF;
 j:=strawlabs_edge.practice_submit(h1,csrf,'ci-practice',bad,bad); IF j->>'correct' IS DISTINCT FROM 'false' OR j->>'remainingAttempts' IS DISTINCT FROM '1' THEN RAISE EXCEPTION 'incorrect attempt failed'; END IF;
 j:=strawlabs_edge.practice_submit(h1,csrf,'ci-practice',good,good); IF j->>'totalAwarded' IS DISTINCT FROM '110' OR j->>'isFirstBlood' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'first solve failed: %',j; END IF;
 j:=strawlabs_edge.practice_submit(h1,csrf,'ci-practice',good,good); IF j->>'httpStatus' IS DISTINCT FROM '409' THEN RAISE EXCEPTION 'duplicate failed'; END IF;
 j:=strawlabs_edge.practice_submit(h2,csrf,'ci-practice',good,good); IF j->>'pointsAwarded' IS DISTINCT FROM '90' OR j->>'isFirstBlood' IS DISTINCT FROM 'false' THEN RAISE EXCEPTION 'decay failed: %',j; END IF;
 j:=strawlabs_edge.practice_board(h1,1,25); IF j#>>'{entries,0,totalPoints}' IS DISTINCT FROM '100' OR j#>>'{entries,1,totalPoints}' IS DISTINCT FROM '90' OR j#>>'{pagination,total}' IS DISTINCT FROM '2' THEN RAISE EXCEPTION 'ledger rank failed: %',j; END IF;
 j:=strawlabs_edge.practice_detail(h1,'ci-practice'); IF j#>>'{challenge,mySolve,pointsAwarded}' IS DISTINCT FROM '90' THEN RAISE EXCEPTION 'retroactive failed'; END IF;
END $$;
RESET ROLE;
DO $$ BEGIN
 IF (SELECT count(*) FROM public."Solve")<>2 OR (SELECT count(*) FROM public."Submission")<>3 OR (SELECT count(*) FROM public."ScoreTransaction")<>4 THEN RAISE EXCEPTION 'unexpected transaction counts'; END IF;
END $$;
UPDATE public."Challenge" SET "isVisible"=false WHERE slug='ci-practice';
SET ROLE service_role;
DO $$ BEGIN IF strawlabs_edge.practice_detail(NULL,'ci-practice')->>'httpStatus' IS DISTINCT FROM '404' THEN RAISE EXCEPTION 'hidden challenge disclosed'; END IF; END $$;
RESET ROLE;
