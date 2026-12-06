-- Add after the successful admin/content migration. No existing users are changed.
BEGIN;
CREATE TABLE IF NOT EXISTS strawlabs_private.admin_create_ticket(
 auth_id uuid PRIMARY KEY, actor_id text NOT NULL, session_hash text NOT NULL,
 username text NOT NULL, display_name text NOT NULL, email text NOT NULL,
 expires_at timestamptz NOT NULL
);
ALTER TABLE strawlabs_private.admin_create_ticket ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON strawlabs_private.admin_create_ticket FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION strawlabs_edge.admin_create_prepare(p_hash text,p_csrf text,p_auth_id uuid,p_username text,p_display text,p_email text) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE s jsonb; uid text; n integer; expiry timestamptz:=clock_timestamp()+interval '15 minutes';
BEGIN
 PERFORM pg_advisory_xact_lock(77131003);
 s:=strawlabs_private.session_data(p_hash);
 IF s IS NULL THEN RETURN strawlabs_private.problem(401,'UNAUTHORIZED','Login required.'); END IF;
 IF NOT strawlabs_private.digest_equal(s->>'csrfToken',p_csrf) THEN RETURN strawlabs_private.problem(403,'CSRF_INVALID','Invalid CSRF token.'); END IF;
 IF NOT (s->'user'->'roles' ? 'SUPER_ADMIN' AND s->'user'->'permissions' ? 'admin:roles:assign' AND s->'user'->'permissions' ? 'user:manage') THEN RETURN strawlabs_private.problem(403,'FORBIDDEN','Super administrator required.'); END IF;
 uid:=s#>>'{user,id}';
 IF p_auth_id IS NULL OR p_username IS NULL OR p_username !~ '^[A-Za-z0-9_]{3,24}$' OR p_display IS NULL OR length(p_display) NOT BETWEEN 2 AND 48 OR p_email IS NULL OR length(p_email)>254 OR p_email<>lower(p_email) OR p_email !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$' THEN RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','Invalid administrator details.'); END IF;
 INSERT INTO strawlabs_private.login_bucket AS b(bucket,expires_at,attempts) VALUES('admin-create:'||uid,expiry,1)
 ON CONFLICT(bucket) DO UPDATE SET attempts=CASE WHEN b.expires_at<=clock_timestamp() THEN 1 ELSE least(b.attempts+1,1000000) END,expires_at=CASE WHEN b.expires_at<=clock_timestamp() THEN expiry ELSE b.expires_at END RETURNING attempts INTO n;
 IF n>5 THEN RETURN strawlabs_private.problem(429,'RATE_LIMITED','Too many administrator creation attempts.'); END IF;
 IF EXISTS(SELECT 1 FROM public."User" WHERE username=p_username OR lower(email)=p_email) OR EXISTS(SELECT 1 FROM auth.users WHERE lower(email)=p_email OR id=p_auth_id) THEN RETURN strawlabs_private.problem(409,'ACCOUNT_EXISTS','Username or email is already registered.'); END IF;
 DELETE FROM strawlabs_private.admin_create_ticket WHERE expires_at<=clock_timestamp();
 INSERT INTO strawlabs_private.admin_create_ticket VALUES(p_auth_id,uid,p_hash,p_username,p_display,p_email,clock_timestamp()+interval '5 minutes');
 RETURN jsonb_build_object('ready',true);
END $$;
-- Auth insert and profile/role/link/audit insert are atomic. Do not trust user metadata.
CREATE OR REPLACE FUNCTION strawlabs_private.admin_create_on_auth_insert() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t strawlabs_private.admin_create_ticket%ROWTYPE; s jsonb; uid text; rid text; base_rid text;
BEGIN
 IF NOT EXISTS(SELECT 1 FROM strawlabs_private.admin_create_ticket WHERE auth_id=NEW.id) THEN RETURN NEW; END IF;
 PERFORM pg_advisory_xact_lock(77131003);
 DELETE FROM strawlabs_private.admin_create_ticket WHERE auth_id=NEW.id RETURNING * INTO t;
 IF NOT FOUND THEN RAISE EXCEPTION 'Administrator creation reservation missing'; END IF;
 s:=strawlabs_private.session_data(t.session_hash);
 IF t.expires_at<=clock_timestamp() OR NEW.email IS NULL OR lower(NEW.email)<>t.email OR s IS NULL OR s#>>'{user,id}' IS DISTINCT FROM t.actor_id OR NOT (s->'user'->'roles' ? 'SUPER_ADMIN' AND s->'user'->'permissions' ? 'admin:roles:assign' AND s->'user'->'permissions' ? 'user:manage') THEN RAISE EXCEPTION 'Administrator creation reservation invalid'; END IF;
 SELECT id INTO rid FROM public."Role" WHERE name='PLATFORM_ADMIN';
 SELECT id INTO base_rid FROM public."Role" WHERE name='PARTICIPANT';
 IF rid IS NULL OR base_rid IS NULL THEN RAISE EXCEPTION 'Required role missing'; END IF;
 uid:=strawlabs_private.new_id();
 INSERT INTO public."User"(id,username,"displayName",email,"passwordHash","updatedAt") VALUES(uid,t.username,t.display_name,t.email,'SUPABASE_AUTH_ONLY',timezone('UTC',now()));
 INSERT INTO public."UserRole"("userId","roleId","assignedBy") VALUES(uid,rid,t.actor_id),(uid,base_rid,t.actor_id);
 INSERT INTO strawlabs_private.auth_link(auth_id,user_id) VALUES(NEW.id,uid);
 PERFORM strawlabs_private.admin_audit(t.actor_id,'USER_ADMIN','ADMIN_CREATED','User',uid);
 RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS strawlabs_admin_create_on_auth_insert ON auth.users;
CREATE TRIGGER strawlabs_admin_create_on_auth_insert AFTER INSERT ON auth.users FOR EACH ROW EXECUTE FUNCTION strawlabs_private.admin_create_on_auth_insert();
REVOKE ALL ON FUNCTION strawlabs_private.admin_create_on_auth_insert(),strawlabs_edge.admin_create_prepare(text,text,uuid,text,text,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION strawlabs_edge.admin_create_prepare(text,text,uuid,text,text,text) TO service_role;
NOTIFY pgrst,'reload schema';
COMMIT;
