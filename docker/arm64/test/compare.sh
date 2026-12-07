#!/bin/bash
#
# Compares the Intel image and the arm64 image of Riak KV 2.2.3.
#
# The script makes three comparisons, and prints one line with the result of each:
#
#   tree   the path, the mode and the owner of each file in the Riak directories (snapshot.sh)
#   test   a default node, a node with LevelDB and search, and a cluster of three (parity_test.sh)
#   test2  LevelDB data on a named volume (parity_test2.sh)
#
# Usage: compare.sh
#
# Environment variables:
#
#   IMAGE        the tag that has the two platforms
#   INTEL_IMAGE  a local amd64 image to use as the Intel image. The script then does not pull IMAGE for linux/amd64.
#   ARM_IMAGE    a local arm64 image to use as the arm64 image. The script then does not pull IMAGE for linux/arm64.
#   OUT_DIR      the directory for the outputs. The default is a new temporary directory.
#
# Exit code: 0 if all comparisons are identical, 1 if a comparison is different, 2 if an image is not available.
#
# The Docker host must run linux/amd64 containers. The tests use the host ports 21098, 21198, 21298, 22098, 22198,
# 22298, 23098 and 24098.

set -u

D=$(cd "$(dirname "$0")" && pwd)
IMAGE=${IMAGE:-docker-registry.om.cardifflab/riak/riak-kv:ubuntu-2.2.3}
OUT=${OUT_DIR:-$(mktemp -d)}

mkdir -p "$OUT"


# ----------------------------------------------------------------------------------------------------------------------
# Functions
# ----------------------------------------------------------------------------------------------------------------------

# Pulls IMAGE for platform $1, gives it the local tag $2, and prints that tag.
# The tag of an index has one local image, and a pull for the other platform replaces it.
# Thus each platform gets a local tag of its own before the tests start.
fetch() {
    docker pull -q --platform "$1" "$IMAGE" > /dev/null && docker tag "$IMAGE" "$2" && echo "$2"
}

# Prints the architecture of a local image, or no text if the image does not exist.
arch() {
    docker image inspect --format '{{.Architecture}}' "$1" 2> /dev/null
}

# Prints the first 12 characters of the ID of a local image.
image_id() {
    docker image inspect --format '{{.Id}}' "$1" | cut -c8-19
}

# Prints the path, the mode and the owner of each file in the Riak directories of image $1 on platform $2.
tree() {
    # Of /usr/sbin, only the commands of Riak are in the comparison.
    # Erlang R16 has no HiPE for arm64, so the arm64 image has no hipe and edoc applications.
    docker run --rm --platform "$2" -u root --entrypoint bash -v "$D/snapshot.sh:/snapshot.sh:ro" "$1" /snapshot.sh \
        | cut -f1,2 \
        | awk -F'\t' '$1 !~ /^\/usr\/sbin/ || $1 ~ /^\/usr\/sbin\/(riak|search-cmd)/' \
        | grep -v -E '/lib/(hipe|edoc)-'
}

# Compares the two files of comparison $1, which have the extension $2, and prints the result.
report() {
    local intel="$OUT/$1-intel.$2"
    local arm="$OUT/$1-arm.$2"

    if diff "$intel" "$arm" > "$OUT/$1.diff"; then
        echo "$1: identical ($(wc -l < "$intel" | tr -d ' ') lines)"
    else
        echo "$1: DIFFERENT, see $OUT/$1.diff"
        rc=1
    fi
}


# ----------------------------------------------------------------------------------------------------------------------
# The two images
# ----------------------------------------------------------------------------------------------------------------------

INTEL=${INTEL_IMAGE:-$(fetch linux/amd64 riak-kv-compare:intel)} || {
    echo "pull of $IMAGE for linux/amd64 failed" >&2
    exit 2
}

ARM=${ARM_IMAGE:-$(fetch linux/arm64 riak-kv-compare:arm)} || {
    echo "pull of $IMAGE for linux/arm64 failed" >&2
    exit 2
}

if [ "$(arch "$INTEL")" != amd64 ] || [ "$(arch "$ARM")" != arm64 ]; then
    echo "$INTEL must be a local amd64 image and $ARM a local arm64 image" >&2
    exit 2
fi

echo "intel: $INTEL $(image_id "$INTEL")"
echo "arm:   $ARM $(image_id "$ARM")"


# ----------------------------------------------------------------------------------------------------------------------
# The tests
# ----------------------------------------------------------------------------------------------------------------------

tree "$INTEL" linux/amd64 > "$OUT/tree-intel.txt"
tree "$ARM" linux/arm64 > "$OUT/tree-arm.txt"

# The two images run each test at the same time. The base ports keep their host ports apart.
"$D/parity_test.sh" "$INTEL" linux/amd64 intel 21000 > "$OUT/test-intel.out" 2> "$OUT/test-intel.err" &
"$D/parity_test.sh" "$ARM" linux/arm64 arm 22000 > "$OUT/test-arm.out" 2> "$OUT/test-arm.err" &
wait

"$D/parity_test2.sh" "$INTEL" linux/amd64 intel 23000 > "$OUT/test2-intel.out" 2> "$OUT/test2-intel.err" &
"$D/parity_test2.sh" "$ARM" linux/arm64 arm 24000 > "$OUT/test2-arm.out" 2> "$OUT/test2-arm.err" &
wait


# ----------------------------------------------------------------------------------------------------------------------
# The results
# ----------------------------------------------------------------------------------------------------------------------

rc=0

report tree txt
report test out
report test2 out

echo "outputs: $OUT"
exit $rc
