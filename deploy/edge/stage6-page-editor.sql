-- Additive CMS support. Existing Markdown pages remain Markdown.
BEGIN;
ALTER TABLE public."SitePage" ADD COLUMN IF NOT EXISTS content_format text NOT NULL DEFAULT 'MARKDOWN' CHECK(content_format IN ('MARKDOWN','HTML'));
CREATE OR REPLACE FUNCTION strawlabs_edge.public_page(p_slug text) RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path=pg_catalog AS $$
 SELECT jsonb_build_object('page',jsonb_build_object('slug',slug,'title',title,'content',content,'contentFormat',content_format,'updatedAt',"updatedAt")) FROM public."SitePage" WHERE slug=p_slug AND "isPublished";
$$;
CREATE OR REPLACE FUNCTION strawlabs_edge.edge_pages(p_hash text,p_csrf text,p_op text,p_id text,p_data jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE s jsonb; uid text; p public."SitePage"%ROWTYPE; fmt text; content_text text; page_title text; page_slug text; ordering int; published boolean;
BEGIN
 s:=strawlabs_private.session_data(p_hash);
 IF s IS NULL THEN RETURN strawlabs_private.problem(401,'UNAUTHORIZED','Login required.'); END IF;
 IF NOT (s->'user'->'roles' ? 'SUPER_ADMIN') OR NOT (s->'user'->'permissions' ? 'platform:settings:manage') THEN RETURN strawlabs_private.problem(403,'FORBIDDEN','Super Admin page permission required.'); END IF;
 uid:=s#>>'{user,id}';
 IF p_op='list' THEN RETURN jsonb_build_object('pages',coalesce((SELECT jsonb_agg(jsonb_build_object('id',q.id,'slug',q.slug,'title',q.title,'isPublished',q."isPublished",'sortOrder',q."sortOrder",'updatedAt',q."updatedAt",'contentFormat',q.content_format) ORDER BY q."sortOrder",q.slug) FROM (SELECT * FROM public."SitePage" ORDER BY "sortOrder",slug LIMIT 200) q),'[]'::jsonb)); END IF;
 IF p_op='get' THEN SELECT * INTO p FROM public."SitePage" WHERE id=p_id; IF NOT FOUND THEN RETURN strawlabs_private.problem(404,'NOT_FOUND','Page not found.'); END IF;
 RETURN jsonb_build_object('page',to_jsonb(p)-'content_format'||jsonb_build_object('contentFormat',p.content_format)); END IF;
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
 IF ordering NOT BETWEEN -10000 AND 10000 THEN RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','Invalid sort order.'); END IF;
 IF p_op='create' THEN INSERT INTO public."SitePage"(id,slug,title,content,content_format,"sortOrder","isPublished","updatedAt","updatedById") VALUES(strawlabs_private.new_id(),page_slug,page_title,content_text,fmt,ordering,published,timezone('UTC',clock_timestamp()),uid) RETURNING * INTO p;
 ELSE UPDATE public."SitePage" SET title=page_title,content=content_text,content_format=fmt,"sortOrder"=ordering,"isPublished"=published,"updatedAt"=timezone('UTC',clock_timestamp()),"updatedById"=uid WHERE id=p_id RETURNING * INTO p; END IF;
 PERFORM strawlabs_private.admin_audit(uid,'SYSTEM','SITE_PAGE_'||upper(p_op),'SitePage',p.id);
 RETURN jsonb_build_object('page',to_jsonb(p)-'content_format'||jsonb_build_object('contentFormat',p.content_format));
EXCEPTION WHEN unique_violation THEN RETURN strawlabs_private.problem(409,'DUPLICATE','Page slug already exists.'); WHEN check_violation OR not_null_violation OR invalid_text_representation OR numeric_value_out_of_range THEN RETURN strawlabs_private.problem(400,'VALIDATION_ERROR','Invalid page settings.');
END $$;
REVOKE ALL ON FUNCTION strawlabs_edge.edge_pages(text,text,text,text,jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION strawlabs_edge.edge_pages(text,text,text,text,jsonb) TO service_role;
NOTIFY pgrst,'reload schema';
COMMIT;
