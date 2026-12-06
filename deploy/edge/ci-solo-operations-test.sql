\set ON_ERROR_STOP on
-- Disposable CI only; never run against production. Previous fixtures supply admin and participants.
DO $$ BEGIN
 IF has_function_privilege('anon','strawlabs_edge.solo_ops(text,text,text,text,jsonb)','EXECUTE') OR has_function_privilege('authenticated','strawlabs_edge.password_reset_prepare(text,text,text,text)','EXECUTE') OR has_table_privilege('service_role','strawlabs_private.solo_hint','SELECT') OR has_table_privilege('authenticated','strawlabs_private.solo_file','SELECT') OR NOT has_function_privilege('service_role','strawlabs_edge.solo_ops(text,text,text,text,jsonb)','EXECUTE') THEN RAISE EXCEPTION 'Operations grants unsafe'; END IF;
 IF strawlabs_edge.solo_operations_health()->>'status' IS DISTINCT FROM 'ok' THEN RAISE EXCEPTION 'Operations migration health failed'; END IF;
END $$;
SET ROLE service_role;
DO $$ DECLARE ah text:=repeat('a1',32); ac text:=repeat('b1',32); h1 text:=repeat('c1',32); h2 text:=repeat('c2',32); pc text:=repeat('d1',32); eid text; cid text; aid text; hid text; j jsonb; cfg jsonb; good text:=repeat('ab',32); BEGIN
 cfg:=jsonb_build_object('slug','ci-ops','title','Operations CI','description','CI only','startsAt',clock_timestamp()+interval '5 hours','endsAt',clock_timestamp()+interval '6 hours','registrationOpen',true);
 j:=strawlabs_edge.solo_admin(ah,ac,'create','',cfg);eid:=j#>>'{event,id}';IF eid IS NULL THEN RAISE EXCEPTION 'Ops fixture create failed: %',j; END IF;
 j:=strawlabs_edge.solo_admin(ah,ac,'challenge-save-v2',eid,jsonb_build_object('title','Ops challenge','description','CI only','category','Misc','difficulty','EASY','initialPoints',100,'minPoints',100,'decay',1,'scoring','STATIC','bonus',10,'maxAttempts',0,'flagType','STATIC_EXACT','digest',good,'visibility','PUBLIC'));
 cid:=strawlabs_edge.solo_admin(ah,NULL,'get',eid,'{}')#>>'{challenges,0,id}';IF cid IS NULL THEN RAISE EXCEPTION 'Ops challenge create failed: %',j; END IF;
 IF strawlabs_edge.solo_ops(h1,pc,'hint-save',cid,'{"title":"Bad","content":"No","cost":1}')->>'httpStatus' IS DISTINCT FROM '403' THEN RAISE EXCEPTION 'Participant hint admin bypass'; END IF;
 IF strawlabs_edge.solo_ops(ah,pc,'hint-save',cid,'{"title":"Bad","content":"No","cost":1}')->>'httpStatus' IS DISTINCT FROM '403' THEN RAISE EXCEPTION 'Operations CSRF bypass'; END IF;
 j:=strawlabs_edge.solo_ops(ah,ac,'hint-save',cid,'{"title":"CI hint","content":"Private hint text","cost":15}');IF j->>'ok' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'Hint create failed: %',j; END IF;
 j:=strawlabs_edge.solo_ops(ah,ac,'prepare',cid,jsonb_build_object('originalName','fixture.zip','sizeBytes',3,'sha256',repeat('c7',32)));aid:=j->>'attachmentId';IF aid IS NULL THEN RAISE EXCEPTION 'Attachment reservation failed: %',j; END IF;
 IF strawlabs_edge.solo_admin(ah,ac,'publish',eid,'{}')->>'httpStatus' IS DISTINCT FROM '409' THEN RAISE EXCEPTION 'Pending attachment did not block publish'; END IF;
 j:=strawlabs_edge.solo_ops(ah,ac,'commit',cid,jsonb_build_object('attachmentId',aid));IF j->>'ok' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'Attachment commit failed: %',j; END IF;
 j:=strawlabs_edge.solo_ops(ah,NULL,'admin-content',cid,'{}');hid:=j#>>'{hints,0,id}';IF hid IS NULL OR j#>>'{attachments,0,id}' IS DISTINCT FROM aid THEN RAISE EXCEPTION 'Admin content missing: %',j; END IF;
 j:=strawlabs_edge.solo_admin(ah,ac,'publish',eid,'{}');IF j#>>'{event,phase}' IS DISTINCT FROM 'UPCOMING' THEN RAISE EXCEPTION 'Ops publish failed: %',j; END IF;
 IF strawlabs_edge.solo_write(h1,pc,'register','ci-ops','',NULL,NULL)->>'registered' IS DISTINCT FROM 'true' OR strawlabs_edge.solo_write(h2,pc,'register','ci-ops','',NULL,NULL)->>'registered' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'Ops registration failed'; END IF;
 IF strawlabs_edge.solo_ops(h1,NULL,'content',cid,'{}')->>'httpStatus' IS DISTINCT FROM '404' OR strawlabs_edge.solo_ops(h1,NULL,'download',aid,'{}')->>'httpStatus' IS DISTINCT FROM '404' THEN RAISE EXCEPTION 'Pre-start content leaked'; END IF;
 IF strawlabs_edge.solo_ops(h1,NULL,'participants',eid,'{}')->>'httpStatus' IS DISTINCT FROM '403' THEN RAISE EXCEPTION 'Participant saw admin roster'; END IF;
 IF strawlabs_edge.solo_ops(ah,ac,'finalize',eid,'{}')->>'httpStatus' IS DISTINCT FROM '409' THEN RAISE EXCEPTION 'Early finalization allowed'; END IF;
END $$;
RESET ROLE;
UPDATE strawlabs_private.solo_event SET ends_at=clock_timestamp() WHERE slug='ci-editor';
UPDATE strawlabs_private.solo_event SET starts_at=clock_timestamp()-interval '1 minute' WHERE slug='ci-ops';
TRUNCATE strawlabs_private.submit_bucket;
SET ROLE service_role;
DO $$ DECLARE ah text:=repeat('a1',32); ac text:=repeat('b1',32); h1 text:=repeat('c1',32); h2 text:=repeat('c2',32); pc text:=repeat('d1',32); eid text; cid text; aid text; hid text; j jsonb; uid text; good text:=repeat('ab',32); BEGIN
 j:=strawlabs_edge.solo_read(h1,'get','ci-ops',1,25);eid:=j#>>'{event,id}';cid:=strawlabs_edge.solo_read(h1,'challenges','ci-ops',1,25)#>>'{challenges,0,id}';
 j:=strawlabs_edge.solo_ops(h1,NULL,'content',cid,'{}');aid:=j#>>'{attachments,0,id}';hid:=j#>>'{hints,0,id}';IF aid IS NULL OR hid IS NULL OR j#>>'{hints,0,content}' IS NOT NULL OR j::text LIKE '%Private hint text%' THEN RAISE EXCEPTION 'Hint secrecy or attachment listing failed: %',j; END IF;
 IF strawlabs_edge.solo_ops(NULL,NULL,'download',aid,'{}')->>'httpStatus' IS DISTINCT FROM '401' OR strawlabs_edge.solo_ops(h1,NULL,'download',aid,'{}')->>'originalName' IS DISTINCT FROM 'fixture.zip' THEN RAISE EXCEPTION 'Download authorization failed'; END IF;
 IF strawlabs_edge.solo_ops(ah,ac,'hint-delete',cid,jsonb_build_object('id',hid))->>'httpStatus' IS DISTINCT FROM '409' THEN RAISE EXCEPTION 'Live hint mutable'; END IF;
 j:=strawlabs_edge.solo_ops(h1,pc,'unlock',cid,jsonb_build_object('hintId',hid));IF j->>'content' IS DISTINCT FROM 'Private hint text' THEN RAISE EXCEPTION 'Hint unlock failed: %',j; END IF;
 IF strawlabs_edge.solo_ops(h1,pc,'unlock',cid,jsonb_build_object('hintId',hid))->>'unlocked' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'Idempotent hint read failed'; END IF;
 IF strawlabs_edge.solo_write(h1,pc,'submit','ci-ops',cid,repeat('dd',32),repeat('dd',32))->>'correct' IS DISTINCT FROM 'false' THEN RAISE EXCEPTION 'Wrong flag accepted'; END IF;
 IF strawlabs_edge.solo_write(h1,pc,'submit','ci-ops',cid,good,good)->>'correct' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'Correct flag refused'; END IF;
 j:=strawlabs_edge.solo_read(h1,'board','ci-ops',1,25);IF j#>>'{currentUser,points}' IS DISTINCT FROM '95' THEN RAISE EXCEPTION 'Hint deduction incorrect: %',j; END IF;
 j:=strawlabs_edge.solo_ops(ah,NULL,'submissions',eid,'{}');IF j->>'total' IS DISTINCT FROM '2' OR j::text LIKE '%'||good||'%' THEN RAISE EXCEPTION 'Submission inspection incorrect: %',j; END IF;
 uid:=strawlabs_edge.session_get(h1)#>>'{user,id}';
 j:=strawlabs_edge.solo_ops(ah,ac,'disqualify',eid,jsonb_build_object('userId',uid,'reason','CI moderation'));IF j->>'ok' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'Disqualify failed: %',j; END IF;
 IF strawlabs_edge.solo_read(h1,'challenges','ci-ops',1,25)->>'httpStatus' IS DISTINCT FROM '403' OR strawlabs_edge.solo_ops(h1,NULL,'download',aid,'{}')->>'httpStatus' IS DISTINCT FROM '404' OR strawlabs_edge.solo_write(h1,pc,'submit','ci-ops',cid,good,good)->>'httpStatus' IS DISTINCT FROM '403' THEN RAISE EXCEPTION 'Disqualified participant retained access'; END IF;
 j:=strawlabs_edge.solo_read(h1,'board','ci-ops',1,25);IF j->'currentUser' IS DISTINCT FROM 'null'::jsonb OR jsonb_array_length(j->'entries')<>1 THEN RAISE EXCEPTION 'Disqualified participant retained ranking: %',j; END IF;
 j:=strawlabs_edge.solo_ops(ah,ac,'reinstate',eid,jsonb_build_object('userId',uid,'reason','CI restored'));IF j->>'ok' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'Reinstate failed: %',j; END IF;
 IF strawlabs_edge.solo_read(h1,'board','ci-ops',1,25)#>>'{currentUser,points}' IS DISTINCT FROM '95' THEN RAISE EXCEPTION 'Reinstate score lost'; END IF;
END $$;
RESET ROLE;
UPDATE strawlabs_private.solo_event SET ends_at=clock_timestamp() WHERE slug='ci-ops';
SET ROLE service_role;
DO $$ DECLARE ah text:=repeat('a1',32); ac text:=repeat('b1',32); eid text; j jsonb; BEGIN
 eid:=strawlabs_edge.solo_read(NULL,'get','ci-ops',1,25)#>>'{event,id}';
 IF strawlabs_edge.solo_ops(ah,NULL,'results',eid,'{}')->>'httpStatus' IS DISTINCT FROM '409' THEN RAISE EXCEPTION 'Unfinalized export allowed'; END IF;
 IF strawlabs_edge.solo_ops(ah,ac,'finalize',eid,'{}')->>'ok' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'Finalization failed'; END IF;
 j:=strawlabs_edge.solo_ops(ah,NULL,'results',eid,'{}');IF j#>>'{items,0,points}' IS DISTINCT FROM '95' OR j->>'finalizedAt' IS NULL THEN RAISE EXCEPTION 'Final export mismatch: %',j; END IF;
 IF strawlabs_edge.solo_ops(ah,ac,'disqualify',eid,'{"userId":"missing","reason":"CI"}')->>'httpStatus' IS DISTINCT FROM '409' THEN RAISE EXCEPTION 'Finalized moderation mutable'; END IF;
END $$;
RESET ROLE;
-- Auth password test changes fake hash only in disposable auth fixture, never a production password.
SET ROLE service_role;
DO $$ DECLARE ah text:=repeat('a1',32); ac text:=repeat('b1',32); h1 text:=repeat('c1',32); pc text:=repeat('d1',32); uid text; BEGIN
 uid:=strawlabs_edge.session_get(h1)#>>'{user,id}';
 IF strawlabs_edge.password_reset_prepare(h1,pc,uid,'CI identity')->>'httpStatus' IS DISTINCT FROM '403' THEN RAISE EXCEPTION 'Participant password reset bypass'; END IF;
 IF strawlabs_edge.password_reset_prepare(ah,ac,'c000000000000000000000020','CI identity')->>'httpStatus' IS DISTINCT FROM '403' THEN RAISE EXCEPTION 'Protected admin reset permitted'; END IF;
 IF strawlabs_edge.password_reset_prepare(ah,ac,uid,'CI identity')->>'authId' IS DISTINCT FROM '00000000-0000-4000-8000-000000000001' THEN RAISE EXCEPTION 'Password target selection failed'; END IF;
END $$;
RESET ROLE;
UPDATE auth.users SET encrypted_password='disposable-fake-hash' WHERE id='00000000-0000-4000-8000-000000000001';
SET ROLE service_role;
DO $$ DECLARE aid uuid:='00000000-0000-4000-8000-000000000001'; BEGIN
 IF strawlabs_edge.session_get(repeat('c1',32)) IS NOT NULL THEN RAISE EXCEPTION 'Password reset did not revoke session'; END IF;
 IF strawlabs_edge.session_create_guarded(aid,repeat('12',32),repeat('34',32),'0') IS NOT NULL THEN RAISE EXCEPTION 'Old password login race accepted'; END IF;
 IF strawlabs_edge.session_create_guarded(aid,repeat('12',32),repeat('34',32),'1') IS NULL THEN RAISE EXCEPTION 'Fresh credential epoch rejected'; END IF;
END $$;
RESET ROLE;
