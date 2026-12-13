\set ON_ERROR_STOP on
-- Disposable CI only. All fixture changes are rolled back.
BEGIN;
SET LOCAL ROLE service_role;
DO $$
DECLARE ah text:=repeat('a1',32); ac text:=repeat('b1',32); ph text:='8c'||lpad(to_hex(1),62,'0'); pc text:=repeat('d',64); data jsonb; r jsonb; mid text; aid text;
BEGIN
 IF strawlabs_edge.admin_platform_v10(NULL,NULL,'media-list','','{}')->>'httpStatus' IS DISTINCT FROM '401' THEN RAISE EXCEPTION 'Anonymous media administration'; END IF;
 IF strawlabs_edge.admin_platform_v10(ph,pc,'user-history','ci-race-user-1','{}')->>'httpStatus' IS DISTINCT FROM '403' THEN RAISE EXCEPTION 'Participant history permission'; END IF;
 IF strawlabs_edge.admin_platform_v10(ah,pc,'theme-save','','{"theme":"jade"}')->>'httpStatus' IS DISTINCT FROM '403' THEN RAISE EXCEPTION 'Theme CSRF check'; END IF;
 r:=strawlabs_edge.admin_platform_v10(ah,ac,'theme-save','','{"theme":"jade"}');
 IF r->>'ok' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'Theme save failed: %',r; END IF;
 r:=strawlabs_edge.platform_appearance();
 IF r->>'theme' IS DISTINCT FROM 'jade' THEN RAISE EXCEPTION 'Theme read failed: %',r; END IF;
 IF strawlabs_edge.admin_platform_v10(ah,ac,'user-edit','ci-race-user-1','{"displayName":"CI edited","country":"PK","bio":"CI only","email":"not-allowed@example.invalid"}')->>'httpStatus' IS DISTINCT FROM '400' THEN RAISE EXCEPTION 'Unexpected profile field accepted'; END IF;
 IF strawlabs_edge.admin_platform_v10(ah,ac,'user-edit','ci-race-user-1','{"displayName":"CI edited","country":"PK","bio":"CI only"}')->>'ok' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'Profile save failed'; END IF;
 r:=strawlabs_edge.admin_platform_v10(ah,NULL,'user-history','ci-race-user-1','{}');
 IF r#>>'{profile,displayName}' IS DISTINCT FROM 'CI edited' OR r->>'eventSolves' IS DISTINCT FROM '1' OR r::text LIKE '%submittedHash%' THEN RAISE EXCEPTION 'History projection failed'; END IF;
 data:='{"userId":"ci-race-user-1","delta":25,"reason":"CI adjustment","requestId":"ci-award-test-0001"}';
 IF strawlabs_edge.admin_platform_v10(ph,pc,'award-create','ci-race-event',data)->>'httpStatus' IS DISTINCT FROM '403' THEN RAISE EXCEPTION 'Participant award allowed'; END IF;
 r:=strawlabs_edge.admin_platform_v10(ah,ac,'award-create','ci-race-event',data);aid:=r->>'id';IF aid IS NULL THEN RAISE EXCEPTION 'Award create failed: %',r; END IF;
 IF strawlabs_edge.admin_platform_v10(ah,ac,'award-create','ci-race-event',data)->>'id' IS DISTINCT FROM aid THEN RAISE EXCEPTION 'Award replay not idempotent'; END IF;
 IF strawlabs_edge.admin_platform_v10(ah,ac,'award-create','ci-race-event',data||'{"delta":30}')->>'httpStatus' IS DISTINCT FROM '409' THEN RAISE EXCEPTION 'Award conflicting replay accepted'; END IF;
 r:=strawlabs_edge.admin_platform_v10(ah,NULL,'event-export','ci-race-event','{}');
 IF r->>'type' IS DISTINCT FROM 'strawlabs-event-template' OR r#>>'{challenges,0,flagValue}' IS DISTINCT FROM 'REPLACE_WITH_REAL_FLAG' OR r::text LIKE '%"digest"%' THEN RAISE EXCEPTION 'Export projection incorrect'; END IF;
 IF strawlabs_edge.admin_platform_v10(ah,ac,'media-create','','{"name":"bad.svg","mime":"image/svg+xml","content":"AAAAAAAAAAAAAAAA"}')->>'httpStatus' IS DISTINCT FROM '400' THEN RAISE EXCEPTION 'Non-raster media accepted'; END IF;
 r:=strawlabs_edge.admin_platform_v10(ah,ac,'media-create','','{"name":"fixture.png","mime":"image/png","content":"iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+Xb1sAAAAASUVORK5CYII="}');mid:=r->>'id';IF mid IS NULL THEN RAISE EXCEPTION 'Media upload failed: %',r; END IF;
 IF strawlabs_edge.page_media_read(mid)->>'mime' IS DISTINCT FROM 'image/png' THEN RAISE EXCEPTION 'Media read failed'; END IF;
 r:=strawlabs_edge.admin_platform_v10(ah,ac,'media-delete',mid,'{}');
 IF r->>'ok' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'Media delete failed: %',r; END IF;
 IF strawlabs_edge.page_media_read(mid) IS NOT NULL THEN RAISE EXCEPTION 'Deleted media remains accessible'; END IF;
END $$;
RESET ROLE;
DO $$ BEGIN
 IF (SELECT count(*) FROM strawlabs_private.solo_award WHERE event_id='ci-race-event')<>1 THEN RAISE EXCEPTION 'Award duplicated'; END IF;
 IF (SELECT sum(points) FROM strawlabs_private.solo_rank('ci-race-event',clock_timestamp()))<>1151 THEN RAISE EXCEPTION 'Award score mismatch'; END IF;
 IF (SELECT sum(points) FROM strawlabs_private.solo_rank('ci-race-event',(SELECT created_at FROM strawlabs_private.solo_award WHERE event_id='ci-race-event')))<>1126 THEN RAISE EXCEPTION 'Freeze cutoff mismatch'; END IF;
 IF has_table_privilege('service_role','strawlabs_private.solo_award','INSERT') OR has_function_privilege('anon','strawlabs_edge.admin_platform_v10(text,text,text,text,jsonb)','EXECUTE') THEN RAISE EXCEPTION 'Unexpected grant'; END IF;
END $$;
ROLLBACK;
SELECT 'PASS: platform management, award ledger, public media and authorization' AS result;
