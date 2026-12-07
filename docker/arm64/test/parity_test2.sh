#!/bin/bash
#
# Prints facts about the LevelDB data of one Riak KV image on a named Docker volume. This is part D of the test.
# parity_test.sh has the parts A, B and C.
#
# compare.sh runs this script on the Intel image and on the arm64 image at the same time, and then compares the two
# outputs line by line. Thus each line on the standard output must be the same in each run and for each image:
# no addresses, no times, no container IDs. Text that can change goes to the standard error. compare.sh keeps the
# standard error in a .err file and does not compare it.
#
# Usage: parity_test2.sh IMAGE PLATFORM TAG BASE_PORT
#
#   IMAGE      a local image, for example riak-kv-compare:arm
#   PLATFORM   the platform of the image: linux/amd64 or linux/arm64
#   TAG        a word that makes the container names unique, for example arm
#   BASE_PORT  the script uses the host port BASE_PORT + 98
#
# Steps, all on the same volume:
#
#   1  A container writes one object. The test restarts the container, and then stops it.
#   2  A new container in the same network.
#   3  A new container in a different network.
#
# The start script of the image makes the node name from the address of the container, and the ring in the volume
# keeps that name. In step 2 the container gets the address of the first container, so the node starts on the data.
# In step 3 the address is different, and the node does not start.
#
# The containers, the two networks and the volume have names that start with par2-TAG. The script removes them at
# the end.

IMG=$1
PLAT=$2
TAG=$3
BASE=$4

D=$(cd "$(dirname "$0")" && pwd)
N=par2-$TAG
URL=http://localhost:$((BASE+98))


# ----------------------------------------------------------------------------------------------------------------------
# Functions
# ----------------------------------------------------------------------------------------------------------------------

# Replaces each IPv4 address with ADDR, because a container can get a different address in each run.
norm() {
    sed -E 's/[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+/ADDR/g'
}

# Starts a container with the LevelDB configuration and the volume of the test. The arguments are more options of
# docker run.
run() {
    docker run -d --platform "$PLAT" \
        -v "$D/conf/user-leveldb.conf:/etc/riak/user.conf:ro" \
        -v $N-vol:/var/lib/riak \
        -p $((BASE+98)):8098 \
        "$@" "$IMG" >/dev/null
}

# Succeeds if a container is in operation.
running() {
    [ "$(docker inspect "$1" --format '{{.State.Running}}' 2>/dev/null)" = true ]
}

# Waits until a node can be used. Prints "riak_kv is up" or "riak_kv is not up".
wait_kv() {
    local n=0
    local ready=false

    # The last step of the start script starts "tail -n 1024", after its own wait for riak_kv and after it sets its stop
    # handler. A riak-admin of the test can start before the start script writes the new address of the container,
    # and then waits for ever.
    until ! running "$1" || [ $n -ge 75 ]; do
        if docker exec "$1" pgrep -f '[t]ail -n 1024' >/dev/null 2>&1; then
            ready=true
            break
        fi
        sleep 2
        n=$((n+1))
    done

    if $ready; then
        echo "riak_kv is up"
    else
        echo "riak_kv is not up"
    fi
}

# Prints the state, the share of the ring and the name of each member that a node sees.
member_lines() {
    docker exec "$1" bash -c '
        riak-admin member-status 2>/dev/null | grep -E "^(valid|down|joining)" | awk "{print \$1, \$2, \$4}"
    ' | norm
}


# ----------------------------------------------------------------------------------------------------------------------
# Part D: LevelDB data on a named volume
# ----------------------------------------------------------------------------------------------------------------------

echo "== D: named volume, leveldb"

# On the default network, a parallel test can take the address of a removed container.
# The two networks exist together, or Docker can give the subnet of the first to the second.
docker network create $N-net >/dev/null
docker network create $N-net2 >/dev/null


# Step 1: write one object with a secondary index, restart the container, and stop it.

run --name $N-1 --network $N-net
wait_kv $N-1

put=$(curl -s -m 10 -o /dev/null -w '%{http_code}' -XPUT -H 'Content-Type: text/plain' -H 'x-riak-index-t_bin: x' \
    -d kept $URL/buckets/d/keys/k)
echo "PUT $put"

docker restart -t 60 $N-1 >/dev/null
wait_kv $N-1

get=$(curl -s -m 10 $URL/buckets/d/keys/k)
index=$(curl -s -m 10 $URL/buckets/d/index/t_bin/x)
echo "after docker restart: GET=$get index=$index"

# Exit code 143 means that the container stopped on the signal. Exit code 137 means that Docker killed it after the
# time limit. The time goes to the standard error, because it is not the same in each run.
s=$(date +%s)
docker stop -t 60 $N-1 >/dev/null
e=$(date +%s)
echo "docker stop of a healthy container: exit code $(docker inspect $N-1 --format '{{.State.ExitCode}}')"
echo "seconds for docker stop: $((e-s))" >&2

docker rm -f $N-1 >/dev/null


# Step 2: a new container in the same network gets the address of the first container.

run --name $N-2 --network $N-net
wait_kv $N-2

echo "new container, same volume, same network: GET=$(curl -s -m 10 $URL/buckets/d/keys/k)"
member_lines $N-2

docker rm -f $N-2 >/dev/null


# Step 3: a new container in a different network gets a different address, and the node does not start.
#
# "riak start" reports a failure if the node stops before it answers a ping, and the start script then exits. If the
# node answers a ping first, the start script waits for riak_kv with no time limit. Thus the container can be stopped
# or in operation after this step, and the test does not print its state.

run --name $N-3 --network $N-net2
wait_kv $N-3

echo "new container, same volume, other network: GET=$(curl -s -m 10 $URL/buckets/d/keys/k | head -c 60)"
member_lines $N-3
docker exec $N-3 bash -c 'riak-admin ring-status 2>/dev/null | grep -E "Ring Ready|unreachable" | head -2' | norm

docker rm -f -v $N-3 >/dev/null
docker network rm $N-net $N-net2 >/dev/null
docker volume rm $N-vol >/dev/null

echo "== end"
