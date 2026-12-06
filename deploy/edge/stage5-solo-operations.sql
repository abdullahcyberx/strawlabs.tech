-- Apply after stage5-event-edit.sql. No existing records are removed.
BEGIN;
ALTER TABLE strawlabs_private.solo_entry ADD COLUMN IF NOT EXISTS disqualified boolean NOT NULL DEFAULT false;
ALTER TABLE strawlabs_private.solo_entry ADD COLUMN IF NOT EXISTS moderation_reason text;
ALTER TABLE strawlabs_private.solo_event ADD COLUMN IF NOT EXISTS finalized_at timestamptz;
CREATE TABLE IF NOT EXISTS strawlabs_private.solo_file (
 id text PRIMARY KEY, challenge_id text NOT NULL REFERENCES strawlabs_private.solo_challenge(id) ON DELETE CASCADE,
 original_name text NOT NULL CHECK(length(original_name) BETWEEN 1 AND 120),
 size_bytes integer NOT NULL CHECK(size_bytes BETWEEN 1 AND 2097152),
 sha256 text NOT NULL CHECK(sha256 ~ '^[a-f0-9]{64}$'), committed boolean NOT NULL DEFAULT false,
 created_by text NOT NULL REFERENCES public."User"(id), created_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
CREATE TABLE IF NOT EXISTS strawlabs_private.solo_hint (
 id text PRIMARY KEY, challenge_id text NOT NULL REFERENCES strawlabs_private.solo_challenge(id) ON DELETE CASCADE,
 title text NOT NULL CHECK(length(title) BETWEEN 1 AND 120), content text NOT NULL CHECK(length(content) BETWEEN 1 AND 4000),
 cost integer NOT NULL CHECK(cost BETWEEN 0 AND 10000)
);
CREATE TABLE IF NOT EXISTS strawlabs_private.solo_hint_unlock (
 hint_id text REFERENCES strawlabs_private.solo_hint(id), event_id text NOT NULL, user_id text NOT NULL,
 cost integer NOT NULL CHECK(cost>=0), unlocked_at timestamptz NOT NULL DEFAULT clock_timestamp(), PRIMARY KEY(hint_id,user_id),
 FOREIGN KEY(event_id,user_id) REFERENCES strawlabs_private.solo_entry(event_id,user_id)
);
CREATE INDEX IF NOT EXISTS solo_hint_event_user ON strawlabs_private.solo_hint_unlock(event_id,user_id,unlocked_at);
CREATE INDEX IF NOT EXISTS solo_attempt_event_time ON strawlabs_private.solo_attempt(event_id,submitted_at DESC,id);
CREATE INDEX IF NOT EXISTS solo_file_challenge ON strawlabs_private.solo_file(challenge_id);
CREATE INDEX IF NOT EXISTS solo_hint_challenge ON strawlabs_private.solo_hint(challenge_id);
DO $$ DECLARE t text; BEGIN FOREACH t IN ARRAY ARRAY['solo_file','solo_hint','solo_hint_unlock'] LOOP EXECUTE format('ALTER TABLE strawlabs_private.%I ENABLE ROW LEVEL SECURITY',t); EXECUTE format('REVOKE ALL ON strawlabs_private.%I FROM PUBLIC,anon,authenticated,service_role',t); END LOOP; END $$;
-- Rank from one source for scoreboard and export. Historical solve counts/first blood are retained
-- for scoring stability when a participant is disqualified; their own rank is removed.
CREATE OR REPLACE FUNCTION strawlabs_private.solo_rank(p_event text,p_cutoff timestamptz)
RETURNS TABLE(rank bigint,user_id text,username text,points bigint,solves bigint,"lastSolveAt" timestamptz)
LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 WITH solved AS MATERIALIZED (SELECT a.* FROM strawlabs_private.solo_attempt a WHERE a.event_id=p_event AND a.correct AND a.submitted_at<p_cutoff),
 counts AS (SELECT challenge_id,count(*) n FROM solved GROUP BY challenge_id),
 totals AS (SELECT a.user_id,sum(strawlabs_private.solo_points(c,n.n)+CASE WHEN a.first_blood THEN c.bonus ELSE 0 END) points,count(*) solves,max(a.submitted_at) last_solve FROM solved a JOIN counts n ON n.challenge_id=a.challenge_id JOIN strawlabs_private.solo_challenge c ON c.id=a.challenge_id GROUP BY a.user_id),
 penalties AS (SELECT u.user_id,sum(u.cost) cost FROM strawlabs_private.solo_hint_unlock u WHERE u.event_id=p_event AND u.unlocked_at<p_cutoff GROUP BY u.user_id),
 net AS (SELECT r.user_id,r.username,greatest(0,coalesce(v.points,0)-coalesce(p.cost,0)) points,coalesce(v.solves,0) solves,v.last_solve,r.registered_at FROM strawlabs_private.solo_entry r LEFT JOIN totals v ON v.user_id=r.user_id LEFT JOIN penalties p ON p.user_id=r.user_id WHERE r.event_id=p_event AND NOT r.disqualified)
 SELECT row_number() OVER(ORDER BY n.points DESC,n.solves DESC,n.last_solve ASC NULLS LAST,n.registered_at,n.user_id),n.user_id,n.username,n.points,n.solves,n.last_solve FROM net n;
$$;
REVOKE ALL ON FUNCTION strawlabs_private.solo_rank(text,timestamptz) FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION strawlabs_edge.solo_ops(p_hash text,p_csrf text,p_op text,p_id text,p_data jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE s jsonb; uid text; e strawlabs_private.solo_event%ROWTYPE; c strawlabs_private.solo_challenge%ROWTYPE; h strawlabs_private.solo_hint%ROWTYPE; f strawlabs_private.solo_file%ROWTYPE; admin_ok boolean; writable boolean; t timestamptz; target text; reason text; pg integer; lim integer; j jsonb; n bigint; hint_cost integer; name text; sz integer; dig text; cid text;
BEGIN
 s:=strawlabs_private.session_data(p_hash); IF s IS NULL THEN RETURN strawlabs_private.problem(401,'UNAUTHORIZED','Login required.'); END IF;
 uid:=s#>>'{user,id}'; admin_ok:=coalesce((s->'user'->'roles' ?| ARRAY['SUPER_ADMIN','PLATFORM_ADMIN']) AND (s->'user'->'permissions' ? 'competition:manage'),false);
 IF p_op NOT IN ('participants','submissions','results','content','download','admin-content') AND NOT strawlabs_private.digest_equal(s->>'csrfToken',p_csrf) THEN RETURN strawlabs_private.problem(403,'CSRF_INVALID','Invalid CSRF token.'); END IF;
 IF p_op IN ('participants','submissions','results','disqualify','reinstate','finalize') THEN
  IF NOT admin_ok THEN RETURN strawlabs_private.problem(403,'FORBIDDEN','Event administrator required.'); END IF;
  IF p_op IN ('disqualify','reinstate','finalize') THEN SELECT * INTO e FROM strawlabs_private.solo_event WHERE id=p_id FOR UPDATE; ELSE SELECT * INTO e FROM strawlabs_private.solo_event WHERE id=p_id; END IF;
  IF NOT FOUND THEN RETURN strawlabs_private.problem(404,'NOT_FOUND','Event not found.'); END IF;
  t:=clock_timestamp();
  IF p_op IN ('participants','submissions','results') THEN
   pg:=coalesce((p_data->>'page')::int,1);lim:=coalesce((p_data->>'limit')::int,50);
   IF pg NOT BETWEEN 1 AND 10000 OR lim NOT BETWEEN 1 AND 100 THEN RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','Invalid pagination.'); END IF;
   IF p_op='participants' THEN
    WITH x AS MATERIALIZED (SELECT r.user_id AS "userId",r.username,r.registered_at AS "registeredAt",r.disqualified,r.moderation_reason AS reason FROM strawlabs_private.solo_entry r WHERE r.event_id=e.id), q AS (SELECT * FROM x ORDER BY "registeredAt","userId" LIMIT lim OFFSET (pg-1)*lim) SELECT (SELECT count(*) FROM x),coalesce(jsonb_agg(to_jsonb(q) ORDER BY "registeredAt","userId"),'[]'::jsonb) INTO n,j FROM q;
   ELSIF p_op='submissions' THEN
    WITH x AS MATERIALIZED (SELECT a.id,r.username,sc.title,a.correct,a.first_blood AS "firstBlood",a.submitted_at AS "submittedAt",r.disqualified FROM strawlabs_private.solo_attempt a JOIN strawlabs_private.solo_entry r ON r.event_id=a.event_id AND r.user_id=a.user_id JOIN strawlabs_private.solo_challenge sc ON sc.id=a.challenge_id WHERE a.event_id=e.id AND (coalesce(p_data->>'userId','')='' OR a.user_id=p_data->>'userId') AND (coalesce(p_data->>'challengeId','')='' OR a.challenge_id=p_data->>'challengeId')), q AS (SELECT * FROM x ORDER BY "submittedAt" DESC,id LIMIT lim OFFSET (pg-1)*lim) SELECT (SELECT count(*) FROM x),coalesce(jsonb_agg(to_jsonb(q) ORDER BY "submittedAt" DESC,id),'[]'::jsonb) INTO n,j FROM q;
   ELSE
    IF e.finalized_at IS NULL THEN RETURN strawlabs_private.problem(409,'EVENT_NOT_FINALIZED','Finalize the ended event before exporting results.'); END IF;
    WITH x AS MATERIALIZED (SELECT * FROM strawlabs_private.solo_rank(e.id,e.ends_at)),q AS (SELECT * FROM x ORDER BY rank LIMIT lim OFFSET (pg-1)*lim) SELECT (SELECT count(*) FROM x),coalesce(jsonb_agg(to_jsonb(q)-'user_id' ORDER BY rank),'[]'::jsonb) INTO n,j FROM q;
   END IF;
   RETURN jsonb_build_object('items',j,'page',pg,'total',n,'totalPages',greatest(1,ceil(n::numeric/lim)),'finalizedAt',e.finalized_at);
  END IF;
  IF NOT (s->'user'->'permissions' ? 'competition:transition') THEN RETURN strawlabs_private.problem(403,'FORBIDDEN','Event transition permission required.'); END IF;
  IF e.state<>'PUBLISHED' OR e.finalized_at IS NOT NULL THEN RETURN strawlabs_private.problem(409,'EVENT_LOCKED','Event is not published or results are finalized.'); END IF;
  IF p_op='finalize' THEN
   IF t<e.ends_at THEN RETURN strawlabs_private.problem(409,'EVENT_LOCKED','Event must end before finalization.'); END IF;
   UPDATE strawlabs_private.solo_event SET finalized_at=t WHERE id=e.id;
   PERFORM strawlabs_private.admin_audit(uid,'COMPETITION','SOLO_FINALIZED','SoloEvent',e.id);
  ELSE
   target:=p_data->>'userId';reason:=trim(p_data->>'reason');IF NOT coalesce(length(reason) BETWEEN 3 AND 500,false) THEN RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','A moderation reason is required.'); END IF;
   UPDATE strawlabs_private.solo_entry SET disqualified=(p_op='disqualify'),moderation_reason=reason WHERE event_id=e.id AND user_id=target AND disqualified IS DISTINCT FROM (p_op='disqualify');
   IF NOT FOUND THEN RETURN strawlabs_private.problem(409,'NO_CHANGE','Participant not found or status unchanged.'); END IF;
   INSERT INTO public."AuditLog"(id,"actorId",category,action,"entityType","entityId",metadata) VALUES(strawlabs_private.new_id(),uid,'COMPETITION','SOLO_'||upper(p_op),'SoloEvent',e.id,jsonb_build_object('userId',target,'reason',reason)::text);
  END IF;
  RETURN jsonb_build_object('ok',true);
 END IF;
 IF p_op NOT IN ('content','unlock','download') AND (NOT admin_ok OR NOT (s->'user'->'permissions' ? 'challenge:edit')) THEN RETURN strawlabs_private.problem(403,'FORBIDDEN','Event challenge administrator required.'); END IF;
 IF p_op='download' THEN SELECT * INTO f FROM strawlabs_private.solo_file WHERE id=p_id AND committed; IF NOT FOUND THEN RETURN strawlabs_private.problem(404,'NOT_FOUND','Attachment unavailable.'); END IF; cid:=f.challenge_id; ELSE cid:=p_id; END IF;
 SELECT * INTO c FROM strawlabs_private.solo_challenge WHERE id=cid; IF NOT FOUND THEN RETURN strawlabs_private.problem(404,'NOT_FOUND','Challenge unavailable.'); END IF;
 -- Take the event lock before the challenge lock. Same order as flag submission.
 SELECT * INTO e FROM strawlabs_private.solo_event WHERE id=c.event_id FOR SHARE;
 IF p_op IN ('content','download','admin-content') THEN SELECT * INTO c FROM strawlabs_private.solo_challenge WHERE id=cid; ELSE SELECT * INTO c FROM strawlabs_private.solo_challenge WHERE id=cid FOR UPDATE; END IF; IF NOT FOUND THEN RETURN strawlabs_private.problem(404,'NOT_FOUND','Challenge unavailable.'); END IF;
 t:=clock_timestamp(); writable:=e.state='DRAFT' OR (e.state='PUBLISHED' AND t<e.ends_at AND (t<e.starts_at OR c.visibility='PRIVATE'));
 IF p_op IN ('content','unlock','download') THEN
  IF NOT (p_op='download' AND admin_ok) THEN
   IF NOT (s->'user'->'permissions' ? 'arena:participate') OR strawlabs_private.solo_phase(e,t)<>'LIVE' OR c.visibility<>'PUBLIC' OR NOT EXISTS(SELECT 1 FROM strawlabs_private.solo_entry r WHERE r.event_id=e.id AND r.user_id=uid AND NOT r.disqualified) OR NOT EXISTS(SELECT 1 FROM public."PlatformSettings" WHERE id='default' AND "challengesVisible" AND NOT "maintenanceMode") THEN RETURN strawlabs_private.problem(404,'NOT_FOUND','Challenge content is unavailable.'); END IF;
  END IF;
  IF p_op='download' THEN
   SELECT * INTO f FROM strawlabs_private.solo_file WHERE id=p_id AND committed; IF NOT FOUND THEN RETURN strawlabs_private.problem(404,'NOT_FOUND','Attachment unavailable.'); END IF;
   RETURN jsonb_build_object('storageKey','v1/'||f.id,'originalName',f.original_name,'sizeBytes',f.size_bytes);
  END IF;
  IF p_op='unlock' THEN
   SELECT * INTO h FROM strawlabs_private.solo_hint WHERE id=p_data->>'hintId' AND challenge_id=c.id; IF NOT FOUND THEN RETURN strawlabs_private.problem(404,'NOT_FOUND','Hint not found.'); END IF;
   IF NOT EXISTS(SELECT 1 FROM strawlabs_private.solo_hint_unlock WHERE hint_id=h.id AND user_id=uid) THEN
    IF EXISTS(SELECT 1 FROM strawlabs_private.solo_attempt WHERE event_id=e.id AND challenge_id=c.id AND user_id=uid AND correct) THEN RETURN strawlabs_private.problem(409,'ALREADY_SOLVED','Hints cannot be unlocked after solving.'); END IF;
    t:=clock_timestamp(); IF t>=e.ends_at THEN RETURN strawlabs_private.problem(403,'EVENT_LOCKED','Event ended.'); END IF;
    INSERT INTO strawlabs_private.solo_hint_unlock(hint_id,event_id,user_id,cost,unlocked_at) VALUES(h.id,e.id,uid,h.cost,t) ON CONFLICT DO NOTHING;
   END IF;
   RETURN jsonb_build_object('id',h.id,'content',h.content,'cost',h.cost,'unlocked',true);
  END IF;
  RETURN jsonb_build_object('attachments',coalesce((SELECT jsonb_agg(jsonb_build_object('id',a.id,'name',a.original_name,'sizeBytes',a.size_bytes,'sha256',a.sha256) ORDER BY a.id) FROM strawlabs_private.solo_file a WHERE a.challenge_id=c.id AND a.committed),'[]'::jsonb),'hints',coalesce((SELECT jsonb_agg(jsonb_build_object('id',a.id,'title',a.title,'cost',a.cost,'unlocked',u.hint_id IS NOT NULL,'content',CASE WHEN u.hint_id IS NOT NULL THEN a.content ELSE NULL END) ORDER BY a.id) FROM strawlabs_private.solo_hint a LEFT JOIN strawlabs_private.solo_hint_unlock u ON u.hint_id=a.id AND u.user_id=uid WHERE a.challenge_id=c.id),'[]'::jsonb));
 END IF;
 IF NOT admin_ok OR NOT (s->'user'->'permissions' ? 'challenge:edit') THEN RETURN strawlabs_private.problem(403,'FORBIDDEN','Event challenge administrator required.'); END IF;
 IF p_op='admin-content' THEN RETURN jsonb_build_object('attachments',coalesce((SELECT jsonb_agg(jsonb_build_object('id',a.id,'name',a.original_name,'sizeBytes',a.size_bytes,'committed',a.committed) ORDER BY a.id) FROM strawlabs_private.solo_file a WHERE a.challenge_id=c.id),'[]'::jsonb),'hints',coalesce((SELECT jsonb_agg(to_jsonb(a) ORDER BY a.id) FROM strawlabs_private.solo_hint a WHERE a.challenge_id=c.id),'[]'::jsonb)); END IF;
 IF NOT writable THEN RETURN strawlabs_private.problem(409,'EVENT_LOCKED','Released live challenge content cannot be modified.'); END IF;
 IF p_op='hint-save' THEN
  target:=nullif(p_data->>'id','');hint_cost:=(p_data->>'cost')::int;
  IF NOT coalesce(hint_cost BETWEEN 0 AND c.initial_points AND length(trim(p_data->>'title')) BETWEEN 1 AND 120 AND length(trim(p_data->>'content')) BETWEEN 1 AND 4000,false) THEN RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','Invalid hint details.'); END IF;
  IF target IS NULL THEN IF (SELECT count(*) FROM strawlabs_private.solo_hint WHERE challenge_id=c.id)>=10 THEN RETURN strawlabs_private.problem(409,'LIMIT','Maximum 10 hints.'); END IF;
   INSERT INTO strawlabs_private.solo_hint(id,challenge_id,title,content,cost) VALUES(strawlabs_private.new_id(),c.id,p_data->>'title',p_data->>'content',hint_cost);
  ELSE UPDATE strawlabs_private.solo_hint SET title=p_data->>'title',content=p_data->>'content',cost=hint_cost WHERE id=target AND challenge_id=c.id; IF NOT FOUND THEN RETURN strawlabs_private.problem(404,'NOT_FOUND','Hint not found.'); END IF; END IF;
 ELSIF p_op='hint-delete' THEN DELETE FROM strawlabs_private.solo_hint WHERE id=p_data->>'id' AND challenge_id=c.id; IF NOT FOUND THEN RETURN strawlabs_private.problem(404,'NOT_FOUND','Hint not found.'); END IF;
 ELSIF p_op='prepare' THEN
  name:=p_data->>'originalName';sz:=(p_data->>'sizeBytes')::int;dig:=p_data->>'sha256';
  IF NOT coalesce(length(name) BETWEEN 1 AND 120 AND name ~ '^[A-Za-z0-9][A-Za-z0-9._ -]*$' AND strpos(name,'..')=0 AND right(name,1) NOT IN ('.',' ') AND sz BETWEEN 1 AND 2097152 AND dig ~ '^[a-f0-9]{64}$',false) THEN RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','Invalid attachment.'); END IF;
  IF (SELECT count(*) FROM strawlabs_private.solo_file WHERE challenge_id=c.id)>=10 THEN RETURN strawlabs_private.problem(409,'LIMIT','Maximum 10 attachment reservations. Remove failed uploads before retrying.'); END IF;
  target:=strawlabs_private.new_id(); INSERT INTO strawlabs_private.solo_file(id,challenge_id,original_name,size_bytes,sha256,created_by) VALUES(target,c.id,name,sz,dig,uid);
  RETURN jsonb_build_object('attachmentId',target,'storageKey','v1/'||target);
 ELSIF p_op='commit' THEN
  UPDATE strawlabs_private.solo_file SET committed=true WHERE id=p_data->>'attachmentId' AND challenge_id=c.id AND created_by=uid; IF NOT FOUND THEN RETURN strawlabs_private.problem(404,'NOT_FOUND','Attachment reservation not found.'); END IF;
 ELSIF p_op='file-delete' THEN DELETE FROM strawlabs_private.solo_file WHERE id=p_data->>'id' AND challenge_id=c.id; IF NOT FOUND THEN RETURN strawlabs_private.problem(404,'NOT_FOUND','Attachment not found.'); END IF;
 ELSE RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','Unknown event operation.'); END IF;
 PERFORM strawlabs_private.admin_audit(uid,'COMPETITION','SOLO_'||upper(replace(p_op,'-','_')),'SoloChallenge',c.id);
 RETURN jsonb_build_object('ok',true);
EXCEPTION WHEN check_violation OR not_null_violation OR invalid_text_representation OR numeric_value_out_of_range OR foreign_key_violation THEN RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','Invalid or locked operation.');
END $$;
REVOKE ALL ON FUNCTION strawlabs_edge.solo_ops(text,text,text,text,jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION strawlabs_edge.solo_ops(text,text,text,text,jsonb) TO service_role;
CREATE OR REPLACE FUNCTION strawlabs_edge.solo_read(p_hash text,p_op text,p_slug text,p_page integer,p_limit integer) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE s jsonb; uid text; e strawlabs_private.solo_event%ROWTYPE; t timestamptz:=clock_timestamp(); cutoff timestamptz; phase text; frozen boolean; entries jsonb; own jsonb; total bigint;
BEGIN
 s:=strawlabs_edge.session_get(p_hash); uid:=s#>>'{user,id}';
 IF NOT EXISTS(SELECT 1 FROM public."PlatformSettings" WHERE id='default' AND NOT "maintenanceMode") THEN RETURN strawlabs_private.problem(403,'FORBIDDEN','Events unavailable.'); END IF;
 IF p_op='list' THEN RETURN jsonb_build_object('serverNow',t,'events',coalesce((SELECT jsonb_agg(strawlabs_private.solo_meta(q,uid,t) ORDER BY CASE WHEN q.state='PUBLISHED' AND q.ends_at>t THEN 0 ELSE 1 END,q.starts_at DESC) FROM (SELECT * FROM strawlabs_private.solo_event WHERE state<>'DRAFT' ORDER BY CASE WHEN state='PUBLISHED' AND ends_at>t THEN 0 ELSE 1 END,starts_at DESC LIMIT 50) q),'[]'::jsonb)); END IF;
 SELECT * INTO e FROM strawlabs_private.solo_event WHERE slug=p_slug AND state<>'DRAFT'; IF NOT FOUND THEN RETURN strawlabs_private.problem(404,'NOT_FOUND','Event not found.'); END IF;
 phase:=strawlabs_private.solo_phase(e,t);
 IF p_op='get' THEN RETURN jsonb_build_object('serverNow',t,'event',strawlabs_private.solo_meta(e,uid,t)||jsonb_build_object('disqualified',EXISTS(SELECT 1 FROM strawlabs_private.solo_entry r WHERE r.event_id=e.id AND r.user_id=uid AND r.disqualified),'finalizedAt',e.finalized_at)); END IF;
 IF p_op='challenges' THEN
  IF uid IS NULL THEN RETURN strawlabs_private.problem(401,'UNAUTHORIZED','Login required.'); END IF;
  IF phase<>'LIVE' OR NOT EXISTS(SELECT 1 FROM strawlabs_private.solo_entry r WHERE r.event_id=e.id AND r.user_id=uid AND NOT r.disqualified) OR NOT (s->'user'->'permissions' ? 'arena:participate') OR NOT EXISTS(SELECT 1 FROM public."PlatformSettings" WHERE id='default' AND "challengesVisible") THEN RETURN strawlabs_private.problem(403,'EVENT_LOCKED','Challenges are available only to registered participants during the event.'); END IF;
  RETURN jsonb_build_object('challenges',coalesce((SELECT jsonb_agg(jsonb_build_object('id',c.id,'title',c.title,'description',c.description,'category',c.category,'difficulty',c.difficulty,'connectionInfo',c.connection_info,'points',strawlabs_private.solo_points(c,(SELECT count(*) FROM strawlabs_private.solo_attempt a WHERE a.challenge_id=c.id AND a.correct)),'bonus',c.bonus,'maxAttempts',c.max_attempts,'attemptCount',(SELECT count(*) FROM strawlabs_private.solo_attempt a WHERE a.challenge_id=c.id AND a.user_id=uid),'solved',EXISTS(SELECT 1 FROM strawlabs_private.solo_attempt a WHERE a.challenge_id=c.id AND a.user_id=uid AND a.correct)) ORDER BY c.category,c.initial_points,c.title,c.id) FROM strawlabs_private.solo_challenge c WHERE c.event_id=e.id AND c.visibility='PUBLIC'),'[]'::jsonb));
 ELSIF p_op='board' THEN
  IF phase NOT IN ('LIVE','ENDED') OR NOT EXISTS(SELECT 1 FROM public."PlatformSettings" WHERE id='default' AND "scoreboardVisible") THEN RETURN strawlabs_private.problem(403,'EVENT_LOCKED','Event scoreboard is not available.'); END IF;
  IF p_page IS NULL OR p_limit IS NULL OR p_page NOT BETWEEN 1 AND 10000 OR p_limit NOT BETWEEN 1 AND 100 THEN RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','Invalid pagination.'); END IF;
  frozen:=phase='LIVE' AND e.freeze_at IS NOT NULL AND t>=e.freeze_at; cutoff:=CASE WHEN frozen THEN e.freeze_at ELSE least(t,e.ends_at) END;
  WITH ranked AS MATERIALIZED (SELECT * FROM strawlabs_private.solo_rank(e.id,cutoff)), paged AS (SELECT * FROM ranked ORDER BY rank OFFSET (p_page-1)*p_limit LIMIT p_limit)
  SELECT (SELECT count(*) FROM ranked),(SELECT to_jsonb(r)-'user_id' FROM ranked r WHERE r.user_id=uid),coalesce(jsonb_agg(to_jsonb(paged)-'user_id' ORDER BY rank),'[]'::jsonb) INTO total,own,entries FROM paged;
  RETURN jsonb_build_object('entries',entries,'currentUser',own,'frozen',frozen,'final',phase='ENDED','finalized',e.finalized_at IS NOT NULL,'page',p_page,'totalPages',greatest(1,ceil(total::numeric/p_limit)));
 END IF;
 RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','Unknown event operation.');
END $$;
CREATE OR REPLACE FUNCTION strawlabs_edge.solo_write(p_hash text,p_csrf text,p_op text,p_slug text,p_challenge text,p_exact text,p_folded text) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE s jsonb; uid text; e strawlabs_private.solo_event%ROWTYPE; c strawlabs_private.solo_challenge%ROWTYPE; t timestamptz; used integer; rate integer; correct_flag boolean; n bigint; fb boolean; pts integer;
BEGIN
 s:=strawlabs_edge.session_get(p_hash); IF s IS NULL THEN RETURN strawlabs_private.problem(401,'UNAUTHORIZED','Login required.'); END IF;
 IF NOT strawlabs_private.digest_equal(s->>'csrfToken',p_csrf) THEN RETURN strawlabs_private.problem(403,'CSRF_INVALID','Invalid CSRF token.'); END IF;
 IF NOT (s->'user'->'permissions' ? 'arena:participate') THEN RETURN strawlabs_private.problem(403,'FORBIDDEN','Participation permission required.'); END IF;
 uid:=s#>>'{user,id}';
 SELECT * INTO e FROM strawlabs_private.solo_event WHERE slug=p_slug AND state='PUBLISHED' FOR SHARE; IF NOT FOUND THEN RETURN strawlabs_private.problem(404,'NOT_FOUND','Event not available.'); END IF;
 IF NOT EXISTS(SELECT 1 FROM public."PlatformSettings" WHERE id='default' AND NOT "maintenanceMode") THEN RETURN strawlabs_private.problem(403,'FORBIDDEN','Events unavailable.'); END IF;
 t:=clock_timestamp();
 IF p_op='register' THEN
  IF t>=e.starts_at OR NOT e.registration_open THEN RETURN strawlabs_private.problem(409,'REGISTRATION_CLOSED','Event registration is closed.'); END IF;
  INSERT INTO strawlabs_private.solo_entry(event_id,user_id,username) VALUES(e.id,uid,s#>>'{user,username}') ON CONFLICT DO NOTHING;
  RETURN jsonb_build_object('registered',true);
 END IF;
 IF p_op<>'submit' THEN RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','Unknown event operation.'); END IF;
 IF t<e.starts_at OR t>=e.ends_at OR NOT EXISTS(SELECT 1 FROM strawlabs_private.solo_entry WHERE event_id=e.id AND user_id=uid AND NOT disqualified) OR NOT EXISTS(SELECT 1 FROM public."PlatformSettings" WHERE id='default' AND "challengesVisible") THEN RETURN strawlabs_private.problem(403,'EVENT_LOCKED','Event is not live or you are not registered.'); END IF;
 IF NOT coalesce(p_exact ~ '^[a-f0-9]{64}$' AND p_folded ~ '^[a-f0-9]{64}$',false) THEN RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','Invalid flag.'); END IF;
 SELECT * INTO c FROM strawlabs_private.solo_challenge WHERE event_id=e.id AND id=p_challenge AND visibility='PUBLIC' FOR UPDATE; IF NOT FOUND THEN RETURN strawlabs_private.problem(404,'NOT_FOUND','Event challenge not found.'); END IF;
 IF EXISTS(SELECT 1 FROM strawlabs_private.solo_attempt WHERE challenge_id=c.id AND user_id=uid AND correct) THEN RETURN strawlabs_private.problem(409,'ALREADY_SOLVED','Challenge already solved.'); END IF;
 SELECT count(*) INTO used FROM strawlabs_private.solo_attempt WHERE challenge_id=c.id AND user_id=uid;
 IF c.max_attempts>0 AND used>=c.max_attempts THEN RETURN strawlabs_private.problem(409,'ATTEMPTS_EXHAUSTED','Maximum attempts reached.'); END IF;
 -- Same per-account bucket as practice; concurrent submissions share this limit.
 INSERT INTO strawlabs_private.submit_bucket AS b(user_id,expires_at,attempts) VALUES(uid,clock_timestamp()+interval '1 minute',1) ON CONFLICT(user_id) DO UPDATE SET attempts=CASE WHEN b.expires_at<=clock_timestamp() THEN 1 ELSE least(b.attempts+1,100000) END,expires_at=CASE WHEN b.expires_at<=clock_timestamp() THEN clock_timestamp()+interval '1 minute' ELSE b.expires_at END RETURNING attempts INTO rate;
 IF rate>coalesce((SELECT greatest(1,least(60,"flagSubmissionMaxAttemptsPerMin")) FROM public."PlatformSettings" WHERE id='default'),10) THEN RETURN strawlabs_private.problem(429,'RATE_LIMITED','Too many submissions. Try again later.'); END IF;
 -- Recheck wall clock AFTER waiting for locks. A queued request cannot solve after deadline.
 t:=clock_timestamp(); IF t<e.starts_at OR t>=e.ends_at THEN RETURN strawlabs_private.problem(403,'EVENT_LOCKED','Event is not live.'); END IF;
 correct_flag:=strawlabs_private.digest_equal(c.digest,CASE WHEN c.flag_type='STATIC_CASE_INSENSITIVE' THEN p_folded ELSE p_exact END);
 SELECT count(*) INTO n FROM strawlabs_private.solo_attempt WHERE challenge_id=c.id AND correct; fb:=correct_flag AND n=0;
 INSERT INTO strawlabs_private.solo_attempt(id,event_id,challenge_id,user_id,correct,first_blood,submitted_at) VALUES(strawlabs_private.new_id(),e.id,c.id,uid,correct_flag,fb,t);
 IF NOT correct_flag THEN RETURN jsonb_build_object('correct',false,'message','Incorrect flag.','remainingAttempts',CASE WHEN c.max_attempts=0 THEN NULL ELSE c.max_attempts-used-1 END); END IF;
 pts:=strawlabs_private.solo_points(c,n+1);
 RETURN jsonb_build_object('correct',true,'message',CASE WHEN fb THEN 'First Blood! Flag accepted.' ELSE 'Flag accepted.' END,'pointsAwarded',pts,'firstBloodBonusAwarded',CASE WHEN fb THEN c.bonus ELSE 0 END,'totalAwarded',pts+CASE WHEN fb THEN c.bonus ELSE 0 END);
END $$;

CREATE OR REPLACE FUNCTION strawlabs_edge.solo_admin(p_hash text,p_csrf text,p_op text,p_id text,p_data jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE s jsonb; uid text; e strawlabs_private.solo_event%ROWTYPE; cid text; a timestamptz; b timestamptz; f timestamptz; t timestamptz; j jsonb; d text;
BEGIN
 s:=strawlabs_private.session_data(p_hash); IF s IS NULL THEN RETURN strawlabs_private.problem(401,'UNAUTHORIZED','Login required.'); END IF;
 IF NOT (s->'user'->'roles' ?| ARRAY['SUPER_ADMIN','PLATFORM_ADMIN']) OR NOT (s->'user'->'permissions' ? 'competition:manage') THEN RETURN strawlabs_private.problem(403,'FORBIDDEN','Event administrator required.'); END IF;
 uid:=s#>>'{user,id}';
 IF p_op='list' THEN RETURN jsonb_build_object('events',coalesce((SELECT jsonb_agg(strawlabs_private.solo_meta(q,uid,clock_timestamp()) ORDER BY q.starts_at DESC) FROM (SELECT * FROM strawlabs_private.solo_event ORDER BY starts_at DESC LIMIT 100) q),'[]'::jsonb)); END IF;
 IF p_op='get' THEN
  SELECT * INTO e FROM strawlabs_private.solo_event WHERE id=p_id; IF NOT FOUND THEN RETURN strawlabs_private.problem(404,'NOT_FOUND','Event not found.'); END IF;
  RETURN jsonb_build_object('event',strawlabs_private.solo_meta(e,uid,clock_timestamp())||jsonb_build_object('finalizedAt',e.finalized_at),'challenges',coalesce((SELECT jsonb_agg(to_jsonb(c)-'digest' ORDER BY c.title,c.id) FROM strawlabs_private.solo_challenge c WHERE c.event_id=e.id),'[]'::jsonb));
 END IF;
 IF NOT strawlabs_private.digest_equal(s->>'csrfToken',p_csrf) THEN RETURN strawlabs_private.problem(403,'CSRF_INVALID','Invalid CSRF token.'); END IF;
 -- Serialize event lifecycle changes, and exclude in-flight registrations/submissions with row locks.
 PERFORM pg_advisory_xact_lock(77131500);
 IF p_op<>'create' THEN SELECT * INTO e FROM strawlabs_private.solo_event WHERE id=p_id FOR UPDATE; IF NOT FOUND THEN RETURN strawlabs_private.problem(404,'NOT_FOUND','Event not found.'); END IF; END IF;
 t:=clock_timestamp();
 IF p_op='challenge-save-v2' THEN p_op:='challenge-save'; END IF;
 IF p_op IN ('create','edit') THEN
  IF p_op='edit' AND NOT (e.state='DRAFT' OR (e.state='PUBLISHED' AND t<e.starts_at)) THEN RETURN strawlabs_private.problem(409,'EVENT_LOCKED','Schedule and settings can be edited before the event starts.'); END IF;
  IF p_op='edit' AND e.state='PUBLISHED' AND (p_data->>'slug' IS DISTINCT FROM e.slug) THEN RETURN strawlabs_private.problem(409,'EVENT_LOCKED','Published event slug cannot change.'); END IF;
  IF p_op='create' AND NOT (s->'user'->'permissions' ? 'competition:create') THEN RETURN strawlabs_private.problem(403,'FORBIDDEN','Create permission required.'); END IF;
  a:=(p_data->>'startsAt')::timestamptz; b:=(p_data->>'endsAt')::timestamptz; f:=nullif(p_data->>'freezeAt','')::timestamptz;
  IF a IS NULL OR b IS NULL OR a<=t OR b<=a OR (f IS NOT NULL AND (f<a OR f>b)) OR NOT coalesce((p_data->>'slug') ~ '^[a-z0-9]+(-[a-z0-9]+)*$',false) THEN RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','Use a valid slug and future start/end dates.'); END IF;
  IF p_op='edit' AND e.state='PUBLISHED' AND EXISTS(SELECT 1 FROM strawlabs_private.solo_event x WHERE x.id<>e.id AND x.state='PUBLISHED' AND x.starts_at<b AND x.ends_at>a) THEN RETURN strawlabs_private.problem(409,'EVENT_OVERLAP','Another published event overlaps this schedule.'); END IF;
  IF p_op='create' THEN INSERT INTO strawlabs_private.solo_event(id,slug,title,description,starts_at,ends_at,freeze_at,registration_open,created_by) VALUES(strawlabs_private.new_id(),p_data->>'slug',p_data->>'title',coalesce(p_data->>'description',''),a,b,f,coalesce((p_data->>'registrationOpen')::boolean,true),uid) RETURNING * INTO e;
  ELSE UPDATE strawlabs_private.solo_event SET slug=p_data->>'slug',title=p_data->>'title',description=coalesce(p_data->>'description',''),starts_at=a,ends_at=b,freeze_at=f,registration_open=coalesce((p_data->>'registrationOpen')::boolean,true) WHERE id=e.id RETURNING * INTO e; END IF;
 ELSIF p_op IN ('challenge-save','challenge-delete') THEN
  IF NOT (e.state='DRAFT' OR (e.state='PUBLISHED' AND t<e.ends_at)) THEN RETURN strawlabs_private.problem(409,'EVENT_LOCKED','Event challenges cannot be edited after the event closes.'); END IF;
  IF NOT (s->'user'->'permissions' ?& ARRAY['challenge:edit','challenge:flag:configure']) THEN RETURN strawlabs_private.problem(403,'FORBIDDEN','Challenge permissions required.'); END IF;
  cid:=nullif(p_data->>'id','');
  IF p_op='challenge-delete' THEN
   IF e.state<>'DRAFT' THEN RETURN strawlabs_private.problem(409,'EVENT_LOCKED','Hide a published event challenge instead of deleting it.'); END IF;
   DELETE FROM strawlabs_private.solo_challenge WHERE id=cid AND event_id=e.id; IF NOT FOUND THEN RETURN strawlabs_private.problem(404,'NOT_FOUND','Event challenge not found.'); END IF;
  ELSE
   IF e.state='PUBLISHED' AND t>=e.starts_at AND (coalesce(p_data->>'visibility','')<>'PRIVATE' OR (cid IS NOT NULL AND NOT EXISTS(SELECT 1 FROM strawlabs_private.solo_challenge WHERE id=cid AND event_id=e.id AND visibility='PRIVATE'))) THEN RETURN strawlabs_private.problem(409,'EVENT_LOCKED','Only private unreleased challenges may be added or edited during a live event.'); END IF;
   IF p_data ? 'visibility' AND coalesce(p_data->>'visibility','') NOT IN ('PUBLIC','PRIVATE') THEN RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','Invalid visibility.'); END IF;
   IF cid IS NOT NULL THEN SELECT digest INTO d FROM strawlabs_private.solo_challenge WHERE id=cid AND event_id=e.id; IF NOT FOUND THEN RETURN strawlabs_private.problem(404,'NOT_FOUND','Event challenge not found.'); END IF;
   ELSE IF (SELECT count(*) FROM strawlabs_private.solo_challenge WHERE event_id=e.id)>=100 THEN RETURN strawlabs_private.problem(409,'LIMIT','Maximum 100 challenges per event.'); END IF; cid:=strawlabs_private.new_id(); END IF;
   -- A supplied new flag is mandatory for creation or a flag-type change.
   IF p_data->>'digest' IS NULL AND EXISTS(SELECT 1 FROM strawlabs_private.solo_challenge WHERE id=cid AND flag_type<>p_data->>'flagType') THEN RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','Enter a new flag when changing flag type.'); END IF;
   IF EXISTS(SELECT 1 FROM strawlabs_private.solo_hint WHERE challenge_id=cid AND cost>(p_data->>'initialPoints')::integer) THEN RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','Reduce hint costs before lowering challenge points.'); END IF;
   IF coalesce(p_data->>'visibility','PUBLIC')='PUBLIC' AND e.state='PUBLISHED' AND EXISTS(SELECT 1 FROM strawlabs_private.solo_file WHERE challenge_id=cid AND NOT committed) THEN RETURN strawlabs_private.problem(409,'UPLOAD_PENDING','Finish or remove pending attachments first.'); END IF;
   INSERT INTO strawlabs_private.solo_challenge(id,event_id,title,description,category,difficulty,connection_info,initial_points,min_points,decay,scoring,bonus,max_attempts,flag_type,digest,visibility)
   VALUES(cid,e.id,p_data->>'title',p_data->>'description',p_data->>'category',p_data->>'difficulty',coalesce(p_data->>'connectionInfo',''),(p_data->>'initialPoints')::integer,(p_data->>'minPoints')::integer,(p_data->>'decay')::integer,p_data->>'scoring',(p_data->>'bonus')::integer,(p_data->>'maxAttempts')::integer,p_data->>'flagType',coalesce(p_data->>'digest',d),coalesce(p_data->>'visibility',(SELECT visibility FROM strawlabs_private.solo_challenge WHERE id=cid),'PUBLIC'))
   ON CONFLICT(id) DO UPDATE SET title=excluded.title,description=excluded.description,category=excluded.category,difficulty=excluded.difficulty,connection_info=excluded.connection_info,initial_points=excluded.initial_points,min_points=excluded.min_points,decay=excluded.decay,scoring=excluded.scoring,bonus=excluded.bonus,max_attempts=excluded.max_attempts,flag_type=excluded.flag_type,digest=excluded.digest,visibility=excluded.visibility;
  END IF;
 ELSIF p_op='challenge-release' THEN
  IF e.state<>'PUBLISHED' OR t>=e.ends_at OR NOT (s->'user'->'permissions' ?& ARRAY['challenge:edit','competition:transition']) THEN RETURN strawlabs_private.problem(403,'FORBIDDEN','Release requires an active published event and challenge permissions.'); END IF;
  IF EXISTS(SELECT 1 FROM strawlabs_private.solo_file WHERE challenge_id=p_data->>'id' AND NOT committed) THEN RETURN strawlabs_private.problem(409,'UPLOAD_PENDING','Remove or complete pending attachment uploads before release.'); END IF;
  UPDATE strawlabs_private.solo_challenge SET visibility='PUBLIC' WHERE id=p_data->>'id' AND event_id=e.id AND visibility='PRIVATE';
  IF NOT FOUND THEN RETURN strawlabs_private.problem(409,'EVENT_LOCKED','Challenge is not private or does not exist.'); END IF;
 ELSIF p_op IN ('publish','cancel','extend','registration') THEN
  IF NOT (s->'user'->'permissions' ? 'competition:transition') THEN RETURN strawlabs_private.problem(403,'FORBIDDEN','Event transition permission required.'); END IF;
  IF p_op='publish' THEN
   IF e.state<>'DRAFT' OR t>=e.starts_at OR NOT EXISTS(SELECT 1 FROM strawlabs_private.solo_challenge WHERE event_id=e.id AND visibility='PUBLIC') THEN RETURN strawlabs_private.problem(409,'EVENT_NOT_READY','A future draft with at least one configured challenge is required.'); END IF;
   IF EXISTS(SELECT 1 FROM strawlabs_private.solo_event x WHERE x.id<>e.id AND x.state='PUBLISHED' AND x.ends_at>e.starts_at AND x.starts_at<e.ends_at) THEN RETURN strawlabs_private.problem(409,'EVENT_OVERLAP','Another published event overlaps this schedule.'); END IF;
   IF EXISTS(SELECT 1 FROM strawlabs_private.solo_file f JOIN strawlabs_private.solo_challenge c ON c.id=f.challenge_id WHERE c.event_id=e.id AND NOT f.committed) THEN RETURN strawlabs_private.problem(409,'UPLOAD_PENDING','Remove or complete pending attachment uploads before publishing.'); END IF;
   UPDATE strawlabs_private.solo_event SET state='PUBLISHED' WHERE id=e.id RETURNING * INTO e;
  ELSIF p_op='cancel' THEN
   IF e.state<>'PUBLISHED' OR t>=e.ends_at THEN RETURN strawlabs_private.problem(409,'EVENT_LOCKED','Event is already closed.'); END IF;
   UPDATE strawlabs_private.solo_event SET state='CANCELLED',registration_open=false WHERE id=e.id RETURNING * INTO e;
  ELSIF p_op='extend' THEN
   b:=(p_data->>'endsAt')::timestamptz;
   IF e.state<>'PUBLISHED' OR t>=e.ends_at OR b IS NULL OR b<=e.ends_at OR EXISTS(SELECT 1 FROM strawlabs_private.solo_event x WHERE x.id<>e.id AND x.state='PUBLISHED' AND x.starts_at<b AND x.ends_at>e.starts_at) THEN RETURN strawlabs_private.problem(409,'EVENT_LOCKED','Extension must be before the end, later than the current end, and not overlap another event.'); END IF;
   UPDATE strawlabs_private.solo_event SET ends_at=b WHERE id=e.id RETURNING * INTO e;
  ELSE
   IF e.state<>'PUBLISHED' OR t>=e.starts_at OR jsonb_typeof(p_data->'open') IS DISTINCT FROM 'boolean' THEN RETURN strawlabs_private.problem(409,'EVENT_LOCKED','Registration can only be changed before the event starts.'); END IF;
   UPDATE strawlabs_private.solo_event SET registration_open=(p_data->>'open')::boolean WHERE id=e.id RETURNING * INTO e;
  END IF;
 ELSE RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','Unknown event operation.'); END IF;
 PERFORM strawlabs_private.admin_audit(uid,'COMPETITION','SOLO_'||upper(replace(p_op,'-','_')),'SoloEvent',e.id);
 RETURN jsonb_build_object('event',strawlabs_private.solo_meta(e,uid,clock_timestamp()));
EXCEPTION WHEN unique_violation THEN RETURN strawlabs_private.problem(409,'DUPLICATE','Slug or identifier already exists.'); WHEN check_violation OR not_null_violation OR invalid_text_representation OR invalid_datetime_format OR datetime_field_overflow OR numeric_value_out_of_range THEN RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','Invalid event or challenge configuration.');
END $$;

NOTIFY pgrst,'reload schema';
COMMIT;
