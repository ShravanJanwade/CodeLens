# CodeLens in one image: the API serves the built web console from the
# same origin. The first stage installs and compiles everything. The
# second, which is pulled on every cold start, holds only the result.

FROM node:22-bookworm-slim AS build

RUN apt-get update && apt-get install -y --no-install-recommends git ca-certificates python3 make g++ \
    && rm -rf /var/lib/apt/lists/* \
    && corepack enable

WORKDIR /app

# Copy everything (respects .dockerignore)
COPY . .

# Install the web console and the API with the workspace packages they
# depend on; the extension and the edge worker ship separately.
# Use --no-frozen-lockfile because the lockfile may drift slightly.
RUN corepack pnpm install --no-frozen-lockfile --filter "@codelens/web..." --filter "@codelens/api..."

# Build the console, and compile the API into one self-contained directory
RUN corepack pnpm build

FROM node:22-bookworm-slim

# git: repository analysis clones at runtime. sqlite3 and curl: the persistence
# wrapper snapshots the database with SQLite's online backup and uploads it.
RUN apt-get update && apt-get install -y --no-install-recommends git ca-certificates curl sqlite3 \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /app

# The compiled server brings the one native module it needs. Besides it, the app
# reads pnpm-workspace.yaml, which marks the root its paths start from, and the
# TaskForge sources, which the release rehearsal indexes as an example.
COPY pnpm-workspace.yaml ./
COPY scripts/start-production.mjs scripts/check-config.mjs scripts/
COPY deploy/azure/persist-sqlite.sh deploy/azure/
COPY examples/taskforge/src examples/taskforge/src
COPY --from=build /app/apps/web/dist apps/web/dist
COPY --from=build /app/apps/api/dist apps/api/dist

# Create data directories
RUN mkdir -p /data data && chown node:node /data data

ENV NODE_ENV=production PORT=4000 DATABASE_URL=/data/codelens.db
USER node
EXPOSE 4000

HEALTHCHECK --interval=30s --timeout=5s --start-period=30s \
    CMD node -e "fetch('http://127.0.0.1:'+(process.env.PORT||4000)+'/health').then(r=>process.exit(r.ok?0:1)).catch(()=>process.exit(1))"

# A pass-through unless PERSIST_URL is set; see deploy/azure/persist-sqlite.sh.
ENTRYPOINT ["bash", "/app/deploy/azure/persist-sqlite.sh"]
CMD ["node", "scripts/start-production.mjs"]
