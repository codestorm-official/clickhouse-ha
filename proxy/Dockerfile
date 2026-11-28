# The single public HTTPS entrypoint for the cluster. Keeping it in front means the
# ClickHouse replicas themselves never get a public domain, and a deployer has one URL
# that survives losing a replica.
FROM caddy:2-alpine

ENV PORT=8080 \
    CLICKHOUSE_UPSTREAMS="clickhouse-1.railway.internal:8123 clickhouse-2.railway.internal:8123"

COPY Caddyfile /etc/caddy/Caddyfile
RUN caddy validate --adapter caddyfile --config /etc/caddy/Caddyfile
