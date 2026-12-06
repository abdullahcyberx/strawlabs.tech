\set ON_ERROR_STOP on
-- Disposable CI fixtures only; never run on hosted data.
DO $$ BEGIN
 IF has_function_privilege('anon','strawlabs_edge.admin_challenge(text,text,text,text,jsonb)','EXECUTE') OR has_function_privilege('authenticated','strawlabs_edge.edge_participant_hint(text,text,text,text,jsonb)','EXECUTE') OR NOT has_function_privilege('service_role','strawlabs_edge.admin_content_status()','EXECUTE') THEN RAISE EXCEPTION 'API grants incorrect'; END IF;
END $$;
INSERT INTO auth.users VALUES('00000000-0000-4000-8000-000000000020','admin@example.invalid',now());
INSERT INTO public."User"(id,username,"displayName",email,"passwordHash","updatedAt") VALUES('c000000000000000000000020','ciadmin','CI Admin','admin@example.invalid','SUPABASE_AUTH_ONLY',now());
INSERT INTO strawlabs_private.auth_link VALUES('00000000-0000-4000-8000-000000000020','c000000000000000000000020');
INSERT INTO public."UserRole"("userId","roleId") SELECT 'c000000000000000000000020',id FROM public."Role" WHERE name IN ('SUPER_ADMIN','PARTICIPANT');
-- A future pinned announcement must remain private until its publication time.
INSERT INTO public."Announcement"(id,"authorId",title,body,"isPinned","publishedAt","updatedAt")
VALUES('ci-future-announcement','c000000000000000000000020','CI future notice','Not yet public',true,timezone('UTC',now())+interval '1 day',timezone('UTC',now()));
SET ROLE service_role;
DO $$ DECLARE j jsonb; ah text:=repeat('a',64); ac text:=repeat('b',64); ph text:=repeat('4',64); pc text:=repeat('5',64); cid text; hid text; aid text; nid text; uid text;
BEGIN
 PERFORM strawlabs_edge.session_create('00000000-0000-4000-8000-000000000020',ah,ac);
 j:=strawlabs_edge.session_create('00000000-0000-4000-8000-000000000010',ph,pc);uid:=j#>>'{user,id}';
 IF uid IS NULL THEN RAISE EXCEPTION 'Participant session missing'; END IF;
 IF strawlabs_edge.admin_challenge(ph,pc,'list','','{}')->>'httpStatus' IS DISTINCT FROM '403' THEN RAISE EXCEPTION 'Participant admin access not blocked'; END IF;
 IF strawlabs_edge.admin_challenge(ah,pc,'create','','{}')->>'httpStatus' IS DISTINCT FROM '403' THEN RAISE EXCEPTION 'Admin CSRF not checked'; END IF;
 j:=strawlabs_edge.admin_challenge(ah,ac,'create','',jsonb_build_object('slug','ci-admin-practice','title','Admin Challenge','description','CI only','difficulty','EASY','points',100,'initialPoints',100,'firstBloodBonus',10,'categoryIds',jsonb_build_array(),'tags',jsonb_build_array(),'flagType','STATIC_EXACT','digest',repeat('6',64)));
 cid:=j#>>'{challenge,id}'; IF cid IS NULL OR j::text LIKE '%flagDigest%' OR j::text LIKE '%'||repeat('6',64)||'%' THEN RAISE EXCEPTION 'Admin create or flag secrecy failed: %',j; END IF;
 j:=strawlabs_edge.edge_admin_hint(ah,ac,'create',cid,'{"title":"CI hint","content":"Secret hint content","costPoints":15}'::jsonb);hid:=j#>>'{hint,id}';IF hid IS NULL THEN RAISE EXCEPTION 'Hint create failed: %',j; END IF;
 j:=strawlabs_edge.edge_attachment_access(ah,ac,'prepare',cid,jsonb_build_object('originalName','fixture.txt','sizeBytes',3,'sha256',repeat('7',64)));aid:=j->>'attachmentId'; IF aid IS NULL THEN RAISE EXCEPTION 'Attachment reservation failed: %',j; END IF;
 -- Metadata-only test; no storage service is available in disposable PostgreSQL.
 j:=strawlabs_edge.edge_attachment_access(ah,ac,'commit',cid,jsonb_build_object('attachmentId',aid)); IF j#>>'{attachment,id}' IS DISTINCT FROM aid THEN RAISE EXCEPTION 'Attachment commit failed: %',j; END IF;
 IF strawlabs_edge.practice_detail(ph,'ci-admin-practice')->>'httpStatus' IS DISTINCT FROM '404' THEN RAISE EXCEPTION 'Draft exposed'; END IF;
 j:=strawlabs_edge.admin_challenge(ah,ac,'transition',cid,'{"targetStatus":"PUBLISHED"}');IF j#>>'{challenge,status}' IS DISTINCT FROM 'PUBLISHED' THEN RAISE EXCEPTION 'Publication failed: %',j; END IF;
 j:=strawlabs_edge.edge_participant_hint(ph,NULL,'list','ci-admin-practice','{}');IF j#>>'{hints,0,id}' IS DISTINCT FROM hid OR j#>>'{hints,0,content}' IS NOT NULL THEN RAISE EXCEPTION 'Hint content leaked: %',j; END IF;
 j:=strawlabs_edge.edge_participant_hint(ph,pc,'unlock',cid,jsonb_build_object('hintId',hid));IF j#>>'{hint,costApplied}' IS DISTINCT FROM '15' OR j#>>'{hint,content}' IS DISTINCT FROM 'Secret hint content' THEN RAISE EXCEPTION 'Hint unlock failed: %',j; END IF;
 IF strawlabs_edge.edge_participant_hint(ph,pc,'unlock',cid,jsonb_build_object('hintId',hid))->>'httpStatus' IS DISTINCT FROM '409' THEN RAISE EXCEPTION 'Duplicate hint unlock permitted'; END IF;
 j:=strawlabs_edge.edge_attachment_access(ph,NULL,'download',aid,'{}');IF j->>'originalName' IS DISTINCT FROM 'fixture.txt' THEN RAISE EXCEPTION 'Authorized attachment access failed: %',j; END IF;
 j:=strawlabs_edge.practice_submit(ph,pc,cid,repeat('6',64),repeat('6',64));IF j->>'totalAwarded' IS DISTINCT FROM '110' THEN RAISE EXCEPTION 'Solve after hint failed: %',j; END IF;
 j:=strawlabs_edge.practice_board(ph,1,25);IF j#>>'{currentUserEntry,totalPoints}' IS DISTINCT FROM '95' THEN RAISE EXCEPTION 'Hint penalty missing from leaderboard: %',j; END IF;
 j:=strawlabs_edge.edge_profile(ph,'registered');IF j#>>'{profile,totalPoints}' IS DISTINCT FROM '95' OR j::text LIKE '%passwordHash%' OR j::text LIKE '%@example.invalid%' THEN RAISE EXCEPTION 'Profile totals/privacy failed: %',j; END IF;
 j:=strawlabs_edge.notifications_access(ph,NULL,'list','','{}');nid:=j#>>'{notifications,0,id}';IF nid IS NULL THEN RAISE EXCEPTION 'Solve notification not generated: %',j; END IF;
 IF strawlabs_edge.notifications_access(ah,ac,'read',nid,'{}')->>'httpStatus' IS DISTINCT FROM '404' THEN RAISE EXCEPTION 'Cross-account notification access'; END IF;
 IF strawlabs_edge.notifications_access(ph,pc,'read',nid,'{}')->>'updated' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'Notification read failed'; END IF;
 IF strawlabs_edge.admin_challenge(ah,ac,'flag',cid,jsonb_build_object('flagType','STATIC_EXACT','digest',repeat('8',64)))->>'httpStatus' IS DISTINCT FROM '409' THEN RAISE EXCEPTION 'Flag changed after solve'; END IF;
 IF strawlabs_edge.admin_challenge(ah,ac,'delete',cid,'{}')->>'httpStatus' IS DISTINCT FROM '409' THEN RAISE EXCEPTION 'History deletion permitted'; END IF;
 IF strawlabs_edge.admin_overview(ah)->'metrics' IS NULL THEN RAISE EXCEPTION 'Overview failed'; END IF;
 IF strawlabs_edge.admin_audit_list(ah,'{}')->'logs' IS NULL THEN RAISE EXCEPTION 'Audit failed'; END IF;
 IF strawlabs_edge.admin_settings(ah,NULL,'get','','{}')->'settings' IS NULL THEN RAISE EXCEPTION 'Settings failed'; END IF;
 IF strawlabs_edge.admin_users(ah,NULL,'get',uid,'{}')->'user' IS NULL THEN RAISE EXCEPTION 'User detail failed'; END IF;
 IF strawlabs_edge.admin_users(ah,ac,'ban','c000000000000000000000020','{"reason":"CI protection check"}')->>'httpStatus' IS DISTINCT FROM '403' THEN RAISE EXCEPTION 'Super admin protection failed'; END IF;
 j:=strawlabs_edge.edge_announcements(ah,ac,'create','','{"title":"CI notice","body":"Only a test","isPinned":true}');IF j#>>'{announcement,id}' IS NULL THEN RAISE EXCEPTION 'Announcement create failed: %',j; END IF;
 -- Exact precision regression: a newly published row must not round into the future.
 IF (j#>>'{announcement,publishedAt}')::timestamp IS DISTINCT FROM date_trunc('milliseconds',timezone('UTC',now())) THEN RAISE EXCEPTION 'Announcement publication timestamp precision incorrect: %',j; END IF;
 aid:=j#>>'{announcement,id}';
 j:=strawlabs_edge.edge_announcements(NULL,NULL,'list','','{}');
 IF j#>>'{announcements,0,id}' IS DISTINCT FROM aid OR j#>>'{announcements,0,title}' IS DISTINCT FROM 'CI notice' THEN RAISE EXCEPTION 'Announcement list failed: %',j; END IF;
 IF EXISTS(SELECT 1 FROM jsonb_array_elements(j->'announcements') v WHERE v->>'id'='ci-future-announcement') THEN RAISE EXCEPTION 'Future announcement exposed'; END IF;
 j:=strawlabs_edge.admin_users(ah,ac,'ban',uid,'{"reason":"CI suspension test"}');IF j#>>'{user,accountStatus}' IS DISTINCT FROM 'BANNED' OR strawlabs_edge.session_get(ph) IS NOT NULL THEN RAISE EXCEPTION 'Ban or revocation failed: %',j; END IF;
 IF strawlabs_edge.admin_users(ah,ac,'restore',uid,'{"reason":"CI restore"}')#>>'{user,accountStatus}' IS DISTINCT FROM 'ACTIVE' THEN RAISE EXCEPTION 'Restore failed'; END IF;
END $$;
RESET ROLE;
