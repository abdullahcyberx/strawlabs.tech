BEGIN;
SET LOCAL ROLE service_role;
DO $$ DECLARE aid uuid:='10000000-0000-4000-8000-000000000001'; h text:=repeat('e7',32); c text:=repeat('f7',32); BEGIN
 IF strawlabs_edge.session_create_guarded(aid,h,c,'999999') IS NOT NULL THEN RAISE EXCEPTION 'Stale epoch accepted'; END IF;
 IF strawlabs_edge.session_create_guarded(aid,h,c,'0') IS NULL THEN RAISE EXCEPTION 'Guarded login broke after privilege hardening'; END IF;
 BEGIN
  PERFORM strawlabs_edge.session_create(aid,repeat('a7',32),c);
  RAISE EXCEPTION 'Legacy session entry point unexpectedly worked';
 EXCEPTION WHEN insufficient_privilege THEN NULL;
 END;
END $$;
ROLLBACK;
