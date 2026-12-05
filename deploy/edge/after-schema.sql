-- First-install only. Run with the generated Prisma schema in a fresh project.
-- The exposed API schema contains only explicitly granted RPCs; never expose public.
CREATE SCHEMA strawlabs_private;
CREATE SCHEMA strawlabs_edge;
REVOKE ALL ON SCHEMA strawlabs_private, strawlabs_edge FROM PUBLIC, anon, authenticated;
GRANT USAGE ON SCHEMA strawlabs_edge TO service_role;
-- Revoke client access to all original application tables (not unrelated extension tables).
DO $$ DECLARE t text; BEGIN
  FOREACH t IN ARRAY ARRAY['User','Session','Role','Permission','RolePermission','UserRole','Team','TeamMember','TeamInvitation','Competition','CompetitionOrganizer','CompetitionRegistration','CompetitionTeam','RegistrationEvent','Category','Challenge','ChallengeCategory','ChallengeTag','ChallengeAttachment','FlagConfiguration','Hint','HintUnlock','Submission','SubmissionDisputeCorrection','Solve','ScoreTransaction','Achievement','UserAchievement','Announcement','Notification','ContactInquiry','AccountModerationRecord','Report','AuditLog','PlatformSettings','SitePage'] LOOP
    EXECUTE format('REVOKE ALL ON TABLE public.%I FROM PUBLIC, anon, authenticated',t);
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY',t);
  END LOOP;
END $$;
CREATE TABLE strawlabs_private.auth_link (
  auth_id uuid PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  user_id text NOT NULL UNIQUE REFERENCES public."User"(id) ON DELETE CASCADE
);
CREATE TABLE strawlabs_private.login_bucket (
  bucket text PRIMARY KEY, expires_at timestamptz NOT NULL, attempts integer NOT NULL
);
ALTER TABLE strawlabs_private.auth_link ENABLE ROW LEVEL SECURITY;
ALTER TABLE strawlabs_private.login_bucket ENABLE ROW LEVEL SECURITY;
-- Fixed search paths; explicitly qualify every non-system object.
CREATE FUNCTION strawlabs_edge.health() RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path=pg_catalog AS $$
 SELECT jsonb_build_object('status','ok') FROM public."PlatformSettings" WHERE id='default';
$$;
CREATE FUNCTION strawlabs_edge.public_settings() RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path=pg_catalog AS $$
 SELECT jsonb_build_object('settings',jsonb_build_object('platformName',"platformName",'tagline',"tagline",'registrationEnabled',false,'registrationCodeRequired',"registrationCode" IS NOT NULL,'teamCreationEnabled',false,'maintenanceMode',"maintenanceMode",'maintenanceMessage',"maintenanceMessage",'contactFormEnabled',false,'scoreboardVisible',false,'challengesVisible',false,'scoreboardFreezeAt',"scoreboardFreezeAt")) FROM public."PlatformSettings" WHERE id='default';
$$;
CREATE FUNCTION strawlabs_edge.public_overview() RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path=pg_catalog AS $$
 SELECT jsonb_build_object('stats',jsonb_build_object('activeParticipants',(SELECT count(*) FROM public."User" WHERE "accountStatus"='ACTIVE' AND "deletedAt" IS NULL),'registeredTeams',(SELECT count(*) FROM public."Team" WHERE "deletedAt" IS NULL),'publishedChallenges',0,'openCompetitions',0),'upcomingCompetitions','[]'::jsonb,'featuredChallenges','[]'::jsonb);
$$;
-- Staging intentionally hides all competition/challenge content until visibility rules are ported.
CREATE FUNCTION strawlabs_edge.public_page(p_slug text) RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path=pg_catalog AS $$
 SELECT jsonb_build_object('page',jsonb_build_object('slug',slug,'title',title,'content',content,'updatedAt',"updatedAt")) FROM public."SitePage" WHERE slug=p_slug AND "isPublished";
$$;
CREATE FUNCTION strawlabs_edge.login_limit(p_ip text,p_identifier text) RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE n integer; m integer; expiry timestamptz:=clock_timestamp()+interval '15 minutes';
BEGIN
 IF p_ip !~ '^[a-f0-9]{64}$' OR p_identifier !~ '^[a-f0-9]{64}$' THEN RETURN false; END IF;
 INSERT INTO strawlabs_private.login_bucket AS b(bucket,expires_at,attempts) VALUES ('ip:'||p_ip,expiry,1)
 ON CONFLICT(bucket) DO UPDATE SET attempts=CASE WHEN b.expires_at<=clock_timestamp() THEN 1 ELSE least(b.attempts+1,1000000) END, expires_at=CASE WHEN b.expires_at<=clock_timestamp() THEN expiry ELSE b.expires_at END RETURNING attempts INTO n;
 IF n>30 THEN RETURN false; END IF;
 INSERT INTO strawlabs_private.login_bucket AS b(bucket,expires_at,attempts) VALUES ('id:'||p_identifier,expiry,1)
 ON CONFLICT(bucket) DO UPDATE SET attempts=CASE WHEN b.expires_at<=clock_timestamp() THEN 1 ELSE least(b.attempts+1,1000000) END, expires_at=CASE WHEN b.expires_at<=clock_timestamp() THEN expiry ELSE b.expires_at END RETURNING attempts INTO m;
 RETURN m<=10;
END $$;
CREATE FUNCTION strawlabs_edge.login_target(p_identifier text) RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path=pg_catalog AS $$
 SELECT jsonb_build_object('authId',l.auth_id,'email',a.email) FROM strawlabs_private.auth_link l JOIN public."User" u ON u.id=l.user_id JOIN auth.users a ON a.id=l.auth_id WHERE (u.username=p_identifier OR u.email=lower(p_identifier)) AND u."accountStatus"='ACTIVE' AND u."deletedAt" IS NULL AND a.email_confirmed_at IS NOT NULL AND lower(a.email)=lower(u.email) LIMIT 1;
$$;
CREATE FUNCTION strawlabs_private.session_data(p_hash text) RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path=pg_catalog AS $$
 SELECT jsonb_build_object('user',jsonb_build_object('id',u.id,'username',u.username,'displayName',u."displayName",'email',u.email,'roles',coalesce((SELECT jsonb_agg(r.name ORDER BY r.name) FROM public."UserRole" ur JOIN public."Role" r ON r.id=ur."roleId" WHERE ur."userId"=u.id),'[]'::jsonb),'permissions',coalesce((SELECT jsonb_agg(DISTINCT p.key) FROM public."UserRole" ur JOIN public."RolePermission" rp ON rp."roleId"=ur."roleId" JOIN public."Permission" p ON p.id=rp."permissionId" WHERE ur."userId"=u.id),'[]'::jsonb)),'csrfToken',s."csrfSecret")
 FROM public."Session" s JOIN public."User" u ON u.id=s."userId" JOIN strawlabs_private.auth_link l ON l.user_id=u.id JOIN auth.users a ON a.id=l.auth_id
 WHERE s."tokenHash"=p_hash AND s."revokedAt" IS NULL AND s."expiresAt">timezone('UTC',now()) AND s."lastActiveAt">timezone('UTC',now())-interval '2 hours' AND u."accountStatus"='ACTIVE' AND u."deletedAt" IS NULL AND a.email_confirmed_at IS NOT NULL AND lower(a.email)=lower(u.email);
$$;
CREATE FUNCTION strawlabs_edge.session_get(p_hash text) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE result jsonb; BEGIN
 result:=strawlabs_private.session_data(p_hash); IF result IS NULL THEN RETURN NULL; END IF;
 UPDATE public."Session" SET "lastActiveAt"=timezone('UTC',now()) WHERE "tokenHash"=p_hash AND "revokedAt" IS NULL AND "lastActiveAt"<timezone('UTC',now())-interval '1 minute'; RETURN result;
END $$;
CREATE FUNCTION strawlabs_edge.session_create(p_auth_id uuid,p_hash text,p_csrf text) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE uid text; BEGIN
 IF p_hash !~ '^[a-f0-9]{64}$' OR p_csrf !~ '^[a-f0-9]{64}$' THEN RETURN NULL; END IF;
 SELECT u.id INTO uid FROM strawlabs_private.auth_link l JOIN public."User" u ON u.id=l.user_id JOIN auth.users a ON a.id=l.auth_id WHERE l.auth_id=p_auth_id AND u."accountStatus"='ACTIVE' AND u."deletedAt" IS NULL AND a.email_confirmed_at IS NOT NULL AND lower(a.email)=lower(u.email);
 IF uid IS NULL THEN RETURN NULL; END IF;
 INSERT INTO public."Session"(id,"userId","tokenHash","csrfSecret","expiresAt") VALUES ('c'||substr(replace(gen_random_uuid()::text,'-',''),1,24),uid,p_hash,p_csrf,timezone('UTC',now())+interval '24 hours');
 UPDATE public."User" SET "lastLoginAt"=timezone('UTC',now()),"updatedAt"=timezone('UTC',now()) WHERE id=uid;
 INSERT INTO public."AuditLog"(id,"actorId",category,action,"entityType","entityId") VALUES ('c'||substr(replace(gen_random_uuid()::text,'-',''),1,24),uid,'AUTH','AUTH_LOGIN_SUCCESS','User',uid);
 RETURN strawlabs_private.session_data(p_hash);
END $$;
CREATE FUNCTION strawlabs_edge.session_revoke(p_hash text) RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE uid text; sid text; BEGIN
 UPDATE public."Session" SET "revokedAt"=timezone('UTC',now()) WHERE "tokenHash"=p_hash AND "revokedAt" IS NULL RETURNING "userId",id INTO uid,sid;
 IF uid IS NOT NULL THEN INSERT INTO public."AuditLog"(id,"actorId",category,action,"entityType","entityId") VALUES ('c'||substr(replace(gen_random_uuid()::text,'-',''),1,24),uid,'AUTH','AUTH_LOGOUT','Session',sid); END IF; RETURN true;
END $$;
CREATE FUNCTION strawlabs_edge.dashboard(p_hash text) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE s jsonb; uid text; BEGIN
 s:=strawlabs_edge.session_get(p_hash); IF s IS NULL THEN RETURN NULL; END IF; uid:=s->'user'->>'id';
 IF EXISTS (SELECT 1 FROM public."PlatformSettings" WHERE id='default' AND "maintenanceMode") AND NOT (s->'user'->'permissions' ? 'platform:settings:manage') THEN RETURN NULL; END IF;
 RETURN jsonb_build_object('totalPoints',(SELECT coalesce(sum("deltaPoints"),0) FROM public."ScoreTransaction" WHERE "userId"=uid),'solvedChallenges',(SELECT count(*) FROM public."Solve" WHERE "userId"=uid),'unreadNotifications',(SELECT count(*) FROM public."Notification" WHERE "userId"=uid AND NOT "isRead"),'team',(SELECT jsonb_build_object('id',t.id,'name',t.name,'slug',t.slug,'role',tm.role,'memberCount',(SELECT count(*) FROM public."TeamMember" WHERE "teamId"=t.id)) FROM public."TeamMember" tm JOIN public."Team" t ON t.id=tm."teamId" WHERE tm."userId"=uid AND t."deletedAt" IS NULL ORDER BY tm."joinedAt" LIMIT 1),'registeredCompetitions',coalesce((SELECT jsonb_agg(to_jsonb(x)) FROM (SELECT c.id,c.slug,c.title,c.status,c."startsAt",c."endsAt" FROM public."CompetitionRegistration" r JOIN public."Competition" c ON c.id=r."competitionId" WHERE r."userId"=uid AND r.status='CONFIRMED' ORDER BY r."registeredAt" DESC LIMIT 5)x),'[]'::jsonb),'recentActivity',coalesce((SELECT jsonb_agg(to_jsonb(x)) FROM (SELECT v.id,c.slug AS "challengeSlug",c.title AS "challengeTitle",v."pointsAwarded",v."isFirstBlood",v."solvedAt" FROM public."Solve" v JOIN public."Challenge" c ON c.id=v."challengeId" WHERE v."userId"=uid ORDER BY v."solvedAt" DESC LIMIT 5)x),'[]'::jsonb));
END $$;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA strawlabs_private,strawlabs_edge FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA strawlabs_edge TO service_role;
-- Keep future functions private by default.
ALTER DEFAULT PRIVILEGES IN SCHEMA strawlabs_edge REVOKE EXECUTE ON FUNCTIONS FROM PUBLIC;
ALTER DEFAULT PRIVILEGES IN SCHEMA strawlabs_private REVOKE EXECUTE ON FUNCTIONS FROM PUBLIC;
