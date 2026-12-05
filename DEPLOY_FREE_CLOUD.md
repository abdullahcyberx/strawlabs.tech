# StrawLabs: free cloud deployment pilot (no local server)

Cloudflare continues hosting the original React frontend and protected API gateway at `strawlabs.tech`. Back4app Containers hosts the original Fastify/Prisma/Argon2 backend. Supabase hosts PostgreSQL and private attachments. This is NOT a native Workers backend port. The free Workers CPU budget and native dependencies made a full native port inappropriate for the existing security and scoring model. Back4app advertises a no-card free container, 256 MB RAM and 0.25 CPU; suitable for a small pilot, not guaranteed for a live competition. No subscription purchase is needed for this pilot.

## 1. Apply patch
Extract this ZIP into a separate folder, then run `PUSH_CLOUD_UPDATE.bat`. It copies only the listed deployment files into the existing clone and pushes them to `main`. If your clone differs, enter its folder when prompted. The patch is based on the previously delivered tunnel deployment package. Do not delete or overwrite `.env`. The Cloudflare Git build stays unchanged. Existing local npm installation is no longer needed. Do not enable a local tunnel.

## 2. Supabase
Keep Data API disabled (original tables do not have RLS policies). Keep the same PostgreSQL Session pooler URI from your local `.env`, with TLS (`sslmode=require`, or supported certificate verification); use a correctly URL-encoded database password. Set `connection_limit=2` in the URI to limit the small pilot pool; add with `&` if a query string exists, otherwise `?`. Create a **private** Storage bucket `strawlabs-attachments`; set its file size limit to 6 MiB if the UI allows. Do not create public bucket policies. Obtain the project URL (`https://<project-ref>.supabase.co`) and a server-side `sb_secret_...` key (legacy service_role JWT also supported). Never use a publishable or anon key. Do not share any keys in chat or GitHub. Existing local files, if any, must be migrated to the bucket using their stored object keys before this deployment; the assumption here is an empty database and no uploaded files.

## 3. Back4app Containers
Sign up: https://www.back4app.com/signup-containers
Choose Containers/Web Deployment and the FREE plan. Connect your GitHub account and choose `abdullahcyberx/strawlabs.tech`, `main`, root directory blank. The provided root Dockerfile builds the real API using Node 22 and PostgreSQL Prisma client. Port 4000; health path `/healthz` (if available in UI). Set these runtime environment variables in the provider dashboard BEFORE deployment, not as build arguments or GitHub files:

| Variable | Value |
| --- | --- |
| DATABASE_URL | Existing Supabase session pooler URL with TLS and connection_limit=2 |
| SESSION_SECRET | Existing .env value |
| FLAG_ENCRYPTION_KEY | Existing .env value |
| FLAG_HMAC_PEPPER | Existing .env value |
| RUST_INTERNAL_TOKEN | Existing .env value |
| ORIGIN_PROXY_SECRET | Existing .env value |
| SUPABASE_STORAGE_URL | Supabase project URL |
| SUPABASE_STORAGE_SECRET_KEY | New server-side Supabase secret key, or legacy service_role JWT |
| INITIALIZE_DB | true, only for the first empty database initialization |
| BOOTSTRAP_ADMIN_USERNAME | Your chosen admin username, e.g. admin |
| BOOTSTRAP_ADMIN_EMAIL | Your actual admin email |
| BOOTSTRAP_ADMIN_PASSWORD | New private random password, minimum 16 characters |

The Dockerfile sets NODE_ENV=production, HOST=0.0.0.0, PORT=4000, CLOUD_HOSTED_ORIGIN=true, TRUST_PROXY=false, CORS_ORIGIN=https://strawlabs.tech, MAX_ATTACHMENT_BYTES=6291456, UPLOAD_DIR=/app/runtime/attachments, ALLOW_TS_ATTACHMENT_FALLBACK=true, UV_THREADPOOL_SIZE=1. Do NOT copy the entire local `.env` into the cloud (it has loopback HOST and a larger upload limit). Initial DB schema creation does not accept destructive changes. Bootstrap refuses to overwrite or promote an existing unrelated account. After the first healthy startup, set INITIALIZE_DB=false and remove the three BOOTSTRAP_ADMIN_* variables, then redeploy. Do not leave a bootstrap password in runtime settings. Future changes use versioned migrations, not automatic db push. If the free container is killed during initialization or the provider does not support your build, stop and inspect logs; do not reduce password hashing strength.

## 4. Connect Cloudflare
When the container deploys, copy the HTTPS application origin provided by Back4app (no path or trailing API prefix). Verify direct `https://<container-host>/healthz` returns 200, and direct `https://<container-host>/api/v1/health` returns 403. In Cloudflare Workers & Pages > strawlabs-api > Settings > Variables and Secrets, set `BACKEND_ORIGIN` as the HTTPS origin and `ORIGIN_PROXY_SECRET` as a secret matching the backend. Other five/database/storage credentials stay in the backend only. Deploy runtime settings. The checked-in proxy default still points at the old tunnel when BACKEND_ORIGIN is missing. Do not publish before testing. `https://strawlabs.tech/api/v1/health` should return status ok; the React UI is unchanged.

## 5. Verification before opening to users
Test admin login, registration, session/logout, permission denial, flag scoring (correct and incorrect plus duplicate/concurrent solves), competition transitions, uploads and downloads, direct-origin 403, client IP attribution and rate limits. Restart/redeploy the container and confirm attachment downloads still work. Test memory use under simultaneous logins. The free host has only 256 MB RAM; one native libuv job at a time reduces but does not eliminate resource risks. The pilot limits attachments to 6 MiB, uses the original TypeScript inspection fallback, and does not implement large resumable uploads. The original email verification/password reset implementation does not deliver production email; do not enable mandatory verification or claim recovery is operational until an actual mail provider is wired. In-process scheduler only runs while the container is running; test whether host sleeps/restarts and missed transitions; do not rely on it for a timed live CTF until verified. Back up database and Storage and reconcile orphaned artifacts after failed writes. Provider quotas and acceptable-use policies apply. Do not run vulnerable challenge services in the platform container.

## Verification performed
6 Worker mock tests + 3 storage mock tests; shell syntax checked; TypeScript syntax transpilation checked. Full npm build, Docker image, actual database, hosted container, login and scoring not tested: this preparation environment cannot fetch GitHub/npm and has no Docker executable. No live account or repository changes made. This is a deployment pilot patch, not a production-certified conversion. Existing `DEPLOY_CLOUDFLARE.md` describes the old optional tunnel architecture; use this new guide for the cloud-hosted path.
