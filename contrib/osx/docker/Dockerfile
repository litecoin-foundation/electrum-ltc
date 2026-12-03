FROM debian:trixie@sha256:13f29b6806e531c3ff3b565bb6eed73f2132506c8c9d41bb996065ca20fb27f2

# Keep the package snapshot in sync with contrib/build-wine/Dockerfile.
RUN rm -f /etc/apt/sources.list.d/debian.sources && \
    printf '%s\n' 'deb [check-valid-until=no] http://snapshot.debian.org/archive/debian/20260227T144551Z/ trixie main' > /etc/apt/sources.list && \
    apt-get update -q && \
    apt-get install -qy --no-install-recommends --allow-downgrades \
        7zip autoconf automake build-essential ca-certificates clang-19 cmake \
        gettext git libarchive-tools libtool lld-19 llvm-19 \
        pkgconf python3 python3-venv wget xz-utils zlib1g-dev && \
    rm -rf /var/lib/apt/lists/*

ENV LC_ALL=C.UTF-8 LANG=C.UTF-8 TZ=UTC \
    SOURCE_DATE_EPOCH=1530212462 ZERO_AR_DATE=1 PYTHONHASHSEED=22 \
    PYTHONDONTWRITEBYTECODE=1

WORKDIR /build
COPY . /recipe
