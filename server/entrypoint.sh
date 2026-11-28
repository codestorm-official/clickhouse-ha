#!/bin/sh
# Render the Railway-specific ClickHouse config and user, then hand over to the image's
# own entrypoint (directory creation, chown, privilege drop, first-boot initdb).
set -eu

CLICKHOUSE_USER="${CLICKHOUSE_USER:-default}"
CLICKHOUSE_PASSWORD="${CLICKHOUSE_PASSWORD:-}"
CLICKHOUSE_CLUSTER="${CLICKHOUSE_CLUSTER:-default_cluster}"
CLICKHOUSE_SHARD_ID="${CLICKHOUSE_SHARD_ID:-01}"
CLICKHOUSE_REPLICA_ID="${CLICKHOUSE_REPLICA_ID:-01}"
CLICKHOUSE_REPLICAS="${CLICKHOUSE_REPLICAS:-clickhouse-1.railway.internal,clickhouse-2.railway.internal}"
CLICKHOUSE_NATIVE_PORT="${CLICKHOUSE_NATIVE_PORT:-9000}"
CLICKHOUSE_INTERSERVER_PORT="${CLICKHOUSE_INTERSERVER_PORT:-9009}"
CLICKHOUSE_LOG_LEVEL="${CLICKHOUSE_LOG_LEVEL:-information}"
KEEPER_HOSTS="${KEEPER_HOSTS:-keeper-1.railway.internal,keeper-2.railway.internal,keeper-3.railway.internal}"
KEEPER_TCP_PORT="${KEEPER_TCP_PORT:-9181}"
INTERSERVER_HOST="${CLICKHOUSE_INTERSERVER_HOST:-${RAILWAY_PRIVATE_DOMAIN:-localhost}}"

if [ -z "$CLICKHOUSE_PASSWORD" ]; then
    echo "railway-entrypoint: CLICKHOUSE_PASSWORD is required — refusing to start an unauthenticated ClickHouse" >&2
    exit 1
fi

# ClickHouse stores whatever it is given verbatim, so hash the password rather than
# leaving it in plaintext inside the container's users.d.
PASSWORD_SHA256=$(printf '%s' "$CLICKHOUSE_PASSWORD" | sha256sum | cut -d' ' -f1)

xml_escape() {
    printf '%s' "$1" | sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g' -e 's/"/\&quot;/g'
}

CLUSTER_PASSWORD_XML=$(xml_escape "$CLICKHOUSE_PASSWORD")
CLUSTER_USER_XML=$(xml_escape "$CLICKHOUSE_USER")

# One <node> per Keeper host.
keeper_nodes=""
IFS=','
for host in $KEEPER_HOSTS; do
    host=$(echo "$host" | tr -d '[:space:]')
    [ -n "$host" ] || continue
    keeper_nodes="$keeper_nodes
        <node>
            <host>${host}</host>
            <port>${KEEPER_TCP_PORT}</port>
        </node>"
done
unset IFS

# One <replica> per ClickHouse host, all inside a single shard: this is upstream's
# "replication for fault tolerance" reference topology (1 shard, N replicas).
replicas=""
replica_count=0
IFS=','
for host in $CLICKHOUSE_REPLICAS; do
    host=$(echo "$host" | tr -d '[:space:]')
    [ -n "$host" ] || continue
    replica_count=$((replica_count + 1))
    replicas="$replicas
                <replica>
                    <host>${host}</host>
                    <port>${CLICKHOUSE_NATIVE_PORT}</port>
                    <user>${CLUSTER_USER_XML}</user>
                    <password>${CLUSTER_PASSWORD_XML}</password>
                </replica>"
done
unset IFS

if [ -z "$keeper_nodes" ] || [ "$replica_count" -lt 1 ]; then
    echo "railway-entrypoint: KEEPER_HOSTS and CLICKHOUSE_REPLICAS must both be non-empty" >&2
    exit 1
fi

mkdir -p /etc/clickhouse-server/config.d /etc/clickhouse-server/users.d

cat > /etc/clickhouse-server/config.d/railway.xml <<XML
<clickhouse>
    <logger>
        <!-- The image logs to files, which makes \`railway logs\` empty for this service. -->
        <console>1</console>
        <level>${CLICKHOUSE_LOG_LEVEL}</level>
    </logger>

    <!-- Dual-stack: peers reach this node over Railway's IPv6 private network while
         the platform health probe arrives over IPv4. The stock config also lists
         0.0.0.0, whose bind then fails with a harmless "Address already in use"
         warning because :: already covers it. -->
    <listen_host replace="replace">::</listen_host>

    <!-- Replicas find each other by this name. The default is the container hostname,
         which is regenerated on every Railway deploy and resolves for nobody. -->
    <interserver_http_host>${INTERSERVER_HOST}</interserver_http_host>
    <interserver_http_port>${CLICKHOUSE_INTERSERVER_PORT}</interserver_http_port>

    <macros replace="replace">
        <cluster>${CLICKHOUSE_CLUSTER}</cluster>
        <shard>${CLICKHOUSE_SHARD_ID}</shard>
        <replica>${CLICKHOUSE_REPLICA_ID}</replica>
    </macros>

    <zookeeper replace="replace">${keeper_nodes}
    </zookeeper>

    <remote_servers replace="replace">
        <${CLICKHOUSE_CLUSTER}>
            <shard>
                <internal_replication>true</internal_replication>${replicas}
            </shard>
        </${CLICKHOUSE_CLUSTER}>
    </remote_servers>

    <distributed_ddl>
        <path>/clickhouse/task_queue/ddl</path>
    </distributed_ddl>
</clickhouse>
XML

cat > /etc/clickhouse-server/users.d/railway.xml <<XML
<clickhouse>
    <users>
        <${CLICKHOUSE_USER} replace="replace">
            <password_sha256_hex>${PASSWORD_SHA256}</password_sha256_hex>
            <networks>
                <ip>::/0</ip>
            </networks>
            <profile>default</profile>
            <quota>default</quota>
            <access_management>1</access_management>
            <named_collection_control>1</named_collection_control>
            <show_named_collections>1</show_named_collections>
            <show_named_collections_secrets>1</show_named_collections_secrets>
        </${CLICKHOUSE_USER}>
XML

if [ "$CLICKHOUSE_USER" != "default" ]; then
    cat >> /etc/clickhouse-server/users.d/railway.xml <<'XML'
        <default remove="remove"></default>
XML
fi

cat >> /etc/clickhouse-server/users.d/railway.xml <<'XML'
    </users>
</clickhouse>
XML

echo "railway-entrypoint: cluster=${CLICKHOUSE_CLUSTER} shard=${CLICKHOUSE_SHARD_ID} replica=${CLICKHOUSE_REPLICA_ID} of ${replica_count}"
echo "railway-entrypoint: interserver_http_host=${INTERSERVER_HOST} keeper=${KEEPER_HOSTS}"
echo "railway-entrypoint: admin user '${CLICKHOUSE_USER}' stored as password_sha256_hex"

# We rendered users.d ourselves; stop the image writing a second, conflicting definition.
export CLICKHOUSE_SKIP_USER_SETUP=1

exec /entrypoint.sh "$@"
