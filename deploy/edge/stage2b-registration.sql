-- Additive migration after Stage 2A. No email is sent; email ownership remains unverified.
BEGIN;
CREATE TABLE IF NOT EXISTS strawlabs_private.registration_ticket (
 auth_id uuid PRIMARY KEY, username text NOT NULL, display_name text NOT NULL, email text NOT NULL,
 country text, code_hash text NOT NULL, expires_at timestamptz NOT NULL
);
ALTER TABLE strawlabs_private.registration_ticket ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON strawlabs_private.registration_ticket FROM PUBLIC,anon,authenticated;
CREATE OR REPLACE FUNCTION strawlabs_private.registration_allowed(p_code_hash text) RETURNS boolean LANGUAGE sql SECURITY DEFINER SET search_path=pg_catalog AS $$
 SELECT coalesce((SELECT "registrationEnabled" AND NOT "maintenanceMode" AND NOT "requireEmailVerificationForLogin" AND ("registrationCode" IS NULL OR "registrationCode"=p_code_hash) FROM public."PlatformSettings" WHERE id='default'),false);
$$;
CREATE OR REPLACE FUNCTION strawlabs_edge.registration_prepare(p_auth_id uuid,p_ip text,p_username text,p_display text,p_email text,p_country text,p_code_hash text) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE n integer; k text; expiry timestamptz; cfg record;
BEGIN
 IF p_auth_id IS NULL OR p_ip IS NULL OR p_ip !~ '^[0-9a-f]{64}$' OR p_code_hash IS NULL OR p_code_hash !~ '^[0-9a-f]{64}$' OR p_username IS NULL OR p_username !~ '^[A-Za-z0-9_]{3,24}$' OR p_display IS NULL OR char_length(p_display) NOT BETWEEN 2 AND 48 OR p_email IS NULL OR char_length(p_email)>254 OR p_email<>lower(p_email) OR p_email !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$' OR (p_country IS NOT NULL AND p_country !~ '^[A-Z]{2}$') THEN
 RETURN jsonb_build_object('httpStatus',400,'error',jsonb_build_object('code','VALIDATION_ERROR','message','Invalid registration details.')); END IF;
 -- Count each attempt; IP limit first, then global budget to protect the free tier.
 FOREACH k IN ARRAY ARRAY['reg-ip:'||p_ip,'reg-global'] LOOP
  expiry:=clock_timestamp()+CASE WHEN k='reg-global' THEN interval '1 hour' ELSE interval '15 minutes' END;
  INSERT INTO strawlabs_private.login_bucket AS b(bucket,expires_at,attempts) VALUES(k,expiry,1)
  ON CONFLICT(bucket) DO UPDATE SET attempts=CASE WHEN b.expires_at<=clock_timestamp() THEN 1 ELSE least(b.attempts+1,1000000) END,expires_at=CASE WHEN b.expires_at<=clock_timestamp() THEN expiry ELSE b.expires_at END RETURNING attempts INTO n;
  IF n>(CASE WHEN k='reg-global' THEN 100 ELSE 5 END) THEN RETURN jsonb_build_object('httpStatus',429,'error',jsonb_build_object('code','RATE_LIMITED','message','Too many registration attempts. Try again later.')); END IF;
 END LOOP;
 SELECT * INTO cfg FROM public."PlatformSettings" WHERE id='default';
 IF NOT FOUND OR NOT cfg."registrationEnabled" OR cfg."maintenanceMode" OR cfg."requireEmailVerificationForLogin" THEN RETURN jsonb_build_object('httpStatus',403,'error',jsonb_build_object('code','REGISTRATION_DISABLED','message','Registration is currently disabled.')); END IF;
 IF cfg."registrationCode" IS NOT NULL AND cfg."registrationCode"<>p_code_hash THEN RETURN jsonb_build_object('httpStatus',403,'error',jsonb_build_object('code','REGISTRATION_CODE_REQUIRED','message','A valid registration code is required.')); END IF;
 IF EXISTS(SELECT 1 FROM public."User" WHERE username=p_username OR lower(email)=p_email) OR EXISTS(SELECT 1 FROM auth.users WHERE lower(email)=p_email) THEN RETURN jsonb_build_object('httpStatus',409,'error',jsonb_build_object('code','ACCOUNT_EXISTS','message','Username or email is already registered.')); END IF;
 DELETE FROM strawlabs_private.registration_ticket WHERE expires_at<=clock_timestamp();
 INSERT INTO strawlabs_private.registration_ticket VALUES(p_auth_id,p_username,p_display,p_email,p_country,p_code_hash,clock_timestamp()+interval '5 minutes');
 RETURN jsonb_build_object('ready',true);
END $$;
-- Supabase Admin creates auth.users using our server-generated UUID. This trigger
-- consumes the matching reservation in the same transaction. Unrelated admin-created
-- Auth users are untouched. Any failure rolls back both accounts, not just the profile.
CREATE OR REPLACE FUNCTION strawlabs_private.registration_on_auth_insert() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t strawlabs_private.registration_ticket%ROWTYPE; uid text; rid text;
BEGIN
 DELETE FROM strawlabs_private.registration_ticket WHERE auth_id=NEW.id RETURNING * INTO t;
 IF NOT FOUND THEN RETURN NEW; END IF;
 IF t.expires_at<=clock_timestamp() OR NEW.email IS NULL OR lower(NEW.email)<>t.email OR NOT strawlabs_private.registration_allowed(t.code_hash) THEN RAISE EXCEPTION 'Registration reservation invalid'; END IF;
 SELECT id INTO rid FROM public."Role" WHERE name='PARTICIPANT';
 IF rid IS NULL THEN RAISE EXCEPTION 'Participant role missing'; END IF;
 uid:='c'||substr(replace(gen_random_uuid()::text,'-',''),1,24);
 -- Keep emailVerifiedAt NULL: Supabase auto-confirmation is not proof of email ownership.
 INSERT INTO public."User"(id,username,"displayName",email,"passwordHash",country,"updatedAt") VALUES(uid,t.username,t.display_name,t.email,'SUPABASE_AUTH_ONLY',t.country,timezone('UTC',now()));
 INSERT INTO public."UserRole"("userId","roleId") VALUES(uid,rid);
 INSERT INTO strawlabs_private.auth_link(auth_id,user_id) VALUES(NEW.id,uid);
 INSERT INTO public."AuditLog"(id,"actorId",category,action,"entityType","entityId") VALUES('c'||substr(replace(gen_random_uuid()::text,'-',''),1,24),uid,'AUTH','AUTH_REGISTER','User',uid);
 RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS strawlabs_registration_on_auth_insert ON auth.users;
CREATE TRIGGER strawlabs_registration_on_auth_insert AFTER INSERT ON auth.users FOR EACH ROW EXECUTE FUNCTION strawlabs_private.registration_on_auth_insert();
CREATE OR REPLACE FUNCTION strawlabs_edge.public_settings() RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path=pg_catalog AS $$
 SELECT jsonb_build_object('settings',jsonb_build_object('platformName',"platformName",'tagline',"tagline",'registrationEnabled',"registrationEnabled" AND NOT "maintenanceMode" AND NOT "requireEmailVerificationForLogin",'registrationCodeRequired',"registrationCode" IS NOT NULL,'teamCreationEnabled',false,'maintenanceMode',"maintenanceMode",'maintenanceMessage',"maintenanceMessage",'contactFormEnabled',false,'scoreboardVisible',"scoreboardVisible",'challengesVisible',"challengesVisible",'scoreboardFreezeAt',"scoreboardFreezeAt")) FROM public."PlatformSettings" WHERE id='default';
$$;
REVOKE ALL ON FUNCTION strawlabs_private.registration_allowed(text),strawlabs_private.registration_on_auth_insert(),strawlabs_edge.registration_prepare(uuid,text,text,text,text,text,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION strawlabs_edge.registration_prepare(uuid,text,text,text,text,text,text) TO service_role;
NOTIFY pgrst,'reload schema';
COMMIT;
