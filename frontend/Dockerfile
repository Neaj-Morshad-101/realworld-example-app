# syntax=docker/dockerfile:1
# Build context: repository root (npm workspaces share one package-lock.json).
#   docker build -f frontend/Dockerfile -t realworld-frontend .

# ---- Stage 1: build the static React bundle ----
FROM node:20-alpine AS builder
WORKDIR /app
COPY package.json package-lock.json ./
COPY backend/package.json backend/
COPY frontend/package.json frontend/
RUN npm ci --workspace frontend --no-audit --no-fund
COPY frontend/ ./frontend/
RUN npm run build --workspace frontend

# ---- Stage 2: serve with unprivileged NGINX ----
# nginx-unprivileged runs as uid 101 and listens on 8080 (no root, no
# privileged port).
FROM nginxinc/nginx-unprivileged:1.27-alpine AS runtime
# Upstream for /api; rendered into the config by the image's envsubst
# entrypoint (templates in /etc/nginx/templates).
ENV BACKEND_URL=http://backend:3001 \
    NGINX_ENTRYPOINT_LOCAL_RESOLVERS=1
COPY frontend/nginx.conf.template /etc/nginx/templates/default.conf.template
COPY --from=builder /app/frontend/build /usr/share/nginx/html
EXPOSE 8080
HEALTHCHECK --interval=15s --timeout=3s --start-period=5s --retries=3 \
  CMD wget -qO- http://127.0.0.1:8080/healthz || exit 1
