# StrawLabs deployment using Cloudflare Workers + Tunnel + Supabase

## What this package actually does

- Deploys the existing Vite/React frontend as Worker static assets, from GitHub `main`.
- Uses the Worker as a same-origin `/api/*` reverse proxy, not as the Node API runtime.
- Keeps the existing Fastify API, Prisma 5.22, native Argon2id, file vault, and competition timer on a normal Node 22 machine (your PC, an always-on machine, or a VPS).
- Connects that private API to Cloudflare through a named Tunnel at `origin.strawlabs.tech`. Direct origin calls without the separate secret are rejected.
- Keeps Supabase as PostgreSQL. This does not implement Supabase Storage or migrate authentication to Supabase Auth.

This is not an entirely serverless conversion. The Node host and tunnel must stay running for registration/login/challenges/scoreboard to work. A free Worker has a 10 ms CPU budget, and this source uses native Argon2, the traditional Prisma engine and filesystem storage. A full Worker port is a separate engineering project, not a configuration change. The existing production Node deployment also remains supported when ORIGIN_PROXY_SECRET is unset.

## 1. Apply the update to your repository

Extract the patch ZIP into the root of your local clone of `https://github.com/abdullahcyberx/strawlabs.tech` (the folder with `package.json` and `apps/`). Overwrite the three changed TypeScript files. Preserve all other original files. From that folder:

```powershell
git status
git add wrangler.jsonc DEPLOY_CLOUDFLARE.md deploy/cloudflare apps/api/src/app.ts apps/api/src/config/env.ts apps/api/src/config/logger.ts
git commit -m "Add Cloudflare frontend and protected tunnel deployment"
git push origin main
```

**Windows shortcut:** Extract the complete patch ZIP and double-click `PUSH_TO_GITHUB.bat`. If extracted into a Git clone, it uses that clone; otherwise it creates or reuses a sibling `strawlabs-github` clone and copies the listed deployment files into it. Git for Windows and GitHub write access are required. The script commits only the deployment files (including itself), never stages `.env` or runtime uploads, and uses a normal non-force push to `main`. Any existing unpushed local commits also travel with a normal push. Review those before running.

Do not commit `.env`, database credentials, tunnel tokens, or runtime uploads. The existing `.gitignore` excludes them.

## 2. Configure Supabase before creating tables

Supabase Dashboard -> Integrations -> Data API -> disable Data API (REST/GraphQL). The existing API uses Prisma directly; its schema does not configure Supabase RLS policies. Do not expose the database tables through the Data API. Obtain the Session pooler PostgreSQL URI and substitute your password (URL-encode special characters). Use TLS (`sslmode=require` or the supported certificate-verifying mode configured for your connection). No Supabase anon or service-role key is needed by this app. Use a dedicated least-privilege database role for ongoing application access when possible; the initial schema setup needs DDL privileges.

## 3. Initialize the real Node backend on Windows

Install Node.js 22 LTS and Git. The backend can run on any normal compatible Node host. In the repo root, run:

```powershell
Copy-Item deploy/cloudflare/origin.env.example .env
notepad .env
```

Only copy if `.env` does not already exist. If it does, merge the settings instead of overwriting secrets. Enter the real Supabase session pooler URI and the four existing keys generated earlier. Generate a NEW, independent origin proxy secret:

```powershell
node -e "console.log(require('node:crypto').randomBytes(32).toString('hex'))"
```

Paste it into `ORIGIN_PROXY_SECRET` in `.env` and later into the Worker secret with exactly the same name. Keep `HOST=127.0.0.1` and `PORT=4000`. Use a persistent, backed-up uploads directory. Never expose port 4000 via your router or firewall. Run the following once from the repo root, after saving `.env`:

```powershell
npm ci --include=dev
npm run db:generate:pg
npm run build:shared
npm run build:api
npx prisma db push --schema=apps/api/prisma/schema.prisma
npm run db:seed
```

Stop if a command fails. `db push` is only for this new, empty app database; do not add `--accept-data-loss` or `--force-reset`. The supplied repository contains no migration directory. Create versioned Prisma migrations for future production schema changes. The seed is needed for roles, permissions, categories, achievements, settings and initial CMS pages. It does not create demo accounts or flags.

Start the API:

```powershell
powershell -ExecutionPolicy RemoteSigned -File .\deploy\cloudflare\start-origin.ps1
```

Leave this terminal running. Restart after backend code changes; the Git integration deploys the frontend automatically but does not update this Node host. To create an administrator use the repository's existing admin:create script on the trusted host (see README), with a strong unique password; be aware of local command history/process arguments. Alternatively register normally then promote only the account whose identity you verified, with the existing admin:promote script. Do not use example credentials.

## 4. Configure a named Cloudflare Tunnel

In the same Cloudflare account, open Networking -> Tunnels (may be under Zero Trust -> Networks -> Connectors -> Cloudflare Tunnels). Create a named cloudflared tunnel `strawlabs-origin`. Select Windows and follow the dashboard's installation/service command on the Node host. Keep the tunnel token private. Configure a published application route:

- Hostname: `origin.strawlabs.tech` (subdomain `origin`)
- Service type: HTTP
- URL: `127.0.0.1:4000`

Do not replace the `api.strawlabs.tech` Worker domain. `origin` must not be routed to the Worker, as that would loop. Cloudflare creates the tunnel DNS record. Verify the tunnel is healthy. The API listener is loopback-only. A direct request to `https://origin.strawlabs.tech/api/v1/health` must return 403 (not the database health result). Do not proceed to public launch if it returns 200. If the tunnel or host is down, 502/503 is expected.

## 5. Connect the GitHub main branch to the existing Worker

Cloudflare -> Workers & Pages -> strawlabs-api -> Settings -> Builds -> Connect Git repository.

- Git account: abdullahcyberx
- Repository: strawlabs.tech
- Branch: main
- Root directory: blank (repo root)
- Build command: `npm ci --include=dev && npm run build:shared && npm run build:web`
- Deploy command: `npx --yes wrangler@4 deploy`
- Preview builds: Off

The build installs the workspaces but builds only the shared package and real React frontend. It does not run Prisma migrations on Cloudflare. Wrangler deploys the checked-in configuration, sets up both custom domains, and routes API traffic through the Worker. Set the Node build version to 22 if prompted (build variable NODE_VERSION=22). Ensure the zone is Active and no conflicting root DNS/Pages binding exists. If a conflicting route prevents deployment, resolve that specific conflict rather than deleting unrelated DNS records.

In Worker Settings -> Runtime variables and secrets add one secret, `ORIGIN_PROXY_SECRET`, with the value from the local `.env`. Keep it secret and set Production only. The original database URL, session key, flag key, HMAC pepper and Rust token are NOT needed in this proxy Worker; keep them on the Node host and remove them from the Worker if previously added. The Worker doesn't query Supabase directly; no Hyperdrive needed. `keep_vars` preserves dashboard-managed variables. The temporary workers.dev URL serves static assets but intentionally refuses API calls; use the custom domain for the full site.

## 6. Verify before public launch

- https://strawlabs.tech loads the real React UI.
- https://strawlabs.tech/api/v1/health returns `{"status":"ok","service":"strawlabs-api"}`.
- https://origin.strawlabs.tech/api/v1/health returns 403.
- Register, log in, refresh, log out, and verify session cookie/CSRF protection. Check that API responses aren't cached and direct origin calls are rejected.
- Verify correct and incorrect flags, score changes, permissions, and attachment upload/download, and check client IP attribution/rate limiting from two independent clients.
- Email verification and password recovery are not production-ready in the original source (development outbox; no working SMTP adapter). Do not claim these work. Configure real email delivery before offering account recovery or requiring email verification.
- Complete the repository's PUBLIC_DEPLOYMENT_CHECKLIST.md. The TypeScript attachment fallback is not the preferred production path; verify Rust service before live competition and disable fallback when ready. Never run intentionally vulnerable challenge containers on the same host as the platform without isolation.
- Configure backups and restart supervision for the Node host; Cloudflare is not hosting that process. Supabase and Cloudflare free quotas apply; electricity and network availability are your responsibility.

## Verification status

Four local Node mock tests of the Worker passed (`node --test deploy/cloudflare/worker.test.mjs`): static asset delegation, fail-closed behavior, forwarding cookies/CSRF and stripping spoofed headers, and redirect/network-failure behavior. No dependencies could be fetched in the preparation environment (npm DNS resolution failed), so the Fastify changes, Vite build, live Worker, Tunnel, database and full login/CTF flow have not been integration-tested. No GitHub or Cloudflare account changes have been made. Do not treat this package as production-certified until the above checks pass.
