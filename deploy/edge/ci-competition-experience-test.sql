\set ON_ERROR_STOP on
-- Disposable CI ONLY. Uses synthetic fixture accounts created by earlier tests. All changes rolled back.
BEGIN;
INSERT INTO strawlabs_private.solo_event(id,slug,title,description,starts_at,ends_at,state,created_by)
VALUES('c888888888888888888888888','ci-bulk-experience','Bulk fixture','CI only',clock_timestamp()+interval '24 hours',clock_timestamp()+interval '25 hours','DRAFT','c000000000000000000000020');
SET LOCAL ROLE service_role;
DO $$ DECLARE ah text:=repeat('a1',32); ac text:=repeat('b1',32); p1 text:='8c'||lpad(to_hex(1),62,'0'); p2 text:='8c'||lpad(to_hex(2),62,'0'); pc text:=repeat('d',64); eid text:='c888888888888888888888888'; cid text:='c777777777777777777777777'; r jsonb; rid text; nid text; row1 jsonb; row2 jsonb; BEGIN
 IF strawlabs_edge.competition_experience(NULL,NULL,'staff-list','ci-race-event','{}')->>'httpStatus' IS DISTINCT FROM '401' THEN RAISE EXCEPTION 'Anonymous support access'; END IF;
 IF strawlabs_edge.competition_experience(p1,NULL,'staff-list','ci-race-event','{}')->>'httpStatus' IS DISTINCT FROM '403' THEN RAISE EXCEPTION 'Participant support admin access'; END IF;
 IF strawlabs_edge.competition_experience(p1,NULL,'recovery-list','','{}')->>'httpStatus' IS DISTINCT FROM '403' THEN RAISE EXCEPTION 'Participant recovery queue access'; END IF;
 IF strawlabs_edge.competition_experience(NULL,NULL,'notices','ci-bulk-experience','{}')->>'httpStatus' IS DISTINCT FROM '404' THEN RAISE EXCEPTION 'Draft notices leaked'; END IF;
 IF strawlabs_edge.competition_experience(ah,pc,'notice-create','ci-race-event','{"title":"Test notice","message":"CI only"}')->>'httpStatus' IS DISTINCT FROM '403' THEN RAISE EXCEPTION 'Notice CSRF bypass'; END IF;
 r:=strawlabs_edge.competition_experience(ah,ac,'notice-create','ci-race-event','{"title":"Test notice","message":"CI only"}');nid:=r->>'id';IF nid IS NULL THEN RAISE EXCEPTION 'Notice creation failed: %',r; END IF;
 IF strawlabs_edge.competition_experience(NULL,NULL,'notices','ci-ops-race','{}')#>>'{items,0,id}' IS DISTINCT FROM nid THEN RAISE EXCEPTION 'Public notice missing'; END IF;
 IF strawlabs_edge.competition_experience(ah,ac,'notice-withdraw',eid,jsonb_build_object('id',nid))->>'httpStatus' IS DISTINCT FROM '404' THEN RAISE EXCEPTION 'Cross-event notice modification'; END IF;
 IF strawlabs_edge.competition_experience(ah,ac,'notice-withdraw','ci-race-event',jsonb_build_object('id',nid))->>'ok' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'Notice withdraw failed'; END IF;
 IF jsonb_array_length(strawlabs_edge.competition_experience(NULL,NULL,'notices','ci-ops-race','{}')->'items')<>0 THEN RAISE EXCEPTION 'Withdrawn notice exposed'; END IF;
 IF strawlabs_edge.competition_experience(p1,pc,'issue-create','ci-ops-race',jsonb_build_object('challengeId','invalid','message','Wrong event'))->>'httpStatus' IS DISTINCT FROM '404' THEN RAISE EXCEPTION 'Unknown challenge report accepted'; END IF;
 r:=strawlabs_edge.competition_experience(p1,pc,'issue-create','ci-ops-race',jsonb_build_object('challengeId',cid,'message','CI private issue'));rid:=r->>'id';IF rid IS NULL THEN RAISE EXCEPTION 'Issue creation failed: %',r; END IF;
 IF strawlabs_edge.competition_experience(p1,NULL,'my-issues','ci-ops-race','{}')#>>'{items,0,id}' IS DISTINCT FROM rid THEN RAISE EXCEPTION 'Own report missing'; END IF;
 IF jsonb_array_length(strawlabs_edge.competition_experience(p2,NULL,'my-issues','ci-ops-race','{}')->'items')<>0 THEN RAISE EXCEPTION 'Cross-account issue leakage'; END IF;
 IF strawlabs_edge.competition_experience(p2,pc,'issue-close','ci-race-event',jsonb_build_object('id',rid,'response','unauthorized'))->>'httpStatus' IS DISTINCT FROM '403' THEN RAISE EXCEPTION 'Participant resolved report'; END IF;
 IF strawlabs_edge.competition_experience(ah,ac,'issue-close','ci-race-event',jsonb_build_object('id',rid,'response','CI fixed'))->>'ok' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'Admin report resolution failed'; END IF;
 IF strawlabs_edge.competition_experience(p1,NULL,'my-issues','ci-ops-race','{}')#>>'{items,0,response}' IS DISTINCT FROM 'CI fixed' THEN RAISE EXCEPTION 'Private resolution missing'; END IF;
 IF strawlabs_edge.recovery_request_submit(repeat('a9',32),'nonexistent_user','ci@example.invalid') IS DISTINCT FROM '{"accepted":true}'::jsonb THEN RAISE EXCEPTION 'Generic recovery response failed'; END IF;
 IF strawlabs_edge.recovery_request_submit(repeat('a9',32),'ci_race_1','ci@example.invalid') IS DISTINCT FROM '{"accepted":true}'::jsonb THEN RAISE EXCEPTION 'Recovery existence disclosure'; END IF;
 IF strawlabs_edge.recovery_request_submit(repeat('a9',32),'ci_race_1','ci@example.invalid')->>'accepted' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'Recovery limit too low'; END IF;
 IF strawlabs_edge.recovery_request_submit(repeat('a9',32),'ci_race_1','ci@example.invalid')->>'httpStatus' IS DISTINCT FROM '429' THEN RAISE EXCEPTION 'Recovery rate limit failed'; END IF;
 rid:=strawlabs_edge.competition_experience(ah,NULL,'recovery-list','','{}')#>>'{items,0,id}';IF rid IS NULL THEN RAISE EXCEPTION 'Recovery queue missing'; END IF;
 IF strawlabs_edge.competition_experience(ah,ac,'recovery-close',rid,'{}')->>'ok' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'Recovery close failed'; END IF;
 row1:=jsonb_build_object('title','Bulk One','description','CI only','category','Misc','difficulty','EASY','connectionInfo','','initialPoints',100,'minPoints',100,'decay',1,'scoring','STATIC','bonus',0,'maxAttempts',0,'flagType','STATIC_EXACT','digest',repeat('ab',32),'visibility','PRIVATE');
 row2:=row1||'{"title":"Bulk Two"}'::jsonb;
 IF strawlabs_edge.solo_bulk_import(p1,pc,eid,jsonb_build_array(row1))->>'httpStatus' IS DISTINCT FROM '403' THEN RAISE EXCEPTION 'Participant import allowed'; END IF;
 IF strawlabs_edge.solo_bulk_import(ah,ac,eid,jsonb_build_array(row1,row2||'{"initialPoints":0}'::jsonb))->>'httpStatus' IS DISTINCT FROM '400' THEN RAISE EXCEPTION 'Invalid batch accepted'; END IF;
 IF jsonb_array_length(strawlabs_edge.solo_admin(ah,NULL,'get',eid,'{}')->'challenges')<>0 THEN RAISE EXCEPTION 'Import was not atomic'; END IF;
 IF strawlabs_edge.solo_bulk_import(ah,ac,eid,jsonb_build_array(row1,row2))->>'imported' IS DISTINCT FROM '2' THEN RAISE EXCEPTION 'Valid import failed'; END IF;
 IF strawlabs_edge.solo_bulk_import(ah,ac,eid,jsonb_build_array(row1))->>'httpStatus' IS DISTINCT FROM '409' THEN RAISE EXCEPTION 'Duplicate title import allowed'; END IF;
 IF strawlabs_edge.solo_admin(ah,NULL,'get',eid,'{}')->'challenges' @> '[{"visibility":"PUBLIC"}]'::jsonb THEN RAISE EXCEPTION 'Imported challenge public'; END IF;
END $$;
RESET ROLE;
ROLLBACK;
