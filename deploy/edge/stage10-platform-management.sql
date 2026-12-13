-- Stage 10: additive admin extensions; requires Stage 9. No production data deleted.
BEGIN;
CREATE TABLE IF NOT EXISTS strawlabs_private.solo_award (
 id text PRIMARY KEY, event_id text NOT NULL, user_id text NOT NULL,
 delta integer NOT NULL CHECK(delta BETWEEN -10000 AND 10000 AND delta<>0),
 reason text NOT NULL CHECK(length(reason) BETWEEN 3 AND 500),
 actor_id text NOT NULL REFERENCES public."User"(id), created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 request_id text NOT NULL UNIQUE CHECK(length(request_id) BETWEEN 16 AND 64),
 FOREIGN KEY(event_id,user_id) REFERENCES strawlabs_private.solo_entry(event_id,user_id)
);
CREATE INDEX IF NOT EXISTS solo_award_event_time ON strawlabs_private.solo_award(event_id,created_at,user_id);
CREATE TABLE IF NOT EXISTS strawlabs_private.site_appearance (
 id text PRIMARY KEY CHECK(id='default'), theme text NOT NULL CHECK(theme IN ('ember','ocean','jade','violet'))
);
INSERT INTO strawlabs_private.site_appearance VALUES('default','ember') ON CONFLICT DO NOTHING;
CREATE TABLE IF NOT EXISTS strawlabs_private.page_media (
 id text PRIMARY KEY, name text NOT NULL CHECK(length(name) BETWEEN 1 AND 120),
 mime text NOT NULL CHECK(mime IN ('image/png','image/jpeg','image/webp')),
 content bytea NOT NULL CHECK(octet_length(content) BETWEEN 12 AND 262144),
 created_at timestamptz NOT NULL DEFAULT clock_timestamp(), actor_id text NOT NULL REFERENCES public."User"(id)
);
ALTER TABLE strawlabs_private.solo_award ENABLE ROW LEVEL SECURITY;
ALTER TABLE strawlabs_private.site_appearance ENABLE ROW LEVEL SECURITY;
ALTER TABLE strawlabs_private.page_media ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON strawlabs_private.solo_award,strawlabs_private.site_appearance,strawlabs_private.page_media FROM PUBLIC,anon,authenticated,service_role;
-- Keep all existing ranking semantics, add ledger deltas at the same freeze/end cutoff.
CREATE OR REPLACE FUNCTION strawlabs_private.solo_rank(p_event text,p_cutoff timestamptz)
RETURNS TABLE(rank bigint,user_id text,username text,points bigint,solves bigint,"lastSolveAt" timestamptz)
LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 WITH solved AS MATERIALIZED (SELECT a.* FROM strawlabs_private.solo_attempt a WHERE a.event_id=p_event AND a.correct AND a.submitted_at<p_cutoff),
 counts AS (SELECT challenge_id,count(*) n FROM solved GROUP BY challenge_id),
 totals AS (SELECT a.user_id,sum(strawlabs_private.solo_points(c,n.n)+CASE WHEN a.first_blood THEN c.bonus ELSE 0 END) points,count(*) solves,max(a.submitted_at) last_solve FROM solved a JOIN counts n ON n.challenge_id=a.challenge_id JOIN strawlabs_private.solo_challenge c ON c.id=a.challenge_id GROUP BY a.user_id),
 penalties AS (SELECT u.user_id,sum(u.cost) cost FROM strawlabs_private.solo_hint_unlock u WHERE u.event_id=p_event AND u.unlocked_at<p_cutoff GROUP BY u.user_id),
 awards AS (SELECT a.user_id,sum(a.delta) delta FROM strawlabs_private.solo_award a WHERE a.event_id=p_event AND a.created_at<p_cutoff GROUP BY a.user_id),
 net AS (SELECT r.user_id,r.username,greatest(0,coalesce(v.points,0)-coalesce(p.cost,0)+coalesce(w.delta,0)) points,coalesce(v.solves,0) solves,v.last_solve,r.registered_at FROM strawlabs_private.solo_entry r LEFT JOIN totals v ON v.user_id=r.user_id LEFT JOIN penalties p ON p.user_id=r.user_id LEFT JOIN awards w ON w.user_id=r.user_id WHERE r.event_id=p_event AND NOT r.disqualified)
 SELECT row_number() OVER(ORDER BY n.points DESC,n.solves DESC,n.last_solve ASC NULLS LAST,n.registered_at,n.user_id),n.user_id,n.username,n.points,n.solves,n.last_solve FROM net n;
$$;
CREATE OR REPLACE FUNCTION strawlabs_edge.platform_appearance() RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $$
 SELECT jsonb_build_object('theme',a.theme,'platformName',p."platformName",'maintenanceMode',p."maintenanceMode",'maintenanceMessage',p."maintenanceMessage") FROM strawlabs_private.site_appearance a CROSS JOIN public."PlatformSettings" p WHERE a.id='default' AND p.id='default';
$$;
-- Public library images are deliberately public even when embedded on a private page.
CREATE OR REPLACE FUNCTION strawlabs_edge.page_media_read(p_id text) RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $$
 SELECT jsonb_build_object('mime',mime,'content',replace(encode(content,'base64'),E'\n','')) FROM strawlabs_private.page_media WHERE id=p_id;
$$;
CREATE OR REPLACE FUNCTION strawlabs_edge.admin_platform_v10(p_hash text,p_csrf text,p_op text,p_id text,p_data jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE s jsonb; uid text; perms jsonb; roles jsonb; target_roles jsonb; u public."User"%ROWTYPE; ev strawlabs_private.solo_event%ROWTYPE; j jsonb; target text; reason text; delta_value integer; request_key text; existing strawlabs_private.solo_award%ROWTYPE; ts timestamptz; media_bytes bytea; media_mime text; new_id text; display_name text; country_value text; bio_value text;
BEGIN
 IF p_op NOT IN ('user-history','user-edit','awards','award-create','event-export','theme-save','media-list','media-create','media-delete') THEN RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','Unknown management operation.'); END IF;
 IF p_op='user-edit' THEN PERFORM pg_advisory_xact_lock(77131003); END IF;
 s:=strawlabs_private.session_data(p_hash); IF s IS NULL THEN RETURN strawlabs_private.problem(401,'UNAUTHORIZED','Login required.'); END IF;
 uid:=s#>>'{user,id}'; perms:=s->'user'->'permissions'; roles:=s->'user'->'roles';
 IF NOT coalesce(roles ?| ARRAY['SUPER_ADMIN','PLATFORM_ADMIN'],false) THEN RETURN strawlabs_private.problem(403,'FORBIDDEN','Administrator required.'); END IF;
 IF p_op IN ('user-edit','award-create','theme-save','media-create','media-delete') AND NOT coalesce(strawlabs_private.digest_equal(s->>'csrfToken',p_csrf),false) THEN RETURN strawlabs_private.problem(403,'CSRF_INVALID','Invalid CSRF token.'); END IF;
 IF p_op IN ('user-history','user-edit') THEN
  IF NOT coalesce(perms ? 'user:manage',false) THEN RETURN strawlabs_private.problem(403,'FORBIDDEN','User management permission required.'); END IF;
  SELECT * INTO u FROM public."User" WHERE id=p_id AND "deletedAt" IS NULL;
  IF NOT FOUND THEN RETURN strawlabs_private.problem(404,'NOT_FOUND','User not found.'); END IF;
  IF p_op='user-edit' THEN
   SELECT * INTO u FROM public."User" WHERE id=p_id AND "deletedAt" IS NULL FOR UPDATE;
   IF NOT FOUND THEN RETURN strawlabs_private.problem(404,'NOT_FOUND','User not found.'); END IF;
   target_roles:=strawlabs_private.admin_roles(u.id);
   IF u.id=uid OR target_roles ? 'SUPER_ADMIN' OR (target_roles ? 'PLATFORM_ADMIN' AND NOT (roles ? 'SUPER_ADMIN')) THEN RETURN strawlabs_private.problem(403,'PROTECTED_ACCOUNT','Protected account.'); END IF;
   IF jsonb_typeof(p_data) IS DISTINCT FROM 'object' OR EXISTS(SELECT 1 FROM jsonb_object_keys(p_data) k WHERE k NOT IN ('displayName','country','bio')) THEN RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','Only profile fields can be edited here.'); END IF;
   display_name:=trim(p_data->>'displayName');country_value:=nullif(upper(trim(p_data->>'country')),'');bio_value:=nullif(trim(p_data->>'bio'),'');
   IF NOT coalesce(length(display_name) BETWEEN 2 AND 48,false) OR (country_value IS NOT NULL AND country_value !~ '^[A-Z]{2}$') OR length(bio_value)>500 THEN RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','Invalid profile fields.'); END IF;
   UPDATE public."User" SET "displayName"=display_name,country=country_value,bio=bio_value,"updatedAt"=timezone('UTC',now()),version=version+1 WHERE id=p_id;
   PERFORM strawlabs_private.admin_audit(uid,'USER_ADMIN','PROFILE_UPDATED','User',p_id);
   RETURN jsonb_build_object('ok',true);
  END IF;
  RETURN jsonb_build_object('profile',jsonb_build_object('displayName',u."displayName",'country',u.country,'bio',u.bio),
   'practiceSolves',(SELECT count(*) FROM public."Solve" WHERE "userId"=p_id AND "competitionId" IS NULL),
   'practiceSubmissions',(SELECT count(*) FROM public."Submission" WHERE "userId"=p_id AND "competitionId" IS NULL),
   'eventSolves',(SELECT count(*) FROM strawlabs_private.solo_attempt WHERE user_id=p_id AND correct),
   'eventSubmissions',(SELECT count(*) FROM strawlabs_private.solo_attempt WHERE user_id=p_id),
   'history',coalesce((SELECT jsonb_agg(to_jsonb(q) ORDER BY q.at DESC) FROM (SELECT a.submitted_at at,c.title,e.title AS event,a.correct FROM strawlabs_private.solo_attempt a JOIN strawlabs_private.solo_challenge c ON c.id=a.challenge_id JOIN strawlabs_private.solo_event e ON e.id=a.event_id WHERE a.user_id=p_id UNION ALL SELECT a."submittedAt" AT TIME ZONE 'UTC',c.title,'Practice',a."isCorrect" FROM public."Submission" a JOIN public."Challenge" c ON c.id=a."challengeId" WHERE a."userId"=p_id AND a."competitionId" IS NULL ORDER BY at DESC LIMIT 50) q),'[]'::jsonb),
   'events',coalesce((SELECT jsonb_agg(to_jsonb(q) ORDER BY q."startsAt" DESC) FROM (SELECT e.id,e.title,e.starts_at AS "startsAt",r.disqualified,(SELECT count(*) FROM strawlabs_private.solo_attempt a WHERE a.event_id=e.id AND a.user_id=p_id AND a.correct) solves,(SELECT b.points FROM strawlabs_private.solo_rank(e.id,least(clock_timestamp(),e.ends_at)) b WHERE b.user_id=p_id) points,coalesce((SELECT sum(a.delta) FROM strawlabs_private.solo_award a WHERE a.event_id=e.id AND a.user_id=p_id),0) adjustments FROM strawlabs_private.solo_entry r JOIN strawlabs_private.solo_event e ON e.id=r.event_id WHERE r.user_id=p_id ORDER BY e.starts_at DESC LIMIT 50) q),'[]'::jsonb));
 END IF;
 IF p_op IN ('awards','award-create','event-export') THEN
  IF NOT coalesce(perms ? 'competition:manage',false) THEN RETURN strawlabs_private.problem(403,'FORBIDDEN','Competition management permission required.'); END IF;
  IF p_op='award-create' THEN SELECT * INTO ev FROM strawlabs_private.solo_event WHERE id=p_id FOR UPDATE; ELSE SELECT * INTO ev FROM strawlabs_private.solo_event WHERE id=p_id; END IF;
  IF NOT FOUND THEN RETURN strawlabs_private.problem(404,'NOT_FOUND','Event not found.'); END IF;
  IF p_op='awards' THEN RETURN jsonb_build_object('items',coalesce((SELECT jsonb_agg(to_jsonb(q) ORDER BY q.created_at DESC) FROM (SELECT a.id,a.user_id,r.username,a.delta,a.reason,a.created_at,u.username AS actor FROM strawlabs_private.solo_award a JOIN strawlabs_private.solo_entry r ON r.event_id=a.event_id AND r.user_id=a.user_id JOIN public."User" u ON u.id=a.actor_id WHERE a.event_id=p_id ORDER BY a.created_at DESC,a.id LIMIT 100) q),'[]'::jsonb)); END IF;
  IF p_op='event-export' THEN
   -- Explicit non-secret template. No flags/digests, account information, attempts or scores.
   IF (SELECT count(*) FROM strawlabs_private.solo_challenge WHERE event_id=p_id)>200 THEN RETURN strawlabs_private.problem(409,'EXPORT_LIMIT','Export supports at most 200 challenges.'); END IF;
   PERFORM strawlabs_private.admin_audit(uid,'COMPETITION','EVENT_TEMPLATE_EXPORTED','SoloEvent',p_id);
   RETURN jsonb_build_object('version',1,'type','strawlabs-event-template','event',jsonb_build_object('title',ev.title,'description',ev.description),'challenges',coalesce((SELECT jsonb_agg(jsonb_build_object('title',c.title,'description',c.description,'category',c.category,'difficulty',c.difficulty,'connectionInfo',c.connection_info,'initialPoints',c.initial_points,'minPoints',c.min_points,'decay',c.decay,'scoring',c.scoring,'bonus',c.bonus,'maxAttempts',c.max_attempts,'flagType',c.flag_type,'flagValue','REPLACE_WITH_REAL_FLAG') ORDER BY c.title,c.id) FROM strawlabs_private.solo_challenge c WHERE c.event_id=p_id),'[]'::jsonb));
  END IF;
  IF NOT coalesce(perms ? 'competition:transition',false) THEN RETURN strawlabs_private.problem(403,'FORBIDDEN','Competition transition permission required.'); END IF;
  target:=p_data->>'userId';reason:=trim(p_data->>'reason');request_key:=p_data->>'requestId';
  IF NOT coalesce(length(reason) BETWEEN 3 AND 500 AND request_key ~ '^[a-zA-Z0-9-]{16,64}$' AND (p_data->>'delta') ~ '^-?[0-9]{1,5}$',false) THEN RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','Provide a signed integer, reason and request ID.'); END IF;
  delta_value:=(p_data->>'delta')::integer;
  IF delta_value=0 OR delta_value NOT BETWEEN -10000 AND 10000 THEN RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','Adjustment must be nonzero and within 10000 points.'); END IF;
  SELECT * INTO existing FROM strawlabs_private.solo_award WHERE request_id=request_key;
  IF FOUND THEN IF existing.event_id=p_id AND existing.user_id=target AND existing.actor_id=uid AND existing.delta=delta_value AND existing.reason=reason THEN RETURN jsonb_build_object('ok',true,'id',existing.id); END IF; RETURN strawlabs_private.problem(409,'REQUEST_CONFLICT','Request ID already used.'); END IF;
  ts:=clock_timestamp();
  IF ev.state<>'PUBLISHED' OR ev.finalized_at IS NOT NULL OR ts<ev.starts_at OR ts>=ev.ends_at THEN RETURN strawlabs_private.problem(409,'EVENT_LOCKED','Awards are allowed only during a live, unfinalized event.'); END IF;
  IF target=uid OR NOT EXISTS(SELECT 1 FROM strawlabs_private.solo_entry r WHERE r.event_id=p_id AND r.user_id=target AND NOT r.disqualified) THEN RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','Select another registered, eligible participant.'); END IF;
  new_id:=strawlabs_private.new_id();
  INSERT INTO strawlabs_private.solo_award(id,event_id,user_id,delta,reason,actor_id,created_at,request_id) VALUES(new_id,p_id,target,delta_value,reason,uid,ts,request_key);
  INSERT INTO public."AuditLog"(id,"actorId",category,action,"entityType","entityId",metadata) VALUES(strawlabs_private.new_id(),uid,'COMPETITION','SOLO_MANUAL_AWARD','SoloEvent',p_id,jsonb_build_object('userId',target,'delta',delta_value,'reason',reason,'awardId',new_id)::text);
  RETURN jsonb_build_object('ok',true,'id',new_id);
 END IF;
 IF p_op='theme-save' THEN
  IF NOT coalesce(perms ? 'platform:settings:manage',false) THEN RETURN strawlabs_private.problem(403,'FORBIDDEN','Platform settings permission required.'); END IF;
  IF NOT coalesce(p_data->>'theme' IN ('ember','ocean','jade','violet'),false) THEN RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','Invalid theme.'); END IF;
  UPDATE strawlabs_private.site_appearance SET theme=p_data->>'theme' WHERE id='default';
  PERFORM strawlabs_private.admin_audit(uid,'SYSTEM','THEME_UPDATED','PlatformSettings','default'); RETURN jsonb_build_object('ok',true);
 END IF;
 IF p_op='media-list' THEN RETURN jsonb_build_object('items',coalesce((SELECT jsonb_agg(jsonb_build_object('id',m.id,'name',m.name,'mime',m.mime,'size',octet_length(m.content)) ORDER BY m.created_at DESC) FROM strawlabs_private.page_media m),'[]'::jsonb)); END IF;
 PERFORM pg_advisory_xact_lock(77131010);
 IF p_op='media-delete' THEN
  DELETE FROM strawlabs_private.page_media WHERE id=p_id; IF NOT FOUND THEN RETURN strawlabs_private.problem(404,'NOT_FOUND','Image not found.'); END IF;
  PERFORM strawlabs_private.admin_audit(uid,'SYSTEM','PAGE_MEDIA_DELETED','PageMedia',p_id); RETURN jsonb_build_object('ok',true);
 END IF;
 IF (SELECT count(*) FROM strawlabs_private.page_media)>=40 THEN RETURN strawlabs_private.problem(409,'MEDIA_LIMIT','Media library is limited to 40 images.'); END IF;
 media_mime:=p_data->>'mime';
 IF NOT coalesce(media_mime IN ('image/png','image/jpeg','image/webp') AND length(trim(p_data->>'name')) BETWEEN 1 AND 120 AND length(p_data->>'content') BETWEEN 16 AND 349528 AND (p_data->>'content') ~ '^[A-Za-z0-9+/]+={0,2}$',false) THEN RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','Invalid image.'); END IF;
 media_bytes:=decode(p_data->>'content','base64');
 IF octet_length(media_bytes) NOT BETWEEN 12 AND 262144 OR NOT (CASE media_mime WHEN 'image/png' THEN substring(media_bytes from 1 for 8)=decode('89504e470d0a1a0a','hex') WHEN 'image/jpeg' THEN substring(media_bytes from 1 for 3)=decode('ffd8ff','hex') ELSE substring(media_bytes from 1 for 4)=decode('52494646','hex') AND substring(media_bytes from 9 for 4)=decode('57454250','hex') END) THEN RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','Image signature or size invalid.'); END IF;
 new_id:=strawlabs_private.new_id(); INSERT INTO strawlabs_private.page_media(id,name,mime,content,actor_id) VALUES(new_id,trim(p_data->>'name'),media_mime,media_bytes,uid);
 PERFORM strawlabs_private.admin_audit(uid,'SYSTEM','PAGE_MEDIA_CREATED','PageMedia',new_id); RETURN jsonb_build_object('id',new_id);
EXCEPTION WHEN unique_violation THEN RETURN strawlabs_private.problem(409,'CONFLICT','Duplicate request.'); WHEN invalid_parameter_value OR invalid_text_representation OR numeric_value_out_of_range OR check_violation OR not_null_violation THEN RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','Invalid input.');
END $$;
REVOKE ALL ON FUNCTION strawlabs_private.solo_rank(text,timestamptz),strawlabs_edge.admin_platform_v10(text,text,text,text,jsonb),strawlabs_edge.platform_appearance(),strawlabs_edge.page_media_read(text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION strawlabs_edge.admin_platform_v10(text,text,text,text,jsonb),strawlabs_edge.platform_appearance(),strawlabs_edge.page_media_read(text) TO service_role;
NOTIFY pgrst,'reload schema';
COMMIT;
