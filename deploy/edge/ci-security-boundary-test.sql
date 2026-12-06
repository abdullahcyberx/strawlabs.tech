-- Read-only catalog assertions. Also suitable for running in the production SQL editor.
-- This file does not create accounts, submit flags, or modify application data.
DO $$ DECLARE r text; f record; t record; BEGIN
 FOREACH r IN ARRAY ARRAY['anon','authenticated'] LOOP
  IF has_schema_privilege(r,'strawlabs_edge','USAGE') OR has_schema_privilege(r,'strawlabs_edge','CREATE') THEN RAISE EXCEPTION 'Client schema access: %',r; END IF;
  FOR f IN SELECT p.oid,p.proname FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='strawlabs_edge' LOOP
   IF has_function_privilege(r,f.oid,'EXECUTE') THEN RAISE EXCEPTION 'Client RPC execution: % / %',r,f.proname; END IF;
  END LOOP;
  FOR t IN SELECT c.oid,c.relname,c.relrowsecurity FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='public' AND c.relname=ANY(ARRAY['User','Session','Role','Permission','RolePermission','UserRole','Team','TeamMember','TeamInvitation','Competition','CompetitionOrganizer','CompetitionRegistration','CompetitionTeam','RegistrationEvent','Category','Challenge','ChallengeCategory','ChallengeTag','ChallengeAttachment','FlagConfiguration','Hint','HintUnlock','Submission','SubmissionDisputeCorrection','Solve','ScoreTransaction','Achievement','UserAchievement','Announcement','Notification','ContactInquiry','AccountModerationRecord','Report','AuditLog','PlatformSettings','SitePage']) AND c.relkind IN ('r','p') LOOP
   IF NOT t.relrowsecurity OR has_table_privilege(r,t.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') OR has_any_column_privilege(r,t.oid,'SELECT,INSERT,UPDATE,REFERENCES') THEN RAISE EXCEPTION 'Public application table not isolated: % / %',r,t.relname; END IF;
  END LOOP;
 END LOOP;
 FOREACH r IN ARRAY ARRAY['anon','authenticated','service_role'] LOOP
  IF has_schema_privilege(r,'strawlabs_private','USAGE') OR has_schema_privilege(r,'strawlabs_private','CREATE') THEN RAISE EXCEPTION 'Private schema access: %',r; END IF;
  FOR f IN SELECT p.oid,p.proname FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='strawlabs_private' LOOP
   IF has_function_privilege(r,f.oid,'EXECUTE') THEN RAISE EXCEPTION 'Private function access: % / %',r,f.proname; END IF;
  END LOOP;
  FOR t IN SELECT c.oid,c.relname,c.relrowsecurity FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='strawlabs_private' AND c.relkind IN ('r','p') LOOP
   IF NOT t.relrowsecurity OR has_table_privilege(r,t.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') OR has_any_column_privilege(r,t.oid,'SELECT,INSERT,UPDATE,REFERENCES') THEN RAISE EXCEPTION 'Private table not isolated: % / %',r,t.relname; END IF;
  END LOOP;
 END LOOP;
 FOR f IN SELECT p.proname,p.proconfig FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname IN ('strawlabs_private','strawlabs_edge') AND p.prosecdef LOOP
  IF NOT coalesce('search_path=pg_catalog'=ANY(f.proconfig),false) THEN RAISE EXCEPTION 'Unsafe SECURITY DEFINER search path: %',f.proname; END IF;
 END LOOP;
 IF has_function_privilege('service_role','strawlabs_edge.session_create(uuid,text,text)','EXECUTE') OR NOT has_function_privilege('service_role','strawlabs_edge.session_create_guarded(uuid,text,text,text)','EXECUTE') THEN RAISE EXCEPTION 'Session creation grants incorrect'; END IF;
END $$;
SELECT 'PASS: StrawLabs database role, RLS and search_path checks' AS security_result;
