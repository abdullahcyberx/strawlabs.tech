-- Apply only after stage6-password-reset.sql and before deploying the hardened Worker.
-- No user/challenge/score data is changed. Scope: StrawLabs-owned schemas only.
BEGIN;
DO $$ BEGIN
 IF to_regprocedure('strawlabs_edge.session_create_guarded(uuid,text,text,text)') IS NULL THEN
  RAISE EXCEPTION 'Apply the credential reset migration first';
 END IF;
END $$;
-- Private helpers are accessible to their trusted SECURITY DEFINER owners, not API roles.
REVOKE ALL ON SCHEMA strawlabs_private FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON ALL TABLES IN SCHEMA strawlabs_private FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA strawlabs_private FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON SCHEMA strawlabs_edge FROM PUBLIC,anon,authenticated;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA strawlabs_edge FROM PUBLIC,anon,authenticated;
-- Guarded login is now the only session-creation entry point for the Worker role.
REVOKE ALL ON FUNCTION strawlabs_edge.session_create(uuid,text,text) FROM PUBLIC,anon,authenticated,service_role;
GRANT USAGE ON SCHEMA strawlabs_edge TO service_role;
GRANT EXECUTE ON FUNCTION strawlabs_edge.session_create_guarded(uuid,text,text,text) TO service_role;
-- Fail closed rather than commit ineffective revocations (e.g. inherited grants).
DO $$ DECLARE r text; f record; t record; BEGIN
 FOREACH r IN ARRAY ARRAY['anon','authenticated','service_role'] LOOP
  IF has_schema_privilege(r,'strawlabs_private','USAGE') OR has_schema_privilege(r,'strawlabs_private','CREATE') THEN RAISE EXCEPTION 'Unexpected private schema access: %',r; END IF;
  FOR f IN SELECT p.oid,p.proname FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='strawlabs_private' LOOP
   IF has_function_privilege(r,f.oid,'EXECUTE') THEN RAISE EXCEPTION 'Unexpected private routine grant: % / %',r,f.proname; END IF;
  END LOOP;
  FOR t IN SELECT c.oid,c.relname FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='strawlabs_private' AND c.relkind IN ('r','p') LOOP
   IF has_table_privilege(r,t.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') OR has_any_column_privilege(r,t.oid,'SELECT,INSERT,UPDATE,REFERENCES') THEN RAISE EXCEPTION 'Unexpected private table grant: % / %',r,t.relname; END IF;
  END LOOP;
 END LOOP;
 IF has_function_privilege('service_role','strawlabs_edge.session_create(uuid,text,text)','EXECUTE') THEN RAISE EXCEPTION 'Legacy session creation remains callable'; END IF;
END $$;
NOTIFY pgrst,'reload schema';
COMMIT;
