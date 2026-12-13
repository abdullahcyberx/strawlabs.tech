-- Requires Stage 8. Additive private flag display and bounded event deletion.
BEGIN;
ALTER TABLE public."SitePage" ADD COLUMN IF NOT EXISTS hidden boolean NOT NULL DEFAULT true;
ALTER TABLE public."SitePage" ADD COLUMN IF NOT EXISTS requires_auth boolean NOT NULL DEFAULT false;
-- Keep the older read RPC safe for transitional deployments.
CREATE OR REPLACE FUNCTION strawlabs_edge.public_page(p_slug text) RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path=pg_catalog AS $$
 SELECT jsonb_build_object('page',jsonb_build_object('slug',slug,'title',title,'content',content,'contentFormat',content_format,'updatedAt',"updatedAt")) FROM public."SitePage" WHERE slug=p_slug AND "isPublished" AND NOT requires_auth;
$$;
CREATE OR REPLACE FUNCTION strawlabs_edge.site_page_read(p_slug text,p_hash text) RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path=pg_catalog AS $$
 SELECT jsonb_build_object('page',jsonb_build_object('slug',slug,'title',title,'content',content,'contentFormat',content_format,'updatedAt',"updatedAt")) FROM public."SitePage" WHERE slug=p_slug AND "isPublished" AND (NOT requires_auth OR strawlabs_private.session_data(p_hash) IS NOT NULL);
$$;
CREATE OR REPLACE FUNCTION strawlabs_edge.site_page_navigation(p_hash text) RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path=pg_catalog AS $$
 SELECT jsonb_build_object('pages',coalesce(jsonb_agg(jsonb_build_object('slug',q.slug,'title',q.title) ORDER BY q."sortOrder",q.slug),'[]'::jsonb)) FROM (SELECT slug,title,"sortOrder" FROM public."SitePage" WHERE "isPublished" AND NOT hidden AND slug NOT IN ('home','about','rules','faq','contact','dashboard','events','challenges','scoreboard') AND (NOT requires_auth OR strawlabs_private.session_data(p_hash) IS NOT NULL) ORDER BY "sortOrder",slug LIMIT 50) q;
$$;
REVOKE ALL ON FUNCTION strawlabs_edge.public_page(text),strawlabs_edge.site_page_read(text,text),strawlabs_edge.site_page_navigation(text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION strawlabs_edge.public_page(text),strawlabs_edge.site_page_read(text,text),strawlabs_edge.site_page_navigation(text) TO service_role;
CREATE OR REPLACE FUNCTION strawlabs_edge.edge_pages(p_hash text,p_csrf text,p_op text,p_id text,p_data jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE s jsonb; uid text; p public."SitePage"%ROWTYPE; fmt text; content_text text; page_title text; page_slug text; ordering int; published boolean; hidden_value boolean; auth_value boolean;
BEGIN
 s:=strawlabs_private.session_data(p_hash);
 IF s IS NULL THEN RETURN strawlabs_private.problem(401,'UNAUTHORIZED','Login required.'); END IF;
 IF NOT coalesce(s->'user'->'roles' ?| ARRAY['SUPER_ADMIN','PLATFORM_ADMIN'],false) THEN RETURN strawlabs_private.problem(403,'FORBIDDEN','Page administrator required.'); END IF;
 uid:=s#>>'{user,id}';
 IF p_op='list' THEN RETURN jsonb_build_object('pages',coalesce((SELECT jsonb_agg(jsonb_build_object('id',q.id,'slug',q.slug,'title',q.title,'isPublished',q."isPublished",'sortOrder',q."sortOrder",'updatedAt',q."updatedAt",'contentFormat',q.content_format,'hidden',q.hidden,'requiresAuth',q.requires_auth) ORDER BY q."sortOrder",q.slug) FROM (SELECT * FROM public."SitePage" ORDER BY "sortOrder",slug LIMIT 200) q),'[]'::jsonb)); END IF;
 IF p_op='get' THEN SELECT * INTO p FROM public."SitePage" WHERE id=p_id; IF NOT FOUND THEN RETURN strawlabs_private.problem(404,'NOT_FOUND','Page not found.'); END IF;
 RETURN jsonb_build_object('page',to_jsonb(p)-'content_format'-'requires_auth'||jsonb_build_object('contentFormat',p.content_format,'requiresAuth',p.requires_auth)); END IF;
 IF NOT strawlabs_private.digest_equal(s->>'csrfToken',p_csrf) THEN RETURN strawlabs_private.problem(403,'CSRF_INVALID','Invalid CSRF token.'); END IF;
 IF p_op NOT IN ('create','edit','delete') THEN RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','Unknown page operation.'); END IF;
 IF p_op<>'create' THEN SELECT * INTO p FROM public."SitePage" WHERE id=p_id FOR UPDATE; IF NOT FOUND THEN RETURN strawlabs_private.problem(404,'NOT_FOUND','Page not found.'); END IF; END IF;
 IF p_op='delete' THEN
  -- Built-in pages can be unpublished or edited, not deleted.
  IF p.slug IN ('about','rules','faq','contact','home','dashboard','events','challenges','scoreboard') THEN RETURN strawlabs_private.problem(409,'PAGE_PROTECTED','Edit or unpublish this built-in page.'); END IF;
  DELETE FROM public."SitePage" WHERE id=p_id;
  PERFORM strawlabs_private.admin_audit(uid,'SYSTEM','SITE_PAGE_DELETED','SitePage',p_id); RETURN jsonb_build_object('deleted',true);
 END IF;
 fmt:=coalesce(p_data->>'contentFormat',CASE WHEN p_op='edit' THEN p.content_format ELSE 'MARKDOWN' END); content_text:=p_data->>'content'; page_title:=trim(p_data->>'title'); page_slug:=CASE WHEN p_op='edit' THEN p.slug ELSE p_data->>'slug' END;
 IF NOT coalesce(fmt IN ('HTML','MARKDOWN') AND length(content_text)<=16000 AND length(page_title) BETWEEN 1 AND 120 AND length(page_slug) BETWEEN 2 AND 64 AND page_slug ~ '^[a-z0-9]+(-[a-z0-9]+)*$' AND jsonb_typeof(p_data->'isPublished')='boolean' AND jsonb_typeof(p_data->'sortOrder')='number',false) THEN RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','Invalid page title, slug, format, content or publication settings.'); END IF;
 ordering:=(p_data->>'sortOrder')::int; published:=(p_data->>'isPublished')::boolean;
 IF (p_data ? 'hidden' AND jsonb_typeof(p_data->'hidden') IS DISTINCT FROM 'boolean') OR (p_data ? 'requiresAuth' AND jsonb_typeof(p_data->'requiresAuth') IS DISTINCT FROM 'boolean') THEN RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','Invalid page visibility.'); END IF;
 hidden_value:=coalesce((p_data->>'hidden')::boolean,p.hidden,true); auth_value:=coalesce((p_data->>'requiresAuth')::boolean,p.requires_auth,false);
 IF page_slug IN ('about','rules','faq','contact','home','dashboard','events','challenges','scoreboard') THEN hidden_value:=true; auth_value:=false; END IF;
 IF ordering NOT BETWEEN -10000 AND 10000 THEN RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','Invalid sort order.'); END IF;
 IF p_op='create' THEN INSERT INTO public."SitePage"(id,slug,title,content,content_format,"sortOrder","isPublished",hidden,requires_auth,"updatedAt","updatedById") VALUES(strawlabs_private.new_id(),page_slug,page_title,content_text,fmt,ordering,published,hidden_value,auth_value,timezone('UTC',clock_timestamp()),uid) RETURNING * INTO p;
 ELSE UPDATE public."SitePage" SET title=page_title,content=content_text,content_format=fmt,"sortOrder"=ordering,"isPublished"=published,hidden=hidden_value,requires_auth=auth_value,"updatedAt"=timezone('UTC',clock_timestamp()),"updatedById"=uid WHERE id=p_id RETURNING * INTO p; END IF;
 PERFORM strawlabs_private.admin_audit(uid,'SYSTEM','SITE_PAGE_'||upper(p_op),'SitePage',p.id);
 RETURN jsonb_build_object('page',to_jsonb(p)-'content_format'-'requires_auth'||jsonb_build_object('contentFormat',p.content_format,'requiresAuth',p.requires_auth));
EXCEPTION WHEN unique_violation THEN RETURN strawlabs_private.problem(409,'DUPLICATE','Page slug already exists.'); WHEN check_violation OR not_null_violation OR invalid_text_representation OR numeric_value_out_of_range THEN RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','Invalid page settings.');
END $$;
REVOKE ALL ON FUNCTION strawlabs_edge.edge_pages(text,text,text,text,jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION strawlabs_edge.edge_pages(text,text,text,text,jsonb) TO service_role;
-- Keep ciphertext outside all existing challenge projections and score tables.
CREATE TABLE IF NOT EXISTS strawlabs_private.practice_saved_flag (
 challenge_id text PRIMARY KEY REFERENCES public."Challenge"(id) ON DELETE CASCADE,
 digest text NOT NULL, flag_type text NOT NULL, envelope text NOT NULL
);
CREATE TABLE IF NOT EXISTS strawlabs_private.event_saved_flag (
 challenge_id text PRIMARY KEY REFERENCES strawlabs_private.solo_challenge(id) ON DELETE CASCADE,
 digest text NOT NULL, flag_type text NOT NULL, envelope text NOT NULL
);
ALTER TABLE strawlabs_private.practice_saved_flag ENABLE ROW LEVEL SECURITY;
ALTER TABLE strawlabs_private.event_saved_flag ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON strawlabs_private.practice_saved_flag,strawlabs_private.event_saved_flag FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION strawlabs_private.store_saved_flag(p_scope text,p_id text,p_digest text,p_type text,p_envelope text) RETURNS void LANGUAGE plpgsql SET search_path=pg_catalog AS $$
BEGIN
 IF NOT coalesce(p_digest ~ '^[a-f0-9]{64}$' AND p_type IN ('STATIC_EXACT','STATIC_CASE_INSENSITIVE') AND p_envelope ~ '^v1:[a-f0-9]{24}:[a-f0-9]+$' AND length(split_part(p_envelope,':',3)) BETWEEN 34 AND 2080 AND length(split_part(p_envelope,':',3))%2=0,false) THEN RAISE EXCEPTION 'Invalid encrypted flag data'; END IF;
 IF p_scope='practice' THEN
  IF NOT EXISTS(SELECT 1 FROM public."FlagConfiguration" f JOIN public."Challenge" c ON c.id=f."challengeId" WHERE c.id=p_id AND c."competitionId" IS NULL AND f."flagDigest"=p_digest AND f."flagType"::text=p_type) THEN RAISE EXCEPTION 'Practice flag mismatch'; END IF;
  INSERT INTO strawlabs_private.practice_saved_flag VALUES(p_id,p_digest,p_type,p_envelope) ON CONFLICT(challenge_id) DO UPDATE SET digest=excluded.digest,flag_type=excluded.flag_type,envelope=excluded.envelope;
 ELSIF p_scope='event' THEN
  IF NOT EXISTS(SELECT 1 FROM strawlabs_private.solo_challenge c WHERE c.id=p_id AND c.digest=p_digest AND c.flag_type=p_type) THEN RAISE EXCEPTION 'Event flag mismatch'; END IF;
  INSERT INTO strawlabs_private.event_saved_flag VALUES(p_id,p_digest,p_type,p_envelope) ON CONFLICT(challenge_id) DO UPDATE SET digest=excluded.digest,flag_type=excluded.flag_type,envelope=excluded.envelope;
 ELSE RAISE EXCEPTION 'Unknown flag scope'; END IF;
END $$;
REVOKE ALL ON FUNCTION strawlabs_private.store_saved_flag(text,text,text,text,text) FROM PUBLIC,anon,authenticated,service_role;
-- New writes wrap the already-authorized challenge functions within the same database transaction.
CREATE OR REPLACE FUNCTION strawlabs_edge.admin_flag_write(p_hash text,p_csrf text,p_op text,p_id text,p_data jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE s jsonb; r jsonb; item jsonb; rows jsonb; cid text; before_ids text[]; n integer;
BEGIN
 s:=strawlabs_private.session_data(p_hash); IF s IS NULL THEN RETURN strawlabs_private.problem(401,'UNAUTHORIZED','Login required.'); END IF;
 IF NOT strawlabs_private.digest_equal(s->>'csrfToken',p_csrf) THEN RETURN strawlabs_private.problem(403,'CSRF_INVALID','Invalid CSRF token.'); END IF;
 IF p_op IN ('practice-create','practice-flag') THEN
  r:=strawlabs_edge.admin_challenge(p_hash,p_csrf,CASE WHEN p_op='practice-create' THEN 'create' ELSE 'flag' END,p_id,p_data-'flagEnvelope');
  IF r IS NULL OR r ? 'error' THEN RETURN coalesce(r,strawlabs_private.problem(503,'DATABASE_UNAVAILABLE','Flag save failed.')); END IF;
  cid:=r#>>'{challenge,id}';
  PERFORM strawlabs_private.store_saved_flag('practice',cid,p_data->>'digest',p_data->>'flagType',p_data->>'flagEnvelope');
  RETURN r;
 ELSIF p_op='event-save' THEN
  PERFORM pg_advisory_xact_lock(77131500);
  SELECT coalesce(array_agg(id),ARRAY[]::text[]) INTO before_ids FROM strawlabs_private.solo_challenge WHERE event_id=p_id;
  r:=strawlabs_edge.solo_admin(p_hash,p_csrf,'challenge-save-v2',p_id,p_data-'flagEnvelope');
  IF r IS NULL OR r ? 'error' THEN RETURN coalesce(r,strawlabs_private.problem(503,'DATABASE_UNAVAILABLE','Flag save failed.')); END IF;
  cid:=nullif(p_data->>'id','');
  IF cid IS NULL THEN SELECT id INTO STRICT cid FROM strawlabs_private.solo_challenge WHERE event_id=p_id AND NOT(id=ANY(before_ids)); END IF;
  PERFORM strawlabs_private.store_saved_flag('event',cid,p_data->>'digest',p_data->>'flagType',p_data->>'flagEnvelope');
  RETURN r;
 ELSIF p_op='event-bulk' THEN
  IF jsonb_typeof(p_data->'rows') IS DISTINCT FROM 'array' THEN RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','Invalid bulk import.'); END IF;
  IF jsonb_array_length(p_data->'rows') NOT BETWEEN 1 AND 20 THEN RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','Import 1-20 challenges.'); END IF;
  PERFORM pg_advisory_xact_lock(77131500);
  SELECT jsonb_agg(value-'flagEnvelope') INTO rows FROM jsonb_array_elements(p_data->'rows');
  r:=strawlabs_edge.solo_bulk_import(p_hash,p_csrf,p_id,rows);
  IF r IS NULL OR r ? 'error' THEN RETURN coalesce(r,strawlabs_private.problem(503,'DATABASE_UNAVAILABLE','Import failed.')); END IF;
  FOR item IN SELECT value FROM jsonb_array_elements(p_data->'rows') LOOP
   SELECT id INTO STRICT cid FROM strawlabs_private.solo_challenge WHERE event_id=p_id AND lower(trim(title))=lower(trim(item->>'title'));
   PERFORM strawlabs_private.store_saved_flag('event',cid,item->>'digest',item->>'flagType',item->>'flagEnvelope');
  END LOOP;
  RETURN r;
 END IF;
 RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','Unknown flag operation.');
END $$;
REVOKE ALL ON FUNCTION strawlabs_edge.admin_flag_write(text,text,text,text,jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION strawlabs_edge.admin_flag_write(text,text,text,text,jsonb) TO service_role;
-- Only trusted admin roles can retrieve or record a known flag. Original HMAC never leaves this RPC except to the Worker.
CREATE OR REPLACE FUNCTION strawlabs_edge.admin_saved_flag(p_hash text,p_csrf text,p_scope text,p_id text,p_op text,p_data jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE s jsonb; d text; t text; env text; supplied text; uid text;
BEGIN
 s:=strawlabs_private.session_data(p_hash); IF s IS NULL THEN RETURN strawlabs_private.problem(401,'UNAUTHORIZED','Login required.'); END IF;
 IF NOT coalesce(s->'user'->'roles' ?| ARRAY['SUPER_ADMIN','PLATFORM_ADMIN'],false) THEN RETURN strawlabs_private.problem(403,'FORBIDDEN','Administrator required.'); END IF;
 IF NOT strawlabs_private.digest_equal(s->>'csrfToken',p_csrf) THEN RETURN strawlabs_private.problem(403,'CSRF_INVALID','Invalid CSRF token.'); END IF;
 IF p_op NOT IN ('view','record') THEN RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','Unknown flag operation.'); END IF;
 uid:=s#>>'{user,id}';
 IF p_scope='practice' THEN
  IF p_op='record' THEN PERFORM pg_advisory_xact_lock(77131003); END IF;
  SELECT f."flagDigest",f."flagType"::text INTO d,t FROM public."FlagConfiguration" f JOIN public."Challenge" c ON c.id=f."challengeId" WHERE c.id=p_id AND c."competitionId" IS NULL;
  SELECT envelope INTO env FROM strawlabs_private.practice_saved_flag WHERE challenge_id=p_id AND digest=d AND flag_type=t;
 ELSIF p_scope='event' THEN
  IF p_op='record' THEN PERFORM pg_advisory_xact_lock(77131500); END IF;
  SELECT digest,flag_type INTO d,t FROM strawlabs_private.solo_challenge WHERE id=p_id;
  SELECT envelope INTO env FROM strawlabs_private.event_saved_flag WHERE challenge_id=p_id AND digest=d AND flag_type=t;
 ELSE RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','Unknown flag scope.'); END IF;
 IF NOT coalesce(d ~ '^[a-f0-9]{64}$' AND t IN ('STATIC_EXACT','STATIC_CASE_INSENSITIVE'),false) THEN RETURN strawlabs_private.problem(404,'NOT_FOUND','Static flag not found.'); END IF;
 IF p_op='record' THEN
  supplied:=CASE WHEN t='STATIC_EXACT' THEN p_data->>'exact' ELSE p_data->>'folded' END;
  IF NOT coalesce(strawlabs_private.digest_equal(d,supplied),false) THEN RETURN strawlabs_private.problem(400,'FLAG_MISMATCH','The original flag does not match the configured flag.'); END IF;
  env:=CASE WHEN t='STATIC_EXACT' THEN p_data->>'exactEnvelope' ELSE p_data->>'foldedEnvelope' END;
  PERFORM strawlabs_private.store_saved_flag(p_scope,p_id,d,t,env);
  PERFORM strawlabs_private.admin_audit(uid,'CHALLENGE','SAVED_FLAG_RECORDED',CASE WHEN p_scope='event' THEN 'SoloChallenge' ELSE 'Challenge' END,p_id);
  RETURN jsonb_build_object('ok',true);
 END IF;
 IF env IS NULL THEN RETURN jsonb_build_object('available',false); END IF;
 PERFORM strawlabs_private.admin_audit(uid,'CHALLENGE','SAVED_FLAG_VIEWED',CASE WHEN p_scope='event' THEN 'SoloChallenge' ELSE 'Challenge' END,p_id);
 RETURN jsonb_build_object('available',true,'envelope',env,'digest',d,'flagType',t);
END $$;
REVOKE ALL ON FUNCTION strawlabs_edge.admin_saved_flag(text,text,text,text,text,jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION strawlabs_edge.admin_saved_flag(text,text,text,text,text,jsonb) TO service_role;
CREATE OR REPLACE FUNCTION strawlabs_edge.admin_event_delete(p_hash text,p_csrf text,p_op text,p_id text,p_data jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE s jsonb; e strawlabs_private.solo_event%ROWTYPE;
BEGIN
 s:=strawlabs_private.session_data(p_hash); IF s IS NULL THEN RETURN strawlabs_private.problem(401,'UNAUTHORIZED','Login required.'); END IF;
 IF NOT coalesce((s->'user'->'roles' ?| ARRAY['SUPER_ADMIN','PLATFORM_ADMIN']) AND (s->'user'->'permissions' ?& ARRAY['competition:manage','competition:transition']),false) THEN RETURN strawlabs_private.problem(403,'FORBIDDEN','Event administrator required.'); END IF;
 IF NOT strawlabs_private.digest_equal(s->>'csrfToken',p_csrf) THEN RETURN strawlabs_private.problem(403,'CSRF_INVALID','Invalid CSRF token.'); END IF;
 IF p_op IS DISTINCT FROM 'delete' OR p_data->>'confirmId' IS DISTINCT FROM p_id THEN RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','Event confirmation required.'); END IF;
 PERFORM pg_advisory_xact_lock(77131500);
 SELECT * INTO e FROM strawlabs_private.solo_event WHERE id=p_id FOR UPDATE;
 IF NOT FOUND THEN RETURN strawlabs_private.problem(404,'NOT_FOUND','Event not found.'); END IF;
 IF NOT (e.state IN ('DRAFT','CANCELLED') OR (e.state='PUBLISHED' AND clock_timestamp()<e.starts_at)) OR e.finalized_at IS NOT NULL OR EXISTS(SELECT 1 FROM strawlabs_private.solo_entry r WHERE r.event_id=e.id) OR EXISTS(SELECT 1 FROM strawlabs_private.solo_attempt a WHERE a.event_id=e.id) OR EXISTS(SELECT 1 FROM strawlabs_private.solo_issue i WHERE i.event_id=e.id) THEN RETURN strawlabs_private.problem(409,'EVENT_HAS_HISTORY','Only unused events can be deleted. Preserve competition history.'); END IF;
 -- Lock challenge rows before checking attachments, so concurrent attachment reservations cannot orphan data.
 PERFORM 1 FROM strawlabs_private.solo_challenge c WHERE c.event_id=e.id ORDER BY c.id FOR UPDATE;
 IF EXISTS(SELECT 1 FROM strawlabs_private.solo_file f JOIN strawlabs_private.solo_challenge c ON c.id=f.challenge_id WHERE c.event_id=e.id) THEN RETURN strawlabs_private.problem(409,'EVENT_HAS_FILES','Remove event attachments before deleting.'); END IF;
 DELETE FROM strawlabs_private.solo_notice WHERE event_id=e.id;
 DELETE FROM strawlabs_private.solo_challenge WHERE event_id=e.id;
 DELETE FROM strawlabs_private.solo_event WHERE id=e.id;
 PERFORM strawlabs_private.admin_audit(s#>>'{user,id}','COMPETITION','SOLO_EVENT_DELETED','SoloEvent',e.id);
 RETURN jsonb_build_object('deleted',true);
EXCEPTION WHEN foreign_key_violation THEN RETURN strawlabs_private.problem(409,'EVENT_HAS_HISTORY','Event has related records and cannot be deleted.');
END $$;
REVOKE ALL ON FUNCTION strawlabs_edge.admin_event_delete(text,text,text,text,jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION strawlabs_edge.admin_event_delete(text,text,text,text,jsonb) TO service_role;
NOTIFY pgrst,'reload schema';
COMMIT;
