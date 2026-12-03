FROM debian:trixie@sha256:13f29b6806e531c3ff3b565bb6eed73f2132506c8c9d41bb996065ca20fb27f2

RUN rm -f /etc/apt/sources.list.d/debian.sources && \
    printf '%s\n' 'deb [check-valid-until=no] http://snapshot.debian.org/archive/debian/20260227T144551Z/ trixie main' > /etc/apt/sources.list && \
    apt-get update -q && \
    apt-get install -qy --no-install-recommends ca-certificates git python3 sudo docker-cli docker-buildx && \
    rm -rf /var/lib/apt/lists/*

COPY . /recipe
ENTRYPOINT ["bash", "/recipe/build.sh"]
