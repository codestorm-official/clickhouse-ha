# ClickHouse server, configured at boot for a replicated cluster on Railway.
#
# The published image already runs as root, chowns its data directory and drops to
# the `clickhouse` user, so a Railway volume needs no RAILWAY_RUN_UID. This wrapper
# exists because the cluster layout, the Keeper ensemble and the interserver hostname
# are multi-line XML that a Railway variable cannot carry faithfully.
ARG CLICKHOUSE_VERSION=26.8
FROM clickhouse/clickhouse-server:${CLICKHOUSE_VERSION}-alpine

COPY entrypoint.sh /railway-entrypoint.sh
RUN chmod +x /railway-entrypoint.sh

ENTRYPOINT ["/railway-entrypoint.sh"]
