\set ON_ERROR_STOP on
DO $$ BEGIN
 IF has_function_privilege('anon','strawlabs_edge.registration_prepare(uuid,text,text,text,text,text,text)','EXECUTE') OR has_function_privilege('authenticated','strawlabs_edge.registration_prepare(uuid,text,text,text,text,text,text)','EXECUTE') OR NOT has_function_privilege('service_role','strawlabs_edge.registration_prepare(uuid,text,text,text,text,text,text)','EXECUTE') THEN RAISE EXCEPTION 'Registration RPC permissions invalid'; END IF;
END $$;
SET ROLE service_role;
DO $$ DECLARE j jsonb; BEGIN
 j:=strawlabs_edge.registration_prepare('00000000-0000-4000-8000-000000000010',repeat('a',64),'registered','Registered User','registered@example.invalid','PK',repeat('b',64));
 IF j->>'ready' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'Registration preparation failed: %',j; END IF;
END $$;
RESET ROLE;
-- Emulate the Admin Auth API transaction: insertion first, confirmation after.
INSERT INTO auth.users(id,email,email_confirmed_at) VALUES('00000000-0000-4000-8000-000000000010','registered@example.invalid',NULL);
UPDATE auth.users SET email_confirmed_at=now() WHERE id='00000000-0000-4000-8000-000000000010';
DO $$ DECLARE uid text; BEGIN
 SELECT u.id INTO uid FROM public."User" u JOIN strawlabs_private.auth_link l ON l.user_id=u.id WHERE l.auth_id='00000000-0000-4000-8000-000000000010' AND u.username='registered' AND u."emailVerifiedAt" IS NULL AND u.country='PK';
 IF uid IS NULL OR (SELECT count(*) FROM public."UserRole" WHERE "userId"=uid)<>1 OR NOT EXISTS(SELECT 1 FROM public."UserRole" ur JOIN public."Role" r ON r.id=ur."roleId" WHERE ur."userId"=uid AND r.name='PARTICIPANT') THEN RAISE EXCEPTION 'Participant link or role incorrect'; END IF;
 IF EXISTS(SELECT 1 FROM strawlabs_private.registration_ticket WHERE auth_id='00000000-0000-4000-8000-000000000010') THEN RAISE EXCEPTION 'Ticket not consumed'; END IF;
END $$;
SET ROLE service_role;
DO $$ DECLARE j jsonb; BEGIN
 IF strawlabs_edge.login_target('registered')->>'authId' IS DISTINCT FROM '00000000-0000-4000-8000-000000000010' THEN RAISE EXCEPTION 'Registered account cannot log in'; END IF;
 j:=strawlabs_edge.registration_prepare(gen_random_uuid(),repeat('a',64),'registered','Duplicate','different@example.invalid',NULL,repeat('b',64)); IF j->>'httpStatus' IS DISTINCT FROM '409' THEN RAISE EXCEPTION 'Duplicate not blocked'; END IF;
 FOR i IN 1..3 LOOP PERFORM strawlabs_edge.registration_prepare(gen_random_uuid(),repeat('a',64),'registered','Duplicate','different@example.invalid',NULL,repeat('b',64)); END LOOP;
 j:=strawlabs_edge.registration_prepare(gen_random_uuid(),repeat('a',64),'registered','Duplicate','different@example.invalid',NULL,repeat('b',64)); IF j->>'httpStatus' IS DISTINCT FROM '429' THEN RAISE EXCEPTION 'Rate limit failed'; END IF;
END $$;
RESET ROLE;
UPDATE public."PlatformSettings" SET "registrationEnabled"=false WHERE id='default';
SET ROLE service_role;
DO $$ BEGIN IF strawlabs_edge.registration_prepare(gen_random_uuid(),repeat('c',64),'disabled','Disabled','disabled@example.invalid',NULL,repeat('b',64))->>'httpStatus' IS DISTINCT FROM '403' THEN RAISE EXCEPTION 'Disabled registration not enforced'; END IF; END $$;
RESET ROLE;
UPDATE public."PlatformSettings" SET "registrationEnabled"=true,"registrationCode"=repeat('d',64) WHERE id='default';
SET ROLE service_role;
DO $$ BEGIN IF strawlabs_edge.registration_prepare(gen_random_uuid(),repeat('e',64),'coded','Code Required','coded@example.invalid',NULL,repeat('b',64))->'error'->>'code' IS DISTINCT FROM 'REGISTRATION_CODE_REQUIRED' THEN RAISE EXCEPTION 'Registration code not enforced'; END IF; END $$;
RESET ROLE;
UPDATE public."PlatformSettings" SET "registrationCode"=NULL WHERE id='default';
-- Existing/manual Supabase users are not silently enrolled.
INSERT INTO auth.users VALUES('00000000-0000-4000-8000-000000000011','manual@example.invalid',now());
DO $$ BEGIN IF EXISTS(SELECT 1 FROM strawlabs_private.auth_link WHERE auth_id='00000000-0000-4000-8000-000000000011') THEN RAISE EXCEPTION 'Unreserved account was linked'; END IF; END $$;
