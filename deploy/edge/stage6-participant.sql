BEGIN;
CREATE OR REPLACE FUNCTION strawlabs_edge.notifications_access(p_hash text,p_csrf text,p_op text,p_id text,p_data jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE s jsonb; uid text; pg integer; lim integer; unread boolean; n bigint; items jsonb;
BEGIN
 s:=strawlabs_private.session_data(p_hash);IF s IS NULL THEN RETURN strawlabs_private.problem(401,'UNAUTHORIZED','Login required.'); END IF;uid:=s->'user'->>'id';
 IF p_op='list' THEN
  pg:=coalesce((p_data->>'page')::int,1);lim:=coalesce((p_data->>'limit')::int,25);unread:=coalesce((p_data->>'unreadOnly')::boolean,false);
  IF pg NOT BETWEEN 1 AND 10000 OR lim NOT BETWEEN 1 AND 50 THEN RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','Invalid pagination.'); END IF;
  WITH matches AS MATERIALIZED (SELECT * FROM public."Notification" WHERE "userId"=uid AND (NOT unread OR NOT "isRead")), paged AS (SELECT id,type,title,message,CASE WHEN "linkUrl" ~ '^/[A-Za-z0-9_/-]+$' AND "linkUrl" NOT LIKE '//%' THEN "linkUrl" ELSE NULL END AS "linkUrl","isRead","readAt","createdAt" FROM matches ORDER BY "createdAt" DESC,id LIMIT lim OFFSET (pg-1)*lim)
  SELECT (SELECT count(*) FROM matches),coalesce(jsonb_agg(to_jsonb(q) ORDER BY q."createdAt" DESC,q.id),'[]'::jsonb) INTO n,items FROM paged q;
  RETURN jsonb_build_object('notifications',items,'unreadCount',(SELECT count(*) FROM public."Notification" WHERE "userId"=uid AND NOT "isRead"),'pagination',jsonb_build_object('page',pg,'limit',lim,'total',n,'totalPages',greatest(1,ceil(n::numeric/lim))));
 END IF;
 IF NOT strawlabs_private.digest_equal(s->>'csrfToken',p_csrf) THEN RETURN strawlabs_private.problem(403,'CSRF_INVALID','Invalid CSRF token.'); END IF;
 IF p_op='read' THEN
  UPDATE public."Notification" SET "isRead"=true,"readAt"=coalesce("readAt",timezone('UTC',now())) WHERE id=p_id AND "userId"=uid;
  IF NOT FOUND THEN RETURN strawlabs_private.problem(404,'NOT_FOUND','Notification not found.'); END IF;
 ELSIF p_op='read-all' THEN UPDATE public."Notification" SET "isRead"=true,"readAt"=timezone('UTC',now()) WHERE "userId"=uid AND NOT "isRead";
 ELSE RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','Invalid notification operation.'); END IF;
 RETURN jsonb_build_object('updated',true);
END $$;
CREATE OR REPLACE FUNCTION strawlabs_private.practice_solve_notification() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE c public."Challenge"%ROWTYPE;
BEGIN
 IF NEW."competitionId" IS NOT NULL OR NEW."teamId" IS NOT NULL OR NOT EXISTS(SELECT 1 FROM strawlabs_private.practice_enabled WHERE challenge_id=NEW."challengeId") THEN RETURN NEW; END IF;
 SELECT * INTO c FROM public."Challenge" WHERE id=NEW."challengeId";
 INSERT INTO public."Notification"(id,"userId",type,title,message,"linkUrl","dedupeKey") VALUES(strawlabs_private.new_id(),NEW."userId",'SOLVE',CASE WHEN NEW."isFirstBlood" THEN 'First Blood!' ELSE 'Challenge solved' END,'You solved '||c.title,'/challenges/'||c.slug, 'solve:'||NEW.id) ON CONFLICT("userId","dedupeKey") DO NOTHING;
 RETURN NEW;
END $$;
-- Trigger fires in the same transaction as the solve.
DROP TRIGGER IF EXISTS strawlabs_edge_solve_notification ON public."Solve";
CREATE TRIGGER strawlabs_edge_solve_notification AFTER INSERT ON public."Solve" FOR EACH ROW EXECUTE FUNCTION strawlabs_private.practice_solve_notification();
CREATE OR REPLACE FUNCTION strawlabs_edge.edge_profile(p_hash text,p_username text) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE s jsonb; u public."User"%ROWTYPE; cutoff timestamp; own boolean; hidden boolean; awards jsonb; pts bigint; solves bigint; cfg public."PlatformSettings"%ROWTYPE;
BEGIN
 SELECT * INTO u FROM public."User" WHERE username=p_username AND "accountStatus"='ACTIVE' AND "deletedAt" IS NULL;
 IF NOT FOUND THEN RETURN strawlabs_private.problem(404,'NOT_FOUND','Profile not found.'); END IF;
 s:=strawlabs_private.session_data(p_hash);own:=coalesce(s->'user'->>'id'=u.id,false);
 SELECT * INTO cfg FROM public."PlatformSettings" WHERE id='default';
 IF NOT own AND (NOT cfg."scoreboardVisible" OR cfg."maintenanceMode") THEN RETURN strawlabs_private.problem(403,'FORBIDDEN','Public profiles are unavailable.'); END IF;
 cutoff:=timezone('UTC',clock_timestamp()); IF NOT own THEN cutoff:=least(cutoff,coalesce(cfg."scoreboardFreezeAt",cutoff)); END IF;
 SELECT greatest(0,coalesce(sum(t."deltaPoints"),0)) INTO pts FROM public."ScoreTransaction" t LEFT JOIN public."Solve" v ON v.id=t."solveId" LEFT JOIN public."HintUnlock" hu ON hu.id=t."hintUnlockId" LEFT JOIN public."Hint" h ON h.id=hu."hintId" JOIN strawlabs_private.practice_enabled e ON e.challenge_id=coalesce(v."challengeId",h."challengeId") WHERE t."userId"=u.id AND t."competitionId" IS NULL AND t."teamId" IS NULL AND t."createdAt"<=cutoff AND ((v.id IS NOT NULL AND v."competitionId" IS NULL AND v."teamId" IS NULL AND v."solvedAt"<=cutoff) OR (v.id IS NULL AND hu.id IS NOT NULL AND hu."competitionId" IS NULL AND hu."teamId" IS NULL AND hu."unlockedAt"<=cutoff AND t.type='HINT_PENALTY'));
 SELECT count(*) INTO solves FROM public."Solve" v JOIN strawlabs_private.practice_enabled e ON e.challenge_id=v."challengeId" WHERE v."userId"=u.id AND v."competitionId" IS NULL AND v."teamId" IS NULL AND v."solvedAt"<=cutoff;
 hidden:=NOT u."showAchievementsOnProfile" AND NOT own;
 SELECT CASE WHEN hidden THEN '[]'::jsonb ELSE coalesce(jsonb_agg(to_jsonb(q) ORDER BY q."awardedAt" DESC),'[]'::jsonb) END INTO awards FROM (SELECT a.id,b.code,a."awardedName" name,a."awardedDescription" description,a."awardedTier" tier,a."awardedAt" FROM public."UserAchievement" a JOIN public."Achievement" b ON b.id=a."achievementId" WHERE a."userId"=u.id AND a."competitionId" IS NULL AND a."awardedAt"<=cutoff ORDER BY a."awardedAt" DESC LIMIT 100)q;
 RETURN jsonb_build_object('profile',jsonb_build_object('username',u.username,'displayName',u."displayName",'country',u.country,'bio',u.bio,'joinedAt',u."createdAt",'totalPoints',pts,'solveCount',solves),'achievementsHidden',hidden,'achievements',awards);
END $$;
CREATE OR REPLACE FUNCTION strawlabs_edge.edge_privacy(p_hash text,p_csrf text,p_show boolean) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE s jsonb;uid text;
BEGIN
 s:=strawlabs_private.session_data(p_hash);IF s IS NULL THEN RETURN strawlabs_private.problem(401,'UNAUTHORIZED','Login required.'); END IF;
 IF NOT strawlabs_private.digest_equal(s->>'csrfToken',p_csrf) THEN RETURN strawlabs_private.problem(403,'CSRF_INVALID','Invalid CSRF token.'); END IF;
 IF p_show IS NULL THEN RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','Boolean setting required.'); END IF;
 uid:=s->'user'->>'id';UPDATE public."User" SET "showAchievementsOnProfile"=p_show,"updatedAt"=timezone('UTC',now()) WHERE id=uid;
 RETURN jsonb_build_object('showAchievementsOnProfile',p_show);
END $$;
-- Public, platform-wide announcements only. No competition announcement leak.
CREATE OR REPLACE FUNCTION strawlabs_edge.edge_announcements(p_hash text,p_csrf text,p_op text,p_id text,p_data jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE s jsonb;uid text;aid text;a public."Announcement"%ROWTYPE; title_text text; body_text text; pinned boolean;
BEGIN
 IF p_op='list' THEN RETURN jsonb_build_object('announcements',coalesce((SELECT jsonb_agg(to_jsonb(q) ORDER BY q."isPinned" DESC,q."publishedAt" DESC,q.id) FROM (SELECT ann.id,ann.title,ann.body,ann."isPinned",ann."publishedAt",jsonb_build_object('username',u.username,'displayName',u."displayName") author FROM public."Announcement" ann JOIN public."User" u ON u.id=ann."authorId" WHERE ann."competitionId" IS NULL AND ann."publishedAt"<=timezone('UTC',now()) ORDER BY ann."isPinned" DESC,ann."publishedAt" DESC,ann.id LIMIT 50)q),'[]'::jsonb)); END IF;
 IF p_op NOT IN ('create','edit','delete') THEN RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','Invalid announcement operation.'); END IF;
 PERFORM pg_advisory_xact_lock(77131003);
 s:=strawlabs_private.session_data(p_hash);IF s IS NULL THEN RETURN strawlabs_private.problem(401,'UNAUTHORIZED','Login required.'); END IF;
 IF NOT (s->'user'->'permissions' ? 'announcement:publish' AND s->'user'->'roles' ?| ARRAY['SUPER_ADMIN','PLATFORM_ADMIN']) THEN RETURN strawlabs_private.problem(403,'FORBIDDEN','Platform announcement permission required.'); END IF;
 IF NOT strawlabs_private.digest_equal(s->>'csrfToken',p_csrf) THEN RETURN strawlabs_private.problem(403,'CSRF_INVALID','Invalid CSRF token.'); END IF;uid:=s->'user'->>'id';
 IF p_op<>'create' THEN SELECT * INTO a FROM public."Announcement" WHERE id=p_id AND "competitionId" IS NULL FOR UPDATE; IF NOT FOUND THEN RETURN strawlabs_private.problem(404,'NOT_FOUND','Announcement not found.'); END IF; END IF;
 IF p_op='delete' THEN DELETE FROM public."Announcement" WHERE id=a.id;PERFORM strawlabs_private.admin_audit(uid,'SYSTEM','ANNOUNCEMENT_DELETED','Announcement',a.id);RETURN jsonb_build_object('deleted',true); END IF;
 title_text:=coalesce(p_data->>'title',a.title);body_text:=coalesce(p_data->>'body',a.body);
 IF NOT coalesce(length(trim(title_text)) BETWEEN 3 AND 120 AND length(body_text) BETWEEN 1 AND 5000,false) OR (p_data ? 'isPinned' AND jsonb_typeof(p_data->'isPinned') IS DISTINCT FROM 'boolean') THEN RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','Invalid announcement details.'); END IF;
 pinned:=coalesce((p_data->>'isPinned')::boolean,a."isPinned",false);
 IF p_op='create' THEN aid:=strawlabs_private.new_id();INSERT INTO public."Announcement"(id,"authorId",title,body,"isPinned","publishedAt","updatedAt") VALUES(aid,uid,title_text,body_text,pinned,date_trunc('milliseconds',timezone('UTC',now())),timezone('UTC',now())); ELSE aid:=a.id;UPDATE public."Announcement" SET title=title_text,body=body_text,"isPinned"=pinned,"updatedAt"=timezone('UTC',now()) WHERE id=aid; END IF;
 PERFORM strawlabs_private.admin_audit(uid,'SYSTEM',CASE WHEN p_op='create' THEN 'ANNOUNCEMENT_CREATED' ELSE 'ANNOUNCEMENT_UPDATED' END,'Announcement',aid);
 RETURN jsonb_build_object('announcement', (SELECT jsonb_build_object('id',x.id,'title',x.title,'body',x.body,'isPinned',x."isPinned",'publishedAt',x."publishedAt") FROM public."Announcement" x WHERE id=aid));
END $$;
CREATE OR REPLACE FUNCTION strawlabs_edge.admin_content_status() RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $$
 SELECT jsonb_build_object('status','ok','modules',jsonb_build_array('admin','practice-hints','private-attachments','notifications','profiles','announcements'));
$$;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA strawlabs_private,strawlabs_edge FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA strawlabs_edge TO service_role;
NOTIFY pgrst,'reload schema';
COMMIT;
