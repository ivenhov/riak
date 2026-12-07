#!/bin/bash
#
# Prints facts about the behaviour of one Riak KV image.
#
# compare.sh runs this script on the Intel image and on the arm64 image at the same time, and then compares the two
# outputs line by line. Thus each line on the standard output must be the same in each run and for each image:
# no addresses, no times, no container IDs. Text that can change goes to the standard error. compare.sh keeps the
# standard error in a .err file and does not compare it.
#
# Usage: parity_test.sh IMAGE PLATFORM TAG BASE_PORT
#
#   IMAGE      a local image, for example riak-kv-compare:arm
#   PLATFORM   the platform of the image: linux/amd64 or linux/arm64
#   TAG        a word that makes the container names unique, for example arm
#   BASE_PORT  the script uses the host ports BASE_PORT + 98, BASE_PORT + 198 and BASE_PORT + 298
#
# Parts:
#
#   A  A container with no configuration.
#   B  A container with LevelDB, search and bucket type files, and a restart of that container.
#   C  A cluster of three nodes.
#
# The containers and the network have names that start with par-TAG. Each part removes its containers. The script
# removes the network at the end.

IMG=$1
PLAT=$2
TAG=$3
BASE=$4

D=$(cd "$(dirname "$0")" && pwd)
N=par-$TAG

URL1=http://localhost:$((BASE+98))
URL2=http://localhost:$((BASE+198))
URL3=http://localhost:$((BASE+298))


# ----------------------------------------------------------------------------------------------------------------------
# Functions
# ----------------------------------------------------------------------------------------------------------------------

# Replaces each IPv4 address with ADDR, because a container can get a different address in each run.
norm() {
    sed -E 's/[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+/ADDR/g'
}

# Starts a container in the background. The arguments are those of docker run.
run() {
    docker run -d --platform "$PLAT" "$@" >/dev/null
}

# Prints the HTTP status code of a request. The arguments are those of curl.
code() {
    curl -s -m 20 -o /dev/null -w '%{http_code}' "$@"
}

# Prints one field of the state of a container, for example Running or ExitCode.
state() {
    docker inspect "$1" --format "{{.State.$2}}"
}

# Succeeds if a container is in operation.
running() {
    [ "$(state "$1" Running 2>/dev/null)" = true ]
}

# Waits until a node can be used. Prints "riak_kv is up" or "riak_kv is not up".
wait_kv() {
    local n=0
    local ready=false

    # The last step of the start script starts "tail -n 1024", after its own wait for riak_kv. A riak-admin of the test
    # can start before the start script writes the new address of a restarted container, and then waits for ever.
    until ! running "$1" || [ $n -ge 300 ]; do
        if docker exec "$1" pgrep -f '[t]ail -n 1024' >/dev/null 2>&1; then
            ready=true
            break
        fi
        sleep 2
        n=$((n+1))
    done

    if $ready; then
        echo "riak_kv is up"
        return
    fi
    echo "riak_kv is not up"

    # A node that does not start in a container that stays in operation is not usual. The logs show the cause.
    if running "$1"; then
        {
            echo "== $1: riak_kv is not up, container log and console.log"
            docker logs --tail 40 "$1"
            docker exec "$1" tail -n 40 /var/log/riak/console.log
        } >&2 2>&1
    fi
}

# Prints the number of valid members that a node sees in the cluster.
members() {
    docker exec "$1" bash -c 'riak-admin member-status 2>/dev/null | grep -c "^valid"'
}

# Waits until node $1 sees $2 valid members, for a maximum of 10 minutes. Prints the number that it sees then.
wait_members() {
    local n=0

    until [ "$(members "$1")" = "$2" ] || [ $n -ge 120 ]; do
        sleep 5
        n=$((n+1))
    done

    echo "valid members on the coordinator: $(members "$1")"
}


# ----------------------------------------------------------------------------------------------------------------------
# Part A: a container with no configuration
# ----------------------------------------------------------------------------------------------------------------------

echo "== A: default start"

# On the default network, a parallel test can take the address of a stopped container. A node that starts again with
# a different address does not start on its data.
docker network create $N-net >/dev/null

run --name $N-a --network $N-net -p $((BASE+98)):8098 "$IMG"
wait_kv $N-a

# The backend, the ring size and the versions of the applications.
STATUS_KEYS="storage_backend|ring_creation_size|sys_otp_release"
STATUS_KEYS="$STATUS_KEYS|riak_kv_version|riak_core_version|riak_api_version|erlang_js_version|eleveldb_version"
STATUS_KEYS="$STATUS_KEYS|bitcask_version|yokozuna_version|riak_search_version|riak_control_version"
STATUS_KEYS="$STATUS_KEYS|cuttlefish_version|lager_version|sys_driver_version"
docker exec $N-a bash -c "riak-admin status 2>/dev/null | grep -E '^($STATUS_KEYS) '" | norm

# The users, the lines that the start script adds to riak.conf, and the files in the two directories.
docker exec $N-a bash -c '
    echo "user of process 1: $(ps -o user= -p 1)"
    echo "user of the node: $(ps -o user= -p $(riak getpid))"

    echo "riak.conf tail:"
    tail -4 /etc/riak/riak.conf

    echo "riak version: $(riak version)"
    echo "working directory: $(pwd)"

    ls -A /etc/riak | tr "\n" " "
    echo
    ls /var/log/riak | sort | tr "\n" " "
    echo
' | norm

# A write and a read through the published port.
put=$(code -XPUT -H 'Content-Type: text/plain' -d v $URL1/buckets/a/keys/k)
get=$(curl -s -m 10 $URL1/buckets/a/keys/k)
echo "HTTP PUT $put GET $get"

# A write with a secondary index on the default backend. The test prints the body of the answer.
body=$(curl -s -m 10 -XPUT -H 'Content-Type: text/plain' -H 'x-riak-index-t_bin: x' -d v $URL1/buckets/a/keys/k2 \
    | head -c 80)
echo "index write on the default backend: $body"

# The start script binds Riak to the address of the container, not to 127.0.0.1.
ping=$(docker exec $N-a curl -s -m 5 -o /dev/null -w '%{http_code}' http://127.0.0.1:8098/ping)
echo "ping on 127.0.0.1 in the container: $ping"

echo "riak_explorer ping: $(curl -s -m 10 $URL1/admin/explore/ping | head -c 80)"
echo "bucket types: $(docker exec $N-a bash -c 'riak-admin bucket-type list 2>/dev/null' | tr '\n' ';')"

# The start script does not monitor the node: the container stays in operation after the node is killed.
docker exec $N-a bash -c 'kill -9 $(riak getpid)'
sleep 12
echo "container running after the node died: $(state $N-a Running)"

docker stop -t 30 $N-a >/dev/null
echo "exit code of docker stop after that: $(state $N-a ExitCode)"

docker rm -f -v $N-a >/dev/null


# ----------------------------------------------------------------------------------------------------------------------
# Part B: LevelDB, search and bucket type files, then a restart
# ----------------------------------------------------------------------------------------------------------------------

echo "== B: user.conf with leveldb and search, bucket type files"

run --name $N-b --network $N-net -p $((BASE+98)):8098 \
    -v "$D/conf/user.conf:/etc/riak/user.conf:ro" \
    -v "$D/schemas:/etc/riak/schemas:ro" \
    "$IMG"
wait_kv $N-b

# Search starts after riak_kv, and the steps below need it.
docker exec $N-b bash -c 'timeout 300 riak-admin wait-for-service yokozuna' >/dev/null 2>&1

# The backend from user.conf, the bucket types from the schema files, and the Solr process.
docker exec $N-b bash -c '
    riak-admin status 2>/dev/null | grep -E "^storage_backend "

    n=0
    until riak-admin bucket-type status maps >/dev/null 2>&1 || [ $n -ge 30 ]; do
        sleep 2
        n=$((n+1))
    done

    riak-admin bucket-type status maps 2>/dev/null | grep -E "is active|^datatype"
    riak-admin bucket-type status counters 2>/dev/null | grep -E "is active|^datatype"
    riak-admin bucket-type list 2>/dev/null | sort | tr "\n" ";"
    echo

    echo "solr processes: $(ps aux | grep -c "[s]tart.jar")"
'

# A search index. Riak makes the index after the request returns, so the test waits until the index is there.
echo "create search index: $(code -XPUT $URL1/search/index/pidx)"

n=0
until [ "$(code $URL1/search/index/pidx)" = "200" ] || [ $n -ge 30 ]; do
    sleep 3
    n=$((n+1))
done
echo "search index ready: $(code $URL1/search/index/pidx)"

PROPS='{"props":{"search_index":"pidx"}}'
echo "set search_index: $(code -XPUT -H 'Content-Type: application/json' -d "$PROPS" $URL1/buckets/sb/props)"

# Three objects with the values 1, 2 and 3.
for i in 1 2 3; do
    curl -s -m 10 -o /dev/null -XPUT -H 'Content-Type: application/json' \
        -d "{\"name_s\":\"item$i\",\"n_i\":$i}" $URL1/buckets/sb/keys/k$i
done

# A search does not find a new object immediately, so the test waits until the search finds item2.
SEARCH="$URL1/search/query/pidx?wt=json&q=name_s:item2"
n=0
until curl -s -m 20 "$SEARCH" | grep -q '"numFound":1' || [ $n -ge 30 ]; do
    sleep 2
    n=$((n+1))
done
echo "search: $(curl -s -m 20 "$SEARCH" | grep -o '"numFound":[0-9]*')"

# MapReduce with JavaScript uses the erlang_js driver. The sum of the three values is 6.
MAP='{"map":{"language":"javascript","source":"function(v){return [JSON.parse(v.values[0].data).n_i];}"}}'
REDUCE='{"reduce":{"language":"javascript","name":"Riak.reduceSum"}}'
MAPRED="{\"inputs\":\"sb\",\"query\":[$MAP,$REDUCE]}"
echo "javascript mapreduce: $(curl -s -m 60 -XPOST -H 'Content-Type: application/json' $URL1/mapred -d "$MAPRED")"

# An update of a map in the bucket type that came from a schema file.
UPDATE='{"update":{"n_counter":3}}'
update=$(code -XPOST -H 'Content-Type: application/json' -d "$UPDATE" $URL1/types/maps/buckets/m/datatypes/d1)
echo "map update: $update"

# A restart. The start script makes the bucket types again, riak-admin reports that they exist, and the start script
# exits. riak_kv is up for some seconds before that. Thus the container stops, the wait reports "riak_kv is not up",
# and the docker exec below prints no line.
docker restart -t 60 $N-b >/dev/null
wait_kv $N-b

docker exec $N-b bash -c '
    echo "nodename lines in riak.conf after a restart: $(grep -c "^nodename" /etc/riak/riak.conf)"
    echo "storage_backend lines: $(grep -c "^storage_backend" /etc/riak/riak.conf)"
'
echo "GET after restart: $(curl -s -m 10 $URL1/buckets/sb/keys/k2)"

docker stop -t 60 $N-b >/dev/null
echo "exit code of docker stop: $(state $N-b ExitCode)"

docker rm -f -v $N-b >/dev/null


# ----------------------------------------------------------------------------------------------------------------------
# Part C: a cluster of three nodes
# ----------------------------------------------------------------------------------------------------------------------

echo "== C: cluster of three"

# c1 is the coordinator. c2 and c3 join it through its host name.
run --name $N-c1 --hostname coordinator --network $N-net --network-alias coordinator \
    -e CLUSTER_NAME=tc -p $((BASE+98)):8098 "$IMG"
run --name $N-c2 --network $N-net \
    -e CLUSTER_NAME=tc -e COORDINATOR_NODE=coordinator -p $((BASE+198)):8098 "$IMG"
run --name $N-c3 --network $N-net \
    -e CLUSTER_NAME=tc -e COORDINATOR_NODE=coordinator -p $((BASE+298)):8098 "$IMG"

wait_kv $N-c1
wait_kv $N-c2
wait_kv $N-c3
wait_members $N-c1 3

# The cookie from CLUSTER_NAME, and the state of the ring after all transfers are complete.
docker exec $N-c1 bash -c '
    grep -E "^distributed_cookie" /etc/riak/riak.conf | tail -1

    n=0
    until riak-admin transfers 2>/dev/null | grep -q "No transfers active" || [ $n -ge 120 ]; do
        sleep 5
        n=$((n+1))
    done

    riak-admin ring-status 2>/dev/null | grep -E "Ring Ready"
'

# A write on one member and a read on a different member.
put=$(code -XPUT -H 'Content-Type: text/plain' -d clustered $URL2/buckets/cl/keys/k1)
get=$(curl -s -m 10 $URL3/buckets/cl/keys/k1)
echo "PUT on c2: $put; GET on c3: $get"

# Tests if a member starts again while the coordinator is down.
docker stop -t 60 $N-c1 >/dev/null
docker restart -t 60 $N-c2 >/dev/null
wait_kv $N-c2
sleep 20

running=$(state $N-c2 Running)
get=$(curl -s -m 10 $URL2/buckets/cl/keys/k1)
echo "member c2 running after a restart with the coordinator down: $running; GET: $get"

docker rm -f -v $N-c1 $N-c2 $N-c3 >/dev/null
docker network rm $N-net >/dev/null

echo "== end"
