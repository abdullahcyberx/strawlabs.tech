\set ON_ERROR_STOP on
-- Disposable CI only; clock changes below deliberately simulate event phases.
DO $$ BEGIN
 IF has_function_privilege('anon','strawlabs_edge.solo_write(text,text,text,text,text,text,text)','EXECUTE') OR has_function_privilege('authenticated','strawlabs_edge.solo_admin(text,text,text,text,jsonb)','EXECUTE') OR NOT has_function_privilege('service_role','strawlabs_edge.solo_admin(text,text,text,text,jsonb)','EXECUTE') OR has_table_privilege('service_role','strawlabs_private.solo_challenge','SELECT') THEN RAISE EXCEPTION 'Solo grants invalid'; END IF;
END $$;
CREATE TEMP TABLE solo_before AS SELECT count(*) solves FROM public."Solve";
SET ROLE service_role;
DO $$ DECLARE j jsonb; ah text:=repeat('a1',32); ac text:=repeat('b1',32); h1 text:=repeat('c1',32); h2 text:=repeat('c2',32); csrf text:=repeat('d1',32); eid text; cid text; config jsonb; good text:=repeat('e1',32); BEGIN
 PERFORM strawlabs_edge.session_create('00000000-0000-4000-8000-000000000020',ah,ac);
 PERFORM strawlabs_edge.session_create('00000000-0000-4000-8000-000000000001',h1,csrf);
 PERFORM strawlabs_edge.session_create('00000000-0000-4000-8000-000000000002',h2,csrf);
 config:=jsonb_build_object('slug','ci-solo','title','CI Solo','description','CI only','startsAt',clock_timestamp()+interval '1 hour','endsAt',clock_timestamp()+interval '2 hours','registrationOpen',true);
 IF strawlabs_edge.solo_admin(h1,csrf,'create','',config)->>'httpStatus' IS DISTINCT FROM '403' THEN RAISE EXCEPTION 'Participant created event'; END IF;
 IF strawlabs_edge.solo_admin(ah,csrf,'create','',config)->>'httpStatus' IS DISTINCT FROM '403' THEN RAISE EXCEPTION 'Admin CSRF bypass'; END IF;
 j:=strawlabs_edge.solo_admin(ah,ac,'create','',config); eid:=j#>>'{event,id}'; IF eid IS NULL THEN RAISE EXCEPTION 'Event create failed: %',j; END IF;
 IF strawlabs_edge.solo_read(NULL,'get','ci-solo',1,25)->>'httpStatus' IS DISTINCT FROM '404' THEN RAISE EXCEPTION 'Draft leaked'; END IF;
 IF strawlabs_edge.solo_admin(ah,ac,'publish',eid,'{}')->>'httpStatus' IS DISTINCT FROM '409' THEN RAISE EXCEPTION 'Empty event published'; END IF;
 j:=strawlabs_edge.solo_admin(ah,ac,'challenge-save',eid,jsonb_build_object('title','Secret event challenge','description','Private until live','category','Crypto','difficulty','EASY','initialPoints',100,'minPoints',60,'decay',2,'scoring','DYNAMIC','bonus',10,'maxAttempts',3,'flagType','STATIC_EXACT','digest',good));IF j->'event' IS NULL THEN RAISE EXCEPTION 'Challenge create failed: %',j; END IF;
 j:=strawlabs_edge.solo_admin(ah,NULL,'get',eid,'{}');cid:=j#>>'{challenges,0,id}';IF cid IS NULL OR j::text LIKE '%'||good||'%' THEN RAISE EXCEPTION 'Admin challenge missing or digest leaked'; END IF;
 j:=strawlabs_edge.solo_admin(ah,ac,'publish',eid,'{}');IF j#>>'{event,phase}' IS DISTINCT FROM 'UPCOMING' THEN RAISE EXCEPTION 'Publish failed: %',j; END IF;
 j:=strawlabs_edge.solo_read(NULL,'get','ci-solo',1,25);IF j#>>'{event,phase}' IS DISTINCT FROM 'UPCOMING' OR j::text LIKE '%Private until live%' THEN RAISE EXCEPTION 'Upcoming metadata leaked challenge'; END IF;
 IF strawlabs_edge.solo_read(h1,'challenges','ci-solo',1,25)->>'httpStatus' IS DISTINCT FROM '403' THEN RAISE EXCEPTION 'Pre-start disclosure'; END IF;
 IF strawlabs_edge.solo_write(h1,csrf,'submit','ci-solo',cid,good,good)->>'httpStatus' IS DISTINCT FROM '403' THEN RAISE EXCEPTION 'Pre-start submission allowed'; END IF;
 IF strawlabs_edge.solo_write(h1,csrf,'register','ci-solo','',NULL,NULL)->>'registered' IS DISTINCT FROM 'true' OR strawlabs_edge.solo_write(h2,csrf,'register','ci-solo','',NULL,NULL)->>'registered' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'Registration failed'; END IF;
 IF strawlabs_edge.solo_write(h1,csrf,'register','ci-solo','',NULL,NULL)->>'registered' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'Idempotent registration failed'; END IF;
 IF strawlabs_edge.solo_admin(ah,ac,'challenge-delete',eid,jsonb_build_object('id',cid))->>'httpStatus' IS DISTINCT FROM '409' THEN RAISE EXCEPTION 'Published challenge mutable'; END IF;
END $$;
RESET ROLE;
-- Simulate opening without sleeping or altering production clocks.
UPDATE strawlabs_private.solo_event SET starts_at=clock_timestamp()-interval '1 minute' WHERE slug='ci-solo';
TRUNCATE strawlabs_private.submit_bucket;
SET ROLE service_role;
DO $$ DECLARE j jsonb; h1 text:=repeat('c1',32); h2 text:=repeat('c2',32); csrf text:=repeat('d1',32); cid text; good text:=repeat('e1',32); bad text:=repeat('e2',32); BEGIN
 j:=strawlabs_edge.solo_read(h1,'challenges','ci-solo',1,25);cid:=j#>>'{challenges,0,id}';IF cid IS NULL OR j::text LIKE '%'||good||'%' THEN RAISE EXCEPTION 'Live challenge missing or flag leaked: %',j; END IF;
 IF strawlabs_edge.solo_read(NULL,'challenges','ci-solo',1,25)->>'httpStatus' IS DISTINCT FROM '401' THEN RAISE EXCEPTION 'Anonymous challenge access'; END IF;
 IF strawlabs_edge.solo_read(repeat('a1',32),'challenges','ci-solo',1,25)->>'httpStatus' IS DISTINCT FROM '403' THEN RAISE EXCEPTION 'Unregistered access'; END IF;
 IF strawlabs_edge.solo_write(h1,csrf,'register','ci-solo','',NULL,NULL)->>'httpStatus' IS DISTINCT FROM '409' THEN RAISE EXCEPTION 'Late registration allowed'; END IF;
 IF strawlabs_edge.solo_write(h1,bad,'submit','ci-solo',cid,good,good)->>'httpStatus' IS DISTINCT FROM '403' THEN RAISE EXCEPTION 'Solo CSRF bypass'; END IF;
 IF strawlabs_edge.solo_write(h1,csrf,'submit','ci-solo',cid,bad,bad)->>'correct' IS DISTINCT FROM 'false' THEN RAISE EXCEPTION 'Wrong flag accepted'; END IF;
 j:=strawlabs_edge.solo_write(h1,csrf,'submit','ci-solo',cid,good,good);IF j->>'totalAwarded' IS DISTINCT FROM '110' THEN RAISE EXCEPTION 'First blood incorrect: %',j; END IF;
 IF strawlabs_edge.solo_write(h1,csrf,'submit','ci-solo',cid,good,good)->>'httpStatus' IS DISTINCT FROM '409' THEN RAISE EXCEPTION 'Duplicate solve allowed'; END IF;
END $$;
RESET ROLE;
-- Freeze between two accepted solves. Only first solve should appear until event ends.
UPDATE strawlabs_private.solo_event SET freeze_at=clock_timestamp() WHERE slug='ci-solo';
SET ROLE service_role;
DO $$ DECLARE j jsonb; h1 text:=repeat('c1',32); h2 text:=repeat('c2',32); csrf text:=repeat('d1',32); cid text; good text:=repeat('e1',32); BEGIN
 cid:=strawlabs_edge.solo_read(h2,'challenges','ci-solo',1,25)#>>'{challenges,0,id}';
 j:=strawlabs_edge.solo_write(h2,csrf,'submit','ci-solo',cid,good,good);IF j->>'pointsAwarded' IS DISTINCT FROM '90' OR j->>'firstBloodBonusAwarded' IS DISTINCT FROM '0' THEN RAISE EXCEPTION 'Dynamic score incorrect: %',j; END IF;
 j:=strawlabs_edge.solo_read(h1,'board','ci-solo',1,25);IF j->>'frozen' IS DISTINCT FROM 'true' OR j#>>'{entries,0,points}' IS DISTINCT FROM '110' OR j#>>'{entries,1,points}' IS DISTINCT FROM '0' THEN RAISE EXCEPTION 'Freeze incorrect: %',j; END IF;
END $$;
RESET ROLE;
UPDATE strawlabs_private.solo_event SET ends_at=clock_timestamp() WHERE slug='ci-solo';
SET ROLE service_role;
DO $$ DECLARE j jsonb; h1 text:=repeat('c1',32); csrf text:=repeat('d1',32); BEGIN
 IF strawlabs_edge.solo_write(h1,csrf,'submit','ci-solo','missing',repeat('e1',32),repeat('e1',32))->>'httpStatus' IS DISTINCT FROM '403' THEN RAISE EXCEPTION 'Late submission allowed'; END IF;
 IF strawlabs_edge.solo_read(h1,'challenges','ci-solo',1,25)->>'httpStatus' IS DISTINCT FROM '403' THEN RAISE EXCEPTION 'Ended content disclosed'; END IF;
 j:=strawlabs_edge.solo_read(h1,'board','ci-solo',1,25);IF j->>'final' IS DISTINCT FROM 'true' OR j->>'frozen' IS DISTINCT FROM 'false' OR j#>>'{entries,0,points}' IS DISTINCT FROM '100' OR j#>>'{entries,1,points}' IS DISTINCT FROM '90' THEN RAISE EXCEPTION 'Final results incorrect: %',j; END IF;
END $$;
RESET ROLE;
DO $$ BEGIN IF (SELECT count(*) FROM public."Solve")<>(SELECT solves FROM solo_before) OR (SELECT count(*) FROM strawlabs_private.solo_attempt WHERE correct)<>2 OR (SELECT count(*) FROM strawlabs_private.solo_attempt WHERE first_blood)<>1 OR (SELECT count(*) FROM strawlabs_private.solo_entry)<>2 THEN RAISE EXCEPTION 'Solo/practice isolation or scoring invariant failed'; END IF; END $$;
