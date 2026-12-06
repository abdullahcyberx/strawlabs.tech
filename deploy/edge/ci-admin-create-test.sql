\set ON_ERROR_STOP on
-- Disposable CI database only. Existing fixtures from ci-admin-content-test.sql.
DO $$ BEGIN
 IF has_function_privilege('anon','strawlabs_edge.admin_create_prepare(text,text,uuid,text,text,text)','EXECUTE') OR has_function_privilege('authenticated','strawlabs_edge.admin_create_prepare(text,text,uuid,text,text,text)','EXECUTE') OR NOT has_function_privilege('service_role','strawlabs_edge.admin_create_prepare(text,text,uuid,text,text,text)','EXECUTE') THEN RAISE EXCEPTION 'Admin create grants invalid'; END IF;
END $$;
SET ROLE service_role;
DO $$ DECLARE j jsonb; ah text:=repeat('a',64); ac text:=repeat('b',64); ph text:=repeat('9',64); pc text:=repeat('0',64); BEGIN
 PERFORM strawlabs_edge.session_create('00000000-0000-4000-8000-000000000010',ph,pc);
 IF strawlabs_edge.admin_create_prepare(ph,pc,gen_random_uuid(),'new_admin','New Admin','new-admin@example.invalid')->>'httpStatus' IS DISTINCT FROM '403' THEN RAISE EXCEPTION 'Participant could create admin'; END IF;
 IF strawlabs_edge.admin_create_prepare(ah,pc,gen_random_uuid(),'new_admin','New Admin','new-admin@example.invalid')->>'httpStatus' IS DISTINCT FROM '403' THEN RAISE EXCEPTION 'CSRF not checked'; END IF;
 IF strawlabs_edge.admin_create_prepare(ah,ac,gen_random_uuid(),'new_admin','New Admin','registered@example.invalid')->>'httpStatus' IS DISTINCT FROM '409' THEN RAISE EXCEPTION 'Existing email accepted'; END IF;
 j:=strawlabs_edge.admin_create_prepare(ah,ac,'00000000-0000-4000-8000-000000000030','new_admin','New Admin','new-admin@example.invalid'); IF j->>'ready' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'Admin prepare failed: %',j; END IF;
END $$;
RESET ROLE;
INSERT INTO auth.users VALUES('00000000-0000-4000-8000-000000000030','new-admin@example.invalid',now());
DO $$ DECLARE uid text; roles jsonb; BEGIN
 SELECT user_id INTO uid FROM strawlabs_private.auth_link WHERE auth_id='00000000-0000-4000-8000-000000000030';
 roles:=strawlabs_private.admin_roles(uid);
 IF uid IS NULL OR roles IS DISTINCT FROM '["PARTICIPANT","PLATFORM_ADMIN"]'::jsonb THEN RAISE EXCEPTION 'Incorrect created roles: %',roles; END IF;
 IF NOT EXISTS(SELECT 1 FROM public."AuditLog" WHERE "entityId"=uid AND action='ADMIN_CREATED' AND "actorId"='c000000000000000000000020') THEN RAISE EXCEPTION 'Admin audit missing'; END IF;
 IF EXISTS(SELECT 1 FROM strawlabs_private.admin_create_ticket WHERE auth_id='00000000-0000-4000-8000-000000000030') THEN RAISE EXCEPTION 'Admin ticket not consumed'; END IF;
END $$;
SET ROLE service_role;
DO $$ DECLARE j jsonb; h text:=repeat('e',64); csrf text:=repeat('d',64); BEGIN
 j:=strawlabs_edge.session_create('00000000-0000-4000-8000-000000000030',h,csrf);
 IF NOT coalesce(j->'user'->'roles' ? 'PLATFORM_ADMIN',false) THEN RAISE EXCEPTION 'Admin cannot log in'; END IF;
 IF strawlabs_edge.admin_create_prepare(h,csrf,gen_random_uuid(),'another','Another Admin','another@example.invalid')->>'httpStatus' IS DISTINCT FROM '403' THEN RAISE EXCEPTION 'Platform admin created another admin'; END IF;
 j:=strawlabs_edge.admin_create_prepare(repeat('a',64),repeat('b',64),'00000000-0000-4000-8000-000000000031','revoked_admin','Revoked Admin','revoked-admin@example.invalid');
 IF j->>'ready' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'Revocation fixture failed: %',j; END IF;
 PERFORM strawlabs_edge.session_revoke(repeat('a',64));
END $$;
RESET ROLE;
DO $$ BEGIN
 BEGIN
  INSERT INTO auth.users VALUES('00000000-0000-4000-8000-000000000031','revoked-admin@example.invalid',now());
  RAISE EXCEPTION 'Revoked session allowed admin creation';
 EXCEPTION WHEN raise_exception THEN
  IF SQLERRM <> 'Administrator creation reservation invalid' THEN RAISE; END IF;
 END;
 IF EXISTS(SELECT 1 FROM auth.users WHERE id='00000000-0000-4000-8000-000000000031') OR EXISTS(SELECT 1 FROM public."User" WHERE username='revoked_admin') THEN RAISE EXCEPTION 'Failed creation did not roll back'; END IF;
END $$;
