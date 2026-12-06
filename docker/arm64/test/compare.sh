#!/bin/bash
set -u
D=$(cd "$(dirname "$0")" && pwd)
IMAGE=${IMAGE:-docker-registry.om.cardifflab/riak/riak-kv:ubuntu-2.2.3}
OUT=${OUT_DIR:-$(mktemp -d)}
mkdir -p "$OUT"

# The tag of an index has one local image, and a pull for the other platform replaces it.
# Thus each platform gets a local tag of its own before the tests start.
fetch() {
    docker pull -q --platform "$1" "$IMAGE" > /dev/null && docker tag "$IMAGE" "$2" && echo "$2"
}
arch() { docker image inspect --format '{{.Architecture}}' "$1" 2> /dev/null; }

INTEL=${INTEL_IMAGE:-$(fetch linux/amd64 riak-kv-compare:intel)} || { echo "pull of $IMAGE for linux/amd64 failed" >&2; exit 2; }
ARM=${ARM_IMAGE:-$(fetch linux/arm64 riak-kv-compare:arm)} || { echo "pull of $IMAGE for linux/arm64 failed" >&2; exit 2; }
if [ "$(arch "$INTEL")" != amd64 ] || [ "$(arch "$ARM")" != arm64 ]; then
    echo "$INTEL must be a local amd64 image and $ARM a local arm64 image" >&2
    exit 2
fi
echo "intel: $INTEL $(docker image inspect --format '{{.Id}}' "$INTEL" | cut -c8-19)"
echo "arm:   $ARM $(docker image inspect --format '{{.Id}}' "$ARM" | cut -c8-19)"

# Erlang R16 has no HiPE for arm64, so the arm64 image has no hipe and edoc applications.
tree() {
    docker run --rm --platform "$2" -u root --entrypoint bash -v "$D/snapshot.sh:/snapshot.sh:ro" "$1" /snapshot.sh \
        | cut -f1,2 \
        | awk -F'\t' '$1 !~ /^\/usr\/sbin/ || $1 ~ /^\/usr\/sbin\/(riak|search-cmd)/' \
        | grep -v -E '/lib/(hipe|edoc)-'
}

tree "$INTEL" linux/amd64 > "$OUT/tree-intel.txt"
tree "$ARM" linux/arm64 > "$OUT/tree-arm.txt"

"$D/parity_test.sh" "$INTEL" linux/amd64 intel 21000 > "$OUT/test-intel.out" 2> "$OUT/test-intel.err" &
"$D/parity_test.sh" "$ARM" linux/arm64 arm 22000 > "$OUT/test-arm.out" 2> "$OUT/test-arm.err" &
wait
"$D/parity_test2.sh" "$INTEL" linux/amd64 intel 23000 > "$OUT/test2-intel.out" 2> "$OUT/test2-intel.err" &
"$D/parity_test2.sh" "$ARM" linux/arm64 arm 24000 > "$OUT/test2-arm.out" 2> "$OUT/test2-arm.err" &
wait

rc=0
for t in tree test test2; do
    ext=out
    [ "$t" = tree ] && ext=txt
    if diff "$OUT/$t-intel.$ext" "$OUT/$t-arm.$ext" > "$OUT/$t.diff"; then
        echo "$t: identical ($(wc -l < "$OUT/$t-intel.$ext" | tr -d ' ') lines)"
    else
        echo "$t: DIFFERENT, see $OUT/$t.diff"
        rc=1
    fi
done
echo "outputs: $OUT"
exit $rc
