-- OWNER ONLY: use the Auth UUID of a separate account you personally created.
-- Registration has no email ownership verification; never select by email alone.
DO $$
DECLARE aid uuid := 'REPLACE_WITH_YOUR_OWN_AUTH_USER_UUID'; uid text; rid text;
BEGIN
 PERFORM pg_advisory_xact_lock(77131003);
 SELECT u.id INTO uid FROM strawlabs_private.auth_link l JOIN public."User" u ON u.id=l.user_id JOIN auth.users a ON a.id=l.auth_id WHERE l.auth_id=aid AND a.email_confirmed_at IS NOT NULL AND u."accountStatus"='ACTIVE' AND u."deletedAt" IS NULL AND lower(a.email)=lower(u.email);
 IF uid IS NULL THEN RAISE EXCEPTION 'No active linked account found'; END IF;
 SELECT id INTO rid FROM public."Role" WHERE name='SUPER_ADMIN';
 IF rid IS NULL THEN RAISE EXCEPTION 'Super administrator role not found'; END IF;
 IF EXISTS(SELECT 1 FROM public."UserRole" WHERE "roleId"=rid AND "userId"<>uid) THEN RAISE EXCEPTION 'Another super administrator already exists. Stop and review.'; END IF;
 INSERT INTO public."UserRole"("userId","roleId") VALUES(uid,rid) ON CONFLICT DO NOTHING;
 UPDATE public."Session" SET "revokedAt"=timezone('UTC',now()) WHERE "userId"=uid AND "revokedAt" IS NULL;
 PERFORM strawlabs_private.admin_audit(NULL,'USER_ADMIN','SUPER_ADMIN_BOOTSTRAPPED','User',uid);
END $$;
