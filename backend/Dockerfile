# syntax=docker/dockerfile:1
# Build context: repository root (npm workspaces share one package-lock.json).
#   docker build -f backend/Dockerfile -t realworld-backend .

# ---- Stage 1: install production dependencies ----
FROM node:20-alpine AS deps
WORKDIR /app
# Only the manifests, so this layer is cached until dependencies change.
COPY package.json package-lock.json ./
COPY backend/package.json backend/
COPY frontend/package.json frontend/
# bcrypt is a native addon; build tools are only needed in this stage.
RUN apk add --no-cache --virtual .build-deps python3 make g++ \
    && npm ci --workspace backend --omit=dev --no-audit --no-fund \
    && apk del .build-deps

# ---- Stage 2: runtime ----
FROM node:20-alpine AS runtime
ENV NODE_ENV=production \
    PORT=3001
WORKDIR /app
# The official node image ships an unprivileged "node" user (uid 1000).
COPY --from=deps --chown=node:node /app/node_modules ./node_modules
COPY --chown=node:node backend/ ./backend/
WORKDIR /app/backend
USER node
EXPOSE 3001
HEALTHCHECK --interval=15s --timeout=3s --start-period=20s --retries=3 \
  CMD wget -qO- http://127.0.0.1:3001/healthz || exit 1
# Exec form: node is PID 1 and receives SIGTERM for graceful shutdown.
CMD ["node", "index.js"]
