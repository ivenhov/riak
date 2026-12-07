# LevelDB data of this image and of an Intel build are not compatible on disk:
# LevelDB 2.0.34 selects the hash of its bloom filters by processor.

# Copy of basho/riak-kv:ubuntu-2.2.3 from Docker Hub. The push to Harbor gave it a new digest.
ARG INTEL_IMAGE=docker-registry.om.cardifflab/riak/riak-kv@sha256:96bb09429727e42e527c4d1c64e2ae68967e4abec6ac3a0f85f70e0b05faa750
ARG INTEL_PLATFORM=linux/amd64

# Source of files that do not depend on the processor: Solr, riak_explorer and the start scripts.
# Nothing runs in this stage.
FROM --platform=${INTEL_PLATFORM} ${INTEL_IMAGE} AS intel

# Ubuntu 14.04 because Erlang R16 needs OpenSSL 1.0.
FROM ubuntu:14.04 AS erlang
RUN apt-get update \
 && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
      build-essential autoconf autotools-dev libncurses5-dev libssl-dev libpam0g-dev \
      git ca-certificates patch file \
 && rm -rf /var/lib/apt/lists/*
ARG OTP_TAG=OTP_R16B02_basho10
ARG OTP_COMMIT=55ead4d62f666363b1f661573f0f52e269b25e82
# HiPE has no arm64 backend in R16. --without-wx breaks the compile of the debugger application.
RUN git clone --depth 1 -b ${OTP_TAG} https://github.com/basho/otp.git /otp \
 && test "$(git -C /otp rev-parse HEAD)" = "${OTP_COMMIT}" \
 && cd /otp \
 && ./otp_build autoconf \
 && ./configure --prefix=/usr/local --disable-hipe --enable-smp-support --enable-threads \
      --enable-kernel-poll --without-odbc --without-javac \
 && make -j"$(nproc)" \
 && make install \
 && cd / && rm -rf /otp

FROM erlang AS build
COPY scripts/strip-m64.sh /opt/wrap/strip-m64
RUN chmod +x /opt/wrap/strip-m64 \
 && for c in cc gcc g++ c++; do ln -s strip-m64 /opt/wrap/$c; done \
 && git config --global url."https://github.com/".insteadOf git://github.com/
ENV PATH=/opt/wrap:$PATH
ARG RIAK_TAG=riak-2.2.3
ARG RIAK_COMMIT=d96b67eeb5f934c673ee8e5c75c00a3861f388aa
RUN git clone -b ${RIAK_TAG} https://github.com/basho/riak.git /riak-src \
 && test "$(git -C /riak-src rev-parse HEAD)" = "${RIAK_COMMIT}"
# The Basho package is built from this tarball. It gives each dependency the version string that the package has.
RUN make -C /riak-src dist \
 && mkdir /dist \
 && tar -xzf /riak-src/${RIAK_TAG}.tar.gz -C /dist \
 && mv /dist/${RIAK_TAG} /riak
WORKDIR /riak
COPY patches /patches
RUN grep -q '^LEVELDB_VSN="2.0.34"' deps/eleveldb/c_src/build_deps.sh \
 && patch -p1 -d deps/eleveldb/c_src/leveldb < /patches/leveldb-atomic-pointer-aarch64.patch \
 && patch -p1 -d deps/eleveldb < /patches/eleveldb-build-deps-aarch64.patch \
 && cp /patches/erlang_js/*.patch deps/erlang_js/c_src/patches/
ARG YZ_PRIV=/usr/lib/riak/lib/yokozuna-2.1.10-0-gb53d999/priv
COPY --from=intel ${YZ_PRIV}/solr deps/yokozuna/priv/solr
COPY --from=intel ${YZ_PRIV}/java_lib deps/yokozuna/priv/java_lib
COPY --from=intel ${YZ_PRIV}/conf deps/yokozuna/priv/conf
RUN make compile
COPY vars.config /vars.config
# The package tools of Basho give these file modes. A chmod in the last stage would copy each file into a new layer.
RUN make generate OVERLAY_VARS=overlay_vars=/vars.config \
 && chmod -R go-w rel/riak \
 && find rel/riak/lib -name '*.so' -exec chmod 644 {} +
# The Makefile of erlang_js continues when one of its patches does not apply.
RUN grep -q __aarch64__ deps/erlang_js/c_src/nsprpub/pr/include/md/_linux.cfg \
 && grep -q __aarch64__ deps/erlang_js/c_src/js/src/jslock.c \
 && test -z "$(find rel/riak -type f -exec file {} + | grep ELF | grep -v 'ARM aarch64')"

FROM ubuntu:14.04
ENV OS_FAMILY=ubuntu OS_VERSION=14.04 OS_FLAVOR=trusty
ENV DEBIAN_FRONTEND=noninteractive DEBCONF_NONINTERACTIVE_SEEN=true
# curl and ping are for the start scripts. The openjdk-r source of the Intel image has no arm64 packages, so Java is version 7.
RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      libssl1.0.0 libncurses5 libpam0g curl iputils-ping openjdk-7-jre-headless \
 && rm -rf /var/lib/apt/lists/*
ENV RIAK_VERSION=2.2.3 RIAK_HOME=/usr/lib/riak RIAK_FLAVOR=KV
RUN addgroup --system --gid 105 riak \
 && adduser --system --uid 102 --ingroup riak --home /var/lib/riak --disabled-password \
      --shell /bin/bash --no-create-home --gecos "Riak user" riak \
 && mkdir -p /usr/lib/riak /var/log/riak
COPY --from=build /riak/rel/riak/lib /usr/lib/riak/lib
COPY --from=build /riak/rel/riak/erts-5.10.3 /usr/lib/riak/erts-5.10.3
COPY --from=build /riak/rel/riak/releases /usr/lib/riak/releases
COPY --from=build /riak/rel/riak/bin/riak /riak/rel/riak/bin/riak-admin /riak/rel/riak/bin/riak-debug /riak/rel/riak/bin/search-cmd /usr/sbin/
COPY --from=build /riak/rel/riak/etc /etc/riak
COPY --from=build /riak/rel/riak/data /var/lib/riak
# riak_explorer is Erlang bytecode and web files. The cluster join of the start scripts calls it.
COPY --from=intel /usr/lib/riak/lib/basho-patches /usr/lib/riak/lib/basho-patches
COPY --from=intel /usr/lib/riak/priv /usr/lib/riak/priv
RUN chown -R riak:riak /var/lib/riak /var/log/riak
EXPOSE 8087
EXPOSE 8098
VOLUME /var/log/riak
VOLUME /var/lib/riak
COPY --from=intel /usr/lib/riak/riak-cluster.sh /usr/lib/riak/riak-cluster.sh
# The service command uses it, and the Basho package that installs it is not in this build.
COPY --from=intel /etc/init.d/riak /etc/init.d/riak
COPY --from=intel /etc/riak/prestart.d /etc/riak/prestart.d
COPY --from=intel /etc/riak/poststart.d /etc/riak/poststart.d
RUN mkdir -p /etc/riak/schemas
WORKDIR /var/lib/riak
CMD ["/usr/lib/riak/riak-cluster.sh"]
