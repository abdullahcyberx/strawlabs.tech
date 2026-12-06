-- Super Admin assisted resets; no email recovery. Supabase Auth owns the password hash.
BEGIN;
ALTER TABLE strawlabs_private.auth_link ADD COLUMN IF NOT EXISTS credential_epoch bigint NOT NULL DEFAULT 0;
CREATE OR REPLACE FUNCTION strawlabs_private.auth_password_changed() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE uid text;
BEGIN
 IF (to_jsonb(OLD)->>'encrypted_password') IS DISTINCT FROM (to_jsonb(NEW)->>'encrypted_password') THEN
  UPDATE strawlabs_private.auth_link SET credential_epoch=credential_epoch+1 WHERE auth_id=NEW.id RETURNING user_id INTO uid;
  IF uid IS NOT NULL THEN UPDATE public."Session" SET "revokedAt"=timezone('UTC',clock_timestamp()) WHERE "userId"=uid AND "revokedAt" IS NULL; END IF;
 END IF;
 RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION strawlabs_private.auth_password_changed() FROM PUBLIC,anon,authenticated,service_role;
DROP TRIGGER IF EXISTS strawlabs_password_changed ON auth.users;
CREATE TRIGGER strawlabs_password_changed AFTER UPDATE ON auth.users FOR EACH ROW EXECUTE FUNCTION strawlabs_private.auth_password_changed();
CREATE OR REPLACE FUNCTION strawlabs_edge.login_target(p_identifier text) RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path=pg_catalog AS $$
 SELECT jsonb_build_object('authId',l.auth_id,'email',a.email,'credentialEpoch',l.credential_epoch::text) FROM strawlabs_private.auth_link l JOIN public."User" u ON u.id=l.user_id JOIN auth.users a ON a.id=l.auth_id WHERE (u.username=p_identifier OR u.email=lower(p_identifier)) AND u."accountStatus"='ACTIVE' AND u."deletedAt" IS NULL AND a.email_confirmed_at IS NOT NULL AND lower(a.email)=lower(u.email) LIMIT 1;
$$;
-- Refuse password authentication that was in flight before a reset. Serialize with password-change trigger.
CREATE OR REPLACE FUNCTION strawlabs_edge.session_create_guarded(p_auth_id uuid,p_hash text,p_csrf text,p_epoch text) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE v text;
BEGIN
 SELECT credential_epoch::text INTO v FROM strawlabs_private.auth_link WHERE auth_id=p_auth_id FOR UPDATE;
 IF NOT FOUND OR v IS DISTINCT FROM p_epoch THEN RETURN NULL; END IF;
 RETURN strawlabs_edge.session_create(p_auth_id,p_hash,p_csrf);
END $$;
CREATE OR REPLACE FUNCTION strawlabs_edge.password_reset_prepare(p_hash text,p_csrf text,p_id text,p_reason text) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE s jsonb; uid text; aid uuid; r jsonb;
BEGIN
 PERFORM pg_advisory_xact_lock(77131003);
 s:=strawlabs_private.session_data(p_hash); IF s IS NULL THEN RETURN strawlabs_private.problem(401,'UNAUTHORIZED','Login required.'); END IF;
 IF NOT (s->'user'->'roles' ? 'SUPER_ADMIN' AND s->'user'->'permissions' ? 'user:manage') OR NOT strawlabs_private.digest_equal(s->>'csrfToken',p_csrf) THEN RETURN strawlabs_private.problem(403,'FORBIDDEN','Super Admin and valid CSRF required.'); END IF;
 uid:=s#>>'{user,id}';
 IF NOT coalesce(length(trim(p_reason)) BETWEEN 3 AND 500,false) THEN RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','Identity verification reason required.'); END IF;
 SELECT l.auth_id INTO aid FROM strawlabs_private.auth_link l JOIN public."User" u ON u.id=l.user_id WHERE u.id=p_id AND u."deletedAt" IS NULL AND u."accountStatus"='ACTIVE';
 IF NOT FOUND THEN RETURN strawlabs_private.problem(404,'NOT_FOUND','Active account not found.'); END IF;
 r:=strawlabs_private.admin_roles(p_id);
 IF p_id=uid OR r IS DISTINCT FROM '["PARTICIPANT"]'::jsonb THEN RETURN strawlabs_private.problem(403,'PROTECTED_ACCOUNT','Only participant-only accounts can be reset.'); END IF;
 IF EXISTS(SELECT 1 FROM public."AuditLog" a WHERE a.action='PASSWORD_RESET_REQUESTED' AND a."entityId"=p_id AND a."createdAt">timezone('UTC',clock_timestamp())-interval '15 seconds') THEN RETURN strawlabs_private.problem(429,'RATE_LIMITED','Wait before requesting another reset.'); END IF;
 INSERT INTO public."AuditLog"(id,"actorId",category,action,"entityType","entityId",metadata) VALUES(strawlabs_private.new_id(),uid,'USER_ADMIN','PASSWORD_RESET_REQUESTED','User',p_id,jsonb_build_object('reason',trim(p_reason))::text);
 RETURN jsonb_build_object('authId',aid);
END $$;
CREATE OR REPLACE FUNCTION strawlabs_edge.password_reset_complete(p_hash text,p_csrf text,p_id text,p_auth_id uuid) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE s jsonb; uid text;
BEGIN
 s:=strawlabs_private.session_data(p_hash); IF s IS NULL THEN RETURN strawlabs_private.problem(401,'UNAUTHORIZED','Login required.'); END IF;
 IF NOT (s->'user'->'roles' ? 'SUPER_ADMIN' AND s->'user'->'permissions' ? 'user:manage') OR NOT strawlabs_private.digest_equal(s->>'csrfToken',p_csrf) THEN RETURN strawlabs_private.problem(403,'FORBIDDEN','Super Admin required.'); END IF;
 UPDATE strawlabs_private.auth_link SET credential_epoch=credential_epoch+1 WHERE user_id=p_id AND auth_id=p_auth_id;
 IF NOT FOUND THEN RETURN strawlabs_private.problem(404,'NOT_FOUND','Account not found.'); END IF;
 UPDATE public."Session" SET "revokedAt"=timezone('UTC',clock_timestamp()) WHERE "userId"=p_id AND "revokedAt" IS NULL;
 uid:=s#>>'{user,id}';
 PERFORM strawlabs_private.admin_audit(uid,'USER_ADMIN','PASSWORD_RESET_COMPLETED','User',p_id);
 RETURN jsonb_build_object('reset',true);
END $$;
REVOKE ALL ON FUNCTION strawlabs_edge.session_create_guarded(uuid,text,text,text),strawlabs_edge.password_reset_prepare(text,text,text,text),strawlabs_edge.password_reset_complete(text,text,text,uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION strawlabs_edge.session_create_guarded(uuid,text,text,text),strawlabs_edge.password_reset_prepare(text,text,text,text),strawlabs_edge.password_reset_complete(text,text,text,uuid) TO service_role;
CREATE OR REPLACE FUNCTION strawlabs_edge.solo_operations_health() RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path=pg_catalog AS $$
 SELECT CASE WHEN to_regclass('strawlabs_private.solo_hint_unlock') IS NOT NULL AND to_regprocedure('strawlabs_edge.solo_ops(text,text,text,text,jsonb)') IS NOT NULL AND EXISTS(SELECT 1 FROM pg_trigger t JOIN pg_class c ON c.oid=t.tgrelid JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='auth' AND c.relname='users' AND t.tgname='strawlabs_password_changed' AND t.tgenabled IN ('O','A')) THEN jsonb_build_object('status','ok','stage','solo-operations') ELSE strawlabs_private.problem(503,'MIGRATION_REQUIRED','Competition operations migration incomplete.') END;
$$;
REVOKE ALL ON FUNCTION strawlabs_edge.solo_operations_health() FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION strawlabs_edge.solo_operations_health() TO service_role;
NOTIFY pgrst,'reload schema';
COMMIT;
