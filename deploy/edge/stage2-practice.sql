-- Additive staging migration. Run only after the Stage 1 schema and CI checks pass.
BEGIN;
CREATE TABLE IF NOT EXISTS strawlabs_private.practice_enabled (
  challenge_id text PRIMARY KEY REFERENCES public."Challenge"(id) ON DELETE CASCADE
);
CREATE TABLE IF NOT EXISTS strawlabs_private.submit_bucket (
  user_id text PRIMARY KEY REFERENCES public."User"(id) ON DELETE CASCADE,
  expires_at timestamptz NOT NULL, attempts integer NOT NULL
);
ALTER TABLE strawlabs_private.practice_enabled ENABLE ROW LEVEL SECURITY;
ALTER TABLE strawlabs_private.submit_bucket ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON strawlabs_private.practice_enabled,strawlabs_private.submit_bucket FROM PUBLIC,anon,authenticated;
CREATE OR REPLACE FUNCTION strawlabs_private.new_id() RETURNS text LANGUAGE sql VOLATILE SET search_path=pg_catalog AS $$ SELECT 'c'||substr(replace(gen_random_uuid()::text,'-',''),1,24) $$;
CREATE OR REPLACE FUNCTION strawlabs_private.problem(p_status integer,p_code text,p_message text) RETURNS jsonb LANGUAGE sql IMMUTABLE SET search_path=pg_catalog AS $$ SELECT jsonb_build_object('httpStatus',p_status,'error',jsonb_build_object('code',p_code,'message',p_message)) $$;
-- Only explicitly enabled practice challenges without unmigrated dependencies are supported.
CREATE OR REPLACE VIEW strawlabs_private.practice_challenge AS
 SELECT c.* FROM public."Challenge" c JOIN strawlabs_private.practice_enabled e ON e.challenge_id=c.id
 JOIN public."FlagConfiguration" f ON f."challengeId"=c.id
 WHERE c."competitionId" IS NULL AND c.status='PUBLISHED' AND c."isVisible"
 AND c."scoringMode" IN ('STATIC','DYNAMIC') AND f."flagType" IN ('STATIC_EXACT','STATIC_CASE_INSENSITIVE') AND f."flagDigest" ~ '^[a-f0-9]{64}$'
 AND c.points>=0 AND c."initialPoints">=c."minPoints" AND c."minPoints">=0 AND c."firstBloodBonus">=0 AND c."maxAttempts">=0
 AND NOT EXISTS(SELECT 1 FROM public."Hint" h WHERE h."challengeId"=c.id)
 AND NOT EXISTS(SELECT 1 FROM public."ChallengeAttachment" a WHERE a."challengeId"=c.id);
REVOKE ALL ON strawlabs_private.practice_challenge FROM PUBLIC,anon,authenticated;
CREATE OR REPLACE FUNCTION strawlabs_private.practice_item(p_id text,p_uid text) RETURNS jsonb LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT jsonb_build_object('id',c.id,'slug',c.slug,'title',c.title,'description',c.description,'connectionInfo',c."connectionInfo",'difficulty',c.difficulty,'challengeType',c."challengeType",'scoringMode',c."scoringMode",'points',c.points,'firstBloodBonus',c."firstBloodBonus",'maxAttempts',c."maxAttempts",'competition',NULL,'author',(SELECT jsonb_build_object('id',u.id,'username',u.username,'displayName',u."displayName") FROM public."User" u WHERE u.id=c."authorId"),'categories',coalesce((SELECT jsonb_agg(jsonb_build_object('id',a.id,'slug',a.slug,'name',a.name) ORDER BY a."sortOrder") FROM public."ChallengeCategory" cc JOIN public."Category" a ON a.id=cc."categoryId" WHERE cc."challengeId"=c.id),'[]'::jsonb),'tags',coalesce((SELECT jsonb_agg(t.tag ORDER BY t.tag) FROM public."ChallengeTag" t WHERE t."challengeId"=c.id),'[]'::jsonb),'solveCount',(SELECT count(*) FROM public."Solve" v WHERE v."challengeId"=c.id),'hintCount',0,'attachmentCount',0,'isSolved',EXISTS(SELECT 1 FROM public."Solve" v WHERE v."challengeId"=c.id AND v."userId"=p_uid),'mySolve',(SELECT jsonb_build_object('solvedAt',v."solvedAt",'pointsAwarded',v."pointsAwarded",'isFirstBlood',v."isFirstBlood") FROM public."Solve" v WHERE v."challengeId"=c.id AND v."userId"=p_uid),'attemptCount',(SELECT count(*) FROM public."Submission" v WHERE v."challengeId"=c.id AND v."userId"=p_uid),'createdAt',c."createdAt",'updatedAt',c."updatedAt") FROM strawlabs_private.practice_challenge c WHERE c.id=p_id;
$$;
CREATE OR REPLACE FUNCTION strawlabs_edge.public_settings() RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path=pg_catalog AS $$
 SELECT jsonb_build_object('settings',jsonb_build_object('platformName',"platformName",'tagline',"tagline",'registrationEnabled',false,'registrationCodeRequired',"registrationCode" IS NOT NULL,'teamCreationEnabled',false,'maintenanceMode',"maintenanceMode",'maintenanceMessage',"maintenanceMessage",'contactFormEnabled',false,'scoreboardVisible',"scoreboardVisible",'challengesVisible',"challengesVisible",'scoreboardFreezeAt',"scoreboardFreezeAt")) FROM public."PlatformSettings" WHERE id='default';
$$;
CREATE OR REPLACE FUNCTION strawlabs_edge.practice_categories() RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path=pg_catalog AS $$
 SELECT jsonb_build_object('categories',coalesce(jsonb_agg(jsonb_build_object('id',a.id,'slug',a.slug,'name',a.name,'description',a.description,'sortOrder',a."sortOrder",'challengeCount',(SELECT count(*) FROM public."ChallengeCategory" cc JOIN strawlabs_private.practice_challenge c ON c.id=cc."challengeId" WHERE cc."categoryId"=a.id AND EXISTS(SELECT 1 FROM public."PlatformSettings" WHERE id='default' AND "challengesVisible" AND NOT "maintenanceMode"))) ORDER BY a."sortOrder"),'[]'::jsonb)) FROM public."Category" a;
$$;
CREATE OR REPLACE FUNCTION strawlabs_edge.practice_list(p_hash text,p_search text,p_category text,p_difficulty text,p_tag text,p_sort text,p_hide boolean,p_page integer,p_limit integer) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE s jsonb; uid text; n bigint; items jsonb;
BEGIN
 IF NOT EXISTS(SELECT 1 FROM public."PlatformSettings" WHERE id='default' AND "challengesVisible" AND NOT "maintenanceMode") THEN RETURN strawlabs_private.problem(403,'FORBIDDEN','Challenges are unavailable.'); END IF;
 IF p_page NOT BETWEEN 1 AND 10000 OR p_limit NOT BETWEEN 1 AND 50 THEN RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','Invalid pagination.'); END IF;
 s:=strawlabs_edge.session_get(p_hash); uid:=s->'user'->>'id';
 WITH matching AS MATERIALIZED (SELECT c.id,c.points,c.title,c."createdAt" FROM strawlabs_private.practice_challenge c WHERE (p_search='' OR strpos(lower(c.title),lower(p_search))>0 OR strpos(lower(c.description),lower(p_search))>0) AND (p_category='' OR EXISTS(SELECT 1 FROM public."ChallengeCategory" cc JOIN public."Category" a ON a.id=cc."categoryId" WHERE cc."challengeId"=c.id AND a.slug=p_category)) AND (p_difficulty='' OR c.difficulty=p_difficulty) AND (p_tag='' OR EXISTS(SELECT 1 FROM public."ChallengeTag" t WHERE t."challengeId"=c.id AND t.tag=lower(p_tag))) AND (NOT p_hide OR NOT EXISTS(SELECT 1 FROM public."Solve" v WHERE v."challengeId"=c.id AND v."userId"=uid))), paged AS (SELECT id,row_number() OVER (ORDER BY CASE WHEN p_sort='points_asc' THEN points END ASC,CASE WHEN p_sort='points_desc' THEN points END DESC,CASE WHEN p_sort='title' THEN title END ASC,"createdAt" DESC,id) rn FROM matching ORDER BY rn OFFSET (p_page-1)*p_limit LIMIT p_limit)
 SELECT (SELECT count(*) FROM matching),coalesce(jsonb_agg(strawlabs_private.practice_item(paged.id,uid)-'description'-'connectionInfo'-'mySolve'-'attemptCount' ORDER BY rn),'[]'::jsonb) INTO n,items FROM paged;
 RETURN jsonb_build_object('challenges',items,'pagination',jsonb_build_object('page',p_page,'limit',p_limit,'total',n,'totalPages',greatest(1,ceil(n::numeric/p_limit))));
END $$;
CREATE OR REPLACE FUNCTION strawlabs_edge.practice_detail(p_hash text,p_slug text) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE s jsonb; item jsonb;
BEGIN
 IF NOT EXISTS(SELECT 1 FROM public."PlatformSettings" WHERE id='default' AND "challengesVisible" AND NOT "maintenanceMode") THEN RETURN strawlabs_private.problem(403,'FORBIDDEN','Challenges are unavailable.'); END IF;
 s:=strawlabs_edge.session_get(p_hash);
 SELECT strawlabs_private.practice_item(c.id,s->'user'->>'id') INTO item FROM strawlabs_private.practice_challenge c WHERE c.slug=p_slug;
 IF item IS NULL THEN RETURN strawlabs_private.problem(404,'NOT_FOUND','Challenge not found.'); END IF;
 RETURN jsonb_build_object('challenge',item);
END $$;
-- HMAC values are generated inside the trusted Worker. Never accept a client-supplied verdict.
CREATE OR REPLACE FUNCTION strawlabs_private.digest_equal(a text,b text) RETURNS boolean LANGUAGE plpgsql IMMUTABLE SET search_path=pg_catalog AS $$
DECLARE x bytea; y bytea; d integer:=0; i integer;
BEGIN
 IF a IS NULL OR b IS NULL OR a !~ '^[a-f0-9]{64}$' OR b !~ '^[a-f0-9]{64}$' THEN RETURN false; END IF;
 x:=decode(a,'hex'); y:=decode(b,'hex'); FOR i IN 0..31 LOOP d:=d | (get_byte(x,i) # get_byte(y,i)); END LOOP; RETURN d=0;
END $$;
CREATE OR REPLACE FUNCTION strawlabs_edge.practice_submit(p_hash text,p_csrf text,p_target text,p_exact text,p_folded text) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE s jsonb; uid text; c public."Challenge"%ROWTYPE; f public."FlagConfiguration"%ROWTYPE; cfg public."PlatformSettings"%ROWTYPE; n integer; used integer; rate integer; correct boolean; fb boolean; award integer; bonus integer; sid text; now_utc timestamp; remaining integer;
BEGIN
 s:=strawlabs_edge.session_get(p_hash); IF s IS NULL THEN RETURN strawlabs_private.problem(401,'UNAUTHORIZED','Login required.'); END IF;
 IF NOT strawlabs_private.digest_equal(s->>'csrfToken',p_csrf) THEN RETURN strawlabs_private.problem(403,'CSRF_INVALID','Invalid CSRF token.'); END IF;
 IF NOT (s->'user'->'permissions' ? 'arena:participate') THEN RETURN strawlabs_private.problem(403,'FORBIDDEN','Participation permission required.'); END IF;
 IF p_exact IS NULL OR p_folded IS NULL OR p_exact !~ '^[a-f0-9]{64}$' OR p_folded !~ '^[a-f0-9]{64}$' THEN RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','Invalid flag.'); END IF;
 uid:=s->'user'->>'id'; SELECT * INTO cfg FROM public."PlatformSettings" WHERE id='default' FOR SHARE;
 IF NOT FOUND OR cfg."maintenanceMode" OR NOT cfg."challengesVisible" THEN RETURN strawlabs_private.problem(403,'FORBIDDEN','Challenges are unavailable.'); END IF;
 INSERT INTO strawlabs_private.submit_bucket AS b(user_id,expires_at,attempts) VALUES(uid,clock_timestamp()+interval '1 minute',1) ON CONFLICT(user_id) DO UPDATE SET attempts=CASE WHEN b.expires_at<=clock_timestamp() THEN 1 ELSE least(b.attempts+1,1000000) END,expires_at=CASE WHEN b.expires_at<=clock_timestamp() THEN clock_timestamp()+interval '1 minute' ELSE b.expires_at END RETURNING attempts INTO rate;
 IF rate>greatest(1,least(60,cfg."flagSubmissionMaxAttemptsPerMin")) THEN RETURN strawlabs_private.problem(429,'RATE_LIMITED','Too many flag attempts. Try again later.'); END IF;
 -- Serialize all submissions for this challenge. Resolve ID first, then slug.
 SELECT x.* INTO c FROM public."Challenge" x WHERE x.id=p_target OR x.slug=p_target ORDER BY (x.id=p_target) DESC LIMIT 1 FOR UPDATE;
 IF NOT FOUND OR NOT EXISTS(SELECT 1 FROM strawlabs_private.practice_challenge x WHERE x.id=c.id) THEN RETURN strawlabs_private.problem(404,'NOT_FOUND','Challenge not found.'); END IF;
 IF c."authorId"=uid OR c."createdById"=uid THEN RETURN strawlabs_private.problem(403,'AUTHOR_CANNOT_SOLVE','Challenge authors cannot solve their own challenges.'); END IF;
 IF EXISTS(SELECT 1 FROM public."Solve" v WHERE v."challengeId"=c.id AND v."userId"=uid) THEN RETURN strawlabs_private.problem(409,'ALREADY_SOLVED','Challenge has already been solved.'); END IF;
 SELECT count(*) INTO used FROM public."Submission" v WHERE v."challengeId"=c.id AND v."userId"=uid;
 IF c."maxAttempts">0 AND used>=c."maxAttempts" THEN RETURN strawlabs_private.problem(429,'ATTEMPT_LIMIT_EXCEEDED','Maximum attempt limit reached.'); END IF;
 SELECT * INTO f FROM public."FlagConfiguration" WHERE "challengeId"=c.id FOR SHARE;
 IF NOT FOUND OR f."flagType" NOT IN ('STATIC_EXACT','STATIC_CASE_INSENSITIVE') THEN RETURN strawlabs_private.problem(503,'STAGING_NOT_MIGRATED','Unsupported flag configuration.'); END IF;
 correct:=strawlabs_private.digest_equal(f."flagDigest",CASE WHEN f."flagType"='STATIC_EXACT' THEN p_exact ELSE p_folded END);
 now_utc:=timezone('UTC',clock_timestamp()); remaining:=CASE WHEN c."maxAttempts">0 THEN c."maxAttempts"-used-1 ELSE NULL END;
 -- Store keyed digest, not a raw flag or dictionary-testable plain SHA-256.
 INSERT INTO public."Submission"(id,"challengeId","userId","submittedHash","isCorrect","submittedAt") VALUES(strawlabs_private.new_id(),c.id,uid,p_exact,correct,now_utc);
 IF NOT correct THEN RETURN jsonb_build_object('correct',false,'status','INCORRECT','message','Incorrect flag','remainingAttempts',remaining); END IF;
 SELECT count(*)+1 INTO n FROM public."Solve" v WHERE v."challengeId"=c.id;
 award:=CASE WHEN c."scoringMode"='DYNAMIC' THEN greatest(c."minPoints",least(c."initialPoints",ceil(c."initialPoints"-(c."initialPoints"-c."minPoints")*power(least(1::numeric,(n-1)::numeric/greatest(1,c."decayRate")),2))::integer)) ELSE c.points END;
 fb:=n=1 AND c."firstBloodUserId" IS NULL; bonus:=CASE WHEN fb THEN c."firstBloodBonus" ELSE 0 END; sid:=strawlabs_private.new_id();
 IF fb THEN UPDATE public."Challenge" SET "firstBloodUserId"=uid,"firstBloodAt"=now_utc,"updatedAt"=now_utc WHERE id=c.id; END IF;
 INSERT INTO public."Solve"(id,"challengeId","userId","isFirstBlood","firstBloodChallengeId","pointsAwarded","solvedAt") VALUES(sid,c.id,uid,fb,CASE WHEN fb THEN c.id ELSE NULL END,award,now_utc);
 INSERT INTO public."ScoreTransaction"(id,"userId","solveId","idempotencyKey","deltaPoints",type,reason,"createdAt") VALUES(strawlabs_private.new_id(),uid,sid,'solve:'||sid,award,'SOLVE','Solved challenge '||c.slug,now_utc);
 IF bonus>0 THEN INSERT INTO public."ScoreTransaction"(id,"userId","solveId","idempotencyKey","deltaPoints",type,reason,"createdAt") VALUES(strawlabs_private.new_id(),uid,sid,'first_blood:'||c.id,bonus,'FIRST_BLOOD','First Blood bonus on '||c.slug,now_utc); END IF;
 IF c."scoringMode"='DYNAMIC' THEN
  INSERT INTO public."ScoreTransaction"(id,"userId","solveId","idempotencyKey","deltaPoints",type,reason,"createdAt") SELECT strawlabs_private.new_id(),v."userId",v.id,'dyn:'||v.id||':s'||n,award-v."pointsAwarded",'DYNAMIC_RECALC','Dynamic decay adjustment on '||c.slug,now_utc FROM public."Solve" v WHERE v."challengeId"=c.id AND v.id<>sid AND v."pointsAwarded"<>award;
  UPDATE public."Solve" SET "pointsAwarded"=award WHERE "challengeId"=c.id AND id<>sid AND "pointsAwarded"<>award;
  UPDATE public."Challenge" SET points=award,"updatedAt"=now_utc WHERE id=c.id;
 END IF;
 INSERT INTO public."AuditLog"(id,"actorId",category,action,"entityType","entityId",metadata) VALUES(strawlabs_private.new_id(),uid,'SCORING','CHALLENGE_SOLVED','Solve',sid,jsonb_build_object('challengeId',c.id,'pointsAwarded',award,'isFirstBlood',fb)::text);
 RETURN jsonb_build_object('correct',true,'status','SOLVED','message',CASE WHEN fb THEN 'First Blood! Flag verified and points awarded.' ELSE 'Flag verified and points awarded.' END,'pointsAwarded',award,'firstBloodBonusAwarded',bonus,'totalAwarded',award+bonus,'isFirstBlood',fb,'remainingAttempts',remaining);
END $$;
CREATE OR REPLACE FUNCTION strawlabs_edge.practice_board(p_hash text,p_page integer,p_limit integer) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE s jsonb; uid text; cutoff timestamp; frozen timestamp; items jsonb; own jsonb; recent jsonb; cats jsonb; n bigint;
BEGIN
 SELECT "scoreboardFreezeAt" INTO frozen FROM public."PlatformSettings" WHERE id='default' AND "scoreboardVisible" AND NOT "maintenanceMode";
 IF NOT FOUND THEN RETURN strawlabs_private.problem(403,'FORBIDDEN','Scoreboard is unavailable.'); END IF;
 IF p_page NOT BETWEEN 1 AND 10000 OR p_limit NOT BETWEEN 1 AND 100 THEN RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','Invalid pagination.'); END IF;
 cutoff:=timezone('UTC',clock_timestamp()); cutoff:=least(coalesce(frozen,cutoff),cutoff);
 s:=strawlabs_edge.session_get(p_hash); uid:=s->'user'->>'id';
 WITH solves AS (SELECT v."userId",count(*) AS cnt,count(*) FILTER(WHERE v."isFirstBlood") AS fb,max(v."solvedAt") AS last_at FROM public."Solve" v JOIN strawlabs_private.practice_enabled e ON e.challenge_id=v."challengeId" WHERE v."competitionId" IS NULL AND v."teamId" IS NULL AND v."solvedAt"<=cutoff GROUP BY v."userId"), totals AS (SELECT t."userId",sum(t."deltaPoints") AS points FROM public."ScoreTransaction" t JOIN public."Solve" v ON v.id=t."solveId" JOIN strawlabs_private.practice_enabled e ON e.challenge_id=v."challengeId" WHERE t."competitionId" IS NULL AND t."teamId" IS NULL AND v."competitionId" IS NULL AND v."teamId" IS NULL AND t."createdAt"<=cutoff AND v."solvedAt"<=cutoff GROUP BY t."userId"), ranked AS (SELECT row_number() OVER(ORDER BY greatest(0,coalesce(t.points,0)) DESC,coalesce(v.cnt,0) DESC,v.last_at ASC NULLS LAST,u.id) AS rank,u.id AS "entityId",'INDIVIDUAL' AS "entityType",u."displayName" AS name,u.username AS "slugOrUsername",u.country,greatest(0,coalesce(t.points,0)) AS "totalPoints",coalesce(v.cnt,0) AS "solveCount",coalesce(v.fb,0) AS "firstBloodCount",v.last_at AS "lastSolveAt" FROM public."User" u LEFT JOIN solves v ON v."userId"=u.id LEFT JOIN totals t ON t."userId"=u.id WHERE u."accountStatus"='ACTIVE' AND u."deletedAt" IS NULL AND (v."userId" IS NOT NULL OR t."userId" IS NOT NULL)), paged AS (SELECT * FROM ranked ORDER BY rank OFFSET (p_page-1)*p_limit LIMIT p_limit)
 SELECT (SELECT count(*) FROM ranked),(SELECT to_jsonb(r) FROM ranked r WHERE r."entityId"=uid),coalesce(jsonb_agg(to_jsonb(paged) ORDER BY rank),'[]'::jsonb) INTO n,own,items FROM paged;
 SELECT coalesce(jsonb_agg(to_jsonb(r) ORDER BY r."solvedAt" DESC,r.id),'[]'::jsonb) INTO recent FROM (SELECT v.id,coalesce((SELECT sum(t."deltaPoints") FROM public."ScoreTransaction" t WHERE t."solveId"=v.id AND t.type IN ('SOLVE','DYNAMIC_RECALC') AND t."createdAt"<=cutoff),0) AS "pointsAwarded",v."isFirstBlood",v."solvedAt",jsonb_build_object('username',u.username,'displayName',u."displayName") AS "user",NULL::text AS team,jsonb_build_object('slug',c.slug,'title',c.title) AS challenge FROM public."Solve" v JOIN strawlabs_private.practice_challenge c ON c.id=v."challengeId" JOIN public."User" u ON u.id=v."userId" WHERE v."solvedAt"<=cutoff AND v."teamId" IS NULL AND v."competitionId" IS NULL AND u."accountStatus"='ACTIVE' AND u."deletedAt" IS NULL AND EXISTS(SELECT 1 FROM public."PlatformSettings" WHERE id='default' AND "challengesVisible") ORDER BY v."solvedAt" DESC,v.id LIMIT 12) r;
 SELECT coalesce(jsonb_agg(to_jsonb(k) ORDER BY k.slug),'[]'::jsonb) INTO cats FROM (SELECT a.id,a.slug,a.name,count(DISTINCT c.id) AS "publishedChallengeCount",count(v.id) AS "totalSolves",count(v.id) FILTER(WHERE v."isFirstBlood") AS "firstBloodCount" FROM public."Category" a LEFT JOIN public."ChallengeCategory" cc ON cc."categoryId"=a.id LEFT JOIN strawlabs_private.practice_challenge c ON c.id=cc."challengeId" AND EXISTS(SELECT 1 FROM public."PlatformSettings" WHERE id='default' AND "challengesVisible") LEFT JOIN public."Solve" v ON v."challengeId"=c.id AND v."solvedAt"<=cutoff AND v."competitionId" IS NULL AND v."teamId" IS NULL GROUP BY a.id,a.slug,a.name) k;
 RETURN jsonb_build_object('scope','GLOBAL','entityType','INDIVIDUAL','entries',items,'currentUserEntry',own,'recentSolves',recent,'categoryStats',cats,'pagination',jsonb_build_object('page',p_page,'limit',p_limit,'total',n,'totalPages',greatest(1,ceil(n::numeric/p_limit))),'freeze',jsonb_build_object('isFrozen',frozen IS NOT NULL AND frozen<=timezone('UTC',clock_timestamp()),'freezeAt',frozen));
END $$;
CREATE OR REPLACE FUNCTION strawlabs_edge.public_overview() RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path=pg_catalog AS $$
 WITH visible AS (SELECT c.* FROM strawlabs_private.practice_challenge c WHERE EXISTS(SELECT 1 FROM public."PlatformSettings" WHERE id='default' AND "challengesVisible" AND NOT "maintenanceMode"))
 SELECT jsonb_build_object('stats',jsonb_build_object('activeParticipants',(SELECT count(*) FROM public."User" WHERE "accountStatus"='ACTIVE' AND "deletedAt" IS NULL),'registeredTeams',(SELECT count(*) FROM public."Team" WHERE "deletedAt" IS NULL),'publishedChallenges',(SELECT count(*) FROM visible),'openCompetitions',0),'upcomingCompetitions','[]'::jsonb,'featuredChallenges',coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x."createdAt" DESC,x.id) FROM (SELECT c.id,c.slug,c.title,c.difficulty,c.points,c."createdAt",coalesce((SELECT jsonb_agg(a.name ORDER BY a."sortOrder") FROM public."ChallengeCategory" cc JOIN public."Category" a ON a.id=cc."categoryId" WHERE cc."challengeId"=c.id),'[]'::jsonb) AS categories FROM visible c ORDER BY c."createdAt" DESC,c.id LIMIT 3)x),'[]'::jsonb));
$$;
CREATE OR REPLACE FUNCTION strawlabs_edge.practice_status() RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path=pg_catalog AS $$ SELECT jsonb_build_object('status','ok','stage','2A') $$;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA strawlabs_private,strawlabs_edge FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA strawlabs_edge TO service_role;
NOTIFY pgrst,'reload schema';
COMMIT;
