-- Run only after the generated initialization SQL succeeds.
-- In Supabase Authentication > Users create a dedicated TEST user with confirmed email.
-- Replace the UUID and username below. Never put a password here.
DO $$
DECLARE aid uuid:='00000000-0000-0000-0000-000000000000';
        uname text:='edge_test';
        uid text:='c'||substr(replace(gen_random_uuid()::text,'-',''),1,24);
        mail text;
BEGIN
 SELECT email INTO mail FROM auth.users WHERE id=aid AND email_confirmed_at IS NOT NULL;
 IF mail IS NULL THEN RAISE EXCEPTION 'Confirmed Auth test user not found; replace UUID'; END IF;
 IF uname !~ '^[a-zA-Z0-9_]{3,24}$' THEN RAISE EXCEPTION 'Invalid username'; END IF;
 INSERT INTO public."User"(id,username,"displayName",email,"passwordHash","emailVerifiedAt","updatedAt") VALUES(uid,uname,uname,lower(mail),'SUPABASE_AUTH_ONLY',timezone('UTC',now()),timezone('UTC',now()));
 INSERT INTO public."UserRole"("userId","roleId") SELECT uid,id FROM public."Role" WHERE name='PARTICIPANT';
 INSERT INTO strawlabs_private.auth_link(auth_id,user_id) VALUES(aid,uid);
END $$;
