BEGIN;
-- Only opaque, bounded files registered by the trusted Worker are eligible.
CREATE OR REPLACE VIEW strawlabs_private.practice_challenge AS
 SELECT c.* FROM public."Challenge" c JOIN strawlabs_private.practice_enabled e ON e.challenge_id=c.id
 JOIN public."FlagConfiguration" f ON f."challengeId"=c.id
 WHERE c."competitionId" IS NULL AND c.status='PUBLISHED' AND c."isVisible"
 AND c."scoringMode" IN ('STATIC','DYNAMIC') AND f."flagType" IN ('STATIC_EXACT','STATIC_CASE_INSENSITIVE') AND f."flagDigest" ~ '^[a-f0-9]{64}$'
 AND c.points>=0 AND c."initialPoints">=c."minPoints" AND c."minPoints">=0 AND c."firstBloodBonus">=0 AND c."maxAttempts">=0
 AND NOT EXISTS(SELECT 1 FROM public."Hint" h WHERE h."challengeId"=c.id AND (c."scoringMode"<>'STATIC' OR c."allowNegativeScore" OR h."costPoints"<0))
 AND NOT EXISTS(SELECT 1 FROM public."ChallengeAttachment" a WHERE a."challengeId"=c.id AND NOT EXISTS(SELECT 1 FROM strawlabs_private.edge_attachment e WHERE e.id=a.id AND e.challenge_id=c.id AND e.committed AND e.storage_key=a."storageKey" AND e.sha256=a.sha256 AND e.size_bytes=a."sizeBytes"));
REVOKE ALL ON strawlabs_private.practice_challenge FROM PUBLIC,anon,authenticated;
CREATE OR REPLACE FUNCTION strawlabs_edge.edge_attachment_access(p_hash text,p_csrf text,p_op text,p_id text,p_data jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE s jsonb; uid text; roles jsonb; c public."Challenge"%ROWTYPE; a public."ChallengeAttachment"%ROWTYPE; r strawlabs_private.edge_attachment%ROWTYPE; fn text; sz integer; digest text; aid text; key text;
BEGIN
 s:=strawlabs_private.session_data(p_hash); IF s IS NULL THEN RETURN strawlabs_private.problem(401,'UNAUTHORIZED','Login required.'); END IF;
 uid:=s->'user'->>'id';roles:=s->'user'->'roles';
 IF p_op IN ('list','download') THEN
  IF NOT EXISTS(SELECT 1 FROM public."PlatformSettings" WHERE id='default' AND "challengesVisible" AND NOT "maintenanceMode") THEN RETURN strawlabs_private.problem(403,'FORBIDDEN','Challenges unavailable.'); END IF;
  IF p_op='list' THEN
   SELECT x.* INTO c FROM strawlabs_private.practice_challenge x WHERE x.slug=p_id;
   IF NOT FOUND THEN RETURN strawlabs_private.problem(404,'NOT_FOUND','Challenge not found.'); END IF;
   RETURN jsonb_build_object('attachments',coalesce((SELECT jsonb_agg(jsonb_build_object('id',x.id,'originalName',x."originalName",'sizeBytes',x."sizeBytes",'sha256',x.sha256,'createdAt',x."createdAt") ORDER BY x."createdAt",x.id) FROM public."ChallengeAttachment" x JOIN strawlabs_private.edge_attachment e ON e.id=x.id AND e.committed WHERE x."challengeId"=c.id),'[]'::jsonb));
  END IF;
  SELECT x.* INTO a FROM public."ChallengeAttachment" x JOIN strawlabs_private.practice_challenge c2 ON c2.id=x."challengeId" JOIN strawlabs_private.edge_attachment e ON e.id=x.id AND e.committed AND e.storage_key=x."storageKey" WHERE x.id=p_id;
  IF NOT FOUND THEN RETURN strawlabs_private.problem(404,'NOT_FOUND','Attachment not found.'); END IF;
  RETURN jsonb_build_object('storageKey',a."storageKey",'originalName',a."originalName",'sizeBytes',a."sizeBytes",'sha256',a.sha256);
 END IF;
 IF p_op NOT IN ('prepare','commit') THEN RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','Invalid attachment operation.'); END IF;
 IF NOT strawlabs_private.digest_equal(s->>'csrfToken',p_csrf) THEN RETURN strawlabs_private.problem(403,'CSRF_INVALID','Invalid CSRF token.'); END IF;
 IF NOT (s->'user'->'permissions' ? 'challenge:edit') THEN RETURN strawlabs_private.problem(403,'FORBIDDEN','Challenge edit permission required.'); END IF;
 PERFORM pg_advisory_xact_lock(77131003);
 -- Refresh authorization after acquiring the same lock used for administrative changes.
 s:=strawlabs_private.session_data(p_hash); IF s IS NULL OR NOT (s->'user'->'permissions' ? 'challenge:edit') THEN RETURN strawlabs_private.problem(403,'FORBIDDEN','Challenge edit permission required.'); END IF;
 roles:=s->'user'->'roles';
 SELECT * INTO c FROM public."Challenge" WHERE id=p_id AND "competitionId" IS NULL FOR UPDATE;
 IF NOT FOUND THEN RETURN strawlabs_private.problem(404,'NOT_FOUND','Challenge not found.'); END IF;
 IF NOT (roles ?| ARRAY['SUPER_ADMIN','PLATFORM_ADMIN'] OR (roles ? 'CHALLENGE_AUTHOR' AND (c."authorId"=uid OR c."createdById"=uid))) THEN RETURN strawlabs_private.problem(403,'FORBIDDEN','Challenge ownership required.'); END IF;
 IF c.status NOT IN ('DRAFT','TESTING') OR EXISTS(SELECT 1 FROM public."Submission" WHERE "challengeId"=c.id) OR EXISTS(SELECT 1 FROM public."HintUnlock" hu JOIN public."Hint" h ON h.id=hu."hintId" WHERE h."challengeId"=c.id) THEN RETURN strawlabs_private.problem(409,'CHALLENGE_LOCKED','Upload only to a draft/testing challenge without participant history.'); END IF;
 IF p_op='prepare' THEN
  fn:=p_data->>'originalName';digest:=p_data->>'sha256';
  IF NOT coalesce(fn ~ '^[A-Za-z0-9][A-Za-z0-9._ -]{0,119}$' AND strpos(fn,'..')=0 AND lower(fn) ~ '\.(txt|log|csv|json|pcap|pcapng|png|jpg|jpeg|bin|dat|hex|pdf)$' AND digest ~ '^[a-f0-9]{64}$' AND (p_data->>'sizeBytes') ~ '^[0-9]{1,7}$',false) THEN RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','Unsupported file metadata.'); END IF;
  sz:=(p_data->>'sizeBytes')::int;
  IF sz NOT BETWEEN 1 AND 2097152 THEN RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','File must be 1 byte to 2 MiB.'); END IF;
  IF (SELECT count(*) FROM strawlabs_private.edge_attachment WHERE challenge_id=c.id)>=10 OR (SELECT count(*) FROM strawlabs_private.edge_attachment WHERE owner_id=uid AND NOT committed)>=5 OR (SELECT coalesce(sum(size_bytes),0) FROM strawlabs_private.edge_attachment)+sz>104857600 THEN RETURN strawlabs_private.problem(429,'ATTACHMENT_LIMIT','Attachment quota reached; administrator must review pending uploads.'); END IF;
  aid:=strawlabs_private.new_id();key:='v1/'||aid;
  INSERT INTO strawlabs_private.edge_attachment(id,challenge_id,owner_id,storage_key,original_name,size_bytes,sha256) VALUES(aid,c.id,uid,key,fn,sz,digest);
  RETURN jsonb_build_object('attachmentId',aid,'storageKey',key);
 END IF;
 SELECT * INTO r FROM strawlabs_private.edge_attachment WHERE id=p_data->>'attachmentId' AND challenge_id=c.id AND owner_id=uid FOR UPDATE;
 IF NOT FOUND OR r.committed OR r.created_at<now()-interval '15 minutes' THEN RETURN strawlabs_private.problem(409,'UPLOAD_RESERVATION_INVALID','Upload reservation is unavailable.'); END IF;
 INSERT INTO public."ChallengeAttachment"(id,"challengeId","uploadedById","originalName","storageKey","mimeType","sizeBytes",sha256,"inspectionEngine","updatedAt") VALUES(r.id,c.id,uid,r.original_name,r.storage_key,'application/octet-stream',r.size_bytes,r.sha256,'EDGE_OPAQUE',timezone('UTC',now()));
 UPDATE strawlabs_private.edge_attachment SET committed=true WHERE id=r.id;
 PERFORM strawlabs_private.admin_audit(uid,'CHALLENGE','ATTACHMENT_UPLOADED','ChallengeAttachment',r.id);
 RETURN jsonb_build_object('attachment',jsonb_build_object('id',r.id,'originalName',r.original_name,'sizeBytes',r.size_bytes,'sha256',r.sha256));
END $$;
-- Hints can be authored only before participant activity. Dynamic hints are not enabled.
CREATE OR REPLACE FUNCTION strawlabs_edge.edge_admin_hint(p_hash text,p_csrf text,p_op text,p_id text,p_data jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE s jsonb; uid text; roles jsonb; c public."Challenge"%ROWTYPE; h public."Hint"%ROWTYPE; hid text; cost integer; ord integer; title_text text; content_text text; prev boolean; available boolean;
BEGIN
 IF p_op NOT IN ('list','create','edit','delete') THEN RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','Unsupported hint operation.'); END IF;
 IF p_op<>'list' THEN PERFORM pg_advisory_xact_lock(77131003); END IF;
 s:=strawlabs_private.session_data(p_hash); IF s IS NULL THEN RETURN strawlabs_private.problem(401,'UNAUTHORIZED','Login required.'); END IF;
 uid:=s->'user'->>'id';roles:=s->'user'->'roles';
 IF NOT (s->'user'->'permissions' ? 'challenge:edit') THEN RETURN strawlabs_private.problem(403,'FORBIDDEN','Challenge edit permission required.'); END IF;
 IF p_op<>'list' AND NOT strawlabs_private.digest_equal(s->>'csrfToken',p_csrf) THEN RETURN strawlabs_private.problem(403,'CSRF_INVALID','Invalid CSRF token.'); END IF;
 SELECT * INTO c FROM public."Challenge" WHERE id=p_id AND "competitionId" IS NULL FOR UPDATE;
 IF NOT FOUND THEN RETURN strawlabs_private.problem(404,'NOT_FOUND','Challenge not found.'); END IF;
 IF NOT (roles ?| ARRAY['SUPER_ADMIN','PLATFORM_ADMIN'] OR (roles ? 'CHALLENGE_AUTHOR' AND (c."authorId"=uid OR c."createdById"=uid))) THEN RETURN strawlabs_private.problem(403,'FORBIDDEN','Challenge ownership required.'); END IF;
 IF p_op='list' THEN RETURN jsonb_build_object('hints',coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x."sortOrder") FROM public."Hint" x WHERE x."challengeId"=c.id),'[]'::jsonb)); END IF;
 IF c.status NOT IN ('DRAFT','TESTING') OR c."scoringMode"<>'STATIC' OR c."allowNegativeScore" OR EXISTS(SELECT 1 FROM public."Submission" WHERE "challengeId"=c.id) OR EXISTS(SELECT 1 FROM public."HintUnlock" hu JOIN public."Hint" x ON x.id=hu."hintId" WHERE x."challengeId"=c.id) THEN RETURN strawlabs_private.problem(409,'CHALLENGE_LOCKED','Hints require a static draft/testing challenge without participant history.'); END IF;
 IF p_op IN ('edit','delete') THEN SELECT * INTO h FROM public."Hint" WHERE id=p_data->>'hintId' AND "challengeId"=c.id FOR UPDATE; IF NOT FOUND THEN RETURN strawlabs_private.problem(404,'NOT_FOUND','Hint not found.'); END IF; END IF;
 IF p_op='delete' THEN DELETE FROM public."Hint" WHERE id=h.id; PERFORM strawlabs_private.admin_audit(uid,'CHALLENGE','HINT_DELETED','Hint',h.id); RETURN jsonb_build_object('deleted',true); END IF;
 IF jsonb_typeof(p_data) IS DISTINCT FROM 'object' OR EXISTS(SELECT 1 FROM jsonb_object_keys(p_data) k WHERE k NOT IN ('hintId','title','content','costPoints','sortOrder','requiresPreviousHint','isAvailable')) THEN RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','Invalid hint fields.'); END IF;
 title_text:=coalesce(p_data->>'title',h.title);content_text:=coalesce(p_data->>'content',h.content);
 IF NOT coalesce(length(trim(title_text)) BETWEEN 1 AND 120 AND length(content_text) BETWEEN 1 AND 4000,false) OR EXISTS(SELECT 1 FROM jsonb_each(p_data) j WHERE (j.key IN ('costPoints','sortOrder') AND (jsonb_typeof(j.value)<>'number' OR j.value::text !~ '^[0-9]{1,6}$')) OR (j.key IN ('requiresPreviousHint','isAvailable') AND jsonb_typeof(j.value)<>'boolean')) THEN RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','Invalid hint details.'); END IF;
 cost:=coalesce((p_data->>'costPoints')::int,h."costPoints",0);ord:=coalesce((p_data->>'sortOrder')::int,h."sortOrder",(SELECT coalesce(max("sortOrder"),0)+1 FROM public."Hint" WHERE "challengeId"=c.id));prev:=coalesce((p_data->>'requiresPreviousHint')::boolean,h."requiresPreviousHint",false);available:=coalesce((p_data->>'isAvailable')::boolean,h."isAvailable",true);
 IF cost NOT BETWEEN 0 AND c.points OR ord NOT BETWEEN 1 AND 1000 THEN RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','Invalid cost or order.'); END IF;
 IF p_op='create' THEN
  IF (SELECT count(*) FROM public."Hint" WHERE "challengeId"=c.id)>=20 THEN RETURN strawlabs_private.problem(409,'HINT_LIMIT','Maximum 20 hints.'); END IF;
  hid:=strawlabs_private.new_id();INSERT INTO public."Hint"(id,"challengeId","sortOrder",title,content,"costPoints","requiresPreviousHint","isAvailable","updatedAt") VALUES(hid,c.id,ord,title_text,content_text,cost,prev,available,timezone('UTC',now()));
 ELSE hid:=h.id; UPDATE public."Hint" SET title=title_text,content=content_text,"costPoints"=cost,"sortOrder"=ord,"requiresPreviousHint"=prev,"isAvailable"=available,"updatedAt"=timezone('UTC',now()) WHERE id=hid; END IF;
 PERFORM strawlabs_private.admin_audit(uid,'CHALLENGE',CASE WHEN p_op='create' THEN 'HINT_CREATED' ELSE 'HINT_UPDATED' END,'Hint',hid);
 RETURN jsonb_build_object('hint',(SELECT to_jsonb(x) FROM public."Hint" x WHERE id=hid));
EXCEPTION WHEN unique_violation THEN RETURN strawlabs_private.problem(409,'DUPLICATE_HINT_ORDER','Hint order already exists.');
END $$;
CREATE OR REPLACE FUNCTION strawlabs_edge.edge_participant_hint(p_hash text,p_csrf text,p_op text,p_id text,p_data jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE s jsonb; uid text; c public."Challenge"%ROWTYPE; h public."Hint"%ROWTYPE; previous text; penalties integer; remaining integer; cost integer; hid text; hints jsonb;
BEGIN
 s:=strawlabs_private.session_data(p_hash); IF s IS NULL THEN RETURN strawlabs_private.problem(401,'UNAUTHORIZED','Login required.'); END IF;
 uid:=s->'user'->>'id';
 IF NOT EXISTS(SELECT 1 FROM public."PlatformSettings" WHERE id='default' AND "challengesVisible" AND NOT "maintenanceMode") THEN RETURN strawlabs_private.problem(403,'FORBIDDEN','Challenges unavailable.'); END IF;
 SELECT x.* INTO c FROM public."Challenge" x WHERE (CASE WHEN p_op='list' THEN x.slug=p_id ELSE x.id=p_id END) LIMIT 1 FOR UPDATE;
 IF NOT FOUND OR NOT EXISTS(SELECT 1 FROM strawlabs_private.practice_challenge x WHERE x.id=c.id) THEN RETURN strawlabs_private.problem(404,'NOT_FOUND','Challenge not found.'); END IF;
 SELECT coalesce(sum(hu."costApplied"),0) INTO penalties FROM public."HintUnlock" hu JOIN public."Hint" x ON x.id=hu."hintId" WHERE x."challengeId"=c.id AND hu."userId"=uid AND hu."teamId" IS NULL AND hu."competitionId" IS NULL;
 remaining:=greatest(0,c.points-penalties);
 IF p_op='list' THEN
  SELECT coalesce(jsonb_agg(jsonb_build_object('id',x.id,'sortOrder',x."sortOrder",'title',x.title,'costPoints',x."costPoints",'projectedCost',least(x."costPoints",remaining),'requiresPreviousHint',x."requiresPreviousHint",'prerequisiteMet',NOT x."requiresPreviousHint" OR x.previous_id IS NULL OR EXISTS(SELECT 1 FROM public."HintUnlock" hu WHERE hu."hintId"=x.previous_id AND hu."userId"=uid),'unlocked',u.id IS NOT NULL,'unlockedAt',u."unlockedAt",'costApplied',u."costApplied",'effectivePointsBeforeUnlock',remaining,'effectivePointsAfterUnlock',CASE WHEN u.id IS NULL THEN greatest(0,remaining-x."costPoints") ELSE remaining END,'content',CASE WHEN u.id IS NOT NULL THEN x.content ELSE NULL END) ORDER BY x."sortOrder"),'[]'::jsonb) INTO hints FROM (SELECT h2.*,lag(h2.id) OVER(ORDER BY h2."sortOrder") previous_id FROM public."Hint" h2 WHERE h2."challengeId"=c.id AND h2."isAvailable") x LEFT JOIN public."HintUnlock" u ON u."hintId"=x.id AND u."userId"=uid AND u."teamId" IS NULL AND u."competitionId" IS NULL;
  RETURN jsonb_build_object('challengeBasePoints',c.points,'totalPenaltiesApplied',penalties,'effectivePointsCurrent',remaining,'allowNegativeScore',false,'hints',hints);
 END IF;
 IF p_op<>'unlock' THEN RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','Invalid hint operation.'); END IF;
 IF NOT strawlabs_private.digest_equal(s->>'csrfToken',p_csrf) THEN RETURN strawlabs_private.problem(403,'CSRF_INVALID','Invalid CSRF token.'); END IF;
 IF NOT (s->'user'->'permissions' ? 'arena:participate') OR c."authorId"=uid OR c."createdById"=uid THEN RETURN strawlabs_private.problem(403,'FORBIDDEN','Participant permission required; authors cannot unlock their own hints.'); END IF;
 IF c."scoringMode"<>'STATIC' OR c."allowNegativeScore" OR EXISTS(SELECT 1 FROM public."Solve" WHERE "challengeId"=c.id AND "userId"=uid) THEN RETURN strawlabs_private.problem(409,'HINT_LOCKED','Hint unlock is unavailable after solving or for dynamic scoring.'); END IF;
 SELECT * INTO h FROM public."Hint" WHERE id=p_data->>'hintId' AND "challengeId"=c.id AND "isAvailable";
 IF NOT FOUND THEN RETURN strawlabs_private.problem(404,'NOT_FOUND','Hint not found.'); END IF;
 IF EXISTS(SELECT 1 FROM public."HintUnlock" WHERE "hintId"=h.id AND "userId"=uid) THEN RETURN strawlabs_private.problem(409,'HINT_ALREADY_UNLOCKED','Hint already unlocked.'); END IF;
 SELECT id INTO previous FROM public."Hint" WHERE "challengeId"=c.id AND "isAvailable" AND "sortOrder"<h."sortOrder" ORDER BY "sortOrder" DESC LIMIT 1;
 IF h."requiresPreviousHint" AND previous IS NOT NULL AND NOT EXISTS(SELECT 1 FROM public."HintUnlock" WHERE "hintId"=previous AND "userId"=uid) THEN RETURN strawlabs_private.problem(400,'PREVIOUS_HINT_REQUIRED','Unlock the previous hint first.'); END IF;
 cost:=least(h."costPoints",remaining);hid:=strawlabs_private.new_id();
 INSERT INTO public."HintUnlock"(id,"hintId","userId","costApplied") VALUES(hid,h.id,uid,cost);
 IF cost>0 THEN INSERT INTO public."ScoreTransaction"(id,"userId","hintUnlockId","idempotencyKey","deltaPoints",type,reason) VALUES(strawlabs_private.new_id(),uid,hid,'hint:'||hid,-cost,'HINT_PENALTY','Unlocked hint on '||c.slug); END IF;
 PERFORM strawlabs_private.admin_audit(uid,'SCORING','HINT_UNLOCKED','HintUnlock',hid);
 RETURN jsonb_build_object('unlocked',true,'hint',jsonb_build_object('id',h.id,'title',h.title,'sortOrder',h."sortOrder",'content',h.content,'costApplied',cost),'effectivePointsRemaining',remaining-cost);
END $$;

CREATE OR REPLACE FUNCTION strawlabs_private.practice_item(p_id text,p_uid text) RETURNS jsonb LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT jsonb_build_object('id',c.id,'slug',c.slug,'title',c.title,'description',c.description,'connectionInfo',c."connectionInfo",'difficulty',c.difficulty,'challengeType',c."challengeType",'scoringMode',c."scoringMode",'points',c.points,'firstBloodBonus',c."firstBloodBonus",'maxAttempts',c."maxAttempts",'competition',NULL,'author',(SELECT jsonb_build_object('id',u.id,'username',u.username,'displayName',u."displayName") FROM public."User" u WHERE u.id=c."authorId"),'categories',coalesce((SELECT jsonb_agg(jsonb_build_object('id',a.id,'slug',a.slug,'name',a.name) ORDER BY a."sortOrder") FROM public."ChallengeCategory" cc JOIN public."Category" a ON a.id=cc."categoryId" WHERE cc."challengeId"=c.id),'[]'::jsonb),'tags',coalesce((SELECT jsonb_agg(t.tag ORDER BY t.tag) FROM public."ChallengeTag" t WHERE t."challengeId"=c.id),'[]'::jsonb),'solveCount',(SELECT count(*) FROM public."Solve" v WHERE v."challengeId"=c.id),'hintCount',(SELECT count(*) FROM public."Hint" h WHERE h."challengeId"=c.id AND h."isAvailable"),'attachmentCount',(SELECT count(*) FROM public."ChallengeAttachment" a WHERE a."challengeId"=c.id),'isSolved',EXISTS(SELECT 1 FROM public."Solve" v WHERE v."challengeId"=c.id AND v."userId"=p_uid),'mySolve',(SELECT jsonb_build_object('solvedAt',v."solvedAt",'pointsAwarded',v."pointsAwarded",'isFirstBlood',v."isFirstBlood") FROM public."Solve" v WHERE v."challengeId"=c.id AND v."userId"=p_uid),'attemptCount',(SELECT count(*) FROM public."Submission" v WHERE v."challengeId"=c.id AND v."userId"=p_uid),'createdAt',c."createdAt",'updatedAt',c."updatedAt") FROM strawlabs_private.practice_challenge c WHERE c.id=p_id;
$$;
CREATE OR REPLACE FUNCTION strawlabs_edge.practice_board(p_hash text,p_page integer,p_limit integer) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE s jsonb; uid text; cutoff timestamp; frozen timestamp; items jsonb; own jsonb; recent jsonb; cats jsonb; n bigint;
BEGIN
 SELECT "scoreboardFreezeAt" INTO frozen FROM public."PlatformSettings" WHERE id='default' AND "scoreboardVisible" AND NOT "maintenanceMode";
 IF NOT FOUND THEN RETURN strawlabs_private.problem(403,'FORBIDDEN','Scoreboard is unavailable.'); END IF;
 IF p_page NOT BETWEEN 1 AND 10000 OR p_limit NOT BETWEEN 1 AND 100 THEN RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','Invalid pagination.'); END IF;
 cutoff:=timezone('UTC',clock_timestamp()); cutoff:=least(coalesce(frozen,cutoff),cutoff);
 s:=strawlabs_edge.session_get(p_hash); uid:=s->'user'->>'id';
 WITH solves AS (SELECT v."userId",count(*) AS cnt,count(*) FILTER(WHERE v."isFirstBlood") AS fb,max(v."solvedAt") AS last_at FROM public."Solve" v JOIN strawlabs_private.practice_enabled e ON e.challenge_id=v."challengeId" WHERE v."competitionId" IS NULL AND v."teamId" IS NULL AND v."solvedAt"<=cutoff GROUP BY v."userId"), totals AS (SELECT t."userId",sum(t."deltaPoints") AS points FROM public."ScoreTransaction" t LEFT JOIN public."Solve" v ON v.id=t."solveId" LEFT JOIN public."HintUnlock" hu ON hu.id=t."hintUnlockId" LEFT JOIN public."Hint" h ON h.id=hu."hintId" JOIN strawlabs_private.practice_enabled e ON e.challenge_id=coalesce(v."challengeId",h."challengeId") WHERE t."competitionId" IS NULL AND t."teamId" IS NULL AND t."createdAt"<=cutoff AND ((v.id IS NOT NULL AND v."competitionId" IS NULL AND v."teamId" IS NULL AND v."solvedAt"<=cutoff) OR (v.id IS NULL AND hu.id IS NOT NULL AND hu."competitionId" IS NULL AND hu."teamId" IS NULL AND hu."unlockedAt"<=cutoff AND t.type='HINT_PENALTY')) GROUP BY t."userId"), ranked AS (SELECT row_number() OVER(ORDER BY greatest(0,coalesce(t.points,0)) DESC,coalesce(v.cnt,0) DESC,v.last_at ASC NULLS LAST,u.id) AS rank,u.id AS "entityId",'INDIVIDUAL' AS "entityType",u."displayName" AS name,u.username AS "slugOrUsername",u.country,greatest(0,coalesce(t.points,0)) AS "totalPoints",coalesce(v.cnt,0) AS "solveCount",coalesce(v.fb,0) AS "firstBloodCount",v.last_at AS "lastSolveAt" FROM public."User" u LEFT JOIN solves v ON v."userId"=u.id LEFT JOIN totals t ON t."userId"=u.id WHERE u."accountStatus"='ACTIVE' AND u."deletedAt" IS NULL AND (v."userId" IS NOT NULL OR t."userId" IS NOT NULL)), paged AS (SELECT * FROM ranked ORDER BY rank OFFSET (p_page-1)*p_limit LIMIT p_limit)
 SELECT (SELECT count(*) FROM ranked),(SELECT to_jsonb(r) FROM ranked r WHERE r."entityId"=uid),coalesce(jsonb_agg(to_jsonb(paged) ORDER BY rank),'[]'::jsonb) INTO n,own,items FROM paged;
 SELECT coalesce(jsonb_agg(to_jsonb(r) ORDER BY r."solvedAt" DESC,r.id),'[]'::jsonb) INTO recent FROM (SELECT v.id,coalesce((SELECT sum(t."deltaPoints") FROM public."ScoreTransaction" t WHERE t."solveId"=v.id AND t.type IN ('SOLVE','DYNAMIC_RECALC') AND t."createdAt"<=cutoff),0) AS "pointsAwarded",v."isFirstBlood",v."solvedAt",jsonb_build_object('username',u.username,'displayName',u."displayName") AS "user",NULL::text AS team,jsonb_build_object('slug',c.slug,'title',c.title) AS challenge FROM public."Solve" v JOIN strawlabs_private.practice_challenge c ON c.id=v."challengeId" JOIN public."User" u ON u.id=v."userId" WHERE v."solvedAt"<=cutoff AND v."teamId" IS NULL AND v."competitionId" IS NULL AND u."accountStatus"='ACTIVE' AND u."deletedAt" IS NULL AND EXISTS(SELECT 1 FROM public."PlatformSettings" WHERE id='default' AND "challengesVisible") ORDER BY v."solvedAt" DESC,v.id LIMIT 12) r;
 SELECT coalesce(jsonb_agg(to_jsonb(k) ORDER BY k.slug),'[]'::jsonb) INTO cats FROM (SELECT a.id,a.slug,a.name,count(DISTINCT c.id) AS "publishedChallengeCount",count(v.id) AS "totalSolves",count(v.id) FILTER(WHERE v."isFirstBlood") AS "firstBloodCount" FROM public."Category" a LEFT JOIN public."ChallengeCategory" cc ON cc."categoryId"=a.id LEFT JOIN strawlabs_private.practice_challenge c ON c.id=cc."challengeId" AND EXISTS(SELECT 1 FROM public."PlatformSettings" WHERE id='default' AND "challengesVisible") LEFT JOIN public."Solve" v ON v."challengeId"=c.id AND v."solvedAt"<=cutoff AND v."competitionId" IS NULL AND v."teamId" IS NULL GROUP BY a.id,a.slug,a.name) k;
 RETURN jsonb_build_object('scope','GLOBAL','entityType','INDIVIDUAL','entries',items,'currentUserEntry',own,'recentSolves',recent,'categoryStats',cats,'pagination',jsonb_build_object('page',p_page,'limit',p_limit,'total',n,'totalPages',greatest(1,ceil(n::numeric/p_limit))),'freeze',jsonb_build_object('isFrozen',frozen IS NOT NULL AND frozen<=timezone('UTC',clock_timestamp()),'freezeAt',frozen));
END $$;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA strawlabs_private,strawlabs_edge FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA strawlabs_edge TO service_role;
NOTIFY pgrst,'reload schema';
COMMIT;
