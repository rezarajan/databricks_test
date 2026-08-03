# Multi-stage build for the Next.js dashboard. `output: "standalone"`
# (next.config.ts) produces a minimal self-contained server bundle so the
# runtime image needs neither the full node_modules tree nor a package
# manager. Pinned base image (tag + digest) per repo convention (see
# infra/local/k8s/base/superset/image/Dockerfile).
#
# This image never bakes in a Databricks token — DATABRICKS_TOKEN is always
# supplied at container-start as a Key Vault-backed secret env var (see
# infra/azure/modules/dashapp-runtime), read server-side only by
# lib/databricks.ts.
FROM node:22.18.0-alpine3.21@sha256:2286e35d4e89a5424327b9bf9fcb1f85899dcfdcc92141b6d56d2ddb2fc0182b AS base

# --- deps: install with a pinned, reproducible lockfile ---
FROM base AS deps
WORKDIR /app
COPY package.json package-lock.json ./
RUN npm ci

# --- build ---
FROM base AS build
WORKDIR /app
COPY --from=deps /app/node_modules ./node_modules
COPY . .
# No Databricks secrets at build time: pages are dynamic (read searchParams),
# so `next build` only type-checks/bundles them, it never executes the
# Databricks fetch — see next.config.ts / app/*/page.tsx.
RUN npm run build

# --- runtime ---
FROM base AS runtime
WORKDIR /app
ENV NODE_ENV=production
RUN addgroup -S nodejs -g 1001 && adduser -S nextjs -u 1001

COPY --from=build /app/public ./public
COPY --from=build --chown=nextjs:nodejs /app/.next/standalone ./
COPY --from=build --chown=nextjs:nodejs /app/.next/static ./.next/static

USER nextjs
EXPOSE 8080
ENV PORT=8080
ENV HOSTNAME=0.0.0.0

CMD ["node", "server.js"]
