# Riak KV 2.2.3 for linux/arm64

This directory builds a Docker image of Riak KV 2.2.3 for `linux/arm64`. The image starts and behaves as
`basho/riak-kv:ubuntu-2.2.3` from Docker Hub, which exists only for `linux/amd64`.

## Differences from the Intel image

- LevelDB data of this image and of an Intel build are not compatible on disk. Do not move a LevelDB data directory
  between the two images.
- The Erlang applications `hipe` and `edoc` are not in the image. Erlang R16 has no HiPE for arm64.
- Java is version 7 (`openjdk-7-jre-headless`). The Java source of the Intel image has no arm64 packages.

## Build

```sh
docker build --platform linux/arm64 -t riak-kv:2.2.3-arm64 docker/arm64
```

The build copies Solr, riak_explorer, the start scripts and `/etc/init.d/riak` from the Intel image. These files do not
depend on the processor. The default source is a copy of `basho/riak-kv:ubuntu-2.2.3` in the registry
`docker-registry.om.cardifflab`. To use Docker Hub, add `--build-arg INTEL_IMAGE=basho/riak-kv:ubuntu-2.2.3`.

The build compiles Erlang `OTP_R16B02_basho10` and Riak `riak-2.2.3` from the source on GitHub. The Dockerfile pins
the two commits.

## Use

Use the image as the Intel image:

- Ports: 8087 (protocol buffers) and 8098 (HTTP).
- Volumes: `/var/lib/riak` and `/var/log/riak`.
- Configuration: mount a file at `/etc/riak/user.conf`. The start script adds its lines to `riak.conf`.
- Bucket types: mount files at `/etc/riak/schemas/`. The file `maps.dt` with the content `map` makes the bucket type
  `maps` with the data type `map`.
- Cluster: set `CLUSTER_NAME` on each node, and set `COORDINATOR_NODE` to the host name of the first node on the
  other nodes.

## Test

```sh
docker/arm64/test/compare.sh
```

The script pulls `docker-registry.om.cardifflab/riak/riak-kv:ubuntu-2.2.3` for `linux/amd64` and for `linux/arm64`.
It runs the same tests on the two images, and then compares the outputs. The exit code is 1 if an output is
different. The Docker host must run `linux/amd64` containers.

To test a new build before you publish it:

```sh
ARM_IMAGE=riak-kv:2.2.3-arm64 docker/arm64/test/compare.sh
```

| Comparison | Content | Result of the last run |
|---|---|---|
| `tree` | Path, mode and owner of each file in the Riak directories, without `hipe` and `edoc` | Identical, 2965 lines |
| `test` | Default start, LevelDB with search and bucket types, cluster of three (`parity_test.sh`) | Identical, 63 lines |
| `test2` | LevelDB data on a named volume: restart, stop, new container (`parity_test2.sh`) | Identical, 12 lines |

Variables:

- `IMAGE`: the tag that has the two platforms. The default is `docker-registry.om.cardifflab/riak/riak-kv:ubuntu-2.2.3`.
- `INTEL_IMAGE`: a local amd64 image to use as the Intel image. The script then does not pull `IMAGE` for `linux/amd64`.
- `ARM_IMAGE`: a local arm64 image to use as the arm64 image. The script then does not pull `IMAGE` for `linux/arm64`.
- `OUT_DIR`: the directory for the outputs. The default is a new temporary directory.

The script keeps the pulled images as the local tags `riak-kv-compare:intel` and `riak-kv-compare:arm`. After a run,
the local tag of `IMAGE` is the arm64 image.

The tests use the host ports 21098, 21198, 21298, 22098, 22198, 22298, 23098 and 24098.

The `.err` files of a run can contain "container is not running" messages. The number of these messages can be
different between the two images and between runs. `compare.sh` does not compare the `.err` files. If a node does not
start in a container that stays in operation, the `.err` file also contains the container log and `console.log`.

The cause of the "container is not running" messages is the behaviour of the start scripts in two cases:

- A container with bucket type files exits at a restart.
- A new container on the volume of an old container does not start in a different network.

## Publish under one tag for the two platforms

`docker-registry.om.cardifflab/riak/riak-kv:ubuntu-2.2.3` is an index with the Intel image and the arm64 image.
After a new build, do these steps:

1. Push the arm64 image with a temporary tag. The last line of the output shows the digest.

   ```sh
   docker tag riak-kv:2.2.3-arm64 docker-registry.om.cardifflab/riak/riak-kv:ubuntu-2.2.3-arm64
   docker push docker-registry.om.cardifflab/riak/riak-kv:ubuntu-2.2.3-arm64
   ```

2. Make the index from the digest of the Intel image and the new digest of the arm64 image.

   ```sh
   docker buildx imagetools create \
     -t docker-registry.om.cardifflab/riak/riak-kv:ubuntu-2.2.3 \
     docker-registry.om.cardifflab/riak/riak-kv@sha256:96bb09429727e42e527c4d1c64e2ae68967e4abec6ac3a0f85f70e0b05faa750 \
     docker-registry.om.cardifflab/riak/riak-kv@sha256:<digest of the arm64 image>
   ```

3. Delete the temporary tag `ubuntu-2.2.3-arm64` in the registry.

## Files

| File | Purpose |
|---|---|
| `Dockerfile` | The build in four stages: Intel image, Erlang, Riak, final image |
| `vars.config` | The paths of the Intel image: `/usr/lib/riak`, `/etc/riak`, `/var/lib/riak`, `/var/log/riak`, `/usr/sbin` |
| `scripts/strip-m64.sh` | A compiler wrapper that removes `-m64`. rebar adds this flag, and gcc for arm64 rejects it |
| `patches/erlang_js/` | arm64 support for NSPR and for the JavaScript engine of erlang_js |
| `patches/leveldb-atomic-pointer-aarch64.patch` | arm64 support in `port/atomic_pointer.h` of LevelDB |
| `patches/eleveldb-build-deps-aarch64.patch` | New `config.guess` and `config.sub` files for snappy, which does not know arm64 |
| `test/` | The comparison test |
