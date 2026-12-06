# Dot for Coolify (or any Docker host). One container runs the API and serves the built board.

# CHANGED: build gosu with a current Go. Debian 12's gosu package is built with Go 1.19.8,
# which is what the security scan flags.
FROM golang:1.26.9 AS gosu
RUN CGO_ENABLED=0 go install -ldflags="-s -w" github.com/tianon/gosu@latest

FROM node:24-bookworm-slim

# git for worktrees and clones, gosu to drop root after fixing volume ownership,
# chromium and fonts for the screenshots that previews take.
# CHANGED: gosu removed from this apt list (it is copied in below instead).
RUN apt-get update \
 && apt-get install -y --no-install-recommends git ca-certificates chromium fonts-liberation \
 && rm -rf /var/lib/apt/lists/* \
 && npm install -g @anthropic-ai/claude-code \
 && mkdir -p /data \
 && usermod -d /data/home node

# CHANGED: gosu built above, installed at the same path the Debian package used.
COPY --from=gosu /go/bin/gosu /usr/sbin/gosu

WORKDIR /app
COPY package.json package-lock.json ./
COPY shared/package.json shared/
COPY server/package.json server/
COPY web/package.json web/
RUN npm ci

COPY tsconfig.base.json ./
COPY shared shared
COPY server server
COPY web web
RUN npm run build -w @dot/web

COPY docker/entrypoint.sh /usr/local/bin/dot-entrypoint
RUN chmod +x /usr/local/bin/dot-entrypoint

# /data holds everything that must survive a redeploy: the database, clones, worktrees,
# chat images, and the Claude login (HOME is /data/home).
# VOLUME alone does not persist anything on Coolify: each deploy gets a fresh anonymous
# volume. Add a named persistent storage mount at /data in Coolify before the first deploy.
ENV NODE_ENV=production \
    HOME=/data/home \
    DOT_DATA_DIR=/data/dot \
    DOT_HOST=0.0.0.0 \
    DOT_PORT=4317 \
    DOT_GIT_USE_TOKEN=true \
    DOT_AGENT_UID=1000 \
    DOT_AGENT_GID=1000
# The server runs as root and starts every agent as uid 1000 (the node user), with no capabilities.
# Needs util-linux's setpriv, which this base image has. See server/src/isolation.ts.
VOLUME /data
EXPOSE 4317

HEALTHCHECK --interval=30s --timeout=5s --start-period=20s \
  CMD node -e "fetch('http://127.0.0.1:4317/api/health').then(r=>process.exit(r.ok?0:1),()=>process.exit(1))"

ENTRYPOINT ["dot-entrypoint"]
CMD ["npm", "run", "start", "-w", "@dot/server"]
