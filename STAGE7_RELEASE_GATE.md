# Production release gate — NOT PASSED

Scope: staged Cloudflare Worker, React frontend and Supabase migration. Current deliverable is a partial migration, not a production certification.

Completed locally: JavaScript syntax and mock Worker regression tests. Manually reviewed bounded request parsing, origin/CSRF checks, fixed upstream URL, session hashing, role checks, flag HMAC secrecy, storage key generation and SQL access restrictions. New database functions and frontend build require successful GitHub Actions. CI's PostgreSQL fixture does not reproduce all Supabase Auth/Storage behavior. Attachment metadata test does not exercise object storage. Concurrency fixture tests practice solves, not full competition workloads.

Before production, resolve:
- Finish competition management UI, registration/eligibility, team membership, scoped solves and scoring, competition freeze and schedule transitions, and scheduler idempotency. Ensure practice/competition isolation. These routes are unavailable in this patch.
- Complete remaining administrative workflows, password reset and user profile requirements. Email ownership is unverified by request; no email recovery. Verify administrator-assisted identity recovery before exposing any reset feature.
- Run a full repository security scan and manually review findings. Native Daybreak scan runtime was unavailable during patch preparation; this is not a completed security scan. Review the CI production dependency-audit artifact and fix affected packages with compatibility tests. Historical logs reported 10 vulnerabilities, including 2 critical and 3 high; applicability to the current production dependencies is not yet established. Do not run `npm audit fix --force` blindly.
- Validate RLS, schema grants, function execution grants, Storage bucket privacy, secret retention, direct signup disabled and absence of sensitive data in logs or error responses on the real deployment.
- Test every UI action on separate admin/participant accounts; verify denied access, unverified-email registration abuse controls, session revocation, concurrent submissions/hints, scoreboard integrity, failed uploads and orphan storage cleanup.
- Measure free-tier Worker CPU, request and memory limits with bounded real staging load; monitor Supabase database/Storage quotas. Free usage is a target, not guaranteed capacity for a large CTF.
- Establish backups/export and rollback procedure, error monitoring, operations ownership and incident response. Verify production domain binding and redirects only after release gates pass.

Do not change the production custom domain yet. No live provider changes were made by this patch author.
