-- Additive support queues and event announcements. Requires stages 5-7.
BEGIN;
DO $$ BEGIN
 IF to_regprocedure('strawlabs_edge.session_create_guarded(uuid,text,text,text)') IS NULL OR has_function_privilege('service_role','strawlabs_edge.session_create(uuid,text,text)','EXECUTE') THEN RAISE EXCEPTION 'Apply stage7-security-hardening.sql before stage8'; END IF;
END $$;
CREATE TABLE IF NOT EXISTS strawlabs_private.solo_notice (
 id text PRIMARY KEY, event_id text NOT NULL REFERENCES strawlabs_private.solo_event(id),
 title text NOT NULL CHECK(length(title) BETWEEN 3 AND 120), message text NOT NULL CHECK(length(message) BETWEEN 1 AND 3000),
 created_by text NOT NULL REFERENCES public."User"(id), created_at timestamptz NOT NULL DEFAULT clock_timestamp(), withdrawn boolean NOT NULL DEFAULT false
);
CREATE TABLE IF NOT EXISTS strawlabs_private.solo_issue (
 id text PRIMARY KEY, event_id text NOT NULL, challenge_id text NOT NULL, user_id text NOT NULL,
 message text NOT NULL CHECK(length(message) BETWEEN 5 AND 1500), created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 closed_at timestamptz, closed_by text REFERENCES public."User"(id), response text CHECK(length(response)<=1000),
 FOREIGN KEY(event_id,challenge_id) REFERENCES strawlabs_private.solo_challenge(event_id,id),
 FOREIGN KEY(event_id,user_id) REFERENCES strawlabs_private.solo_entry(event_id,user_id)
);
CREATE TABLE IF NOT EXISTS strawlabs_private.recovery_request (
 id text PRIMARY KEY, identifier text NOT NULL CHECK(length(identifier) BETWEEN 3 AND 254), contact text NOT NULL CHECK(length(contact) BETWEEN 3 AND 254),
 created_at timestamptz NOT NULL DEFAULT clock_timestamp(), closed_at timestamptz, closed_by text REFERENCES public."User"(id)
);
CREATE INDEX IF NOT EXISTS solo_notice_event_time ON strawlabs_private.solo_notice(event_id,created_at DESC,id);
CREATE INDEX IF NOT EXISTS solo_issue_event_time ON strawlabs_private.solo_issue(event_id,created_at DESC,id);
CREATE INDEX IF NOT EXISTS solo_issue_user_time ON strawlabs_private.solo_issue(user_id,created_at DESC);
CREATE INDEX IF NOT EXISTS recovery_open_time ON strawlabs_private.recovery_request(created_at DESC) WHERE closed_at IS NULL;
DO $$ DECLARE x text; BEGIN FOREACH x IN ARRAY ARRAY['solo_notice','solo_issue','recovery_request'] LOOP
 EXECUTE format('ALTER TABLE strawlabs_private.%I ENABLE ROW LEVEL SECURITY',x);
 EXECUTE format('REVOKE ALL ON strawlabs_private.%I FROM PUBLIC,anon,authenticated,service_role',x);
END LOOP; END $$;
-- Public recovery submission: never look up the supplied identifier or confirm account existence.
CREATE OR REPLACE FUNCTION strawlabs_edge.recovery_request_submit(p_ip text,p_identifier text,p_contact text) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE k text; expiry timestamptz; n integer;
BEGIN
 IF NOT coalesce(p_ip ~ '^[a-f0-9]{64}$',false) OR NOT coalesce(length(trim(p_identifier)) BETWEEN 3 AND 254,false) OR NOT coalesce(length(trim(p_contact)) BETWEEN 3 AND 254,false) OR p_identifier ~ '[[:cntrl:]]' OR p_contact ~ '[[:cntrl:]]' THEN RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','Invalid recovery request.'); END IF;
 FOREACH k IN ARRAY ARRAY['recovery-ip:'||p_ip,'recovery-global'] LOOP
  expiry:=clock_timestamp()+interval '1 hour';
  INSERT INTO strawlabs_private.login_bucket AS b(bucket,expires_at,attempts) VALUES(k,expiry,1)
  ON CONFLICT(bucket) DO UPDATE SET attempts=CASE WHEN b.expires_at<=clock_timestamp() THEN 1 ELSE least(b.attempts+1,1000000) END,expires_at=CASE WHEN b.expires_at<=clock_timestamp() THEN expiry ELSE b.expires_at END RETURNING attempts INTO n;
  IF n>(CASE WHEN k='recovery-global' THEN 50 ELSE 3 END) THEN RETURN strawlabs_private.problem(429,'RATE_LIMITED','Too many recovery requests. Try later.'); END IF;
 END LOOP;
 IF (SELECT count(*) FROM strawlabs_private.recovery_request WHERE closed_at IS NULL)>=500 THEN RETURN strawlabs_private.problem(429,'RATE_LIMITED','Recovery queue is temporarily full. Try later.'); END IF;
 INSERT INTO strawlabs_private.recovery_request(id,identifier,contact) VALUES(strawlabs_private.new_id(),trim(p_identifier),trim(p_contact));
 RETURN jsonb_build_object('accepted',true);
END $$;
CREATE OR REPLACE FUNCTION strawlabs_edge.competition_experience(p_hash text,p_csrf text,p_op text,p_id text,p_data jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE s jsonb; uid text; staff boolean; e strawlabs_private.solo_event%ROWTYPE; rid text; msg text; ttl text; items jsonb; t timestamptz:=clock_timestamp();
BEGIN
 IF p_op='notices' THEN
  IF NOT EXISTS(SELECT 1 FROM public."PlatformSettings" WHERE id='default' AND NOT "maintenanceMode") THEN RETURN strawlabs_private.problem(403,'FORBIDDEN','Events unavailable.'); END IF;
  SELECT * INTO e FROM strawlabs_private.solo_event WHERE slug=p_id AND state='PUBLISHED';
  IF NOT FOUND THEN RETURN strawlabs_private.problem(404,'NOT_FOUND','Event not found.'); END IF;
  SELECT coalesce(jsonb_agg(to_jsonb(q) ORDER BY q.created_at DESC,q.id),'[]'::jsonb) INTO items FROM (SELECT id,title,message,created_at FROM strawlabs_private.solo_notice WHERE event_id=e.id AND NOT withdrawn ORDER BY created_at DESC,id LIMIT 50) q;
  RETURN jsonb_build_object('items',items);
 END IF;
 s:=strawlabs_private.session_data(p_hash); IF s IS NULL THEN RETURN strawlabs_private.problem(401,'UNAUTHORIZED','Login required.'); END IF;
 uid:=s#>>'{user,id}'; staff:=coalesce((s->'user'->'roles' ?| ARRAY['SUPER_ADMIN','PLATFORM_ADMIN']) AND (s->'user'->'permissions' ? 'competition:manage'),false);
 IF p_op NOT IN ('recovery-list','staff-list','my-issues') AND NOT strawlabs_private.digest_equal(s->>'csrfToken',p_csrf) THEN RETURN strawlabs_private.problem(403,'CSRF_INVALID','Invalid CSRF token.'); END IF;
 IF p_op IN ('recovery-list','recovery-close') THEN
  IF NOT coalesce((s->'user'->'roles' ? 'SUPER_ADMIN') AND (s->'user'->'permissions' ? 'user:manage'),false) THEN RETURN strawlabs_private.problem(403,'FORBIDDEN','Super Admin required.'); END IF;
  IF p_op='recovery-list' THEN
   SELECT coalesce(jsonb_agg(to_jsonb(q) ORDER BY q.created_at,q.id),'[]'::jsonb) INTO items FROM (SELECT id,identifier,contact,created_at FROM strawlabs_private.recovery_request WHERE closed_at IS NULL ORDER BY created_at,id LIMIT 100) q;
   RETURN jsonb_build_object('items',items);
  END IF;
  UPDATE strawlabs_private.recovery_request SET closed_at=t,closed_by=uid WHERE id=p_id AND closed_at IS NULL;
  IF NOT FOUND THEN RETURN strawlabs_private.problem(404,'NOT_FOUND','Open recovery request not found.'); END IF;
  PERFORM strawlabs_private.admin_audit(uid,'USER_ADMIN','RECOVERY_REQUEST_CLOSED','RecoveryRequest',p_id);
  RETURN jsonb_build_object('ok',true);
 END IF;
 IF p_op IN ('staff-list','notice-create','notice-withdraw','issue-close') THEN
  IF NOT staff THEN RETURN strawlabs_private.problem(403,'FORBIDDEN','Event administrator required.'); END IF;
  IF p_op='staff-list' THEN SELECT * INTO e FROM strawlabs_private.solo_event WHERE id=p_id; ELSE SELECT * INTO e FROM strawlabs_private.solo_event WHERE id=p_id FOR UPDATE; END IF;
  IF NOT FOUND THEN RETURN strawlabs_private.problem(404,'NOT_FOUND','Event not found.'); END IF;
  t:=clock_timestamp();
  IF p_op='staff-list' THEN
   RETURN jsonb_build_object('notices',coalesce((SELECT jsonb_agg(to_jsonb(q) ORDER BY q.created_at DESC,q.id) FROM (SELECT id,title,message,created_at,withdrawn FROM strawlabs_private.solo_notice WHERE event_id=e.id ORDER BY created_at DESC,id LIMIT 100) q),'[]'::jsonb),
    'issues',coalesce((SELECT jsonb_agg(to_jsonb(q) ORDER BY q.closed_at NULLS FIRST,q.created_at,q.id) FROM (SELECT i.id,i.challenge_id,c.title AS challenge,r.username,i.message,i.created_at,i.closed_at,i.response FROM strawlabs_private.solo_issue i JOIN strawlabs_private.solo_challenge c ON c.id=i.challenge_id JOIN strawlabs_private.solo_entry r ON r.event_id=i.event_id AND r.user_id=i.user_id WHERE i.event_id=e.id ORDER BY i.closed_at NULLS FIRST,i.created_at,i.id LIMIT 100) q),'[]'::jsonb));
  END IF;
  IF p_op IN ('notice-create','notice-withdraw') AND NOT coalesce(s->'user'->'permissions' ? 'announcement:publish',false) THEN RETURN strawlabs_private.problem(403,'FORBIDDEN','Announcement permission required.'); END IF;
  IF p_op='notice-create' THEN
   ttl:=trim(p_data->>'title'); msg:=trim(p_data->>'message');
   IF e.state<>'PUBLISHED' OR t>=e.ends_at THEN RETURN strawlabs_private.problem(409,'EVENT_LOCKED','Publish announcements only before or during a published event.'); END IF;
   IF NOT coalesce(length(ttl) BETWEEN 3 AND 120,false) OR NOT coalesce(length(msg) BETWEEN 1 AND 3000,false) THEN RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','Invalid announcement.'); END IF;
   IF (SELECT count(*) FROM strawlabs_private.solo_notice WHERE event_id=e.id)>=100 THEN RETURN strawlabs_private.problem(409,'LIMIT','Announcement limit reached.'); END IF;
   rid:=strawlabs_private.new_id(); INSERT INTO strawlabs_private.solo_notice(id,event_id,title,message,created_by) VALUES(rid,e.id,ttl,msg,uid);
  ELSIF p_op='notice-withdraw' THEN
   rid:=p_data->>'id'; UPDATE strawlabs_private.solo_notice SET withdrawn=true WHERE id=rid AND event_id=e.id AND NOT withdrawn;
   IF NOT FOUND THEN RETURN strawlabs_private.problem(404,'NOT_FOUND','Announcement not found.'); END IF;
  ELSE
   rid:=p_data->>'id'; msg:=trim(p_data->>'response');
   IF NOT coalesce(length(msg) BETWEEN 3 AND 1000,false) THEN RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','Resolution required.'); END IF;
   UPDATE strawlabs_private.solo_issue SET closed_at=t,closed_by=uid,response=msg WHERE id=rid AND event_id=e.id AND closed_at IS NULL;
   IF NOT FOUND THEN RETURN strawlabs_private.problem(404,'NOT_FOUND','Open report not found.'); END IF;
  END IF;
  PERFORM strawlabs_private.admin_audit(uid,'COMPETITION','SOLO_'||upper(replace(p_op,'-','_')),'SoloEvent',e.id);
  RETURN jsonb_build_object('ok',true,'id',rid);
 END IF;
 IF p_op NOT IN ('my-issues','issue-create') THEN RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','Unknown operation.'); END IF;
 SELECT * INTO e FROM strawlabs_private.solo_event WHERE slug=p_id AND state='PUBLISHED';
 IF NOT FOUND THEN RETURN strawlabs_private.problem(404,'NOT_FOUND','Event not found.'); END IF;
 IF NOT EXISTS(SELECT 1 FROM strawlabs_private.solo_entry r WHERE r.event_id=e.id AND r.user_id=uid AND NOT r.disqualified) THEN RETURN strawlabs_private.problem(403,'FORBIDDEN','Registered participant required.'); END IF;
 IF p_op='my-issues' THEN
  SELECT coalesce(jsonb_agg(to_jsonb(q) ORDER BY q.created_at DESC,q.id),'[]'::jsonb) INTO items FROM (SELECT i.id,i.challenge_id,c.title AS challenge,i.message,i.created_at,i.closed_at,i.response FROM strawlabs_private.solo_issue i JOIN strawlabs_private.solo_challenge c ON c.id=i.challenge_id WHERE i.event_id=e.id AND i.user_id=uid ORDER BY i.created_at DESC,i.id LIMIT 30) q;
  RETURN jsonb_build_object('items',items);
 END IF;
 IF t<e.starts_at OR t>=e.ends_at OR NOT coalesce(s->'user'->'permissions' ? 'arena:participate',false) OR NOT EXISTS(SELECT 1 FROM public."PlatformSettings" WHERE id='default' AND "challengesVisible" AND NOT "maintenanceMode") THEN RETURN strawlabs_private.problem(403,'EVENT_LOCKED','Reports are available during live play.'); END IF;
 rid:=p_data->>'challengeId'; msg:=trim(p_data->>'message');
 IF NOT EXISTS(SELECT 1 FROM strawlabs_private.solo_challenge c WHERE c.id=rid AND c.event_id=e.id AND c.visibility='PUBLIC') THEN RETURN strawlabs_private.problem(404,'NOT_FOUND','Challenge not available.'); END IF;
 IF NOT coalesce(length(msg) BETWEEN 5 AND 1500,false) THEN RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','Report must be 5-1500 characters.'); END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('solo-issue:'||uid,0));
 IF (SELECT count(*) FROM strawlabs_private.solo_issue WHERE user_id=uid AND created_at>t-interval '1 hour')>=5 OR (SELECT count(*) FROM strawlabs_private.solo_issue WHERE user_id=uid AND event_id=e.id)>=30 THEN RETURN strawlabs_private.problem(429,'RATE_LIMITED','Report limit reached.'); END IF;
 INSERT INTO strawlabs_private.solo_issue(id,event_id,challenge_id,user_id,message) VALUES(strawlabs_private.new_id(),e.id,rid,uid,msg) RETURNING id INTO rid;
 RETURN jsonb_build_object('ok',true,'id',rid);
END $$;
-- Atomic import: existing challenge-save RPC performs all field checks, flag protection and audit.
-- Use the same event lifecycle lock order as solo_admin. Roll back the entire batch on any error.
CREATE OR REPLACE FUNCTION strawlabs_edge.solo_bulk_import(p_hash text,p_csrf text,p_id text,p_rows jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE s jsonb; e strawlabs_private.solo_event%ROWTYPE; item jsonb; j jsonb; n integer:=0;
BEGIN
 s:=strawlabs_private.session_data(p_hash); IF s IS NULL THEN RETURN strawlabs_private.problem(401,'UNAUTHORIZED','Login required.'); END IF;
 IF NOT coalesce((s->'user'->'roles' ?| ARRAY['SUPER_ADMIN','PLATFORM_ADMIN']) AND (s->'user'->'permissions' ?& ARRAY['competition:manage','challenge:edit','challenge:flag:configure']),false) THEN RETURN strawlabs_private.problem(403,'FORBIDDEN','Event and challenge permissions required.'); END IF;
 IF NOT strawlabs_private.digest_equal(s->>'csrfToken',p_csrf) THEN RETURN strawlabs_private.problem(403,'CSRF_INVALID','Invalid CSRF token.'); END IF;
 IF jsonb_typeof(p_rows) IS DISTINCT FROM 'array' THEN RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','Invalid bulk import.'); END IF;
 IF jsonb_array_length(p_rows) NOT BETWEEN 1 AND 20 THEN RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','Import 1-20 challenges.'); END IF;
 PERFORM pg_advisory_xact_lock(77131500);
 SELECT * INTO e FROM strawlabs_private.solo_event WHERE id=p_id FOR UPDATE;
 IF NOT FOUND THEN RETURN strawlabs_private.problem(404,'NOT_FOUND','Event not found.'); END IF;
 IF NOT (e.state='DRAFT' OR (e.state='PUBLISHED' AND clock_timestamp()<e.starts_at)) THEN RETURN strawlabs_private.problem(409,'EVENT_LOCKED','Bulk import is available before the event starts.'); END IF;
 IF (SELECT count(*) FROM strawlabs_private.solo_challenge WHERE event_id=e.id)+jsonb_array_length(p_rows)>100 THEN RETURN strawlabs_private.problem(409,'LIMIT','Maximum 100 challenges per event.'); END IF;
 BEGIN
  FOR item IN SELECT value FROM jsonb_array_elements(p_rows) LOOP
   IF jsonb_typeof(item) IS DISTINCT FROM 'object' OR item ? 'id' OR item ? 'flagValue' OR item->>'visibility' IS DISTINCT FROM 'PRIVATE' OR NOT coalesce((item->>'digest') ~ '^[a-f0-9]{64}$',false) THEN j:=strawlabs_private.problem(400,'VALIDATION_ERROR','Invalid private challenge row.'); RAISE SQLSTATE 'P7001'; END IF;
   IF EXISTS(SELECT 1 FROM strawlabs_private.solo_challenge c WHERE c.event_id=e.id AND lower(trim(c.title))=lower(trim(item->>'title'))) THEN j:=strawlabs_private.problem(409,'DUPLICATE','A challenge with that title already exists.'); RAISE SQLSTATE 'P7001'; END IF;
   j:=strawlabs_edge.solo_admin(p_hash,p_csrf,'challenge-save-v2',e.id,item);
   IF j IS NULL OR j ? 'error' OR j#>>'{event,id}' IS DISTINCT FROM e.id THEN
    IF j IS NULL OR NOT (j ? 'error') THEN j:=strawlabs_private.problem(503,'DATABASE_UNAVAILABLE','Import failed.'); END IF;
    RAISE SQLSTATE 'P7001';
   END IF;
   n:=n+1;
  END LOOP;
  IF e.state='PUBLISHED' AND clock_timestamp()>=e.starts_at THEN j:=strawlabs_private.problem(409,'EVENT_LOCKED','Event started during import.'); RAISE SQLSTATE 'P7001'; END IF;
 EXCEPTION WHEN SQLSTATE 'P7001' THEN RETURN j;
 END;
 RETURN jsonb_build_object('imported',n);
END $$;
REVOKE ALL ON FUNCTION strawlabs_edge.solo_bulk_import(text,text,text,jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION strawlabs_edge.solo_bulk_import(text,text,text,jsonb) TO service_role;
REVOKE ALL ON FUNCTION strawlabs_edge.recovery_request_submit(text,text,text),strawlabs_edge.competition_experience(text,text,text,text,jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION strawlabs_edge.recovery_request_submit(text,text,text),strawlabs_edge.competition_experience(text,text,text,text,jsonb) TO service_role;
-- Refresh only the untouched original seed rules; never overwrite custom CMS content.
UPDATE public."SitePage" SET content=$newrules$## Solo competition rules
- Compete individually with one account. No sharing flags, solutions, hints or accounts during the event.
- Attack only designated challenge targets. Do not scan, exploit or disrupt StrawLabs, its API, hosting or other participants.
- Submit flags before the server-side event closing time. Do not brute-force flags.
- Static and dynamic points, First Blood and hint deductions follow challenge settings. Dynamic points may change; total event points cannot fall below zero.
- Rank is based on score, then solves, then earliest last solve. Frozen results are provisional until the event ends.
- Use private challenge issue reports. Never include flags or solutions in public announcements.
- Organizers may disqualify accounts for rule violations. Finalized rankings are official.$newrules$, "updatedAt"=timezone('UTC',now())
WHERE slug='rules' AND content=$oldrules$## 01 Fair Play & Flag Integrity
- Sharing flags, solution write-ups, or unlocked hints across competing individuals or teams during an active competition is strictly prohibited.
- Participants may not register or compete on multiple teams within the same competition.
- Attempted brute-forcing of flag submission endpoints is rate-limited and audited.

## 02 Platform Scope & Infrastructure
- All StrawLabs challenges use the static Jeopardy downloadable-artifact format. Solve challenges locally on your own workstation.
- Do not run automated scanners, denial-of-service traffic, or exploitation payloads against StrawLabs web servers, APIs, or other participants.
- If you discover a platform vulnerability, submit a report via the Contact page under Security Disclosure.

## 03 Teams, Eligibility & Roster Locks
- Competitions enforce configured participation modes (INDIVIDUAL, TEAM, or HYBRID) and team size bounds.
- When roster locking is enabled, team memberships cannot be altered once a competition transitions to LIVE.
- Challenge Authors and Competition Organizers cannot earn scored solves on challenges or competitions they author or manage.

## 04 Scoring, Hints & Tie-Breaking
- Dynamic challenges decay quadratically from initialPoints toward minPoints as solve counts increase, according to competition policy.
- First Blood awards bonus points (when enabled) exclusively to the first eligible solver.
- Hint penalties deduct atomically at unlock time and cap at remaining challenge points unless negative scores are explicitly configured.
- Leaderboard ties break by: (1) higher total score, (2) more solved challenges, (3) earlier last solve timestamp.$oldrules$;
NOTIFY pgrst,'reload schema';
COMMIT;
