# F13: one build of the whole workspace, three runtime targets (api, web, worker).
# Candidate packaging: no registry or orchestrator has been approved (ADR pending). Images are built in CI but never pushed.
FROM node:22-bookworm-slim AS build
ENV PNPM_HOME=/pnpm PATH=/pnpm:$PATH CI=true
RUN corepack enable && apt-get update && apt-get install -y --no-install-recommends openssl && rm -rf /var/lib/apt/lists/*
WORKDIR /app
COPY . .
RUN pnpm install --frozen-lockfile \
 && pnpm --filter @vinclea/database generate \
 && pnpm --filter @vinclea/database build
# Next.js bakes the /api/v1 rewrite target at build time.
ARG API_URL=http://api:3001
ENV API_URL=$API_URL
RUN pnpm -r --if-present build

FROM node:22-bookworm-slim AS runtime-base
ENV NODE_ENV=production PNPM_HOME=/pnpm PATH=/pnpm:$PATH
RUN corepack enable && apt-get update && apt-get install -y --no-install-recommends openssl curl && rm -rf /var/lib/apt/lists/*
WORKDIR /app
COPY --from=build --chown=node:node /app /app
USER node

FROM runtime-base AS api
EXPOSE 3001
HEALTHCHECK --interval=15s --timeout=3s --retries=5 CMD curl -fsS http://127.0.0.1:3001/ready || exit 1
CMD ["node", "apps/api/dist/main.js"]

FROM runtime-base AS web
EXPOSE 3000
WORKDIR /app/apps/web
CMD ["pnpm", "exec", "next", "start", "-H", "0.0.0.0", "-p", "3000"]

FROM runtime-base AS worker
CMD ["node", "apps/worker/dist/main.js"]
