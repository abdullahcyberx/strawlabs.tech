\set ON_ERROR_STOP on
-- Only use the disposable CI database. All fixture changes roll back.
BEGIN;
SET LOCAL ROLE service_role;
DO $$
DECLARE ah text:=repeat('a1',32); ac text:=repeat('b1',32); ph text:='8c'||lpad(to_hex(1),62,'0'); pc text:=repeat('d',64); staff text:=repeat('e',64); staff_csrf text:=repeat('d',64); eid text; cid text; pid text; rid text; j jsonb; cfg jsonb; row_data jsonb; dig text:=repeat('ab',32); enc text:='v1:'||repeat('01',12)||':'||repeat('02',24);
BEGIN
 cfg:=jsonb_build_object('slug','ci-admin-controls-page','title','CI page','content','**Fixture**','contentFormat','MARKDOWN','isPublished',false,'sortOrder',0,'hidden',false,'requiresAuth',true);
 IF strawlabs_edge.edge_pages(ph,pc,'create','',cfg)->>'httpStatus' IS DISTINCT FROM '403' THEN RAISE EXCEPTION 'Participant CMS allowed'; END IF;
 j:=strawlabs_edge.edge_pages(staff,staff_csrf,'create','',cfg);pid:=j#>>'{page,id}';IF pid IS NULL THEN RAISE EXCEPTION 'Platform admin CMS create failed: %',j; END IF;
 IF strawlabs_edge.site_page_read('ci-admin-controls-page',staff) IS NOT NULL THEN RAISE EXCEPTION 'Draft exposed'; END IF;
 j:=strawlabs_edge.edge_pages(staff,staff_csrf,'edit',pid,cfg||'{"isPublished":true}'::jsonb);
 IF j#>>'{page,requiresAuth}' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'Page settings not saved'; END IF;
 IF strawlabs_edge.public_page('ci-admin-controls-page') IS NOT NULL OR strawlabs_edge.site_page_read('ci-admin-controls-page',NULL) IS NOT NULL OR strawlabs_edge.site_page_navigation(NULL)::text LIKE '%ci-admin-controls-page%' THEN RAISE EXCEPTION 'Private page leaked'; END IF;
 IF strawlabs_edge.site_page_read('ci-admin-controls-page',ph) IS NULL OR strawlabs_edge.site_page_navigation(ph)::text NOT LIKE '%ci-admin-controls-page%' THEN RAISE EXCEPTION 'Logged-in page missing'; END IF;
 j:=strawlabs_edge.edge_pages(staff,staff_csrf,'edit',pid,cfg||'{"isPublished":true,"hidden":true}'::jsonb);
 IF strawlabs_edge.site_page_navigation(ph)::text LIKE '%ci-admin-controls-page%' OR strawlabs_edge.site_page_read('ci-admin-controls-page',ph) IS NULL THEN RAISE EXCEPTION 'Hidden page behavior incorrect'; END IF;
 IF strawlabs_edge.edge_pages(staff,staff_csrf,'delete',pid,'{}')->>'deleted' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'CMS deletion failed'; END IF;
 cfg:=jsonb_build_object('slug','ci-admin-controls','title','Admin controls fixture','description','CI only','startsAt',clock_timestamp()+interval '72 hours','endsAt',clock_timestamp()+interval '73 hours','registrationOpen',false);
 j:=strawlabs_edge.solo_admin(ah,ac,'create','',cfg);eid:=j#>>'{event,id}'; IF eid IS NULL THEN RAISE EXCEPTION 'Event create failed: %',j; END IF;
 row_data:=jsonb_build_object('title','Encrypted fixture','description','CI only','category','Misc','difficulty','EASY','initialPoints',100,'minPoints',100,'decay',1,'scoring','STATIC','bonus',0,'maxAttempts',0,'flagType','STATIC_EXACT','digest',dig,'visibility','PRIVATE','flagEnvelope',enc);
 j:=strawlabs_edge.admin_flag_write(ah,ac,'event-save',eid,row_data);IF j#>>'{event,id}' IS DISTINCT FROM eid THEN RAISE EXCEPTION 'Encrypted event save failed: %',j; END IF;
 j:=strawlabs_edge.solo_admin(ah,NULL,'get',eid,'{}');cid:=j#>>'{challenges,0,id}';IF cid IS NULL OR j::text LIKE '%'||enc||'%' OR j::text LIKE '%'||dig||'%' THEN RAISE EXCEPTION 'Flag projection leak'; END IF;
 IF strawlabs_edge.admin_saved_flag(ph,pc,'event',cid,'view','{}')->>'httpStatus' IS DISTINCT FROM '403' OR strawlabs_edge.admin_saved_flag(ah,pc,'event',cid,'view','{}')->>'httpStatus' IS DISTINCT FROM '403' THEN RAISE EXCEPTION 'Flag view authorization bypass'; END IF;
 IF strawlabs_edge.admin_saved_flag(staff,staff_csrf,'event',cid,'view','{}')->>'envelope' IS DISTINCT FROM enc THEN RAISE EXCEPTION 'Platform admin flag view failed'; END IF;
 j:=strawlabs_edge.admin_flag_write(ah,ac,'event-bulk',eid,jsonb_build_object('rows',jsonb_build_array(row_data||'{"title":"Bulk encrypted fixture"}'::jsonb)));IF j->>'imported' IS DISTINCT FROM '1' THEN RAISE EXCEPTION 'Encrypted bulk import failed: %',j; END IF;
 j:=strawlabs_edge.solo_admin(ah,ac,'challenge-save-v2',eid,(row_data-'flagEnvelope')||'{"title":"Legacy digest fixture"}'::jsonb);IF j#>>'{event,id}' IS DISTINCT FROM eid THEN RAISE EXCEPTION 'Legacy fixture failed'; END IF;
 SELECT v->>'id' INTO rid FROM jsonb_array_elements(strawlabs_edge.solo_admin(ah,NULL,'get',eid,'{}')->'challenges') v WHERE v->>'title'='Legacy digest fixture';
 IF strawlabs_edge.admin_saved_flag(staff,staff_csrf,'event',rid,'view','{}')->>'available' IS DISTINCT FROM 'false' THEN RAISE EXCEPTION 'Legacy digest should be unavailable'; END IF;
 IF strawlabs_edge.admin_saved_flag(staff,staff_csrf,'event',rid,'record',jsonb_build_object('exact',repeat('c',64),'exactEnvelope',enc))->>'httpStatus' IS DISTINCT FROM '400' THEN RAISE EXCEPTION 'Incorrect original flag accepted'; END IF;
 IF strawlabs_edge.admin_saved_flag(staff,staff_csrf,'event',rid,'record',jsonb_build_object('exact',dig,'exactEnvelope',enc))->>'ok' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'Known flag backfill failed'; END IF;
 IF strawlabs_edge.admin_event_delete(ph,pc,'delete',eid,jsonb_build_object('confirmId',eid))->>'httpStatus' IS DISTINCT FROM '403' OR strawlabs_edge.admin_event_delete(ah,ac,'delete',eid,'{}')->>'httpStatus' IS DISTINCT FROM '400' THEN RAISE EXCEPTION 'Deletion authorization or confirmation failed'; END IF;
 IF strawlabs_edge.admin_event_delete(ah,ac,'delete','ci-race-event','{"confirmId":"ci-race-event"}')->>'httpStatus' IS DISTINCT FROM '409' THEN RAISE EXCEPTION 'Historical event deletion allowed'; END IF;
 IF strawlabs_edge.admin_event_delete(ah,ac,'delete',eid,jsonb_build_object('confirmId',eid))->>'deleted' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'Unused event deletion failed'; END IF;
 IF strawlabs_edge.solo_admin(ah,NULL,'get',eid,'{}')->>'httpStatus' IS DISTINCT FROM '404' THEN RAISE EXCEPTION 'Deleted event remains'; END IF;
 j:=strawlabs_edge.admin_flag_write(ah,ac,'practice-create','',jsonb_build_object('slug','ci-vault-practice','title','CI Vault Practice','description','CI only','difficulty','EASY','points',100,'initialPoints',100,'firstBloodBonus',10,'categoryIds',jsonb_build_array(),'tags',jsonb_build_array(),'flagType','STATIC_EXACT','digest',dig,'flagEnvelope',enc));
 cid:=j#>>'{challenge,id}';IF cid IS NULL OR j::text LIKE '%'||enc||'%' THEN RAISE EXCEPTION 'Practice encrypted create failed: %',j; END IF;
 IF strawlabs_edge.admin_saved_flag(staff,staff_csrf,'practice',cid,'view','{}')->>'envelope' IS DISTINCT FROM enc THEN RAISE EXCEPTION 'Practice flag view failed'; END IF;
END $$;
ROLLBACK;
SELECT 'PASS: Admin pages, flag storage and bounded event deletion' AS result;
