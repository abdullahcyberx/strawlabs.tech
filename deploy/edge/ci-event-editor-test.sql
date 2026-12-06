\set ON_ERROR_STOP on
-- Run only on disposable CI DB after existing solo lifecycle and concurrency tests.
SET ROLE service_role;
DO $$ DECLARE ah text:=repeat('a1',32); ac text:=repeat('b1',32); ph text:=repeat('c1',32); pc text:=repeat('d1',32); j jsonb; cfg jsonb; ch jsonb; eid text; cid text; private_id text; BEGIN
 cfg:=jsonb_build_object('slug','ci-editor','title','Editor CI','description','CI only','startsAt',clock_timestamp()+interval '3 hours','endsAt',clock_timestamp()+interval '4 hours','registrationOpen',true);
 j:=strawlabs_edge.solo_admin(ah,ac,'create','',cfg); eid:=j#>>'{event,id}'; IF eid IS NULL THEN RAISE EXCEPTION 'Editor event create failed: %',j; END IF;
 ch:=jsonb_build_object('title','Public CI','description','Public during event','category','Crypto','difficulty','EASY','initialPoints',100,'minPoints',100,'decay',2,'scoring','STATIC','bonus',10,'maxAttempts',3,'flagType','STATIC_EXACT','digest',repeat('e4',32),'visibility','PUBLIC');
 j:=strawlabs_edge.solo_admin(ah,ac,'challenge-save-v2',eid,ch); IF j->'event' IS NULL THEN RAISE EXCEPTION 'Public create failed: %',j; END IF;
 j:=strawlabs_edge.solo_admin(ah,ac,'publish',eid,'{}'); IF j#>>'{event,phase}' IS DISTINCT FROM 'UPCOMING' THEN RAISE EXCEPTION 'Publish failed: %',j; END IF;
 j:=strawlabs_edge.solo_admin(ah,ac,'edit',eid,cfg||jsonb_build_object('title','Updated event')); IF j#>>'{event,title}' IS DISTINCT FROM 'Updated event' THEN RAISE EXCEPTION 'Upcoming edit failed: %',j; END IF;
 IF strawlabs_edge.solo_admin(ph,pc,'edit',eid,cfg)->>'httpStatus' IS DISTINCT FROM '403' THEN RAISE EXCEPTION 'Participant edit allowed'; END IF;
 j:=strawlabs_edge.solo_admin(ah,ac,'challenge-save-v2',eid,ch||jsonb_build_object('title','Hidden CI','visibility','PRIVATE')); IF j->'event' IS NULL THEN RAISE EXCEPTION 'Upcoming private add failed: %',j; END IF;
 j:=strawlabs_edge.solo_admin(ah,NULL,'get',eid,'{}'); SELECT v->>'id' INTO private_id FROM jsonb_array_elements(j->'challenges') v WHERE v->>'visibility'='PRIVATE'; IF private_id IS NULL OR j::text LIKE '%'||repeat('e4',32)||'%' THEN RAISE EXCEPTION 'Private editor state or digest leak'; END IF;
 IF strawlabs_edge.solo_write(ph,pc,'register','ci-editor','',NULL,NULL)->>'registered' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'Registration failed'; END IF;
END $$;
RESET ROLE;
UPDATE strawlabs_private.solo_event SET ends_at=clock_timestamp() WHERE slug='ci-solo';
UPDATE strawlabs_private.solo_event SET starts_at=clock_timestamp()-interval '1 minute' WHERE slug='ci-editor';
SET ROLE service_role;
DO $$ DECLARE ah text:=repeat('a1',32); ac text:=repeat('b1',32); ph text:=repeat('c1',32); pc text:=repeat('d1',32); j jsonb; eid text; hidden text; public_id text; ch jsonb; BEGIN
 j:=strawlabs_edge.solo_read(ph,'challenges','ci-editor',1,25); IF jsonb_array_length(j->'challenges') IS DISTINCT FROM 1 OR j::text LIKE '%Hidden CI%' THEN RAISE EXCEPTION 'Private challenge leaked: %',j; END IF;
 public_id:=j#>>'{challenges,0,id}'; j:=strawlabs_edge.solo_admin(ah,NULL,'list','','{}'); SELECT v->>'id' INTO eid FROM jsonb_array_elements(j->'events') v WHERE v->>'slug'='ci-editor';
 j:=strawlabs_edge.solo_admin(ah,NULL,'get',eid,'{}'); SELECT v->>'id' INTO hidden FROM jsonb_array_elements(j->'challenges') v WHERE v->>'visibility'='PRIVATE';
 IF strawlabs_edge.solo_write(ph,pc,'submit','ci-editor',hidden,repeat('e4',32),repeat('e4',32))->>'httpStatus' IS DISTINCT FROM '404' THEN RAISE EXCEPTION 'Private flag accepted'; END IF;
 ch:=jsonb_build_object('id',public_id,'visibility','PRIVATE'); IF strawlabs_edge.solo_admin(ah,ac,'challenge-save-v2',eid,ch)->>'httpStatus' IS DISTINCT FROM '409' THEN RAISE EXCEPTION 'Live released challenge mutable'; END IF;
 IF strawlabs_edge.solo_admin(ph,pc,'challenge-release',eid,jsonb_build_object('id',hidden))->>'httpStatus' IS DISTINCT FROM '403' THEN RAISE EXCEPTION 'Participant released challenge'; END IF;
 j:=strawlabs_edge.solo_admin(ah,ac,'challenge-release',eid,jsonb_build_object('id',hidden)); IF j->'event' IS NULL THEN RAISE EXCEPTION 'Release failed: %',j; END IF;
 j:=strawlabs_edge.solo_read(ph,'challenges','ci-editor',1,25); IF jsonb_array_length(j->'challenges') IS DISTINCT FROM 2 THEN RAISE EXCEPTION 'Released challenge missing: %',j; END IF;
END $$;
DO $$ DECLARE ah text:=repeat('a1',32); ac text:=repeat('b1',32); ph text:=repeat('c1',32); pc text:=repeat('d1',32); j jsonb; cfg jsonb; pid text; BEGIN
 cfg:=jsonb_build_object('slug','ci-html','title','CI HTML','content','<h2>Example</h2>','contentFormat','HTML','isPublished',false,'sortOrder',0);
 IF strawlabs_edge.edge_pages(ph,pc,'create','',cfg)->>'httpStatus' IS DISTINCT FROM '403' OR strawlabs_edge.edge_pages(ah,pc,'create','',cfg)->>'httpStatus' IS DISTINCT FROM '403' THEN RAISE EXCEPTION 'CMS authorization bypass'; END IF;
 j:=strawlabs_edge.edge_pages(ah,ac,'create','',cfg); pid:=j#>>'{page,id}'; IF pid IS NULL OR j#>>'{page,contentFormat}' IS DISTINCT FROM 'HTML' THEN RAISE EXCEPTION 'CMS create failed: %',j; END IF;
 IF strawlabs_edge.public_page('ci-html') IS NOT NULL THEN RAISE EXCEPTION 'Draft CMS page disclosed'; END IF;
 j:=strawlabs_edge.edge_pages(ah,ac,'edit',pid,cfg||jsonb_build_object('isPublished',true)); IF j->'page' IS NULL OR strawlabs_edge.public_page('ci-html')#>>'{page,contentFormat}' IS DISTINCT FROM 'HTML' THEN RAISE EXCEPTION 'CMS publish failed: %',j; END IF;
 IF strawlabs_edge.edge_pages(ah,ac,'delete',pid,'{}')->>'deleted' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'CMS delete failed'; END IF;
END $$;
RESET ROLE;
DO $$ BEGIN IF has_function_privilege('anon','strawlabs_edge.edge_pages(text,text,text,text,jsonb)','EXECUTE') OR has_function_privilege('authenticated','strawlabs_edge.edge_pages(text,text,text,text,jsonb)','EXECUTE') THEN RAISE EXCEPTION 'CMS RPC grants invalid'; END IF; END $$;
