\set ON_ERROR_STOP on
-- Run only in the disposable CI PostgreSQL service. Not the real Supabase project.
DO $$ BEGIN
 IF has_schema_privilege('anon','strawlabs_edge','USAGE') OR has_schema_privilege('authenticated','strawlabs_edge','USAGE') THEN RAISE EXCEPTION 'API schema exposed to clients'; END IF;
 IF has_function_privilege('anon','strawlabs_edge.session_create(uuid,text,text)','EXECUTE') OR has_function_privilege('authenticated','strawlabs_edge.session_create(uuid,text,text)','EXECUTE') THEN RAISE EXCEPTION 'Client can create sessions'; END IF;
 IF has_table_privilege('anon','public."FlagConfiguration"','SELECT') OR has_table_privilege('authenticated','public."User"','SELECT') THEN RAISE EXCEPTION 'Private tables exposed'; END IF;
 IF NOT has_function_privilege('service_role','strawlabs_edge.session_create(uuid,text,text)','EXECUTE') THEN RAISE EXCEPTION 'Service grant missing'; END IF;
END $$;
INSERT INTO auth.users(id,email,email_confirmed_at) VALUES('00000000-0000-4000-8000-000000000001','test@example.invalid',now());
INSERT INTO public."User"(id,username,"displayName",email,"passwordHash","updatedAt") VALUES('c000000000000000000000001','edge_test','Test User','test@example.invalid','SUPABASE_AUTH_ONLY',now());
INSERT INTO strawlabs_private.auth_link VALUES('00000000-0000-4000-8000-000000000001','c000000000000000000000001');
INSERT INTO public."UserRole"("userId","roleId") SELECT 'c000000000000000000000001',id FROM public."Role" WHERE name='PARTICIPANT';
SET ROLE service_role;
DO $$ DECLARE j jsonb; i integer; BEGIN
 IF (strawlabs_edge.health()->>'status') IS DISTINCT FROM 'ok' THEN RAISE EXCEPTION 'Health failed'; END IF;
 IF (strawlabs_edge.login_target('edge_test')->>'email') IS DISTINCT FROM 'test@example.invalid' THEN RAISE EXCEPTION 'Lookup failed'; END IF;
 FOR i IN 1..10 LOOP IF strawlabs_edge.login_limit(repeat('a',64),repeat('b',64)) IS DISTINCT FROM true THEN RAISE EXCEPTION 'Rate limit premature'; END IF; END LOOP;
 IF strawlabs_edge.login_limit(repeat('a',64),repeat('b',64)) IS DISTINCT FROM false THEN RAISE EXCEPTION 'Rate limit bypass'; END IF;
 j:=strawlabs_edge.session_create('00000000-0000-4000-8000-000000000001',repeat('c',64),repeat('d',64));
 IF NOT (j->'user'->'roles' ? 'PARTICIPANT') OR j->'user'->'permissions' ? 'audit:logs:read' THEN RAISE EXCEPTION 'Wrong role'; END IF;
 IF (strawlabs_edge.dashboard(repeat('c',64))->>'totalPoints') IS DISTINCT FROM '0' THEN RAISE EXCEPTION 'Dashboard failed'; END IF;
 IF strawlabs_edge.session_get(repeat('c',64)) IS NULL THEN RAISE EXCEPTION 'Session lookup failed'; END IF;
 PERFORM strawlabs_edge.session_revoke(repeat('c',64));
 IF strawlabs_edge.session_get(repeat('c',64)) IS NOT NULL THEN RAISE EXCEPTION 'Revocation failed'; END IF;
END $$;
RESET ROLE;
