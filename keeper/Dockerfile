# ClickHouse Keeper — coordination tier for a replicated ClickHouse cluster.
#
# The published image already runs as root, chowns its data directory and drops to
# the `clickhouse` user via su-exec, so a Railway volume needs no RAILWAY_RUN_UID.
# All this wrapper adds is a boot-time renderer for keeper_config.xml: the raft
# ensemble is a list of peers that only exists once the Railway services do.
ARG CLICKHOUSE_VERSION=26.8
FROM clickhouse/clickhouse-keeper:${CLICKHOUSE_VERSION}-alpine

COPY entrypoint.sh /railway-entrypoint.sh
RUN chmod +x /railway-entrypoint.sh

ENTRYPOINT ["/railway-entrypoint.sh"]
