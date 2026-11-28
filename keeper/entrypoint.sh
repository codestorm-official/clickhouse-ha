#!/bin/sh
# Render keeper_config.xml from the environment, then hand over to the image's own
# entrypoint (which creates the data directories, chowns them and drops privileges).
set -eu

KEEPER_SERVER_ID="${KEEPER_SERVER_ID:-1}"
KEEPER_HOSTS="${KEEPER_HOSTS:-keeper-1.railway.internal,keeper-2.railway.internal,keeper-3.railway.internal}"
KEEPER_RAFT_PORT="${KEEPER_RAFT_PORT:-9234}"
KEEPER_TCP_PORT="${KEEPER_TCP_PORT:-9181}"
KEEPER_HTTP_CONTROL_PORT="${PORT:-9182}"
KEEPER_LOG_LEVEL="${KEEPER_LOG_LEVEL:-information}"
KEEPER_DATA_DIR="${KEEPER_DATA_DIR:-/var/lib/clickhouse}"

CONFIG_DIR=/etc/clickhouse-keeper
CONFIG_FILE="$CONFIG_DIR/keeper_config.xml"
mkdir -p "$CONFIG_DIR"

# One <server> element per comma-separated host, numbered from 1 in list order.
# The ids must match KEEPER_SERVER_ID on the matching service.
servers=""
id=0
IFS=','
for host in $KEEPER_HOSTS; do
    host=$(echo "$host" | tr -d '[:space:]')
    [ -n "$host" ] || continue
    id=$((id + 1))
    servers="$servers
                <server>
                    <id>${id}</id>
                    <hostname>${host}</hostname>
                    <port>${KEEPER_RAFT_PORT}</port>
                </server>"
done
unset IFS

if [ "$id" -lt 1 ]; then
    echo "railway-entrypoint: KEEPER_HOSTS is empty" >&2
    exit 1
fi

cat > "$CONFIG_FILE" <<XML
<clickhouse>
    <logger>
        <!-- Railway's only log surface is stdout; the image otherwise logs to files. -->
        <console>1</console>
        <level>${KEEPER_LOG_LEVEL}</level>
    </logger>

    <!-- Railway's private DNS answers *.railway.internal with an IPv6 (fd12::/16)
         address, so peers and ClickHouse clients arrive over IPv6 while the platform
         probe arrives over IPv4. Bind :: — Poco makes it dual-stack, and an IPv4-only
         bind here is answered with "Connection refused" by every client. -->
    <listen_host>::</listen_host>

    <max_connections>4096</max_connections>

    <keeper_server>
        <tcp_port>${KEEPER_TCP_PORT}</tcp_port>

        <server_id>${KEEPER_SERVER_ID}</server_id>

        <log_storage_path>${KEEPER_DATA_DIR}/coordination/log</log_storage_path>
        <snapshot_storage_path>${KEEPER_DATA_DIR}/coordination/snapshots</snapshot_storage_path>

        <!-- Gives Railway a real HTTP health check for a service with no app port. -->
        <http_control>
            <port>${KEEPER_HTTP_CONTROL_PORT}</port>
            <readiness>
                <endpoint>/ready</endpoint>
            </readiness>
        </http_control>

        <!-- *.railway.internal does not resolve in the first seconds of a container's
             life, and the sanity check is fatal rather than advisory. Raft retries on
             its own, so the check costs a crash loop and buys nothing here. -->
        <hostname_checks_enabled>false</hostname_checks_enabled>

        <coordination_settings>
            <startup_timeout>20000</startup_timeout>
            <operation_timeout_ms>10000</operation_timeout_ms>
            <min_session_timeout_ms>10000</min_session_timeout_ms>
            <session_timeout_ms>30000</session_timeout_ms>
            <raft_logs_level>${KEEPER_LOG_LEVEL}</raft_logs_level>
        </coordination_settings>

        <raft_configuration>${servers}
        </raft_configuration>
    </keeper_server>
</clickhouse>
XML

echo "railway-entrypoint: keeper server_id=${KEEPER_SERVER_ID} of ${id}, raft peers: ${KEEPER_HOSTS}"
echo "railway-entrypoint: readiness on :${KEEPER_HTTP_CONTROL_PORT}/ready, client on :${KEEPER_TCP_PORT}"

export KEEPER_CONFIG="$CONFIG_FILE"
export CLICKHOUSE_DATA_DIR="$KEEPER_DATA_DIR"

exec /entrypoint.sh "$@"
