# Multi-stage minimal Node 26 image for @wasmoffice/collaboration-server
# Build context: repository root (or packed package directory containing dist/ and package.json)

FROM node:26-slim AS builder
WORKDIR /build
COPY packages/collaboration-server/package.json ./package.json
COPY packages/collaboration-server/dist ./dist
COPY packages/collaboration-server/src ./src

FROM node:26-slim AS runtime
WORKDIR /app

ENV NODE_ENV=production

RUN groupadd --system --gid 1001 wasmoffice \
  && useradd --system --uid 1001 --gid wasmoffice --home-dir /app --no-create-home wasmoffice \
  && mkdir -p /data/objects \
  && chown -R wasmoffice:wasmoffice /data /app

COPY --from=builder --chown=wasmoffice:wasmoffice /build/package.json /app/package.json
COPY --from=builder --chown=wasmoffice:wasmoffice /build/dist /app/dist

USER wasmoffice

VOLUME ["/data"]
EXPOSE 8080

HEALTHCHECK --interval=30s --timeout=5s --start-period=10s --retries=3 \
  CMD node -e "fetch('http://127.0.0.1:' + (process.env.PORT || '8080') + '/healthz').then(r => process.exit(r.ok ? 0 : 1)).catch(() => process.exit(1))"

ENTRYPOINT ["node", "/app/dist/cli.js"]
CMD ["serve", "--config", "/etc/office.json"]
