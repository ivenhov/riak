#!/bin/bash
IMG=$1; PLAT=$2; TAG=$3; BASE=$4
D=$(cd "$(dirname "$0")" && pwd)
N=par-$TAG
norm() { sed -E 's/[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+/ADDR/g'; }
run() { docker run -d --platform "$PLAT" "$@" >/dev/null; }
wait_kv() {
    local n=0
    until docker exec "$1" test -e /tmp/riak/erlang.pipe.1 2>/dev/null || [ $n -ge 90 ]; do sleep 2; n=$((n+1)); done
    docker exec "$1" bash -c 'timeout 600 riak-admin wait-for-service riak_kv 2>&1 | tail -1'
}
members() { docker exec "$1" bash -c 'riak-admin member-status 2>/dev/null | grep -c "^valid"'; }
wait_members() { local n=0; until [ "$(members "$1")" = "$2" ] || [ $n -ge 120 ]; do sleep 5; n=$((n+1)); done; echo "valid members on the coordinator: $(members "$1")"; }
code() { curl -s -m 20 -o /dev/null -w '%{http_code}' "$@"; }

echo "== A: default start"
run --name $N-a -p $((BASE+98)):8098 "$IMG"
wait_kv $N-a
docker exec $N-a bash -c 'riak-admin status 2>/dev/null | grep -E "^(storage_backend|ring_creation_size|sys_otp_release|riak_kv_version|riak_core_version|riak_api_version|erlang_js_version|eleveldb_version|bitcask_version|yokozuna_version|riak_search_version|riak_control_version|cuttlefish_version|lager_version|sys_driver_version) "' | norm
docker exec $N-a bash -c 'echo "user of process 1: $(ps -o user= -p 1)"; echo "user of the node: $(ps -o user= -p $(riak getpid))"; echo "riak.conf tail:"; tail -4 /etc/riak/riak.conf; echo "riak version: $(riak version)"; echo "working directory: $(pwd)"; ls -A /etc/riak | tr "\n" " "; echo; ls /var/log/riak | sort | tr "\n" " "; echo' | norm
echo "HTTP PUT $(code -XPUT -H 'Content-Type: text/plain' -d v http://localhost:$((BASE+98))/buckets/a/keys/k) GET $(curl -s -m 10 http://localhost:$((BASE+98))/buckets/a/keys/k)"
echo "index write on the default backend: $(curl -s -m 10 -XPUT -H 'Content-Type: text/plain' -H 'x-riak-index-t_bin: x' -d v http://localhost:$((BASE+98))/buckets/a/keys/k2 | head -c 80)"
echo "ping on 127.0.0.1 in the container: $(docker exec $N-a curl -s -m 5 -o /dev/null -w '%{http_code}' http://127.0.0.1:8098/ping)"
echo "riak_explorer ping: $(curl -s -m 10 http://localhost:$((BASE+98))/admin/explore/ping | head -c 80)"
echo "bucket types: $(docker exec $N-a bash -c 'riak-admin bucket-type list 2>/dev/null' | tr '\n' ';')"
docker exec $N-a bash -c 'kill -9 $(riak getpid)'; sleep 12
echo "container running after the node died: $(docker inspect $N-a --format '{{.State.Running}}')"
docker stop -t 30 $N-a >/dev/null; echo "exit code of docker stop after that: $(docker inspect $N-a --format '{{.State.ExitCode}}')"
docker rm -f -v $N-a >/dev/null

echo "== B: user.conf with leveldb and search, bucket type files"
run --name $N-b -p $((BASE+98)):8098 -v "$D/conf/user.conf:/etc/riak/user.conf:ro" -v "$D/schemas:/etc/riak/schemas:ro" "$IMG"
wait_kv $N-b
H=http://localhost:$((BASE+98))
docker exec $N-b bash -c 'riak-admin status 2>/dev/null | grep -E "^storage_backend "; n=0; until riak-admin bucket-type status maps >/dev/null 2>&1 || [ $n -ge 30 ]; do sleep 2; n=$((n+1)); done; riak-admin bucket-type status maps 2>/dev/null | grep -E "is active|^datatype"; riak-admin bucket-type status counters 2>/dev/null | grep -E "is active|^datatype"; riak-admin bucket-type list 2>/dev/null | sort | tr "\n" ";"; echo; echo "solr processes: $(ps aux | grep -c "[s]tart.jar")"'
echo "create search index: $(code -XPUT $H/search/index/pidx)"
n=0; until [ "$(code $H/search/index/pidx)" = "200" ] || [ $n -ge 30 ]; do sleep 3; n=$((n+1)); done
echo "search index ready: $(code $H/search/index/pidx)"
echo "set search_index: $(code -XPUT -H 'Content-Type: application/json' -d '{"props":{"search_index":"pidx"}}' $H/buckets/sb/props)"
for i in 1 2 3; do curl -s -m 10 -o /dev/null -XPUT -H 'Content-Type: application/json' -d "{\"name_s\":\"item$i\",\"n_i\":$i}" $H/buckets/sb/keys/k$i; done
sleep 8
echo "search: $(curl -s -m 20 "$H/search/query/pidx?wt=json&q=name_s:item2" | grep -o '"numFound":[0-9]*')"
echo "javascript mapreduce: $(curl -s -m 60 -XPOST -H 'Content-Type: application/json' $H/mapred -d '{"inputs":"sb","query":[{"map":{"language":"javascript","source":"function(v){return [JSON.parse(v.values[0].data).n_i];}"}},{"reduce":{"language":"javascript","name":"Riak.reduceSum"}}]}')"
echo "map update: $(code -XPOST -H 'Content-Type: application/json' -d '{"update":{"n_counter":3}}' $H/types/maps/buckets/m/datatypes/d1)"
docker restart -t 60 $N-b >/dev/null
wait_kv $N-b
docker exec $N-b bash -c 'echo "nodename lines in riak.conf after a restart: $(grep -c "^nodename" /etc/riak/riak.conf)"; echo "storage_backend lines: $(grep -c "^storage_backend" /etc/riak/riak.conf)"'
echo "GET after restart: $(curl -s -m 10 $H/buckets/sb/keys/k2)"
docker stop -t 60 $N-b >/dev/null; echo "exit code of docker stop: $(docker inspect $N-b --format '{{.State.ExitCode}}')"
docker rm -f -v $N-b >/dev/null

echo "== C: cluster of three"
docker network create $N-net >/dev/null
run --name $N-c1 --hostname coordinator --network $N-net --network-alias coordinator -e CLUSTER_NAME=tc -p $((BASE+98)):8098 "$IMG"
run --name $N-c2 --network $N-net -e CLUSTER_NAME=tc -e COORDINATOR_NODE=coordinator -p $((BASE+198)):8098 "$IMG"
run --name $N-c3 --network $N-net -e CLUSTER_NAME=tc -e COORDINATOR_NODE=coordinator -p $((BASE+298)):8098 "$IMG"
wait_kv $N-c1; wait_kv $N-c2; wait_kv $N-c3
wait_members $N-c1 3
docker exec $N-c1 bash -c 'grep -E "^distributed_cookie" /etc/riak/riak.conf | tail -1; n=0; until riak-admin transfers 2>/dev/null | grep -q "No transfers active" || [ $n -ge 120 ]; do sleep 5; n=$((n+1)); done; riak-admin ring-status 2>/dev/null | grep -E "Ring Ready"'
echo "PUT on c2: $(code -XPUT -H 'Content-Type: text/plain' -d clustered http://localhost:$((BASE+198))/buckets/cl/keys/k1); GET on c3: $(curl -s -m 10 http://localhost:$((BASE+298))/buckets/cl/keys/k1)"
docker stop -t 60 $N-c1 >/dev/null
docker restart -t 60 $N-c2 >/dev/null
wait_kv $N-c2
sleep 20
echo "member c2 running after a restart with the coordinator down: $(docker inspect $N-c2 --format '{{.State.Running}}'); GET: $(curl -s -m 10 http://localhost:$((BASE+198))/buckets/cl/keys/k1)"
docker rm -f -v $N-c1 $N-c2 $N-c3 >/dev/null; docker network rm $N-net >/dev/null
echo "== end"
