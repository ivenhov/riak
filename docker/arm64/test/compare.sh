#!/bin/bash
set -u
D=$(cd "$(dirname "$0")" && pwd)
# A digest, because a tag of an index has one local image, and a pull for the other platform replaces it.
INTEL=${INTEL_IMAGE:-docker-registry.om.cardifflab/riak/riak-kv@sha256:96bb09429727e42e527c4d1c64e2ae68967e4abec6ac3a0f85f70e0b05faa750}
ARM=${ARM_IMAGE:-riak-kv:2.2.3-arm64}
OUT=${OUT_DIR:-$(mktemp -d)}
mkdir -p "$OUT"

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
