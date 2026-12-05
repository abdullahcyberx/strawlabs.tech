BEGIN;
CREATE TABLE IF NOT EXISTS strawlabs_private.edge_attachment (
 id text PRIMARY KEY, challenge_id text NOT NULL REFERENCES public."Challenge"(id) ON DELETE CASCADE,
 owner_id text NOT NULL REFERENCES public."User"(id), storage_key text UNIQUE NOT NULL,
 original_name text NOT NULL, size_bytes integer NOT NULL CHECK(size_bytes BETWEEN 1 AND 2097152),
 sha256 text NOT NULL CHECK(sha256 ~ '^[a-f0-9]{64}$'),
 committed boolean NOT NULL DEFAULT false, created_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE strawlabs_private.edge_attachment ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON strawlabs_private.edge_attachment FROM PUBLIC,anon,authenticated;
-- Admin RPCs operate on original tables. No raw table grants to API clients.
CREATE OR REPLACE FUNCTION strawlabs_private.admin_roles(p_id text) RETURNS jsonb LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT coalesce(jsonb_agg(r.name ORDER BY r.name),'[]'::jsonb) FROM public."UserRole" ur JOIN public."Role" r ON r.id=ur."roleId" WHERE ur."userId"=p_id;
$$;
CREATE OR REPLACE FUNCTION strawlabs_private.admin_challenge_item(p_id text) RETURNS jsonb LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT to_jsonb(c)||jsonb_build_object('hasFlag',f.id IS NOT NULL,'flagType',f."flagType",'categories',coalesce((SELECT jsonb_agg(jsonb_build_object('id',a.id,'name',a.name,'slug',a.slug)) FROM public."ChallengeCategory" cc JOIN public."Category" a ON a.id=cc."categoryId" WHERE cc."challengeId"=c.id),'[]'::jsonb),'tags',coalesce((SELECT jsonb_agg(t.tag ORDER BY t.tag) FROM public."ChallengeTag" t WHERE t."challengeId"=c.id),'[]'::jsonb)) FROM public."Challenge" c LEFT JOIN public."FlagConfiguration" f ON f."challengeId"=c.id WHERE c.id=p_id;
$$;
CREATE OR REPLACE FUNCTION strawlabs_private.admin_user_item(p_id text) RETURNS jsonb LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT jsonb_build_object('id',u.id,'username',u.username,'displayName',u."displayName",'email',u.email,'country',u.country,'accountStatus',u."accountStatus",'suspendedUntil',u."suspendedUntil",'lastLoginAt',u."lastLoginAt",'createdAt',u."createdAt",'roles',strawlabs_private.admin_roles(u.id),'solveCount',(SELECT count(*) FROM public."Solve" v WHERE v."userId"=u.id)) FROM public."User" u WHERE u.id=p_id AND u."deletedAt" IS NULL;
$$;
CREATE OR REPLACE FUNCTION strawlabs_private.admin_audit(p_actor text,p_category text,p_action text,p_type text,p_id text) RETURNS void LANGUAGE sql SET search_path=pg_catalog AS $$
 INSERT INTO public."AuditLog"(id,"actorId",category,action,"entityType","entityId") VALUES(strawlabs_private.new_id(),p_actor,p_category,p_action,p_type,p_id);
$$;
CREATE OR REPLACE FUNCTION strawlabs_private.admin_audit_item(p_id text) RETURNS jsonb LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT jsonb_build_object('id',a.id,'category',a.category,'action',a.action,'entityType',a."entityType",'entityId',a."entityId",'actorRole',a."actorRole",'createdAt',a."createdAt",'actor',CASE WHEN u.id IS NULL THEN NULL ELSE jsonb_build_object('id',u.id,'username',u.username,'displayName',u."displayName") END,'previousValues',NULL,'newValues',NULL,'metadata',NULL,'correlationId',a."correlationId",'ipAddress',NULL) FROM public."AuditLog" a LEFT JOIN public."User" u ON u.id=a."actorId" WHERE a.id=p_id;
$$;
-- This deliberately supports only standalone practice challenges; competition and dynamic flag writes are refused.
CREATE OR REPLACE FUNCTION strawlabs_edge.admin_challenge(p_hash text,p_csrf text,p_op text,p_id text,p_data jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE s jsonb; perms jsonb; roles jsonb; uid text; admin boolean; c public."Challenge"%ROWTYPE; flagtype text; digest text; pts integer; minpts integer; decay integer; bonus integer; attempts integer; mode text; diff text; target text; cid text; item jsonb; visible boolean; has_history boolean; n integer;
BEGIN
 IF p_op NOT IN ('list','get','create','edit','transition','delete','flag') THEN RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','Unsupported challenge operation.'); END IF;
 IF p_op NOT IN ('list','get') THEN PERFORM pg_advisory_xact_lock(77131003); END IF;
 s:=strawlabs_private.session_data(p_hash); IF s IS NULL THEN RETURN strawlabs_private.problem(401,'UNAUTHORIZED','Login required.'); END IF;
 uid:=s->'user'->>'id'; perms:=s->'user'->'permissions'; roles:=s->'user'->'roles'; admin:=roles ?| ARRAY['SUPER_ADMIN','PLATFORM_ADMIN'];
 IF NOT (perms ? (CASE p_op WHEN 'list' THEN 'challenge:create' WHEN 'create' THEN 'challenge:create' WHEN 'transition' THEN 'challenge:publish' WHEN 'flag' THEN 'challenge:flag:configure' ELSE 'challenge:edit' END)) THEN RETURN strawlabs_private.problem(403,'FORBIDDEN','Challenge permission required.'); END IF;
 IF p_op NOT IN ('list','get') AND NOT strawlabs_private.digest_equal(s->>'csrfToken',p_csrf) THEN RETURN strawlabs_private.problem(403,'CSRF_INVALID','Invalid CSRF token.'); END IF;
 IF p_op='list' THEN RETURN jsonb_build_object('challenges',coalesce((SELECT jsonb_agg(strawlabs_private.admin_challenge_item(q.id) ORDER BY q."createdAt" DESC,q.id) FROM (SELECT x.id,x."createdAt" FROM public."Challenge" x WHERE x."competitionId" IS NULL AND (admin OR (roles ? 'CHALLENGE_AUTHOR' AND (x."authorId"=uid OR x."createdById"=uid))) ORDER BY x."createdAt" DESC,x.id LIMIT 200) q),'[]'::jsonb)); END IF;
 IF p_op<>'create' THEN
  SELECT * INTO c FROM public."Challenge" WHERE id=p_id FOR UPDATE;
  IF NOT FOUND OR c."competitionId" IS NOT NULL THEN RETURN strawlabs_private.problem(404,'NOT_FOUND','Practice challenge not found.'); END IF;
  IF NOT (admin OR (roles ? 'CHALLENGE_AUTHOR' AND (c."authorId"=uid OR c."createdById"=uid))) THEN RETURN strawlabs_private.problem(403,'FORBIDDEN','Challenge ownership required.'); END IF;
  IF p_op='get' THEN RETURN jsonb_build_object('challenge',strawlabs_private.admin_challenge_item(c.id)); END IF;
  has_history:=EXISTS(SELECT 1 FROM public."Submission" v WHERE v."challengeId"=c.id) OR EXISTS(SELECT 1 FROM public."Solve" v WHERE v."challengeId"=c.id) OR EXISTS(SELECT 1 FROM public."HintUnlock" hu JOIN public."Hint" h ON h.id=hu."hintId" WHERE h."challengeId"=c.id);
 END IF;
 IF p_op='delete' THEN
  IF has_history OR EXISTS(SELECT 1 FROM strawlabs_private.edge_attachment WHERE challenge_id=c.id) OR EXISTS(SELECT 1 FROM public."Hint" WHERE "challengeId"=c.id) OR EXISTS(SELECT 1 FROM public."ChallengeAttachment" WHERE "challengeId"=c.id) THEN RETURN strawlabs_private.problem(409,'CHALLENGE_HAS_HISTORY','Archive challenges with history or attachments instead.'); END IF;
  DELETE FROM public."Challenge" WHERE id=c.id; PERFORM strawlabs_private.admin_audit(uid,'CHALLENGE','CHALLENGE_DELETED','Challenge',c.id); RETURN jsonb_build_object('deleted',true);
 END IF;
 IF p_op='transition' THEN
  target:=p_data->>'targetStatus';
  IF NOT coalesce((c.status='DRAFT' AND target IN ('TESTING','PUBLISHED','ARCHIVED')) OR (c.status='TESTING' AND target IN ('DRAFT','PUBLISHED','ARCHIVED')) OR (c.status='PUBLISHED' AND target IN ('TESTING','ARCHIVED')) OR (c.status='ARCHIVED' AND target IN ('DRAFT','TESTING')),false) THEN RETURN strawlabs_private.problem(400,'INVALID_TRANSITION','Invalid challenge transition.'); END IF;
  IF target='PUBLISHED' AND (NOT EXISTS(SELECT 1 FROM public."FlagConfiguration" f WHERE f."challengeId"=c.id AND f."flagType" IN ('STATIC_EXACT','STATIC_CASE_INSENSITIVE') AND f."flagDigest" ~ '^[a-f0-9]{64}$') OR EXISTS(SELECT 1 FROM public."Hint" h WHERE h."challengeId"=c.id AND (c."scoringMode"<>'STATIC' OR c."allowNegativeScore" OR h."costPoints"<0)) OR EXISTS(SELECT 1 FROM public."ChallengeAttachment" a WHERE a."challengeId"=c.id AND NOT EXISTS(SELECT 1 FROM strawlabs_private.edge_attachment e WHERE e.id=a.id AND e.committed AND e.challenge_id=c.id AND e.storage_key=a."storageKey"))) THEN RETURN strawlabs_private.problem(400,'FLAG_REQUIRED_BEFORE_PUBLISH','Supported static flag and migrated attachments/hints required.'); END IF;
  UPDATE public."Challenge" SET status=target,"isVisible"=(target='PUBLISHED'),"updatedAt"=timezone('UTC',now()) WHERE id=c.id;
  IF target='PUBLISHED' THEN INSERT INTO strawlabs_private.practice_enabled VALUES(c.id) ON CONFLICT DO NOTHING; END IF;
  PERFORM strawlabs_private.admin_audit(uid,'CHALLENGE','CHALLENGE_TRANSITIONED','Challenge',c.id); RETURN jsonb_build_object('challenge',strawlabs_private.admin_challenge_item(c.id));
 END IF;
 IF p_op='flag' THEN
  IF has_history OR c.status='PUBLISHED' THEN RETURN strawlabs_private.problem(409,'FLAG_LOCKED','Flags cannot change after publication or submissions.'); END IF;
  flagtype:=p_data->>'flagType'; digest:=p_data->>'digest';
  IF NOT coalesce(flagtype IN ('STATIC_EXACT','STATIC_CASE_INSENSITIVE') AND digest ~ '^[a-f0-9]{64}$',false) THEN RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','Invalid static flag configuration.'); END IF;
  INSERT INTO public."FlagConfiguration"(id,"challengeId","flagType","flagDigest","updatedAt") VALUES(strawlabs_private.new_id(),c.id,flagtype,digest,timezone('UTC',now())) ON CONFLICT("challengeId") DO UPDATE SET "flagType"=excluded."flagType","flagDigest"=excluded."flagDigest","encryptedFlag"=NULL,"dynamicPattern"=NULL,"updatedAt"=excluded."updatedAt";
  PERFORM strawlabs_private.admin_audit(uid,'CHALLENGE','FLAG_CONFIGURED','Challenge',c.id); RETURN jsonb_build_object('challenge',strawlabs_private.admin_challenge_item(c.id));
 END IF;
 IF p_op='create' AND NOT (admin OR roles ? 'CHALLENGE_AUTHOR') THEN RETURN strawlabs_private.problem(403,'FORBIDDEN','Practice challenge author permission required.'); END IF;
 IF jsonb_typeof(p_data) IS DISTINCT FROM 'object' OR EXISTS(SELECT 1 FROM jsonb_object_keys(p_data) k WHERE k NOT IN ('slug','title','description','connectionInfo','difficulty','points','initialPoints','minPoints','decayRate','scoringMode','firstBloodBonus','maxAttempts','isVisible','categoryIds','tags','flagType','digest')) THEN RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','Unsupported challenge fields.'); END IF;
 IF p_op='edit' AND (p_data ?| ARRAY['flagType','digest'] OR ((has_history OR c.status='PUBLISHED') AND p_data ?| ARRAY['points','initialPoints','minPoints','decayRate','scoringMode','firstBloodBonus','maxAttempts','slug'])) THEN RETURN strawlabs_private.problem(409,'CHALLENGE_LOCKED','Use flag configuration separately; scoring cannot change after submissions.'); END IF;
 IF p_op='create' OR p_data ? 'slug' THEN IF NOT coalesce((p_data->>'slug') ~ '^[a-z0-9][a-z0-9-]{1,62}[a-z0-9]$',false) THEN RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','Invalid slug.'); END IF; END IF;
 IF p_op='create' OR p_data ? 'title' THEN IF NOT coalesce(length(trim(p_data->>'title')) BETWEEN 3 AND 120,false) THEN RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','Invalid title.'); END IF; END IF;
 IF p_op='create' OR p_data ? 'description' THEN IF NOT coalesce(length(trim(p_data->>'description')) BETWEEN 1 AND 16000,false) THEN RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','Invalid description.'); END IF; END IF;
 IF length(p_data->>'connectionInfo')>2000 OR (p_data ? 'isVisible' AND jsonb_typeof(p_data->'isVisible') IS DISTINCT FROM 'boolean') THEN RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','Invalid visibility or connection information.'); END IF;
 diff:=coalesce(p_data->>'difficulty',c.difficulty,'EASY'); mode:=coalesce(p_data->>'scoringMode',c."scoringMode",'STATIC');
 IF p_op='edit' AND mode<>'STATIC' AND EXISTS(SELECT 1 FROM public."Hint" WHERE "challengeId"=c.id) THEN RETURN strawlabs_private.problem(400,'HINT_SCORING_UNSUPPORTED','Hints currently require static scoring.'); END IF;
 IF diff NOT IN ('BEGINNER','EASY','MEDIUM','HARD','EXPERT') OR mode NOT IN ('STATIC','DYNAMIC') THEN RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','Invalid difficulty or scoring mode.'); END IF;
 IF EXISTS(SELECT 1 FROM jsonb_each(p_data) j WHERE j.key IN ('points','initialPoints','minPoints','decayRate','firstBloodBonus','maxAttempts') AND (jsonb_typeof(j.value)<>'number' OR j.value::text !~ '^[0-9]{1,6}$')) THEN RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','Invalid numeric fields.'); END IF;
 pts:=coalesce((p_data->>'points')::integer,c.points,100); minpts:=coalesce((p_data->>'minPoints')::integer,c."minPoints",least(50,pts)); decay:=coalesce((p_data->>'decayRate')::integer,c."decayRate",20); bonus:=coalesce((p_data->>'firstBloodBonus')::integer,c."firstBloodBonus",0); attempts:=coalesce((p_data->>'maxAttempts')::integer,c."maxAttempts",0); n:=coalesce((p_data->>'initialPoints')::integer,c."initialPoints",pts);
 IF pts NOT BETWEEN 1 AND 100000 OR n NOT BETWEEN 1 AND 100000 OR minpts NOT BETWEEN 0 AND n OR pts>n OR decay NOT BETWEEN 1 AND 100000 OR bonus NOT BETWEEN 0 AND 100000 OR attempts NOT BETWEEN 0 AND 10000 OR (mode='STATIC' AND n<>pts) THEN RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','Invalid scoring settings.'); END IF;
 IF p_data ? 'categoryIds' THEN
  IF jsonb_typeof(p_data->'categoryIds') IS DISTINCT FROM 'array' THEN RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','Invalid categories.'); END IF;
  IF jsonb_array_length(p_data->'categoryIds')>10 OR EXISTS(SELECT 1 FROM jsonb_array_elements_text(p_data->'categoryIds') a WHERE NOT EXISTS(SELECT 1 FROM public."Category" k WHERE k.id=a)) THEN RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','Unknown or too many categories.'); END IF;
 END IF;
 IF p_data ? 'tags' THEN
  IF jsonb_typeof(p_data->'tags') IS DISTINCT FROM 'array' THEN RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','Invalid tags.'); END IF;
  IF jsonb_array_length(p_data->'tags')>20 OR EXISTS(SELECT 1 FROM jsonb_array_elements_text(p_data->'tags') a WHERE a IS NULL OR length(trim(a)) NOT BETWEEN 1 AND 32) THEN RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','Invalid tags.'); END IF;
 END IF;
 IF p_data ? 'flagType' OR p_data ? 'digest' THEN
  flagtype:=p_data->>'flagType';digest:=p_data->>'digest';
  IF NOT (perms ? 'challenge:flag:configure') THEN RETURN strawlabs_private.problem(403,'FORBIDDEN','Flag configuration permission required.'); END IF;
  IF NOT coalesce(flagtype IN ('STATIC_EXACT','STATIC_CASE_INSENSITIVE') AND digest ~ '^[a-f0-9]{64}$',false) THEN RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','Invalid static flag.'); END IF;
 END IF;
 IF p_op='create' THEN
  cid:=strawlabs_private.new_id(); INSERT INTO public."Challenge"(id,slug,title,description,"connectionInfo",difficulty,"scoringMode",points,"initialPoints","minPoints","decayRate","firstBloodBonus","maxAttempts","authorId","createdById","updatedAt") VALUES(cid,p_data->>'slug',trim(p_data->>'title'),p_data->>'description',p_data->>'connectionInfo',diff,mode,pts,n,minpts,decay,bonus,attempts,uid,uid,timezone('UTC',now()));
  IF digest IS NOT NULL THEN INSERT INTO public."FlagConfiguration"(id,"challengeId","flagType","flagDigest","updatedAt") VALUES(strawlabs_private.new_id(),cid,flagtype,digest,timezone('UTC',now())); END IF;
 ELSE
  cid:=c.id; visible:=coalesce((p_data->>'isVisible')::boolean,c."isVisible");
  IF visible AND c.status<>'PUBLISHED' THEN RETURN strawlabs_private.problem(400,'INVALID_TRANSITION','Publish the challenge first.'); END IF;
  UPDATE public."Challenge" SET slug=coalesce(p_data->>'slug',c.slug),title=coalesce(p_data->>'title',c.title),description=coalesce(p_data->>'description',c.description),"connectionInfo"=CASE WHEN p_data ? 'connectionInfo' THEN p_data->>'connectionInfo' ELSE c."connectionInfo" END,difficulty=diff,"scoringMode"=mode,points=pts,"initialPoints"=n,"minPoints"=minpts,"decayRate"=decay,"firstBloodBonus"=bonus,"maxAttempts"=attempts,"isVisible"=visible,"updatedAt"=timezone('UTC',now()) WHERE id=cid;
 END IF;
 IF p_data ? 'categoryIds' THEN DELETE FROM public."ChallengeCategory" WHERE "challengeId"=cid; INSERT INTO public."ChallengeCategory"("challengeId","categoryId") SELECT DISTINCT cid,a FROM jsonb_array_elements_text(p_data->'categoryIds') a; END IF;
 IF p_data ? 'tags' THEN DELETE FROM public."ChallengeTag" WHERE "challengeId"=cid; INSERT INTO public."ChallengeTag"(id,"challengeId",tag) SELECT strawlabs_private.new_id(),cid,a.tag FROM (SELECT DISTINCT lower(trim(v)) tag FROM jsonb_array_elements_text(p_data->'tags') v)a; END IF;
 PERFORM strawlabs_private.admin_audit(uid,'CHALLENGE',CASE WHEN p_op='create' THEN 'CHALLENGE_CREATED' ELSE 'CHALLENGE_UPDATED' END,'Challenge',cid);
 RETURN jsonb_build_object('challenge',strawlabs_private.admin_challenge_item(cid));
EXCEPTION WHEN unique_violation THEN RETURN strawlabs_private.problem(409,'DUPLICATE','Challenge slug or related record already exists.');
END $$;
CREATE OR REPLACE FUNCTION strawlabs_edge.admin_users(p_hash text,p_csrf text,p_op text,p_id text,p_data jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE s jsonb; uid text; perms jsonb; roles jsonb; target_roles jsonb; u public."User"%ROWTYPE; rn text; rid text; reason text; ns text; expiry timestamp; item jsonb; items jsonb; n bigint; pg integer; lim integer;
BEGIN
 IF p_op NOT IN ('list','get','assign','revoke','suspend','ban','restore') THEN RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','Unsupported user operation.'); END IF;
 IF p_op NOT IN ('list','get') THEN PERFORM pg_advisory_xact_lock(77131003); END IF;
 s:=strawlabs_private.session_data(p_hash); IF s IS NULL THEN RETURN strawlabs_private.problem(401,'UNAUTHORIZED','Login required.'); END IF;
 uid:=s->'user'->>'id';perms:=s->'user'->'permissions';roles:=s->'user'->'roles';
 IF NOT (perms ? 'user:manage') THEN RETURN strawlabs_private.problem(403,'FORBIDDEN','User management permission required.'); END IF;
 IF p_op NOT IN ('list','get') AND NOT strawlabs_private.digest_equal(s->>'csrfToken',p_csrf) THEN RETURN strawlabs_private.problem(403,'CSRF_INVALID','Invalid CSRF token.'); END IF;
 IF p_op='list' THEN
  pg:=coalesce((p_data->>'page')::int,1);lim:=coalesce((p_data->>'limit')::int,20);
  IF pg NOT BETWEEN 1 AND 10000 OR lim NOT BETWEEN 1 AND 50 THEN RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','Invalid pagination.'); END IF;
  WITH matches AS MATERIALIZED (SELECT x.id,x."createdAt" FROM public."User" x WHERE x."deletedAt" IS NULL AND (coalesce(p_data->>'search','')='' OR x.id=p_data->>'search' OR strpos(lower(x.username),lower(p_data->>'search'))>0 OR strpos(lower(x.email),lower(p_data->>'search'))>0) AND (coalesce(p_data->>'status','')='' OR x."accountStatus"=p_data->>'status') AND (coalesce(p_data->>'role','')='' OR strawlabs_private.admin_roles(x.id) ? (p_data->>'role'))), paged AS (SELECT * FROM matches ORDER BY "createdAt" DESC,id LIMIT lim OFFSET (pg-1)*lim)
  SELECT (SELECT count(*) FROM matches),coalesce(jsonb_agg(strawlabs_private.admin_user_item(q.id) ORDER BY q."createdAt" DESC,q.id),'[]'::jsonb) INTO n,items FROM paged q;
  RETURN jsonb_build_object('users',items,'pagination',jsonb_build_object('page',pg,'limit',lim,'total',n,'totalPages',greatest(1,ceil(n::numeric/lim))));
 END IF;
 SELECT * INTO u FROM public."User" WHERE id=p_id AND "deletedAt" IS NULL FOR UPDATE;
 IF NOT FOUND THEN RETURN strawlabs_private.problem(404,'NOT_FOUND','User not found.'); END IF;
 IF p_op='get' THEN
  item:=strawlabs_private.admin_user_item(u.id)||jsonb_build_object('activeSessionCount',(SELECT count(*) FROM public."Session" x WHERE x."userId"=u.id AND x."revokedAt" IS NULL AND x."expiresAt">timezone('UTC',now()) AND x."lastActiveAt">timezone('UTC',now())-interval '2 hours'),'totalPoints',(SELECT coalesce(sum("deltaPoints"),0) FROM public."ScoreTransaction" WHERE "userId"=u.id),'teams',coalesce((SELECT jsonb_agg(jsonb_build_object('id',t.id,'name',t.name,'memberRole',tm.role)) FROM public."TeamMember" tm JOIN public."Team" t ON t.id=tm."teamId" WHERE tm."userId"=u.id),'[]'::jsonb),'competitions',coalesce((SELECT jsonb_agg(jsonb_build_object('registrationId',r.id,'status',r.status,'competition',jsonb_build_object('title',c.title))) FROM public."CompetitionRegistration" r JOIN public."Competition" c ON c.id=r."competitionId" WHERE r."userId"=u.id),'[]'::jsonb),'moderationHistory',coalesce((SELECT jsonb_agg(to_jsonb(q) ORDER BY q."createdAt" DESC) FROM (SELECT r.id,r.action,r."previousStatus",r."newStatus",r.reason,r."createdAt",CASE WHEN a.id IS NULL THEN NULL ELSE jsonb_build_object('username',a.username) END actor FROM public."AccountModerationRecord" r LEFT JOIN public."User" a ON a.id=r."actorId" WHERE r."userId"=u.id ORDER BY r."createdAt" DESC LIMIT 50) q),'[]'::jsonb));
  RETURN jsonb_build_object('user',item);
 END IF;
 target_roles:=strawlabs_private.admin_roles(u.id);
 -- Super-admin grants and account lifecycle are intentionally protected from remote mutation.
 IF u.id=uid OR target_roles ? 'SUPER_ADMIN' OR (target_roles ? 'PLATFORM_ADMIN' AND NOT (roles ? 'SUPER_ADMIN')) THEN RETURN strawlabs_private.problem(403,'PROTECTED_ACCOUNT','Cannot modify this protected account.'); END IF;
 IF p_op IN ('assign','revoke') THEN
  IF NOT (perms ? 'admin:roles:assign' AND roles ? 'SUPER_ADMIN') THEN RETURN strawlabs_private.problem(403,'FORBIDDEN','Super administrator required.'); END IF;
  rn:=p_data->>'roleName'; SELECT id INTO rid FROM public."Role" WHERE name=rn AND name NOT IN ('SUPER_ADMIN','PARTICIPANT');
  IF rid IS NULL THEN RETURN strawlabs_private.problem(400,'PROTECTED_ROLE','Super administrator and base participant roles are managed outside this API.'); END IF;
  IF p_op='assign' THEN INSERT INTO public."UserRole"("userId","roleId","assignedBy") VALUES(u.id,rid,uid) ON CONFLICT DO NOTHING; ELSE DELETE FROM public."UserRole" WHERE "userId"=u.id AND "roleId"=rid; END IF;
  UPDATE public."Session" SET "revokedAt"=timezone('UTC',now()) WHERE "userId"=u.id AND "revokedAt" IS NULL;
  INSERT INTO public."AuditLog"(id,"actorId",category,action,"entityType","entityId",metadata) VALUES(strawlabs_private.new_id(),uid,'USER_ADMIN',CASE WHEN p_op='assign' THEN 'ROLE_ASSIGNED' ELSE 'ROLE_REVOKED' END,'User',u.id,jsonb_build_object('role',rn)::text);
  RETURN jsonb_build_object('user',strawlabs_private.admin_user_item(u.id));
 END IF;
 reason:=trim(p_data->>'reason'); IF NOT coalesce(length(reason) BETWEEN 3 AND 500,false) THEN RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','A reason of 3 to 500 characters is required.'); END IF;
 -- Timed suspension requires the later scheduler migration; reject rather than silently ignoring the expiry.
 IF p_op='suspend' AND p_data->>'expiresAt' IS NOT NULL THEN RETURN strawlabs_private.problem(400,'TIMED_SUSPENSION_UNAVAILABLE','Use an indefinite suspension and restore manually.'); END IF;
 ns:=CASE p_op WHEN 'suspend' THEN 'SUSPENDED' WHEN 'ban' THEN 'BANNED' ELSE 'ACTIVE' END;
 IF u."accountStatus"=ns THEN RETURN strawlabs_private.problem(409,'NO_CHANGE','Account already has this status.'); END IF;
 UPDATE public."User" SET "accountStatus"=ns,"suspendedUntil"=NULL,"updatedAt"=timezone('UTC',now()),version=version+1 WHERE id=u.id;
 UPDATE public."Session" SET "revokedAt"=timezone('UTC',now()) WHERE "userId"=u.id AND "revokedAt" IS NULL;
 INSERT INTO public."AccountModerationRecord"(id,"userId",action,"previousStatus","newStatus",reason,"actorId") VALUES(strawlabs_private.new_id(),u.id,CASE p_op WHEN 'restore' THEN 'RESTORED' ELSE ns END,u."accountStatus",ns,reason,uid);
 PERFORM strawlabs_private.admin_audit(uid,'USER_ADMIN','ACCOUNT_'||ns,'User',u.id);
 RETURN jsonb_build_object('user',strawlabs_private.admin_user_item(u.id));
END $$;
CREATE OR REPLACE FUNCTION strawlabs_edge.admin_overview(p_hash text) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE s jsonb; metrics jsonb; solves jsonb; regs jsonb; audits jsonb; reports jsonb;
BEGIN
 s:=strawlabs_private.session_data(p_hash); IF s IS NULL THEN RETURN strawlabs_private.problem(401,'UNAUTHORIZED','Login required.'); END IF;
 IF NOT (s->'user'->'permissions' ?& ARRAY['audit:logs:read','user:manage']) THEN RETURN strawlabs_private.problem(403,'FORBIDDEN','Admin permissions required.'); END IF;
 SELECT jsonb_build_object('users',jsonb_build_object('total',count(*),'active',count(*) FILTER(WHERE "accountStatus"='ACTIVE'),'suspended',count(*) FILTER(WHERE "accountStatus"='SUSPENDED'),'banned',count(*) FILTER(WHERE "accountStatus"='BANNED')),'teams',jsonb_build_object('total',(SELECT count(*) FROM public."Team" WHERE "deletedAt" IS NULL)),'competitions',jsonb_build_object('total',(SELECT count(*) FROM public."Competition"),'live',(SELECT count(*) FROM public."Competition" WHERE status='LIVE')),'challenges',(SELECT jsonb_build_object('total',count(*),'published',count(*) FILTER(WHERE status='PUBLISHED' AND "isVisible")) FROM public."Challenge"),'submissions',(SELECT jsonb_build_object('total',count(*),'valid',count(*) FILTER(WHERE "isCorrect"),'failed',count(*) FILTER(WHERE NOT "isCorrect")) FROM public."Submission"),'moderation',(SELECT jsonb_build_object('openReports',count(*) FILTER(WHERE status='OPEN'),'underReviewReports',count(*) FILTER(WHERE status='UNDER_REVIEW'),'openContactInquiries',(SELECT count(*) FROM public."ContactInquiry" WHERE status IN ('OPEN','IN_REVIEW')),'totalPendingQueue',count(*) FILTER(WHERE status IN ('OPEN','UNDER_REVIEW'))+(SELECT count(*) FROM public."ContactInquiry" WHERE status IN ('OPEN','IN_REVIEW'))) FROM public."Report")) INTO metrics FROM public."User" WHERE "deletedAt" IS NULL;
 SELECT coalesce(jsonb_agg(to_jsonb(q) ORDER BY q."solvedAt" DESC),'[]'::jsonb) INTO solves FROM (SELECT v.id,v."pointsAwarded",v."isFirstBlood",v."solvedAt",jsonb_build_object('id',u.id,'username',u.username) AS "user",CASE WHEN t.id IS NULL THEN NULL ELSE jsonb_build_object('id',t.id,'name',t.name) END team,jsonb_build_object('slug',c.slug,'title',c.title) challenge FROM public."Solve" v JOIN public."User" u ON u.id=v."userId" JOIN public."Challenge" c ON c.id=v."challengeId" LEFT JOIN public."Team" t ON t.id=v."teamId" ORDER BY v."solvedAt" DESC,v.id LIMIT 8) q;
 SELECT coalesce(jsonb_agg(to_jsonb(q) ORDER BY q."registeredAt" DESC),'[]'::jsonb) INTO regs FROM (SELECT r.id,r.status,r."registeredAt",jsonb_build_object('id',u.id,'username',u.username) AS "user",jsonb_build_object('slug',c.slug,'title',c.title) competition FROM public."CompetitionRegistration" r JOIN public."User" u ON u.id=r."userId" JOIN public."Competition" c ON c.id=r."competitionId" ORDER BY r."registeredAt" DESC,r.id LIMIT 5) q;
 SELECT coalesce(jsonb_agg(strawlabs_private.admin_audit_item(q.id) ORDER BY q."createdAt" DESC,q.id),'[]'::jsonb) INTO audits FROM (SELECT id,"createdAt" FROM public."AuditLog" ORDER BY "createdAt" DESC,id LIMIT 10)q;
 SELECT coalesce(jsonb_agg(to_jsonb(q) ORDER BY q."createdAt" DESC),'[]'::jsonb) INTO reports FROM (SELECT r.id,r.category,r.status,r."createdAt",jsonb_build_object('username',u.username) reporter,CASE WHEN c.id IS NULL THEN NULL ELSE jsonb_build_object('slug',c.slug,'title',c.title) END challenge,CASE WHEN e.id IS NULL THEN NULL ELSE jsonb_build_object('slug',e.slug,'title',e.title) END competition FROM public."Report" r JOIN public."User" u ON u.id=r."reporterId" LEFT JOIN public."Challenge" c ON c.id=r."challengeId" LEFT JOIN public."Competition" e ON e.id=r."competitionId" WHERE r.status IN ('OPEN','UNDER_REVIEW') ORDER BY r."createdAt" DESC,r.id LIMIT 5)q;
 RETURN jsonb_build_object('metrics',metrics,'recentActivity',jsonb_build_object('solves',solves,'registrations',regs),'recentAuditEvents',audits,'moderationQueuePreview',reports);
END $$;
CREATE OR REPLACE FUNCTION strawlabs_edge.admin_audit_list(p_hash text,p_data jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE s jsonb; pg integer; lim integer; n bigint; items jsonb; start_at timestamp; end_at timestamp;
BEGIN
 s:=strawlabs_private.session_data(p_hash); IF s IS NULL THEN RETURN strawlabs_private.problem(401,'UNAUTHORIZED','Login required.'); END IF;
 IF NOT (s->'user'->'permissions' ? 'audit:logs:read') THEN RETURN strawlabs_private.problem(403,'FORBIDDEN','Audit permission required.'); END IF;
 pg:=coalesce((p_data->>'page')::int,1);lim:=coalesce((p_data->>'limit')::int,25); start_at:=timezone('UTC',nullif(p_data->>'startDate','')::timestamptz);end_at:=timezone('UTC',nullif(p_data->>'endDate','')::timestamptz);
 IF pg NOT BETWEEN 1 AND 10000 OR lim NOT BETWEEN 1 AND 50 OR start_at>end_at THEN RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','Invalid audit filter.'); END IF;
 WITH matches AS MATERIALIZED (SELECT a.id,a."createdAt" FROM public."AuditLog" a LEFT JOIN public."User" u ON u.id=a."actorId" WHERE (coalesce(p_data->>'actor','')='' OR a."actorId"=p_data->>'actor' OR strpos(lower(u.username),lower(p_data->>'actor'))>0) AND (coalesce(p_data->>'category','')='' OR a.category=p_data->>'category') AND (coalesce(p_data->>'action','')='' OR strpos(lower(a.action),lower(p_data->>'action'))>0) AND (coalesce(p_data->>'entityType','')='' OR a."entityType"=p_data->>'entityType') AND (coalesce(p_data->>'entityId','')='' OR a."entityId"=p_data->>'entityId') AND (start_at IS NULL OR a."createdAt">=start_at) AND (end_at IS NULL OR a."createdAt"<=end_at)), paged AS (SELECT * FROM matches ORDER BY "createdAt" DESC,id LIMIT lim OFFSET (pg-1)*lim)
 SELECT (SELECT count(*) FROM matches),coalesce(jsonb_agg(strawlabs_private.admin_audit_item(q.id) ORDER BY q."createdAt" DESC,q.id),'[]'::jsonb) INTO n,items FROM paged q;
 RETURN jsonb_build_object('logs',items,'pagination',jsonb_build_object('page',pg,'limit',lim,'total',n,'totalPages',greatest(1,ceil(n::numeric/lim))));
EXCEPTION WHEN invalid_datetime_format OR datetime_field_overflow OR invalid_text_representation THEN RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','Invalid audit filter.');
END $$;
CREATE OR REPLACE FUNCTION strawlabs_private.settings_item() RETURNS jsonb LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT jsonb_build_object('platformName',p."platformName",'tagline',p.tagline,'registrationEnabled',p."registrationEnabled",'registrationCodeSet',p."registrationCode" IS NOT NULL,'requireEmailVerificationForLogin',false,'teamCreationEnabled',false,'defaultMaxTeamSize',p."defaultMaxTeamSize",'flagSubmissionMaxAttemptsPerMin',p."flagSubmissionMaxAttemptsPerMin",'maintenanceMode',p."maintenanceMode",'maintenanceMessage',p."maintenanceMessage",'contactFormEnabled',false,'scoreboardVisible',p."scoreboardVisible",'challengesVisible',p."challengesVisible",'scoreboardFreezeAt',p."scoreboardFreezeAt",'updatedAt',p."updatedAt",'updatedBy',CASE WHEN u.id IS NULL THEN NULL ELSE jsonb_build_object('username',u.username) END) FROM public."PlatformSettings" p LEFT JOIN public."User" u ON u.id=p."updatedById" WHERE p.id='default';
$$;
CREATE OR REPLACE FUNCTION strawlabs_edge.admin_settings(p_hash text,p_csrf text,p_op text,p_id text,p_data jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE s jsonb; uid text; p public."PlatformSettings"%ROWTYPE;
BEGIN
 IF p_op NOT IN ('get','edit','reset') THEN RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','Invalid settings operation.'); END IF;
 IF p_op<>'get' THEN PERFORM pg_advisory_xact_lock(77131003); END IF;
 s:=strawlabs_private.session_data(p_hash);IF s IS NULL THEN RETURN strawlabs_private.problem(401,'UNAUTHORIZED','Login required.'); END IF;
 IF NOT (s->'user'->'permissions' ? 'platform:settings:manage') THEN RETURN strawlabs_private.problem(403,'FORBIDDEN','Settings permission required.'); END IF;
 IF p_op='get' THEN RETURN jsonb_build_object('settings',strawlabs_private.settings_item()); END IF;
 IF NOT strawlabs_private.digest_equal(s->>'csrfToken',p_csrf) THEN RETURN strawlabs_private.problem(403,'CSRF_INVALID','Invalid CSRF token.'); END IF;
 uid:=s->'user'->>'id'; SELECT * INTO p FROM public."PlatformSettings" WHERE id='default' FOR UPDATE;
 IF p_op='reset' THEN
  UPDATE public."PlatformSettings" SET "platformName"='StrawLabs',tagline='Where Curiosity Meets Exploitation',"registrationEnabled"=true,"registrationCode"=NULL,"requireEmailVerificationForLogin"=false,"teamCreationEnabled"=false,"contactFormEnabled"=false,"defaultMaxTeamSize"=20,"flagSubmissionMaxAttemptsPerMin"=5,"maintenanceMode"=false,"maintenanceMessage"=NULL,"scoreboardVisible"=true,"challengesVisible"=true,"scoreboardFreezeAt"=NULL,"updatedAt"=timezone('UTC',now()),"updatedById"=uid,version=version+1 WHERE id='default';
 ELSE
  IF jsonb_typeof(p_data) IS DISTINCT FROM 'object' OR EXISTS(SELECT 1 FROM jsonb_object_keys(p_data) k WHERE k NOT IN ('platformName','tagline','registrationEnabled','registrationCodeHash','requireEmailVerificationForLogin','teamCreationEnabled','contactFormEnabled','defaultMaxTeamSize','flagSubmissionMaxAttemptsPerMin','maintenanceMode','maintenanceMessage','scoreboardVisible','challengesVisible','scoreboardFreezeAt')) THEN RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','Unsupported settings.'); END IF;
  IF EXISTS(SELECT 1 FROM jsonb_each(p_data) j WHERE j.key IN ('registrationEnabled','requireEmailVerificationForLogin','teamCreationEnabled','contactFormEnabled','maintenanceMode','scoreboardVisible','challengesVisible') AND jsonb_typeof(j.value)<>'boolean') THEN RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','Invalid boolean setting.'); END IF;
  IF coalesce((p_data->>'requireEmailVerificationForLogin')::boolean,false) OR coalesce((p_data->>'teamCreationEnabled')::boolean,false) OR coalesce((p_data->>'contactFormEnabled')::boolean,false) THEN RETURN strawlabs_private.problem(400,'STAGING_FEATURE_DISABLED','Email verification, teams and public contact forms are not migrated.'); END IF;
  IF (p_data ? 'platformName' AND NOT coalesce(length(trim(p_data->>'platformName')) BETWEEN 2 AND 80,false)) OR (p_data ? 'tagline' AND NOT coalesce(length(trim(p_data->>'tagline')) BETWEEN 2 AND 160,false)) OR length(p_data->>'maintenanceMessage')>500 OR (p_data->>'registrationCodeHash' IS NOT NULL AND p_data->>'registrationCodeHash' !~ '^[a-f0-9]{64}$') THEN RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','Invalid settings value.'); END IF;
  IF EXISTS(SELECT 1 FROM jsonb_each(p_data) j WHERE j.key IN ('defaultMaxTeamSize','flagSubmissionMaxAttemptsPerMin') AND (jsonb_typeof(j.value)<>'number' OR j.value::text !~ '^[0-9]{1,3}$')) OR (p_data ? 'defaultMaxTeamSize' AND (p_data->>'defaultMaxTeamSize')::integer NOT BETWEEN 1 AND 50) OR (p_data ? 'flagSubmissionMaxAttemptsPerMin' AND (p_data->>'flagSubmissionMaxAttemptsPerMin')::integer NOT BETWEEN 1 AND 60) THEN RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','Invalid rate or size limit.'); END IF;
  UPDATE public."PlatformSettings" SET "platformName"=coalesce(p_data->>'platformName',p."platformName"),tagline=coalesce(p_data->>'tagline',p.tagline),"registrationEnabled"=coalesce((p_data->>'registrationEnabled')::boolean,p."registrationEnabled"),"registrationCode"=CASE WHEN p_data ? 'registrationCodeHash' THEN p_data->>'registrationCodeHash' ELSE p."registrationCode" END,"requireEmailVerificationForLogin"=false,"teamCreationEnabled"=false,"contactFormEnabled"=false,"defaultMaxTeamSize"=coalesce((p_data->>'defaultMaxTeamSize')::int,p."defaultMaxTeamSize"),"flagSubmissionMaxAttemptsPerMin"=coalesce((p_data->>'flagSubmissionMaxAttemptsPerMin')::int,p."flagSubmissionMaxAttemptsPerMin"),"maintenanceMode"=coalesce((p_data->>'maintenanceMode')::boolean,p."maintenanceMode"),"maintenanceMessage"=CASE WHEN p_data ? 'maintenanceMessage' THEN p_data->>'maintenanceMessage' ELSE p."maintenanceMessage" END,"scoreboardVisible"=coalesce((p_data->>'scoreboardVisible')::boolean,p."scoreboardVisible"),"challengesVisible"=coalesce((p_data->>'challengesVisible')::boolean,p."challengesVisible"),"scoreboardFreezeAt"=CASE WHEN p_data ? 'scoreboardFreezeAt' THEN timezone('UTC',(p_data->>'scoreboardFreezeAt')::timestamptz) ELSE p."scoreboardFreezeAt" END,"updatedAt"=timezone('UTC',now()),"updatedById"=uid,version=version+1 WHERE id='default';
 END IF;
 PERFORM strawlabs_private.admin_audit(uid,'SYSTEM',CASE WHEN p_op='reset' THEN 'SETTINGS_RESET' ELSE 'SETTINGS_UPDATED' END,'PlatformSettings','default');
 RETURN jsonb_build_object('settings',strawlabs_private.settings_item());
EXCEPTION WHEN invalid_datetime_format OR datetime_field_overflow OR invalid_text_representation OR numeric_value_out_of_range THEN RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','Invalid settings value.');
END $$;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA strawlabs_private,strawlabs_edge FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA strawlabs_edge TO service_role;
NOTIFY pgrst,'reload schema';
COMMIT;
