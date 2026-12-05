FROM node:22-bookworm-slim
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates openssl && rm -rf /var/lib/apt/lists/*
WORKDIR /app
COPY package.json package-lock.json ./
COPY apps/api/package.json apps/api/package.json
COPY apps/web/package.json apps/web/package.json
COPY packages/shared/package.json packages/shared/package.json
RUN npm ci --include=dev
COPY tsconfig.base.json ./
COPY packages/shared/ packages/shared/
COPY apps/api/ apps/api/
COPY deploy/cloud-host/ deploy/cloud-host/
RUN sed -i 's/\r$//' deploy/cloud-host/start.sh
RUN npm run db:generate:pg && npm run build:shared && npm run build:api \
    && mkdir -p /app/runtime/attachments && chown -R node:node /app/runtime
ENV NODE_ENV=production HOST=0.0.0.0 PORT=4000 CLOUD_HOSTED_ORIGIN=true \
    TRUST_PROXY=false CORS_ORIGIN=https://strawlabs.tech \
    UPLOAD_DIR=/app/runtime/attachments MAX_ATTACHMENT_BYTES=6291456 \
    ALLOW_TS_ATTACHMENT_FALLBACK=true UV_THREADPOOL_SIZE=1 \
    RUST_ATTACHMENT_URL=http://127.0.0.1:4100
USER node
EXPOSE 4000
CMD ["sh", "deploy/cloud-host/start.sh"]
