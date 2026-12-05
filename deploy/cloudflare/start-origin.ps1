# Run from PowerShell on the machine hosting the Node backend.
$ErrorActionPreference = 'Stop'
Set-Location (Join-Path $PSScriptRoot '../..')
if (-not (Test-Path '.env')) { throw 'Create .env from deploy/cloudflare/origin.env.example first.' }
# Load .env through Node (not via PowerShell expression evaluation), validate all
# critical settings and fail closed rather than accidentally exposing the API.
& node --env-file=.env --input-type=module -e "const e=process.env; if(e.NODE_ENV!=='production'||e.HOST!=='127.0.0.1'||e.PORT!=='4000'||!(/^[a-f0-9]{64}$/i.test(e.ORIGIN_PROXY_SECRET||''))||!(/^postgres(ql)?:\/\//.test(e.DATABASE_URL||''))||Object.entries(e).some(([k,v])=>['DATABASE_URL','SESSION_SECRET','FLAG_ENCRYPTION_KEY','FLAG_HMAC_PEPPER','RUST_INTERNAL_TOKEN'].includes(k)&&v.includes('REPLACE_WITH'))){console.error('Invalid origin configuration. Check .env and inherited environment variables.');process.exit(1)}"
if ($LASTEXITCODE -ne 0) { throw 'Origin configuration validation failed.' }
if (-not (Test-Path 'apps/api/dist/server.js')) { throw 'Build the API first (see DEPLOY_CLOUDFLARE.md).' }
# The app already loads .env; --env-file also supplies it to Prisma explicitly.
& node --env-file=.env apps/api/dist/server.js
if ($LASTEXITCODE -ne 0) { throw 'API process exited with an error.' }
