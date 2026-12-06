#!/bin/bash
IMG=$1; PLAT=$2; TAG=$3; BASE=$4
D=$(cd "$(dirname "$0")" && pwd)
N=par2-$TAG
H=http://localhost:$((BASE+98))
norm() { sed -E 's/[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+/ADDR/g'; }
run() { docker run -d --platform "$PLAT" -v "$D/conf/user-leveldb.conf:/etc/riak/user.conf:ro" -v $N-vol:/var/lib/riak -p $((BASE+98)):8098 "$@" "$IMG" >/dev/null; }
wait_kv() {
    local n=0
    until docker exec "$1" test -e /tmp/riak/erlang.pipe.1 2>/dev/null || [ $n -ge 60 ]; do sleep 2; n=$((n+1)); done
    docker exec "$1" bash -c 'timeout 150 riak-admin wait-for-service riak_kv 2>&1 | tail -1' || echo "riak_kv did not come up in 150 s"
}
echo "== D: named volume, leveldb"
run --name $N-1
wait_kv $N-1
echo "PUT $(curl -s -m 10 -o /dev/null -w '%{http_code}' -XPUT -H 'Content-Type: text/plain' -H 'x-riak-index-t_bin: x' -d kept $H/buckets/d/keys/k)"
docker restart -t 60 $N-1 >/dev/null
wait_kv $N-1
echo "after docker restart: GET=$(curl -s -m 10 $H/buckets/d/keys/k) index=$(curl -s -m 10 $H/buckets/d/index/t_bin/x)"
s=$(date +%s); docker stop -t 60 $N-1 >/dev/null; e=$(date +%s)
echo "docker stop of a healthy container: exit code $(docker inspect $N-1 --format '{{.State.ExitCode}}')"
echo "seconds for docker stop: $((e-s))" >&2
docker rm -f $N-1 >/dev/null
run --name $N-2
wait_kv $N-2
echo "new container, same volume, same network: GET=$(curl -s -m 10 $H/buckets/d/keys/k)"
docker exec $N-2 bash -c 'riak-admin member-status 2>/dev/null | grep -E "^(valid|down|joining)" | awk "{print \$1, \$2, \$4}"' | norm
docker rm -f $N-2 >/dev/null
docker network create $N-net >/dev/null
run --name $N-3 --network $N-net
wait_kv $N-3
echo "new container, same volume, other network: running=$(docker inspect $N-3 --format '{{.State.Running}}') GET=$(curl -s -m 10 $H/buckets/d/keys/k | head -c 60)"
docker exec $N-3 bash -c 'riak-admin member-status 2>/dev/null | grep -E "^(valid|down|joining)" | awk "{print \$1, \$2, \$4}"' | norm
docker exec $N-3 bash -c 'riak-admin ring-status 2>/dev/null | grep -E "Ring Ready|unreachable" | head -2' | norm
docker rm -f -v $N-3 >/dev/null; docker network rm $N-net >/dev/null; docker volume rm $N-vol >/dev/null
echo "== end"
