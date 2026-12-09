# Caddy with the website and the admin panel built in (docs/OPERATIONS.md, section 8): the server builds them from the
# git checkout, so it needs only git and Docker, no Node.js. Build context: the repository root (see /.dockerignore).
# The Caddyfile stays mounted from infrastructure/caddy, so a configuration change needs no rebuild.

FROM node:24-alpine AS admin
WORKDIR /src
COPY admin/package.json admin/package-lock.json ./
RUN npm ci --no-audit --no-fund
COPY admin/ ./
RUN npm run build

FROM node:24-alpine AS website
WORKDIR /src
COPY website/package.json website/package-lock.json ./
RUN npm ci --no-audit --no-fund
COPY website/ ./
RUN npm run build

FROM caddy:2-alpine
COPY --from=website /src/dist /srv/website
COPY --from=admin /src/dist /srv/admin
