#!/bin/sh
set -eu
# Validate required secrets before any database writes.
node --input-type=module -e 'import {loadEnv} from "./apps/api/dist/config/env.js"; loadEnv();'
if [ "${INITIALIZE_DB:-false}" = true ]; then
  # Explicit first-time initialization only. No --accept-data-loss or --force-reset.
  ./node_modules/.bin/prisma db push --schema=apps/api/prisma/schema.prisma --skip-generate
  npm run db:seed
  if [ -n "${BOOTSTRAP_ADMIN_EMAIL:-}" ] || [ -n "${BOOTSTRAP_ADMIN_PASSWORD:-}" ]; then
    ./node_modules/.bin/tsx deploy/cloud-host/bootstrap-admin.ts
  fi
fi
unset BOOTSTRAP_ADMIN_PASSWORD BOOTSTRAP_ADMIN_EMAIL BOOTSTRAP_ADMIN_USERNAME
exec node apps/api/dist/server.js
